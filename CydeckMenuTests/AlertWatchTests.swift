import AppKit
import Foundation
import Testing
@testable import CydeckCore
@testable import CydeckMenu

/// Confined to the test: a virtual timeline runs every block of the watch.
private final class Seen: @unchecked Sendable {
    var list = AlertList()
    var withdrawn: [String] = []
    var sent: [String] = []
    /// What macOS says to a notification. Nil keeps the answer in `answers`.
    var accepts: Bool? = true
    var answers: [@Sendable (Bool) -> Void] = []
    /// The actions are registered.
    var registered = false
    /// The samples for the load alert rules, and whether there is a rule.
    var hasLoadRules = false
    var loadSamples: [Date] = [], loadChecks: [Date] = []
    /// Sleep: the wall clock goes on, the awake clock does not.
    var slept: TimeInterval = 0
}

/// One running copy of the app on a shared clock and a shared data directory.
private final class Copy {
    let recorder: LineageRecorder
    let watch: AlertWatch
    let seen = Seen()
    /// The questions to GestureHub. The test answers them.
    private(set) var questions: [(SimulatorHolds) -> Void] = []
    private(set) var cancelled: [Int] = []

    init(home: URL, timeline: VirtualTimeline, pid: Int32, allowed: Bool = true, trial: Bool = false, log: Bool = false, name: String = "node", udid: String? = nil, footprint: UInt64 = 50_000_000, processes: @escaping () -> [Int32: Double]) {
        let recorder = LineageRecorder(home: home)
        self.recorder = recorder
        nonisolated(unsafe) let clock = timeline
        let start = timeline.now(), seen = self.seen
        func awake() -> UInt64 { 1_000_000_000_000 + UInt64((timeline.now().timeIntervalSince(start) - seen.slept) * 1e9) }
        let writer = LineageIdentity(pid: pid, startToken: "\(pid)")
        let probe = AlertMonitor.Probe(
            table: { processes().map { Proc.Entry(pid: $0.key, ppid: 1, comm: name, startSec: 1, startUsec: 0) } },
            usage: { pid in processes()[pid].map { Proc.Usage(start: UInt64(pid), cpuNs: UInt64($0 * 1e9), footprint: footprint, lifetimeMaxFootprint: 0) } },
            name: { $0.comm }, path: { _ in nil }, arguments: { _ in udid.map { ["/x/Devices/\($0)/data/var/run/launchd_bootstrap.plist"] } }, presences: { _ in [] }, now: { timeline.now() }, awake: awake, boot: "boot", writer: writer)
        var ask: ((@escaping (SimulatorHolds) -> Void) -> () -> Void)?
        watch = AlertWatch(timeline: timeline, monitor: AlertMonitor(home: home, probe: probe), claim: recorder.claimWriter,
                           read: { AlertReport.read(home: home, boot: "boot", awake: awake(), token: { String($0) }) },
                           center: .init(allowed: { $0(allowed) }, send: { [seen] item, answer in
                               seen.sent.append(item.id)
                               if let accepts = seen.accepts { answer(accepts) } else { seen.answers.append(answer) }
                           }, withdraw: { [seen] in seen.withdrawn += $0 }, register: { [seen] in seen.registered = true }, clear: { [seen] in seen.registered = false }),
                           holds: { ask!($0) }, log: trial || log ? AlertTrialLog(home: home) : nil, trial: trial,
                           sampleLoad: { [seen] in seen.loadSamples.append(clock.now()); return seen.hasLoadRules },
                           checkLoad: { [seen] in seen.loadChecks.append(clock.now()) }, publish: { [seen] in seen.list = $0 })
        ask = { [unowned self] answer in
            questions.append(answer)
            let index = questions.count - 1
            return { [unowned self] in cancelled.append(index) }
        }
    }

    /// The identifier that a press gets, or "over".
    @MainActor
    func result(_ timeline: VirtualTimeline, _ press: (@escaping @MainActor (AlertItem?) -> Void) -> Void) async -> String? {
        var pressed: String?
        press { pressed = $0?.id ?? "over" }
        await timeline.run(until: timeline.now() + 1)
        // The answer comes in a task of the main actor.
        for _ in 0..<1000 where pressed == nil { try? await Task.sleep(for: .milliseconds(2)) }
        return pressed
    }
}

