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

    init(home: URL, timeline: VirtualTimeline, pid: Int32, allowed: Bool = true, trial: Bool = false, processes: @escaping () -> [Int32: Double]) {
        let recorder = LineageRecorder(home: home)
        self.recorder = recorder
        let start = timeline.now()
        func awake() -> UInt64 { 1_000_000_000_000 + UInt64(timeline.now().timeIntervalSince(start) * 1e9) }
        let writer = LineageIdentity(pid: pid, startToken: "\(pid)")
        let probe = AlertMonitor.Probe(
            table: { processes().map { Proc.Entry(pid: $0.key, ppid: 1, comm: "node", startSec: 1, startUsec: 0) } },
            usage: { pid in processes()[pid].map { Proc.Usage(start: UInt64(pid), cpuNs: UInt64($0 * 1e9), footprint: 50_000_000, lifetimeMaxFootprint: 0) } },
            name: { $0.comm }, path: { _ in nil }, presences: { _ in [] }, now: { timeline.now() }, awake: awake, boot: "boot", writer: writer)
        watch = AlertWatch(timeline: timeline, monitor: AlertMonitor(home: home, probe: probe), claim: recorder.claimWriter,
                           read: { AlertReport.read(home: home, boot: "boot", awake: awake(), token: { String($0) }) },
                           center: .init(allowed: { $0(allowed) }, send: { [sent, sending] item in await sent.change { $0.append(item.id) }; await sending.admit() }, withdraw: { [seen] in seen.withdrawn += $0 }),
                           trial: trial ? AlertTrialLog(home: home) : nil, publish: { [seen] in seen.list = $0 })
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
    second.watch.mute("left.40.1") { _ in }
    await timeline.run(until: timeline.now() + 1)
    #expect(own.seen.list.reviewCount == 1)
    own.watch.mute("left.40.1") { _ in }
    await timeline.run(until: timeline.now() + 1)
    #expect(own.seen.list.reviewCount == 0 && own.seen.list.items.count == 1 && own.seen.withdrawn == ["left.40.1"])

    running = [:]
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
    L10n.withLocale("en") {
        #expect(menu(AlertList()).map(\.title) == ["Resource Alerts"])
        #expect(menu(AlertList(source: .own)).map(\.title) == ["Resource Alerts", "Nothing to Review"])
        #expect(menu(AlertList(source: .own, allowed: false))[0].subtitle == "Notifications are off for Cydeck. This list still works.")
        let blind = menu(AlertList(source: .other(available: false)))
        #expect(blind.count == 1 && blind[0].subtitle?.hasPrefix("Another copy") == true)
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
    var sim = AlertItem(id: "sim.1.1", kind: .simulatorLowCPU, since: t0 + 2 * 3600 + 18 * 60)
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
