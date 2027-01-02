import Darwin
import Foundation
import Testing
@testable import CydeckCore

private typealias Object = [String: Any]

private let udid = "5E1D7A34-0C1B-4E55-9B1E-0A5C0A2B7D11"

/// A process table with counters, a lineage store and two clocks. One step is one minute.
private final class Mac {
    struct Process { var ppid: Int32; var name: String; var start: UInt64; var own: UInt64 = 0; var reaped: UInt64 = 0; var memory: UInt64 }

    let home = TestTemp.dir()
    var processes: [Int32: Process] = [:]
    var paths: [Int32: String] = [:]
    var arguments: [Int32: [String]] = [:]
    var traced: Set<Int32> = []
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var awake: UInt64 = 100_000_000_000_000
    var boot = "boot-1"
    var readable = true
    var writer = LineageIdentity(pid: 900, startToken: "900")
    private var records: [any Encodable] = []

    func add(_ pid: Int32, parent: Int32 = 1, _ name: String, megabytes: UInt64 = 30) {
        processes[pid] = Process(ppid: parent, name: name, start: awake + UInt64(pid), memory: megabytes * 1_000_000)
    }

    func identity(_ pid: Int32) -> LineageIdentity { .init(pid: pid, startToken: String(processes[pid]!.start)) }

    /// Records a session whose agent process ended, and the processes it started.
    func leave(_ pids: [Int32], session: String = "antigravity-client-2", agent: LineageIdentity = .init(pid: 40, startToken: "1"),
               ended: Bool = true) throws {
        records.append(SessionRecord(agentPid: agent.pid, agentStartToken: agent.startToken, servers: [], name: session, firstSeenAt: now,
                                     lastLiveAt: now, exitedAt: ended ? now : nil))
        for pid in pids {
            records.append(DescendantRecord(pid: pid, startToken: identity(pid).startToken, name: "x", agentPid: agent.pid,
                                            agentStartToken: agent.startToken, session: session, firstSeenAt: now, lastConfirmedAt: now))
        }
        let store = LineageStore(home: home)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var data = Data()
        for r in records { data.append(try JSONLinesFile.encoder.encode(r)); data.append(10) }
        try data.write(to: store.fileURL)
    }

    /// One minute in which `pid` uses `percent` of a core.
    func minute(_ percent: [Int32: Double] = [:]) {
        now += 60
        awake += 60_000_000_000
        for (pid, p) in percent { processes[pid]!.own += UInt64(p / 100 * 60e9) }
    }

    func monitor() -> AlertMonitor {
        AlertMonitor(home: home, probe: .init(
            table: { self.readable ? self.processes.map { Proc.Entry(pid: $0, ppid: $1.ppid, comm: $1.name, startSec: Int($1.start / 1_000_000_000), startUsec: 0, traced: self.traced.contains($0)) } : nil },
            usage: { pid in self.processes[pid].map { Proc.Usage(start: $0.start, cpuNs: $0.own, footprint: $0.memory, lifetimeMaxFootprint: 0, reapedNs: $0.reaped) } },
            name: { $0.comm }, path: { self.paths[$0] }, arguments: { self.arguments[$0] },
            deviceName: { $0.hasSuffix("/Devices/" + udid) ? "iPhone 18 Pro" : nil }, presences: { _ in [] }, now: { self.now }, awake: { self.awake }, boot: boot, writer: writer, physicalMemory: 24 << 30))
    }

    func read(writerAlive: Bool = true) -> AlertReport {
        AlertReport.read(home: home, boot: boot, awake: awake) { pid in writerAlive && pid == self.writer.pid ? self.writer.startToken : nil }
    }

    /// Minutes with a memory reading every 2 s and one check at the end of each.
    func pressure(_ level: String, minutes: Int, _ monitor: AlertMonitor) -> [AlertEvent] {
        (0..<minutes).flatMap { _ in
            for _ in 0..<30 {
                now += 2
                awake += 2_000_000_000
                monitor.addMemory(level: level, swapBytes: 5 << 30)
            }
            return monitor.check()
        }
    }

    /// A booted device: the root and two processes, 1.9 GB.
    func simulator(set: String = "/x/CoreSimulator/Devices/") {
        add(300, "launchd_sim", megabytes: 20)
        arguments[300] = [set + udid + "/data/var/run/launchd_bootstrap.plist"]
        add(301, parent: 300, "SpringBoard", megabytes: 380)
        add(302, parent: 300, "diagnosticd", megabytes: 1500)
    }

    /// Case 3: the headless Chrome of 24 December, five processes with 149 MB.
    func chrome() throws {
        add(501, "Google Chrome", megabytes: 91)
        for (pid, mb) in [(502, 37), (503, 11), (504, 9), (505, 1)] as [(Int32, UInt64)] { add(pid, parent: 501, "Google Chrome Helper", megabytes: mb) }
        try leave([501, 502, 503, 504, 505])
    }
}

/// `Proc.Usage` converts Mach time. The fixture uses ticks, so the start of a process is only an identity here.
private func notified(_ events: [AlertEvent]) -> [String] {
    events.compactMap { if case .notify(let item) = $0 { item.id } else { nil } }
}

private func ends(_ events: [AlertEvent]) -> [AlertEnd] {
    events.compactMap { if case .closed(_, let end) = $0 { end } else { nil } }
}

private func run(_ mac: Mac, _ monitor: AlertMonitor, minutes: Int, _ percent: (Int) -> [Int32: Double] = { _ in [:] }) -> [AlertEvent] {
    (0..<minutes).flatMap { i in
        mac.minute(percent(i))
        return monitor.check()
    }
}

// MARK: - Rules

