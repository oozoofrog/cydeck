import AppKit
import Foundation
import Testing
@testable import CydeckCore
@testable import CydeckMenu

/// Confined to the test: a virtual timeline runs every block of the watch.
private final class Seen: @unchecked Sendable {
    var list = AlertList()
    var withdrawn: [String] = []
}

/// One running copy of the app on a shared clock and a shared data directory.
private final class Copy {
    let recorder: LineageRecorder
    let watch: AlertWatch
    let seen = Seen()
    let sent = Box<[String]>([])
    let sending = Turnstile()
    /// The questions to GestureHub. The test answers them.
    private(set) var questions: [(SimulatorHolds) -> Void] = []
    private(set) var cancelled: [Int] = []

    init(home: URL, timeline: VirtualTimeline, pid: Int32, allowed: Bool = true, trial: Bool = false, log: Bool = false, name: String = "node", processes: @escaping () -> [Int32: Double]) {
        let recorder = LineageRecorder(home: home)
        self.recorder = recorder
        let start = timeline.now()
        func awake() -> UInt64 { 1_000_000_000_000 + UInt64(timeline.now().timeIntervalSince(start) * 1e9) }
        let writer = LineageIdentity(pid: pid, startToken: "\(pid)")
        let probe = AlertMonitor.Probe(
            table: { processes().map { Proc.Entry(pid: $0.key, ppid: 1, comm: name, startSec: 1, startUsec: 0) } },
            usage: { pid in processes()[pid].map { Proc.Usage(start: UInt64(pid), cpuNs: UInt64($0 * 1e9), footprint: 50_000_000, lifetimeMaxFootprint: 0) } },
            name: { $0.comm }, path: { _ in nil }, presences: { _ in [] }, now: { timeline.now() }, awake: awake, boot: "boot", writer: writer)
        var ask: ((@escaping (SimulatorHolds) -> Void) -> () -> Void)?
        watch = AlertWatch(timeline: timeline, monitor: AlertMonitor(home: home, probe: probe), claim: recorder.claimWriter,
                           read: { AlertReport.read(home: home, boot: "boot", awake: awake(), token: { String($0) }) },
                           center: .init(allowed: { $0(allowed) }, send: { [sent, sending] item in await sent.change { $0.append(item.id) }; await sending.admit() }, withdraw: { [seen] in seen.withdrawn += $0 }),
                           holds: { ask!($0) }, log: trial || log ? AlertTrialLog(home: home) : nil, trial: trial, publish: { [seen] in seen.list = $0 })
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
    #expect(await own.sending.pass())
    #expect(await own.sent.value == ["left.40.1"])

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

@MainActor
@Test func withoutPermissionTheListWorksAndTheTrialOnlyWritesItsLog() async throws {
    for trial in [false, true] {
        let home = try leftBehind([501])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        let copy = Copy(home: home, timeline: timeline, pid: 1, allowed: trial, trial: trial) { [501: 1] }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 40 * 60)
        #expect(copy.seen.list.reviewCount == 1 && copy.seen.list.allowed == trial)
        #expect(copy.seen.list.items.first?.notifiedAt == nil)
        #expect(await !copy.sending.pass(within: 0.2))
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
    for i in 0..<30 { small.add("hourly", AlertItem(id: "left.\(i).1", kind: .leftProcesses, since: t0), at: t0) }
    small.add("closed", AlertItem(id: "m", kind: .memoryPressure, since: t0), at: t0)
    let full = try lines(small.url)
    #expect(full.count > 3 && full.last?["event"] as? String == "log_full" && full.filter { $0["event"] as? String == "log_full" }.count == 1)
    #expect(try Data(contentsOf: small.url).count <= 2000)
}

/// The log beside real notifications: what the person did, and the state one hour later.
@MainActor
@Test func logBesideNotificationsTellsWhatHappenedAfterEachOne() async throws {
    let home = try leftBehind([501])
    defer { try? FileManager.default.removeItem(at: home) }
    let timeline = VirtualTimeline(t0)
    var running: [Int32: Double] = [501: 1]
    let copy = Copy(home: home, timeline: timeline, pid: 1, log: true) { running }
    func log() throws -> [[String: Any]] { try lines(home.appendingPathComponent("alerts-trial.jsonl")).filter { $0["event"] as? String != "hourly" } }
    func answers() throws -> [String?] { try log().map { ($0["answers"] as? [String])?.joined(separator: " ") } }
    copy.watch.setEnabled(true)
    await timeline.run(until: t0 + 31 * 60)
    #expect(await copy.sending.pass())
    #expect(await copy.sent.value == ["left.40.1"], "the log does not hold the notification back")
    #expect(try log().map { $0["event"] as? String } == ["opened", "notified"])
    await timeline.run(until: t0 + 95 * 60)
    #expect(try log().map { $0["event"] as? String } == ["opened", "notified", "hour_after"] && answers() == [nil, nil, ""], "nothing happened")

    _ = await copy.result(timeline) { copy.watch.find("left.40.1", $0) }
    copy.watch.dismissed("left.40.1")
    _ = await copy.result(timeline) { copy.watch.mute("left.40.1", $0) }
    copy.watch.dismissed("left.99.1")
    running = [:]
    await timeline.run(until: timeline.now() + 61)
    #expect(try log().dropFirst(3).map { $0["event"] as? String } == ["shown", "dismissed", "muted", "closed"])
    #expect(try answers().dropFirst(3) == ["shown", "shown dismissed", "shown dismissed muted", "shown dismissed muted"])
    #expect(try log().last?["end"] as? String == "gone")
}

@MainActor
@Test func logTellsWhetherASimulatorWasUsedInTheHourAfter() async throws {
    for use in [0, 2, 5] {
        let home = try leftBehind([])
        defer { try? FileManager.default.removeItem(at: home) }
        let timeline = VirtualTimeline(t0)
        // One busy check long before the notification, then `use` busy minutes after it.
        func cpu() -> Double {
            let minute = timeline.now().timeIntervalSince(t0) / 60
            return 60 * (min(max(minute - 100, 0), 1) + min(max(minute - 130, 0), Double(use)))
        }
        let copy = Copy(home: home, timeline: timeline, pid: 1, log: true, name: "launchd_sim") { [300: cpu()] }
        copy.watch.setEnabled(true)
        await timeline.run(until: t0 + 122 * 60)
        try #require(copy.questions.count == 1)
        copy.questions[0](.notInstalled)
        await timeline.run(until: t0 + 200 * 60)
        let log = try lines(home.appendingPathComponent("alerts-trial.jsonl")).filter { $0["event"] as? String != "hourly" }
        let last = try #require(log.last)
        #expect(log.map { $0["event"] as? String } == ["opened", "notified", use == 5 ? "closed" : "hour_after"], "\(use)")
        #expect(last["reasons"] as? [String: Int] == (use == 0 ? nil : ["cpu": 2]) && last["end"] as? String == (use == 5 ? "used" : nil), "\(use)")
        #expect(last["answers"] as? [String] == [])
    }
    let home = try leftBehind([])
    defer { try? FileManager.default.removeItem(at: home) }
    let log = AlertTrialLog(home: home), item = AlertItem(id: "sim.300.1", kind: .simulatorLowCPU, since: t0)
    log.add(.notify(item), at: t0)
    log.add(.closed(item, .held), at: t0 + 300)
    #expect(try lines(log.url).last?["end"] as? String == "held")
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
        #expect(categories.count == 3 && categories.allSatisfy { $0.options.contains(.customDismissAction) == on })
    }
}

@MainActor
@Test func menuShowsTheSwitchTheListAndNoFalseAllClear() throws {
    final class Target: NSObject { @objc func act(_ sender: Any?) {} }
    let target = Target(), now = t0 + 7200
    func menu(_ list: AlertList) -> [NSMenuItem] {
        AlertMenu.items(list, now: now, target: target, toggle: #selector(Target.act), show: #selector(Target.act), mute: #selector(Target.act))
    }
    var left = AlertItem(id: "left.40.1", kind: .leftProcesses, since: t0)
    left.openedAt = t0; left.count = 5; left.session = "antigravity-client-2"; left.memoryBytes = 149_000_000; left.name = "Google Chrome"
    var service = left
    service.id = "left.40.1.claude"; service.listedOnly = .agentService; service.name = "claude"; service.muted = true
    var pressure = AlertItem(id: "memory", kind: .memoryPressure, since: t0)
    pressure.openedAt = t0
    pressure.awakeSeconds = 7200
    L10n.withLocale("en") {
        #expect(menu(AlertList()).map(\.title) == ["Resource Alerts"])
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