private func leftBehind(_ pids: [Int32]) throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = LineageStore(home: home), agent = LineageIdentity(pid: 40, startToken: "1"), at = Date(timeIntervalSince1970: 1_800_000_000)
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var data = try JSONLinesFile.encoder.encode(SessionRecord(agentPid: 40, agentStartToken: "1", servers: [], name: "claude-code", firstSeenAt: at,
                                                              lastLiveAt: at, exitedAt: at))
    data.append(10)
    for pid in pids {
        data.append(try JSONLinesFile.encoder.encode(DescendantRecord(pid: pid, startToken: "\(pid)", name: "node", agentPid: agent.pid,
                                                                      agentStartToken: agent.startToken, session: "claude-code", firstSeenAt: at,
                                                                      lastConfirmedAt: at)))
        data.append(10)
    }
    try data.write(to: store.fileURL)
    return home
}

private func lines(_ url: URL) throws -> [[String: Any]] {
    try Data(contentsOf: url).split(separator: 10).map { try #require(try JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
@Test func oneCopyChecksAndNotifiesAndTheOtherShowsItsList() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    var running: [Int32: Double] = [501: 1]
    var first: Copy? = Copy(home: home, timeline: timeline, pid: 1) { running }
    let second = Copy(home: home, timeline: timeline, pid: 2) { running }
    first?.watch.setEnabled(true)
    await timeline.run(until: t0 + 1)
    second.watch.setEnabled(true)
    await timeline.run(until: t0 + 31 * 60)
    let own = try #require(first)
    #expect(own.seen.list.source == .own && own.seen.list.reviewCount == 1)
    #expect(second.seen.list.source == .other(available: true) && second.seen.list.reviewCount == 1)
    #expect(own.seen.sent == ["left.40.1"])

    // The second copy can look, but the mute belongs to the copy that writes.
    for copy in [own, second] { #expect(await copy.result(timeline) { copy.watch.find("left.40.1", $0) } == "left.40.1") }
    #expect(await second.result(timeline) { second.watch.mute("left.40.1", $0) } == "over")
    #expect(own.seen.list.reviewCount == 1)
    #expect(await own.result(timeline) { own.watch.mute("left.40.1", $0) } == "left.40.1")
    #expect(own.seen.list.reviewCount == 0 && own.seen.list.items.count == 1 && own.seen.withdrawn == ["left.40.1"])

    running = [:]
    // Both copies look at the live processes, also while the list still shows the item.
    #expect(second.seen.list.items.count == 1)
    for copy in [own, second] { #expect(await copy.result(timeline) { copy.watch.find("left.40.1", $0) } == "over") }
    #expect(await own.result(timeline) { own.watch.mute("left.40.1", $0) } == "over")
    await timeline.run(until: timeline.now() + 61)
    #expect(own.seen.list.items.isEmpty && own.seen.list.isKnown)

    own.watch.setEnabled(false)
    await timeline.run(until: timeline.now() + 1)
    #expect(own.seen.list == AlertList())
    #expect(AlertReport.read(home: home, boot: "boot", awake: .max, token: { String($0) }).reason == .off)
    await timeline.run(until: timeline.now() + 61)
    #expect(second.seen.list.source == .other(available: false) && !second.seen.list.isKnown, "no empty list without a check")
    first = nil
}

/// CPU, disk, GPU, network and power are rates: a minute between two samples is too long for them.
@MainActor
@Test func theMinuteCheckTakesTwoSamplesCloseTogether() async throws {
    let home = try leftBehind([])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0), copy = Copy(home: home, timeline: timeline, pid: 1) { [:] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 30)
    #expect(copy.seen.loadSamples.count == 1 && copy.seen.loadChecks.isEmpty, "no rule, no second sample")
    copy.seen.hasLoadRules = true
    await timeline.run(until: t0 + 150)
    #expect(copy.seen.loadSamples.count == 3 && copy.seen.loadChecks.count == 2)
    for (first, second) in zip(copy.seen.loadSamples.dropFirst(), copy.seen.loadChecks) {
        let gap = second.timeIntervalSince(first)
        #expect(gap >= SystemSampler.minProcessInterval && gap <= SystemSampler.maxProcessInterval / 2)
    }
    await timeline.run(until: t0 + 180.5)
    #expect(copy.seen.loadSamples.count == 4)
    copy.watch.setEnabled(false)
    await timeline.run(until: t0 + 400)
    #expect(copy.seen.loadSamples.count == 4 && copy.seen.loadChecks.count == 2, "the switch is off")
}

/// The same two samples with the real process table: a process that starts to use the CPU is a crossing.
@Test func theMinuteCheckSeesTheCPUOfAProcess() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = LoadAlertStore(directory: home), load = AlertWatch.loadChecks(home: home)
    #expect(!load.sample(), "no rule")
    _ = try store.upsertRule(metric: .cpu, threshold: 5, enabled: true, updatedBy: nil)
    let child = Process(), input = Pipe()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "read line; while :; do :; done"]
    child.standardInput = input
    try child.run()
    defer { child.terminate() }
    for _ in 0..<2 {
        #expect(load.sample())
        try await Task.sleep(for: .milliseconds(600))
        load.check()
    }
    #expect(!store.readEvents(limit: 100).contains { $0.pid == child.processIdentifier })
    input.fileHandleForWriting.write(Data("go\n".utf8))
    #expect(load.sample())
    try await Task.sleep(for: .milliseconds(600))
    load.check()
    #expect(store.readEvents(limit: 100).contains { $0.pid == child.processIdentifier && $0.metric == .cpu })
}