@Test func quietRuleToleratesOneBurstAndNeedsAQuietEnd() {
    let rule = QuietRule.leftProcesses
    func q(_ n: Int) -> String { String(repeating: "q", count: n) }
    #expect(rule.holds(q(30)) && !rule.holds(q(29)))
    #expect(rule.holds(q(10) + "b" + q(19)) && !rule.holds(q(10) + "b" + q(5) + "b" + q(13)))
    #expect(!rule.holds(q(25) + "b" + q(4)) && rule.holds(q(24) + "b" + q(5)), "the last five checks are quiet")
    #expect(rule.holds("bbbb" + q(30)), "older checks have left the window")
    #expect(!rule.holds(q(10) + "--" + q(18)), "a missing check is not quiet")
    #expect(rule.isBusy("bb" + q(28)) && !rule.isBusy("--" + q(28)))
}

@Test func groupCPUCountsMembersThatStartedAndEndedBetweenChecks() {
    func key(_ pid: Int32) -> Proc.Key { .init(pid: pid, start: UInt64(pid)) }
    func r(_ ppid: Int32, own: UInt64, reaped: UInt64 = 0, start: UInt64 = 0) -> CPUReading { .init(ppid: ppid, own: own, reaped: reaped, start: start) }
    let old = [key(1): r(0, own: 100, reaped: 50), key(2): r(1, own: 30)]
    #expect(CPUReading.used(from: old, at: 10, to: [key(1): r(0, own: 110, reaped: 50), key(2): r(1, own: 35)]) == 15)
    // The child used 30 before and 7 after the last check. Its parent reaped 37, and 4 of a child that nobody saw.
    #expect(CPUReading.used(from: old, at: 10, to: [key(1): r(0, own: 100, reaped: 91)]) == 11)
    #expect(CPUReading.used(from: old, at: 10, to: [key(1): r(0, own: 100, reaped: 50), key(2): r(1, own: 30), key(3): r(1, own: 9, start: 11)]) == 9)
    #expect(CPUReading.used(from: old, at: 10, to: [key(1): r(0, own: 100, reaped: 50), key(2): r(1, own: 30), key(3): r(1, own: 9, start: 5)]) == nil,
            "its CPU time before it joined is not known")
    #expect(CPUReading.used(from: old, at: 10, to: [key(2): r(1, own: 30)]) == nil, "nobody in the group reaped it")
}

// MARK: - The cases of the paper

@Test func quietGroupOfAnEndedSessionIsReportedOnceAfterThirtyChecks() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    #expect(monitor.check().isEmpty)
    // The highest and lowest minutes that were measured on this group: 1.58 % and 0.02 % of a core.
    #expect(run(mac, monitor, minutes: 28) { [501: $0 == 7 ? 1.58 : 0.02] }.isEmpty)
    let events = run(mac, monitor, minutes: 1)
    #expect(notified(events) == ["left.40.1"])
    let item = try #require(mac.read().items.first)
    #expect(item.count == 5 && item.memoryBytes == 149_000_000 && item.name == "Google Chrome" && item.session == "antigravity-client-2")
    #expect(item.since == Date(timeIntervalSince1970: 1_800_000_000) && item.lastSeen == nil && item.listedOnly == nil)
    #expect(notified(run(mac, monitor, minutes: 240)).isEmpty, "one notification per group")
    // A burst costs one check, and a second use ends the review without a second notification later.
    #expect(run(mac, monitor, minutes: 1) { _ in [501: 80] }.isEmpty)
    #expect(mac.read().reviewCount == 1)
    _ = run(mac, monitor, minutes: 4) { _ in [501: 80] }
    #expect(mac.read().reviewCount == 0 && mac.read().items.first?.listedOnly == .usesCPU)
    #expect(notified(run(mac, monitor, minutes: 60)).isEmpty && mac.read().reviewCount == 1)
    // The last process ends.
    mac.processes = [:]
    let over = run(mac, monitor, minutes: 1)
    #expect(over.count == 1 && mac.read().matched == 0)
    if case .closed(let item, .gone)? = over.first { #expect(item.id == "left.40.1") } else { Issue.record("no closed event") }
}

@Test func servicesOfAgentProgramsAndKnownToolsAreOnlyListed() throws {
    let mac = Mac()
    // The Claude Code background service: its file name is a version number.
    mac.add(600, "2.1.210")
    mac.paths[600] = "/x/.local/share/claude/versions/2.1.210"
    mac.add(601, parent: 600, "zsh")
    mac.add(602, "gesturectl")
    mac.add(603, parent: 602, "helper")
    mac.add(604, "ssh-agent")
    mac.add(605, "node", megabytes: 500)
    try mac.leave([600, 601, 602, 603, 604, 605], session: "claude-code")
    let monitor = mac.monitor()
    _ = monitor.check()
    #expect(notified(run(mac, monitor, minutes: 60)) == ["left.40.1"], "only the ordinary process")
    let items = mac.read().items
    #expect(items.map(\.listedOnly) == [nil, .backgroundTool, .agentService], "\(items)")
    #expect(items.map(\.count) == [1, 3, 2] && items.last?.name == "claude")
    #expect(mac.read().reviewCount == 1)
}

@Test func processesWithoutALineageRecordOrBelowALiveAgentAreSilent() throws {
    let mac = Mac()
    mac.add(700, "com.apple.Virtualization.VirtualMachine", megabytes: 8000)
    mac.add(701, "com.apple.WebKit.WebContent", megabytes: 900)
    mac.add(702, "launchd_sim", megabytes: 1900)
    // A build of a session whose agent process still runs.
    mac.add(703, "2.1.210")
    mac.add(704, parent: 703, "xcodebuild")
    try mac.leave([704], agent: mac.identity(703), ended: false)
    let monitor = mac.monitor()
    #expect(run(mac, monitor, minutes: 200).isEmpty)
    #expect(mac.read().reason == nil && mac.read().matched == 0)
}

@Test func buildOfAnEndedSessionWaitsWhileItIsBusy() throws {
    let mac = Mac()
    mac.add(800, "xcodebuild")
    try mac.leave([800])
    let monitor = mac.monitor()
    _ = monitor.check()
    #expect(run(mac, monitor, minutes: 20) { _ in [800: 300] }.isEmpty && mac.read().matched == 0)
    #expect(notified(run(mac, monitor, minutes: 20) { _ in [800: 300] }).isEmpty)
    #expect(mac.read().alerts.first?.listedOnly == .usesCPU && mac.read().reviewCount == 0)
    #expect(notified(run(mac, monitor, minutes: 28)).isEmpty)
    #expect(notified(run(mac, monitor, minutes: 2)) == ["left.40.1"])
}

@Test func groupIsNotCutToTheRowsOfTheOrphanReport() throws {
    let mac = Mac()
    let pids = (0..<20).map { Int32(1000 + $0) }
    for pid in pids { mac.add(pid, "worker") }
    try mac.leave(pids)
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 30)
    #expect(mac.read().items.first?.count == 20)
}

// MARK: - Simulators

@Test func idleSimulatorIsReportedOnceAfterTwoHoursAndTheAnswerOfGestureHub() throws {
    let mac = Mac()
    mac.simulator()
    // Case 1: the helper of an ended tool call still runs under claude.
    mac.add(310, "2.1.210")
    mac.paths[310] = "/x/.local/share/claude/versions/2.1.210"
    mac.add(311, parent: 310, "gesturectl")
    mac.add(312, parent: 311, "simctl")
    mac.arguments[312] = ["spawn", udid.lowercased(), "hidserve"]
    let monitor = mac.monitor()
    _ = monitor.check()
    // Six bursts in two hours.
    #expect(run(mac, monitor, minutes: 119) { [301: 1, 302: $0 % 20 == 3 ? 40 : 2] }.isEmpty)
    #expect(!monitor.asksForHolds, "the first check has no reading, so one more is needed")
    #expect(run(mac, monitor, minutes: 4) { _ in [301: 1] }.isEmpty && monitor.asksForHolds)
    #expect(mac.read().matched == 0, "nothing is shown before GestureHub answered")
    #expect(notified(monitor.add(.held([]))) == [monitor.state!.items[0].id])
    let item = try #require(mac.read().items.first)
    #expect(item.name == "iPhone 18 Pro" && item.udid == udid && item.count == 3 && item.memoryBytes == 1_900_000_000)
    #expect(item.relation == SimulatorRelation(process: "simctl", program: "claude") && item.appOpen == false && item.listedOnly == nil)
    #expect(item.awakeSeconds == 7200)
    #expect(!monitor.asksForHolds)
    #expect(run(mac, monitor, minutes: 5).isEmpty && monitor.asksForHolds, "asked again every five minutes")
    #expect(monitor.add(.held([])).isEmpty)
    // Eight hours of sleep are not eight hours of low use.
    mac.now += 8 * 3600
    #expect(run(mac, monitor, minutes: 1).isEmpty && mac.read().alerts.first?.awakeSeconds == 7200 + 6 * 60 && mac.read().alerts.first?.since == nil)

    // Somebody uses it for five minutes: over. After two more quiet hours it is a new review.
    let used = run(mac, monitor, minutes: 5) { _ in [301: 60] }
    #expect(used.count == 1 && ends(used) == [.used] && mac.read().matched == 0)
    _ = run(mac, monitor, minutes: 125)
    #expect(notified(monitor.add(.notInstalled)).count == 1)
    #expect(monitor.current(item.id) != nil)
    for pid in [300, 301, 302] as [Int32] { mac.processes[pid] = nil }
    #expect(monitor.current(item.id) == nil)
    #expect(ends(run(mac, monitor, minutes: 1)) == [.gone] && mac.read().matched == 0)
}

@Test func heldSimulatorIsSilentAndAnUnknownLeaseIsOnlyListed() throws {
    let mac = Mac()
    mac.simulator()
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 125)
    #expect(monitor.add(.held([udid])).isEmpty && mac.read().matched == 0)
    #expect(monitor.state?.items.first?.busyReasons.isEmpty == true)
    #expect(run(mac, monitor, minutes: 4).isEmpty && !monitor.asksForHolds)
    #expect(monitor.state?.items.first?.busyReasons == ["held": 4])
    _ = run(mac, monitor, minutes: 1)
    #expect(monitor.asksForHolds)
    #expect(notified(monitor.add(.failed)).isEmpty)
    #expect(mac.read().alerts.first?.listedOnly == .leaseUnknown && mac.read().reviewCount == 0)
    #expect(notified(monitor.add(.held([]))).count == 1 && mac.read().reviewCount == 1)
    // A new lease withdraws the review.
    #expect(ends(monitor.add(.held([udid]))) == [.held] && mac.read().matched == 0)
}

@Test func simulatorInATestADebuggerOrPreviewsIsSilent() throws {
    let cases: [(String?, (Mac) -> Void)] = [
        ("debugger", { $0.traced = [302] }),
        ("test runner", { $0.paths[302] = "/x/AppUITests-Runner.app/AppUITests-Runner" }),
        ("xcodebuild", { $0.add(320, "xcodebuild"); $0.arguments[320] = ["test", "-destination", "id=" + udid] }),
        (nil, { $0.arguments[300] = ["/x/Xcode/UserData/Previews/Simulator Devices/" + udid + "/data/var/run/launchd_bootstrap.plist"] }),
    ]
    for (name, change) in cases {
        let mac = Mac()
        mac.simulator()
        change(mac)
        let monitor = mac.monitor()
        _ = monitor.check()
        _ = run(mac, monitor, minutes: 130)
        #expect(!monitor.asksForHolds && mac.read().matched == 0, "\(name ?? "previews")")
        #expect(monitor.state?.items.first?.busyReasons == name.map { [$0: 60] })
    }
}