@MainActor
@Test func withoutPermissionTheListWorksAndTheTrialOnlyWritesItsLog() async throws {
    for (trial, log) in [(false, false), (true, false), (true, true)] {
        let home = try leftBehind([501])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        let copy = Copy(home: home, timeline: timeline, pid: 1, allowed: trial, trial: trial, log: log) { [501: 1] }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 40 * 60)
        #expect(copy.seen.list.reviewCount == 1 && copy.seen.list.allowed == trial)
        #expect(copy.seen.list.items.first?.notifiedAt == nil)
        #expect(copy.seen.sent.isEmpty)
        let log = (try? String(contentsOf: home.appendingPathComponent("alerts-trial.jsonl"), encoding: .utf8)) ?? ""
        #expect(log.contains(#""event":"would_notify""#) == trial && log.isEmpty != trial)
    }
}

@MainActor
@Test func gestureHubIsAskedOneAtATimeAndAnOldAnswerIsDropped() async throws {
    let home = try leftBehind([])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1, name: "launchd_sim") { [300: 1] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 130 * 60)
    #expect(copy.questions.count == 1 && copy.cancelled.isEmpty, "ten checks wait for one slow answer")
    copy.watch.setEnabled(false)
    await timeline.run(until: timeline.now() + 1)
    #expect(copy.cancelled == [0])
    copy.watch.setEnabled(true)
    await timeline.run(until: timeline.now() + 125 * 60)
    #expect(copy.questions.count == 2)
    copy.questions[0](.notInstalled)
    await timeline.run(until: timeline.now() + 1)
    #expect(copy.seen.list.items.isEmpty, "the answer from before the switch went off")
    copy.questions[1](.held([]))
    await timeline.run(until: timeline.now() + 1)
    #expect(copy.seen.list.items.first?.listedOnly == .leaseUnknown, "GestureHub cannot know a device without an identifier")
    await timeline.run(until: timeline.now() + 6 * 60)
    #expect(copy.questions.count == 3)
    copy.questions[2](.notInstalled)
    await timeline.run(until: timeline.now() + 1)
    #expect(copy.seen.list.reviewCount == 1 && copy.cancelled == [0])
}