@Test func restartedDaemonsOfAnIdleSimulatorDoNotCountAsUse() throws {
    let mac = Mac()
    mac.simulator()
    let monitor = mac.monitor()
    _ = monitor.check()
    for _ in 0..<125 {
        mac.minute([301: 1])
        // Daemons that started and ended since the last check used 20 % of a core.
        mac.processes[300]!.reaped += 12_000_000_000
        _ = monitor.check()
    }
    #expect(monitor.asksForHolds)
}

/// CPU of the living processes of a booted iPhone 18 Pro that nobody used, in percent of one core, once a minute from its
/// start (SDD 0019, Measurement).
private let idleDevice: [Double] = [
    127.32, 60.79, 22.89, 16.19, 15.44, 11.4, 4.33, 5.46, 1.81, 3.86, 16.34, 12.01, 4.31, 3.71, 4.51, 7.81, 14.09, 3.26, 2.46, 3.56,
    6.59, 3.08, 5.93, 2.73, 2.26, 2.68, 4.62, 1.89, 1.89, 9.77, 5.44, 9.88, 6.89, 1.84, 2.29, 3.04, 4.84, 3.25, 9, 1.53,
    2.45, 1.71, 3.07, 1.49, 1.58, 1.87, 6.31, 4.44, 1.6, 1.48, 1.47, 1.15, 3.39, 1.38, 1.45, 1.43, 1.5, 2.73, 2.84, 5.14,
    4.91, 1.87, 2.3, 3.06, 1.81, 4.61, 5.46, 1.84, 3.5, 5.78, 25.63, 7.25, 11.76, 1.59, 4.02, 1.58, 1.82, 1.48, 2.01, 3.72,
    2.06, 2.06, 1.4, 3.83, 2.89, 2.17, 1.49, 1.74, 1.93, 2.36, 3.18, 3.73, 1.59, 2.44, 1.82, 3.01, 1.52, 4.9, 9.04, 14.95,
    4.09, 5.89, 2.18, 1.61, 1.72, 5.67, 3.51, 4.2, 17.94, 7.53, 15.77, 19.48, 3.84, 2.71, 2.73, 1.37, 1.9,
]

@Test func measuredIdleSimulatorIsReportedOnceAndStaysInTheList() {
    let checks = idleDevice.map { $0 / 100 < Alerts.simulatorQuietShare ? AlertCheck.quiet.rawValue : AlertCheck.busy.rawValue }
    // The device was read for 117 minutes. Three quiet checks complete the window.
    #expect(QuietRule.simulator.holds(String(checks + "qqq")))
    #expect(checks.indices.dropFirst(10).allSatisfy { i in checks[(i - 4)...i].count { $0 == AlertCheck.busy.rawValue } < Alerts.reuse.busy },
            "background work of the device is not a use")
}

@Test func budgetOutputNamesTheHeldDevices() {
    func holds(_ owners: String, failed: Bool = false, unreadable: Int = 0) -> SimulatorHolds {
        SimulatorHolds(budget: Data(#"{"booted":[{"name":"iPhone 18 Pro","owners":[\#(owners)],"udid":"\#(udid)"}],"processScanFailed":\#(failed),"unreadableClaims":\#(unreadable)}"#.utf8))
    }
    #expect(holds("") == .held([]))
    #expect(holds(#""process:simctl""#) == .held([]), "a leftover helper does not hold the device")
    for owner in ["lease:Claude Code", "protection:x", "testRunner:x", "agentDevice:x"] { #expect(holds("\"process:simctl\",\"\(owner)\"") == .held([udid])) }
    #expect(holds("", failed: true) == .failed && holds("", unreadable: 1) == .failed, "a damaged registry is not \"no leases\"")
    #expect(SimulatorHolds(budget: Data("{}".utf8)) == .failed)
}

// MARK: - Restart, sleep, boot, damaged file, reused pid

@Test func newWriterKeepsMarksAndMutesAndCountsTheGapAsMissing() throws {
    let mac = Mac()
    try mac.chrome()
    mac.add(550, "node")
    try mac.leave([550], session: "b", agent: .init(pid: 41, startToken: "1"))
    let first = mac.monitor()
    _ = first.check()
    #expect(notified(run(mac, first, minutes: 29)) == ["left.40.1", "left.41.1"])
    #expect(first.mute("left.40.1")?.muted == true && mac.read().reviewCount == 1)
    #expect(first.mute("left.99.1") == nil)
    // The app is away for ten minutes.
    mac.now += 600
    mac.awake += 600_000_000_000
    mac.writer = .init(pid: 901, startToken: "901")
    let second = mac.monitor()
    #expect(notified(second.check()).isEmpty)
    #expect(mac.read().items.allSatisfy { $0.history.hasSuffix(String(repeating: "-", count: 10)) })
    #expect(notified(run(mac, second, minutes: 120)).isEmpty)
    let items = mac.read().items
    #expect(items.map(\.muted).filter { $0 }.count == 1 && items.allSatisfy { $0.notifiedAt != nil }, "\(items)")
}

@Test func theCheckAfterSleepOnlySetsANewStart() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 10)
    mac.now += 8 * 3600
    mac.minute()
    _ = monitor.check()
    #expect(monitor.state?.items.first?.history == "-" + String(repeating: "q", count: 10) + "-", "awake time went on, the wall clock jumped")
}

@Test func anotherBootDropsEverything() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 30)
    #expect(mac.read().matched == 1)
    mac.boot = "boot-2"
    #expect(mac.read().reason == .appNotRunning)
    let next = mac.monitor()
    _ = next.check()
    #expect(next.state?.items.first?.notifiedAt == nil && next.state?.items.first?.history == "-")
}

@Test func damagedFileIsUnavailableAndTheWriterReplacesIt() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check()
    let url = Alerts.fileURL(home: mac.home)
    let whole = try Data(contentsOf: url)
    try whole.prefix(whole.count / 2).write(to: url)
    #expect(mac.read().reason == .unreadable && mac.read().state == "unavailable")
    try Data(#"{"version":99}"#.utf8).write(to: url)
    #expect(mac.read().reason == .unreadable)
    let next = mac.monitor()
    _ = next.check()
    #expect(mac.read().reason == nil)
    #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
}

@Test func reusedPidEndsTheGroup() throws {
    let mac = Mac()
    mac.add(501, "node")
    try mac.leave([501])
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 30)
    #expect(monitor.current("left.40.1") != nil)
    mac.add(501, "node")
    #expect(monitor.current("left.40.1") == nil, "a press looks the group up again")
    #expect(run(mac, monitor, minutes: 1).count == 1 && mac.read().matched == 0)
}

@Test func unreadableTableKeepsTheItemsAndCountsAsMissing() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 30)
    mac.readable = false
    #expect(run(mac, monitor, minutes: 2).isEmpty)
    #expect(mac.read().items.first?.history.hasSuffix("--") == true)
    #expect(monitor.current("left.40.1") != nil, "it is not known to be over")
}

@Test func checkThatCannotReadEverythingIsNeverAnEmptyList() throws {
    func hook(_ mac: Mac) -> String { mac.read().hookOutput(for: .claudeCode) ?? "" }
    // No process table.
    let blind = Mac()
    blind.readable = false
    let first = blind.monitor()
    _ = first.check()
    #expect(blind.read().state == "incomplete" && blind.read().reason == .checkFailed && !first.isComplete)
    #expect(blind.read().text().contains("does not mean that nothing is left over") && hook(blind).contains("not known now (check_failed)"))
    blind.readable = true
    _ = run(blind, first, minutes: 1)
    #expect(blind.read().state == "ok" && first.isComplete && hook(blind).isEmpty)

    // A lineage store of a later version: devices are still judged, left processes are not known.
    let later = Mac()
    later.simulator()
    let directory = LineageStore(home: later.home).directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try Data("{}".utf8).write(to: directory.appendingPathComponent("v9.jsonl"))
    let second = later.monitor()
    _ = second.check()
    _ = run(later, second, minutes: 125)
    #expect(notified(second.add(.held([]))).count == 1)
    let report = later.read()
    #expect(report.state == "incomplete" && report.matched == 1 && report.reviewCount == 1)
    #expect(report.text().contains("there may be more") && report.text().contains("simulator_low_cpu") && hook(later).contains("there may be more"))

    // The result cannot be written: the file gets old.
    let full = Mac()
    let third = full.monitor()
    _ = third.check()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: full.home.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: full.home.path) }
    _ = run(full, third, minutes: 4)
    #expect(!third.isComplete && full.read().reason == .oldData && hook(full).contains("not known now (old_data)"))
}

@Test func markIsWrittenBeforeTheNotificationAndNoFileMeansNoNotification() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check()
    _ = run(mac, monitor, minutes: 28)
    let url = Alerts.fileURL(home: mac.home)
    // A directory in its place: the replacement fails.
    try FileManager.default.removeItem(at: url)
    try FileManager.default.createDirectory(at: url.appendingPathComponent("x"), withIntermediateDirectories: true)
    #expect(run(mac, monitor, minutes: 1).isEmpty)
    try FileManager.default.removeItem(at: url)
    let later = run(mac, monitor, minutes: 30)
    #expect(notified(later).count == 1 && mac.read().items.first?.notifiedAt != nil)
}