@MainActor
@Test func withTheSwitchOffTheAppMakesNoWatchAndSendsNoReading() throws {
    let home = try leftBehind([])
    defer { try? FileManager.default.removeItem(at: home) }
    let model = AppModel(directory: home), timeline = VirtualTimeline(t0)
    var made: [Copy] = []
    let alerts = AlertSwitch(model: model) {
        made.append(Copy(home: home, timeline: timeline, pid: 1) { [:] })
        return made[0].watch
    }
    alerts.set(false)
    #expect(made.isEmpty && model.memoryRead == nil)
    alerts.set(true)
    #expect(made.count == 1 && model.memoryRead != nil)
    alerts.set(false)
    #expect(model.memoryRead == nil)
    alerts.set(true)
    #expect(made.count == 1 && model.memoryRead != nil, "one watch for the life of the app")
}

@MainActor
@Test func resultThatCannotBeWrittenIsNotAnAllClear() async throws {
    let home = try leftBehind([])
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: Alerts.fileURL(home: home).appendingPathComponent("x"), withIntermediateDirectories: true)
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1) { [:] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 1)
    #expect(copy.seen.list.source == .own && !copy.seen.list.isKnown)
    try FileManager.default.removeItem(at: Alerts.fileURL(home: home))
    await timeline.run(until: t0 + 61)
    #expect(copy.seen.list.isKnown)
}

@MainActor
@Test func trialLogHasAnHourlyLineWithTheReasonsAndSaysWhenItIsFull() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    // Half a core all the time.
    let copy = Copy(home: home, timeline: timeline, pid: 1, trial: true) { [501: timeline.now().timeIntervalSince(t0) / 2] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 121 * 60)
    let hourly = try lines(home.appendingPathComponent("alerts-trial.jsonl")).filter { $0["event"] as? String == "hourly" }
    #expect(hourly.count == 2 && hourly.map { $0["reasons"] as? [String: Int] } == [["cpu": 59], ["cpu": 60]], "the first check has no reading")

    let small = AlertTrialLog(home: home.appendingPathComponent("lineage"), maxBytes: 2000)
    for i in 0..<30 { small.add("hourly", AlertItem(id: "left.\(i).1", kind: .leftProcesses, since: t0), at: t0, awake: 0) }
    small.add("closed", AlertItem(id: "m", kind: .memoryPressure, since: t0), at: t0, awake: 0)
    let full = try lines(small.url)
    #expect(full.count > 3 && full.last?["event"] as? String == "log_full" && full.filter { $0["event"] as? String == "log_full" }.count == 1)
    #expect(try Data(contentsOf: small.url).count <= 2000)
}

/// The lines of one data directory without the hourly ones.
private func story(_ home: URL) throws -> [[String: Any]] {
    try lines(home.appendingPathComponent("alerts-trial.jsonl")).filter { $0["event"] as? String != "hourly" }
}
private func events(_ story: [[String: Any]]) -> [String] { story.compactMap { $0["event"] as? String } }

@MainActor
@Test func logBesideNotificationsTellsWhatHappenedAfterEachOne() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    var running: [Int32: Double] = [501: 1]
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { running }
    func answers() throws -> [String?] { try story(home).map { ($0["answers"] as? [String])?.joined(separator: " ") } }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 31 * 60)
    #expect(copy.seen.sent == ["left.40.1"], "the log does not hold the notification back")
    #expect(try events(story(home)) == ["opened", "notified"])
    await timeline.run(until: t0 + 95 * 60)
    #expect(try events(story(home)) == ["opened", "notified", "hour_after"] && answers() == [nil, "", ""], "nothing happened")

    for _ in 0..<2 { _ = await copy.result(timeline) { copy.watch.find("left.40.1", $0) } }
    copy.watch.dismissed("left.40.1")
    _ = await copy.result(timeline) { copy.watch.mute("left.40.1", $0) }
    copy.watch.dismissed("left.99.1")
    running = [:]
    // The next check has not seen the end yet.
    for _ in 0..<2 { #expect(await copy.result(timeline) { copy.watch.find("left.40.1", $0) } == "over") }
    #expect(await copy.result(timeline) { copy.watch.mute("left.40.1", $0) } == "over")
    await timeline.run(until: timeline.now() + 61)
    #expect(try events(Array(story(home).dropFirst(3))) == ["shown", "dismissed", "muted", "too_late", "closed"], "the same answer counts once")
    #expect(try answers().last == "shown dismissed muted too_late")
    #expect(try story(home).last?["end"] as? String == "gone" && story(home).allSatisfy { $0["notified"] as? Bool == ($0["event"] as? String != "opened") })
}