@Test func heldNotificationComesWithThePermissionAndATrialOnlyLogs() throws {
    let mac = Mac()
    try mac.chrome()
    let monitor = mac.monitor()
    _ = monitor.check(delivery: .hold)
    for _ in 0..<40 { mac.minute(); #expect(notified(monitor.check(delivery: .hold)).isEmpty) }
    #expect(mac.read().alerts.first?.notified == false && mac.read().reviewCount == 1)
    var trial: [AlertEvent] = []
    for _ in 0..<5 { mac.minute(); trial += monitor.check(delivery: .trial) }
    #expect(trial.count == 1 && mac.read().alerts.first?.notified == false)
    mac.minute()
    #expect(notified(monitor.check()).count == 1 && mac.read().alerts.first?.notified == true)
}

// MARK: - Two copies of the app

@Test func oneCopyWritesAndTheOtherTakesOverWhenItEnds() throws {
    let mac = Mac()
    var first: LineageRecorder? = LineageRecorder(home: mac.home)
    let second = LineageRecorder(home: mac.home)
    #expect(first?.claimWriter() == true && first?.claimWriter() == true)
    #expect(!second.claimWriter())
    first?.stop()
    #expect(!second.claimWriter(), "a stopped recorder keeps the claim")
    first = nil
    #expect(second.claimWriter())
}

@Test func readerNeverTurnsAMissingCheckIntoAnEmptyList() throws {
    let mac = Mac()
    #expect(mac.read().reason == .off, "never turned on")
    let monitor = mac.monitor()
    _ = monitor.check()
    #expect(mac.read().reason == nil && mac.read().state == "ok" && mac.read().matched == 0)
    #expect(mac.read(writerAlive: false).reason == .appNotRunning)
    mac.awake += 180_000_000_000
    #expect(mac.read().reason == nil)
    mac.awake += 1_000_000_000
    #expect(mac.read().reason == .oldData)
    _ = monitor.turnOff()
    mac.awake += 3_600_000_000_000
    #expect(mac.read().reason == .off)
    #expect(mac.read(writerAlive: false).reason == .off, "the app was started again with the switch off")
    for reason in [AlertReport.Reason.appNotRunning, .off, .oldData, .unreadable, .checkFailed] {
        #expect(AlertReport(unavailable: reason).summaryLine.contains("does not mean that nothing is left over"))
    }
}

// MARK: - Memory pressure

private struct Pressure {
    var window = PressureWindow()
    var at: UInt64 = 6_000_000_000_000

    mutating func add(_ level: String, seconds: Int, every step: Int = 2) {
        for _ in 0..<(seconds / step) { window.add(level: level, swapBytes: 5 << 30, at: at, wall: Date(timeIntervalSince1970: Double(at) / 1e9)); at += UInt64(step) * 1_000_000_000 }
    }
    var share: Double? { window.share(at: at) }
}

@Test func pressureShareCountsTimeNotSamplesAndNeedsAFullWindow() throws {
    var p = Pressure()
    p.add("warning", seconds: 570)
    #expect(p.share == nil, "the window is not full")
    p.add("warning", seconds: 32)
    #expect(p.share == 1)
    // Five quick minutes and five slow minutes weigh the same.
    var mixed = Pressure()
    mixed.add("normal", seconds: 300, every: 1)
    mixed.add("critical", seconds: 302, every: 2)
    let share = try #require(mixed.share)
    #expect(abs(share - 0.5) < 0.01)
    var gap = Pressure()
    gap.add("warning", seconds: 300)
    gap.at += 20_000_000_000
    gap.add("warning", seconds: 302)
    #expect(gap.share == nil, "20 s without a reading")
    var unknown = Pressure()
    unknown.add("warning", seconds: 300)
    unknown.add("unknown", seconds: 60)
    unknown.add("warning", seconds: 302)
    #expect(unknown.share == nil)
}

@Test func pressureAlertHasOneNotificationPerEpisodeAndAtMostOnePerHour() throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var p = Pressure()
    var state = AlertState(boot: "b", writer: .init(pid: 1, startToken: "1"), checkedAt: start, checkedAwake: p.at)
    var now = start
    func minutes(_ n: Int, _ level: (Int) -> String) -> [AlertEvent] {
        (0..<n).flatMap { i in
            p.add(level(i), seconds: 60)
            now += 60
            return state.advance(.init(now: now, awake: p.at, groups: [], memory: p.window))
        }
    }
    #expect(minutes(30) { _ in "normal" }.isEmpty, "a nearly full swap alone is silent")
    // Flicker below the share.
    #expect(minutes(30) { $0 % 3 == 0 ? "normal" : "warning" }.isEmpty)
    #expect(minutes(12) { _ in "normal" }.isEmpty)
    #expect(notified(minutes(9) { _ in "critical" }) == ["memory"], "80 % of ten minutes")
    let item = try #require(state.open.first)
    #expect(item.level == "critical" && item.swapBytes == 5 << 30 && (item.highShare ?? 0) >= 0.8 && item.name == nil)
    #expect(notified(minutes(20) { _ in "warning" }).isEmpty)
    #expect(minutes(8) { _ in "normal" }.isEmpty && state.open.count == 1, "it ends at 10 %")
    #expect(ends(minutes(3) { _ in "normal" }) == [.pressureLow] && state.open.isEmpty)
    // The next episode starts within the hour: listed at once, reported when the hour is over.
    let second = minutes(12) { _ in "warning" }
    #expect(notified(second).isEmpty && second.count == 1 && state.open.count == 1)
    #expect(notified(minutes(30) { _ in "warning" }) == ["memory"])
}

@Test func openMemoryReviewEndsWithTheReadingsThatOpenedIt() throws {
    func opened(_ mac: Mac) throws -> AlertMonitor {
        let monitor = mac.monitor()
        _ = monitor.check()
        #expect(notified(mac.pressure("warning", minutes: 12, monitor)) == ["memory"])
        #expect(mac.read().alerts.first?.since == nil && (600...720).contains(mac.read().alerts.first?.awakeSeconds ?? 0))
        return monitor
    }
    // A new start of the app has no readings, so it cannot say that the pressure is still high.
    let restarted = Mac()
    _ = try opened(restarted)
    let next = restarted.monitor()
    #expect(ends(next.check()) == [.readingsLost] && restarted.read().matched == 0)
    let again = restarted.pressure("critical", minutes: 12, next)
    #expect(again.count == 1 && notified(again).isEmpty && restarted.read().matched == 1, "at most one notification per hour, also after a new start")

    // Sleep ends it, and the readings before the sleep do not count after it.
    let slept = Mac()
    let monitor = try opened(slept)
    slept.now += 8 * 3600
    #expect(ends(slept.pressure("warning", minutes: 9, monitor)) == [.readingsLost] && slept.read().matched == 0)
    _ = slept.pressure("warning", minutes: 3, monitor)
    #expect((600...720).contains(slept.read().alerts.first?.awakeSeconds ?? 0))
    #expect(slept.read().summaryLine.contains("Memory pressure high for 1"))

    // A changed clock too, and a level that nobody can read for ten minutes. One stall does not.
    let changed = Mac()
    let other = try opened(changed)
    changed.now -= 3600
    #expect(ends(changed.pressure("warning", minutes: 1, other)) == [.readingsLost])
    let unread = Mac()
    let last = try opened(unread)
    unread.now += 20
    unread.awake += 20_000_000_000
    #expect(unread.pressure("warning", minutes: 1, last).isEmpty && unread.read().matched == 1)
    #expect(ends(unread.pressure("unknown", minutes: 12, last)) == [.readingsLost] && unread.read().matched == 0)
}