@MainActor
@Test func pressOnADeadAlertIsNotAnAnswerToIt() async throws {
    for mutes in [false, true] {
        let home = try leftBehind([501])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        var running: [Int32: Double] = [501: 1]
        let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { running }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 31 * 60)
        running = [:]
        #expect(await copy.result(timeline) { mutes ? copy.watch.mute("left.40.1", $0) : copy.watch.find("left.40.1", $0) } == "over")
        await timeline.run(until: timeline.now() + 61)
        #expect(try events(story(home)) == ["opened", "notified", "too_late", "closed"] && story(home).last?["answers"] as? [String] == ["too_late"])
    }
}

@MainActor
@Test func refusedNotificationHasItsOwnLineAndNoHour() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    var running: [Int32: Double] = [501: 1]
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { running }
    copy.seen.accepts = false
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 120 * 60)
    _ = await copy.result(timeline) { copy.watch.find("left.40.1", $0) }
    running = [:]
    await timeline.run(until: timeline.now() + 61)
    #expect(try events(story(home)) == ["opened", "refused", "shown", "closed"])
    #expect(try story(home).allSatisfy { $0["notified"] as? Bool == false && $0["answers"] == nil })
}

/// Show and Mute in the menu also work for an item that is only listed.
@MainActor
@Test func answerToAnItemWithoutNotificationIsToldApart() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true, name: "claude") { [501: 1] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 31 * 60)
    let id = try #require(copy.seen.list.items.first?.id)
    _ = await copy.result(timeline) { copy.watch.find(id, $0) }
    _ = await copy.result(timeline) { copy.watch.mute(id, $0) }
    #expect(try events(story(home)) == ["opened", "shown", "muted"] && copy.seen.sent.isEmpty)
    #expect(try story(home).allSatisfy { $0["notified"] as? Bool == false && $0["answers"] == nil })
}

@MainActor
@Test func leftProcessThatWorksAgainShowsInTheLog() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    var isRunning = true
    // Six busy minutes after the notification, then quiet, then the end.
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) {
        isRunning ? [501: 60 * min(max(timeline.now().timeIntervalSince(t0) / 60 - 40, 0), 6)] : [:]
    }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 85 * 60)
    isRunning = false
    await timeline.run(until: t0 + 87 * 60)
    #expect(try events(story(home)) == ["opened", "notified", "used_again", "closed"])
    let last = try #require(try story(home).last)
    #expect(last["end"] as? String == "gone" && last["usedAgain"] as? Bool == true && last["reasons"] as? [String: Int] == ["cpu": 6])
}

@MainActor
@Test func logTellsWhetherASimulatorWasUsedInTheHourAfter() async throws {
    func log(busyFrom start: Double, for minutes: Double) async throws -> [[String: Any]] {
        let home = try leftBehind([])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        // One busy check long before the notification.
        func cpu() -> Double {
            let minute = timeline.now().timeIntervalSince(t0) / 60
            return 60 * (min(max(minute - 100, 0), 1) + min(max(minute - start, 0), minutes))
        }
        let copy = Copy(home: home, timeline: timeline, pid: 1, log: true, name: "launchd_sim") { [300: cpu()] }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 122 * 60)
        try #require(copy.questions.count == 1)
        copy.questions[0](.notInstalled)
        await timeline.run(until: t0 + 200 * 60)
        return try story(home)
    }
    for (minutes, reasons) in [(0.0, nil), (2, ["cpu": 2]), (5, ["cpu": 3])] as [(Double, [String: Int]?)] {
        let story = try await log(busyFrom: 130, for: minutes), last = try #require(story.last)
        #expect(events(story) == ["opened", "notified", minutes == 5 ? "closed" : "hour_after"], "\(minutes)")
        #expect(last["reasons"] as? [String: Int] == reasons && last["end"] as? String == (minutes == 5 ? "used" : nil), "with the check that closed it")
        #expect(last["answers"] as? [String] == [])
    }
    // The use ends the review around the hour: never two lines from one check.
    var both = 0
    for start in 176...182 {
        let story = try await log(busyFrom: Double(start), for: 5), after = story.first { $0["event"] as? String == "hour_after" }
        #expect(events(story).last == "closed" && after?["at"] as? String != story.last?["at"] as? String, "\(start)")
        if after != nil { both += 1 }
    }
    #expect((1..<7).contains(both))
}