// MARK: - Agents

@Test func alertToolTakesNoArgumentsAndSaysWhenItCannotAnswer() async throws {
    let mac = Mac()
    let h = MCPHarness(home: mac.home)
    await h.initialize()
    h.call(1, "get_alerts", ["limit": 3])
    let refused = try #require(await h.response(1)?["result"] as? Object)
    #expect(refused["isError"] as? Bool == true && refused["structuredContent"] == nil)
    h.call(2, "get_alerts", [:])
    let off = try #require(await h.response(2)?["result"] as? Object), content = off["structuredContent"] as? Object
    #expect(off["isError"] as? Bool == false && content?["state"] as? String == "unavailable" && content?["reason"] as? String == "off")
    let offText = ((off["content"] as? [Object])?.first?["text"] as? String) ?? ""
    #expect(offText.contains("Settings > Alerts"))
    #expect(AlertReport(unavailable: .appNotRunning).summaryLine.contains("Cydeck.app"))
    try Data("{".utf8).write(to: Alerts.fileURL(home: mac.home))
    h.call(3, "get_alerts", [:])
    let damaged = (await h.response(3)?["result"] as? Object)?["structuredContent"] as? Object
    #expect(damaged?["reason"] as? String == "unreadable" && (damaged?["alerts"] as? [Any])?.isEmpty == true)
    h.close()
    #expect(await h.ended(within: 5))
}

@Test func alertToolFitsTheResponseBudgetAndCountsTheRest() throws {
    let now = Date()
    var state = AlertState(boot: "b", writer: .init(pid: 1, startToken: "1"), checkedAt: now, checkedAwake: 0)
    for i in 0..<30 {
        var item = AlertItem(id: "left.\(i).1", kind: .leftProcesses, since: Date())
        item.openedAt = Date()
        item.name = String(repeating: "이름", count: 20)
        item.session = "antigravity-client-\(i)"
        item.count = 5
        item.memoryBytes = UInt64(1000 - i) * 1_000_000
        item.history = String(repeating: "q", count: 120)
        state.items.append(item)
    }
    var pressure = AlertItem(id: "memory", kind: .memoryPressure, since: now)
    pressure.awakeSeconds = 1200
    pressure.openedAt = Date()
    pressure.highShare = 0.83
    pressure.level = "warning"
    state.items.append(pressure)
    let h = MCPHarness()
    defer { h.close() }
    let line = MCPServer.line(try h.server.alertsResponse(AlertReport(state), id: 1), toolCall: true)
    #expect(line.count <= MCPServer.maxResponseBytes, "\(line.count)")
    let result = try #require((try JSONSerialization.jsonObject(with: line) as? Object)?["result"] as? Object)
    let content = try #require(result["structuredContent"] as? Object)
    let shown = try #require(content["alerts"] as? [Object])
    #expect(shown.count >= 4 && shown.count + (content["omitted"] as? Int ?? 0) == 31 && content["matched"] as? Int == 31)
    #expect(shown.first?["kind"] as? String == "memory_pressure" && shown.first?["quietChecks"] == nil)
    #expect(AlertReport(state).summaryLine.contains("Memory pressure high for 20 min. Heavy work will be slow."))
    #expect(!String(decoding: line, as: UTF8.self).contains("left.0.1"), "no internal identifier")
}