@MainActor
@Test func holdOfGestureHubClosesTheReviewInTheLog() async throws {
    let home = try leftBehind([]), udid = "0F0F0F0F-0000-4000-8000-000000000001"
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true, name: "launchd_sim", udid: udid) { [300: 1] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 122 * 60)
    try #require(copy.questions.count == 1)
    copy.questions[0](.held([]))
    await timeline.run(until: t0 + 130 * 60)
    try #require(copy.questions.count == 2)
    copy.questions[1](.held([udid]))
    await timeline.run(until: t0 + 131 * 60)
    #expect(try events(story(home)) == ["opened", "notified", "closed"])
    #expect(try story(home).last?["end"] as? String == "held" && story(home).last?["held"] as? Bool == true)
}

@MainActor
@Test func sleepIsNeitherOpenTimeNorAPartOfTheHour() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { [501: 1] }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 50 * 60)
    copy.seen.slept = 8 * 3600
    timeline.current += 8 * 3600
    await timeline.run(until: timeline.now() + 30 * 60)
    #expect(try events(story(home)) == ["opened", "notified"])
    await timeline.run(until: timeline.now() + 15 * 60)
    #expect(try events(story(home)) == ["opened", "notified", "hour_after"])
    #expect(try (58...61).contains(story(home).last?["openMinutes"] as? Int ?? -1))
}

@MainActor
@Test func switchOffLeavesNoActionsAndNoLateNotification() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { [501: 1] }
    #expect(!copy.seen.registered)
    copy.seen.accepts = nil
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 31 * 60)
    #expect(copy.seen.registered && copy.seen.answers.count == 1)
    #expect(try events(story(home)) == ["opened"], "macOS has not answered yet")
    copy.watch.setEnabled(false)
    await timeline.run(until: timeline.now() + 1)
    #expect(!copy.seen.registered && copy.seen.withdrawn == ["left.40.1"])
    copy.seen.answers[0](true)
    await timeline.run(until: timeline.now() + 1)
    #expect(copy.seen.withdrawn == ["left.40.1", "left.40.1"], "macOS took it after the switch went off")
    #expect(try events(story(home)) == ["opened", "closed", "notified"] && story(home)[1]["end"] as? String == "off")
}

@Test func onlyTheLogSettingAsksForDismissalsAndBothSettingsAreOffByDefault() throws {
    let name = "alerts-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(!AlertTrialLog.isOn(defaults))
    for key in [Alerts.trialKey, Alerts.logKey] {
        defaults.set(true, forKey: key)
        #expect(AlertTrialLog.isOn(defaults))
        defaults.removeObject(forKey: key)
    }
    for on in [false, true] {
        let categories = AlertWatch.Center.categories(dismissals: on)
        #expect(categories.count == 4 && categories.allSatisfy { $0.options.contains(.customDismissAction) == on })
    }
}