@Test func sessionHookSpeaksOnlyWhenSomethingNeedsAReview() throws {
    var state = AlertState(boot: "b", writer: .init(pid: 1, startToken: "1"), checkedAt: Date(), checkedAwake: 0)
    for agent in AlertReport.HookAgent.allCases {
        #expect(AlertReport(state).hookOutput(for: agent) == nil)
        for reason in [AlertReport.Reason.off, .appNotRunning] { #expect(AlertReport(unavailable: reason).hookOutput(for: agent) == nil) }
    }
    var item = AlertItem(id: "left.1.1", kind: .leftProcesses, since: Date())
    item.openedAt = Date()
    item.name = "secret-name"
    item.session = "secret-session"
    item.listedOnly = .agentService
    state.items = [item]
    #expect(AlertReport(state).hookOutput(for: .claudeCode) == nil, "a listed service is not a review")
    item.listedOnly = nil
    state.items = [item]
    for agent in AlertReport.HookAgent.allCases {
        let text = try #require(AlertReport(state).hookOutput(for: agent))
        #expect(!text.contains("secret") && text.contains("1 resource review is open") && !text.contains("\n"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
        if agent == .antigravity {
            #expect(Set(object.keys) == ["injectSteps"])
            let step = try #require((object["injectSteps"] as? [Object])?.first)
            #expect(Set(step.keys) == ["systemMessage"] && (step["systemMessage"] as? Object)?.keys.first == "systemMessage")
        } else {
            let output = try #require(object["hookSpecificOutput"] as? Object)
            #expect(Set(output.keys) == ["hookEventName", "additionalContext"] && output["hookEventName"] as? String == "SessionStart")
        }
    }
    item.muted = true
    state.items = [item]
    #expect(AlertReport(state).hookOutput(for: .codex) == nil)

    // Recent 6-axis load alert events are reported without leaking process names or paths (ALR-012).
    var loadOnly = AlertReport(unavailable: .off)
    loadOnly.loadAlerts = [LoadAlertEvent(id: "ev-1", metric: .gpu, threshold: 80, value: 94.0, pid: 901, name: "secret-gpu-proc")]
    for agent in AlertReport.HookAgent.allCases {
        let text = try #require(loadOnly.hookOutput(for: agent))
        #expect(text.contains("1 load alert event") && text.contains("get_alerts") && !text.contains("secret-gpu-proc"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
        if agent == .antigravity {
            #expect(Set(object.keys) == ["injectSteps"])
        } else {
            #expect((object["hookSpecificOutput"] as? Object)?["hookEventName"] as? String == "SessionStart")
        }
    }
    #expect(loadOnly.hookOutput(for: .claudeCode, at: Date() + 3601) == nil, "an event of an hour ago is no news")
}

@Suite struct ProcessMemoryReviewTests {
    @Test func alreadyLargeProcessIsReviewedOnceAndPIDReuseIsANewReview() throws {
        let mac = Mac()
        mac.add(46281, "Phone")
        let half: UInt64 = 12 << 30
        mac.processes[46281]?.memory = half
        let monitor = mac.monitor()
        let first = notified(monitor.check())
        let item = try #require(mac.read().items.first)
        #expect(item.kind.rawValue == "process_memory")
        #expect(item.name == "Phone" && item.memoryBytes == half)
        #expect(first == [item.id])
        #expect(monitor.current(item.id) != nil)
        mac.minute()
        mac.processes[46281]?.memory = half - 1
        #expect(notified(mac.monitor().check()).isEmpty)
        #expect(mac.read().items.first?.id == item.id)
        mac.minute()
        mac.add(46281, "Other")
        mac.processes[46281]?.memory = half
        #expect(monitor.current(item.id) == nil)
        let replacement = notified(monitor.check())
        #expect(replacement.count == 1 && replacement != first)
        mac.minute()
        mac.processes[46281]?.memory = half / 2
        _ = monitor.check()
        #expect(mac.read().items.isEmpty)
        mac.minute()
        mac.processes[46281]?.memory = half
        #expect(notified(monitor.check()).count == 1)
        mac.processes = [:]
        mac.minute()
        _ = monitor.check()
        #expect(mac.read().items.isEmpty)
    }

    @Test func diagnosisIncludesIdlePhoneRegardlessOfPressure() {
        let sample = Snapshot(timestamp: Date(), sampleIntervalSeconds: 1,
                              cpu: .init(usagePercent: 5, userPercent: 3, systemPercent: 2, logicalCores: 12,
                                         loadAverage1m: 1, loadAverage5m: 1, loadAverage15m: 1),
                              memory: .init(totalBytes: 24 << 30, usedBytes: 12 << 30, appBytes: 4 << 30, wiredBytes: 4 << 30,
                                            compressedBytes: 4 << 30, cachedBytes: 0, swapUsedBytes: 12 << 30, pressure: "normal"),
                              network: .init(receivedBytesPerSecond: 0, sentBytesPerSecond: 0, receivedTotalBytes: 0,
                                             sentTotalBytes: 0, interfaces: []), uptimeSeconds: 100, thermalState: "nominal")
        let phone = ProcessUsage(startToken: "1", pid: 46281, name: "Phone", cpuPercent: 0, memoryBytes: 19_389_987_480)
        for purpose in ["slowdown", "heavy_work"] {
            let d = Diagnosis.make(purpose: purpose, snapshot: sample, top: [], allProcesses: [phone])
            #expect(d.evidence.first?.metric == "processMemory")
            #expect(d.evidence.first?.detail.contains("Phone (PID 46281)") == true)
            #expect(d.evidence.first?.observed == 19_389_987_480)
            if purpose == "heavy_work" { #expect(d.readiness == "caution") }
        }
    }

    @Test func menuWriterFeedsConnectedAgentAndPrivateSessionHooks() async throws {
        let mac = Mac()
        mac.boot = Alerts.bootID()
        mac.writer = .init(pid: getpid(), startToken: String(try #require(Proc.usage(getpid())).start))
        mac.awake = Proc.nowNs()
        mac.now = Date()
        let monitor = mac.monitor()
        let h = MCPHarness(home: mac.home)
        h.server.memoryReviewPollInterval = 0.05
        defer { h.close() }
        await h.initialize()
        await h.ready()
        h.send(["jsonrpc": "2.0", "id": 2, "method": "logging/setLevel", "params": ["level": "error"]])
        _ = await h.response(2)
        mac.add(46281, "Phone")
        mac.processes[46281]?.memory = 19_389_987_480
        _ = monitor.check(delivery: .hold)
        let report = mac.read()
        for agent in AlertReport.HookAgent.allCases {
            let hook = try #require(report.hookOutput(for: agent))
            #expect(hook.contains("footprint") && !hook.contains("Phone") && !hook.contains("46281"))
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await h.messages().allSatisfy { $0["method"] as? String != "notifications/message" })
        h.send(["jsonrpc": "2.0", "id": 3, "method": "logging/setLevel", "params": ["level": "warning"]])
        _ = await h.response(3)
        let received = await eventually(4) {
            await h.messages().contains { $0["method"] as? String == "notifications/message" }
        }
        #expect(received)
        h.call(1, "get_alerts")
        let result = try #require(await h.response(1)?["result"] as? Object)
        let body = try #require(result["structuredContent"] as? Object)
        let row = try #require((body["alerts"] as? [Object])?.first)
        #expect(row["kind"] as? String == "process_memory" && row["pid"] as? Int == 46281)
        #expect(row["startToken"] as? String == mac.identity(46281).startToken)
        #expect(row["notified"] as? Bool == false && row["quietChecks"] == nil)
        _ = monitor.check()
        try await Task.sleep(for: .milliseconds(250))
        let messages = await h.messages().filter { $0["method"] as? String == "notifications/message" }
        #expect(messages.count == 1)
        let params = try #require(messages.first?["params"] as? Object)
        #expect(params["level"] as? String == "warning")
        let data = try #require(params["data"] as? Object)
        #expect(data["name"] as? String == "Phone" && data["memoryBytes"] as? UInt64 == mac.processes[46281]?.memory)
    }
}