@MainActor
@Test func menuShowsTheSwitchTheListAndNoFalseAllClear() throws {
    final class Target: NSObject { @objc func act(_ sender: Any?) {} }
    let target = Target(), now = t0 + 7200
    func menu(_ list: AlertList, on: Bool = true) -> [NSMenuItem] {
        AlertMenu.items(list, on: on, now: now, target: target, toggle: #selector(Target.act), show: #selector(Target.act), mute: #selector(Target.act))
    }
    var left = AlertItem(id: "left.40.1", kind: .leftProcesses, since: t0)
    left.openedAt = t0; left.count = 5; left.session = "antigravity-client-2"; left.memoryBytes = 149_000_000; left.name = "Google Chrome"
    var service = left
    service.id = "left.40.1.claude"; service.listedOnly = .agentService; service.name = "claude"; service.muted = true
    var pressure = AlertItem(id: "memory", kind: .memoryPressure, since: t0)
    pressure.openedAt = t0
    pressure.awakeSeconds = 7200
    L10n.withLocale("en") {
        let off = menu(AlertList(source: .own), on: false)
        #expect(off.map(\.title) == ["Resource Alerts"] && off[0].state == .off)
        // The switch is on, but the first check is not over. That is no all-clear.
        let starting = menu(AlertList())
        #expect(starting.map(\.title) == ["Resource Alerts"] && starting[0].state == .on)
        #expect(menu(AlertList(source: .own)).map(\.title) == ["Resource Alerts", "Nothing to Review"])
        #expect(menu(AlertList(source: .own, allowed: false))[0].subtitle == "Notifications are off for Cydeck. This list still works.")
        let blind = menu(AlertList(source: .other(available: false)))
        #expect(blind.count == 1 && blind[0].subtitle == "This copy of Cydeck cannot check. Another open copy may be the reason.")
        for source in [AlertList.Source.own, .other(available: true)] {
            let failed = menu(AlertList(source: source, complete: false))
            #expect(failed.count == 1 && failed[0].subtitle == "The last check was not complete. There may be more to review.")
            #expect(menu(AlertList(source: source, complete: false, items: [left])).map(\.title)[1] == "To Review: 1")
        }
        let items = menu(AlertList(source: .own, items: [pressure, left, service]))
        #expect(items.map(\.title) == ["Resource Alerts", "To Review: 3", "High memory pressure · 2h 0m",
                                       "Orphaned processes: 5 · Session: antigravity-client-2 · \(Format.bytes(149_000_000))",
                                       "Orphaned processes: 5 · Session: antigravity-client-2 · \(Format.bytes(149_000_000))"])
        #expect(items[4].subtitle == "Background service of claude · Muted")
        #expect(items.map { $0.submenu?.items.count ?? 0 } == [0, 0, 1, 2, 1])
        #expect(menu(AlertList(source: .other(available: true), items: [left])).last?.submenu?.items.count == 1, "only the writer mutes")
    }
}

@Test func notificationTextsMatchTheApprovedOnes() {
    var left = AlertItem(id: "a", kind: .leftProcesses, since: t0)
    left.count = 5; left.session = "antigravity-client-2"; left.memoryBytes = 149_000_000; left.name = "Google Chrome"
    var sim = AlertItem(id: "sim.1.1", kind: .simulatorLowCPU, since: t0)
    sim.awakeSeconds = 7200
    sim.name = "iPhone 18 Pro"; sim.bootedAt = t0; sim.memoryBytes = 1_900_000_000; sim.relation = .init(process: "simctl", program: "claude")
    var pressure = AlertItem(id: "memory", kind: .memoryPressure, since: t0)
    pressure.highShare = 0.834; pressure.level = "critical"; pressure.swapBytes = 3 << 30
    let now = t0 + 4 * 3600 + 18 * 60, size = Format.bytes(149_000_000), swap = Format.bytes(3 << 30)
    let simSize = Format.bytes(1_900_000_000)
    L10n.withLocale("en") {
        #expect(AlertText.notification(sim, now: now) == ("iPhone 18 Pro simulator · Low CPU for 2h 0m",
                "Booted 4h 18m ago · \(simSize)\nRelated process still running: simctl, started under claude\nShut it down if you no longer need it."))
        #expect(AlertText.row(sim, now: now) == "iPhone 18 Pro simulator · Low CPU for 2h 0m · \(simSize)")
        let text = AlertText.notification(left, now: now)
        #expect(text.title == "Orphaned processes: 5")
        #expect(text.body == "Session: antigravity-client-2 · Session ended 4h 18m ago\n\(size) · Largest: Google Chrome\nIt may be work you want to keep.")
        #expect(AlertText.notification(pressure, now: now).body == "High in 83% of readings over the last 10m · Now: critical · Swap: \(swap)")
    }
    L10n.withLocale("ko") {
        #expect(AlertText.notification(sim, now: now) == ("iPhone 18 Pro 시뮬레이터 · 2시간 0분 동안 CPU 사용량 낮음",
                "부팅 4시간 18분 전 · \(simSize)\n관련 프로세스 실행 중: simctl (claude에서 시작)\n더 필요 없으면 종료하세요."))
        sim.relation = nil; sim.appOpen = true; sim.name = nil
        #expect(AlertText.notification(sim, now: now) == ("시뮬레이터 · 2시간 0분 동안 CPU 사용량 낮음",
                "부팅 4시간 18분 전 · \(simSize)\n관련 세션을 찾지 못함\nSimulator 앱이 열려 있습니다. 아직 사용 중인 기기일 수 있습니다."))
        #expect(AlertText.notification(left, now: now).title == "남은 프로세스 5개")
        #expect(AlertText.notification(left, now: now).body
                == "세션: antigravity-client-2 · 세션 종료 4시간 18분 전\n\(size) · 가장 큰 프로세스: Google Chrome\n필요한 작업일 수 있습니다.")
        #expect(AlertText.notification(pressure, now: now).title == "메모리 압박 경고")
        #expect(AlertText.notification(pressure, now: now).body == "최근 10분 동안 측정값의 83%에서 메모리 압박 높음 · 현재: 심각 · 스왑 \(swap)")
        left.lastSeen = t0
        #expect(AlertText.notification(left, now: now).body.hasPrefix("세션: antigravity-client-2 · 종료 시각을 알 수 없음 · 마지막 확인 후 4시간 18분 지남\n"))
    }
    for language in L10n.Language.allCases {
        L10n.withLocale(language.rawValue) {
            for item in [left, pressure, sim] {
                let text = AlertText.notification(item, now: now)
                #expect(!(text.title + text.body + AlertText.row(item, now: now)).contains("%@") && !text.body.contains("review."), "\(language)")
            }
        }
    }
}

@MainActor
@Test func tooltipCountsReviewsAndTheWarningGlyphStaysForMachineFaults() {
    L10n.withLocale("en") {
        let quiet = StatusPresentation(sample: nil, options: MenuBarOptions()), two = StatusPresentation(sample: nil, options: MenuBarOptions(), reviewCount: 2)
        #expect(!quiet.tooltip.contains("To review") && two.tooltip.contains("To review: 2"))
        #expect(two.glyphs == quiet.glyphs)
    }
}

@Test func alertSwitchTurnsTheClosedPanelRecordingOnAndLeavesItsSetting() throws {
    let name = "alerts-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(!LineageController.closedPanelRecording(defaults))
    defaults.set(true, forKey: Alerts.enabledKey)
    #expect(LineageController.closedPanelRecording(defaults) && !defaults.bool(forKey: Lineage.closedPanelKey))
    defaults.set(false, forKey: Alerts.enabledKey)
    #expect(!LineageController.closedPanelRecording(defaults))
}

@MainActor
@Suite struct ProcessMemoryNotificationTests {
    @Test func closedPanelDeliversOnceAndWithdrawsAfterExit() async throws {
        let home = try leftBehind([])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        var running: [Int32: Double] = [46281: 0]
        let bytes = ProcessInfo.processInfo.physicalMemory * 3 / 4
        let copy = Copy(home: home, timeline: timeline, pid: 1, name: "Phone", footprint: bytes) { running }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 181)
        let item = try #require(copy.seen.list.items.first)
        #expect(copy.seen.sent == [item.id])
        for locale in ["ko", "en"] {
            L10n.withLocale(locale) {
                let text = AlertText.notification(item, now: t0)
                #expect(text.title.contains("Phone") && text.title.contains("46281"))
                #expect(text.body.contains(Format.bytes(bytes)) && text.body.contains(locale == "ko" ? "메모리" : "Memory"))
                #expect(AlertText.row(item, now: t0).contains("Phone"))
            }
        }
        running = [:]
        await timeline.run(until: t0 + 245)
        #expect(copy.seen.list.items.isEmpty && copy.seen.withdrawn == [item.id])
        copy.watch.setEnabled(false)
        await timeline.run(until: t0 + 246)
    }
}
