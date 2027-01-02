import AppKit
import CydeckCore
import UserNotifications

/// What the status menu and the tooltip show of the resource alerts (SDD 0019).
struct AlertList: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case off
        /// This copy of the app checks and writes the file.
        case own
        /// Another copy holds the writer claim. `available` is false when its file cannot be used, for example an older version.
        case other(available: Bool)
    }

    var source = Source.off
    var allowed = true
    /// The last check read everything and its result was written.
    var complete = true
    var items: [AlertItem] = []

    var reviewCount: Int { items.count(where: \.needsReview) }
    /// Without a usable check the menu never says that there is nothing to review.
    var isKnown: Bool { complete && (source == .own || source == .other(available: true)) }
}

/// Runs the check once a minute on the timeline of the Lineage Recorder, so the check and the recorder share one writer
/// claim (ADR 0015). All state lives on that timeline.
final class AlertWatch: @unchecked Sendable {
    struct Center: Sendable {
        /// Asks for the permission state. The answer can come late, so the timeline never waits for the notification service.
        var allowed: @Sendable (@escaping @Sendable (Bool) -> Void) -> Void
        /// Answers whether macOS accepted the notification. The answer can come late too.
        var send: @Sendable (AlertItem, @escaping @Sendable (Bool) -> Void) -> Void
        var withdraw: @Sendable ([String]) -> Void
        /// The actions of the notifications, while the switch is on.
        var register: @Sendable () -> Void = {}
        /// Removes the actions and every notification of the alerts, also one of an earlier start of the app.
        var clear: @Sendable () -> Void = {}
    }

    private let timeline: LaneTimeline
    private let monitor: AlertMonitor
    private let claim: () -> Bool
    private let read: () -> AlertReport
    private let center: Center
    /// Asks GestureHub who holds devices and returns the cancellation. It starts a process, so the timeline does not wait for
    /// the answer. Every question gets an answer, also a cancelled one.
    private let holds: (@escaping @Sendable (SimulatorHolds) -> Void) -> () -> Void
    private let log: AlertTrialLog?
    /// Keeps the notifications back.
    private let trial: Bool
    /// Keeps the minute timer on time without a visible window. Returns the release.
    private let keepTimely: () -> () -> Void
    private let publish: @Sendable (AlertList) -> Void
    private var enabled = false
    private var writes = false
    private var allowed = false
    private var cancel: (() -> Void)?
    private var release: (() -> Void)?
    private var checks = 0
    private var questions = 0
    /// The load alert rules of the closed panel, under the writer claim (ADR 0020). `sampleLoad` takes the first sample and
    /// answers whether there is a rule, `checkLoad` takes the second one and evaluates both.
    private let sampleLoad: @Sendable () -> Bool
    private let checkLoad: @Sendable () -> Void
    private var cancelLoad: (() -> Void)?
    /// Rates need two samples at most `SystemSampler.maxProcessInterval` apart, and the checks are a minute apart.
    static let loadSampleGap: TimeInterval = 2
    /// The one open question. Answers to other questions are dropped.
    private var question: (id: Int, cancel: () -> Void)?

    init(timeline: LaneTimeline, monitor: AlertMonitor, claim: @escaping () -> Bool, read: @escaping () -> AlertReport, center: Center,
         holds: @escaping (@escaping @Sendable (SimulatorHolds) -> Void) -> () -> Void = { $0(.notInstalled); return {} },
         log: AlertTrialLog? = nil, trial: Bool = false, keepTimely: @escaping () -> () -> Void = { {} },
         sampleLoad: @escaping @Sendable () -> Bool = { false }, checkLoad: @escaping @Sendable () -> Void = {},
         publish: @escaping @Sendable (AlertList) -> Void) {
        self.timeline = timeline
        self.monitor = monitor
        self.claim = claim
        self.read = read
        self.center = center
        self.holds = holds
        self.log = log
        self.trial = trial
        self.keepTimely = keepTimely
        self.sampleLoad = sampleLoad
        self.checkLoad = checkLoad
        self.publish = publish
    }

    /// `sampleLoad` and `checkLoad` of the live app.
    static func loadChecks(home: URL) -> (sample: @Sendable () -> Bool, check: @Sendable () -> Void) {
        let loadStore = LoadAlertStore(directory: home)
        let activity = ActivityStore(directory: home)
        let loadSampler = SystemSampler(slowMetricsInterval: .greatestFiniteMagnitude, includeImportantDiskUsage: false)
        let loadMonitor = LoadAlertMonitor()
        let sample: @Sendable () -> (rules: [LoadAlertRule], snapshot: Snapshot)? = {
            let rules = loadStore.loadRules().filter(\.enabled)
            guard !rules.isEmpty else { loadMonitor.reset(); return nil }
            return (rules, loadSampler.sample(includeProcesses: true, includeGPU: rules.contains { $0.metric == .gpu },
                                              includeNetwork: rules.contains { $0.metric == .network }))
        }
        return ({ sample() != nil }, {
            guard let (rules, snapshot) = sample() else { return }
            let fired = loadMonitor.evaluate(
                processes: snapshot.topProcesses ?? [],
                rules: rules,
                table: Proc.currentUserTable(),
                sessions: activity.connectedAgents(),
                at: snapshot.timestamp
            )
            loadStore.appendEvents(fired)
        })
    }

    static func live(lineage: LineageController, home: URL = CydeckPaths.home, defaults: UserDefaults = .standard,
                     publish: @escaping @MainActor (AlertList) -> Void) -> AlertWatch {
        let load = loadChecks(home: home)
        return AlertWatch(timeline: lineage.timeline, monitor: AlertMonitor(home: home), claim: lineage.claimWriter, read: { AlertReport.read(home: home) },
                   center: .live(dismissals: defaults.bool(forKey: Alerts.logKey)), holds: { answer in
                       let task = Task { answer(await SimulatorHolds.read()) }
                       return { task.cancel() }
                   }, log: AlertTrialLog.isOn(defaults) ? AlertTrialLog(home: home) : nil, trial: defaults.bool(forKey: Alerts.trialKey), keepTimely: {
                       let token = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Resource alerts")
                       return { ProcessInfo.processInfo.endActivity(token) }
                   }, sampleLoad: load.sample, checkLoad: load.check, publish: { list in Task { @MainActor in publish(list) } })
    }

    func setEnabled(_ on: Bool) {
        _ = timeline.after(0) { [self] in
            guard on != enabled else { return }
            enabled = on
            if on {
                center.register()
                release = keepTimely()
                tick()
            } else {
                cancel?()
                cancel = nil
                cancelLoad?()
                cancelLoad = nil
                question?.cancel()
                question = nil
                release?()
                release = nil
                if claim() { handle(monitor.turnOff()) }
                writes = false
                center.clear()
                publish(AlertList())
            }
        }
    }

    /// The app's own sample of the kernel pressure level. Only the copy that checks counts it.
    func addMemory(level: String, swapBytes: UInt64?) {
        _ = timeline.after(0) { [self] in
            if enabled, writes { monitor.addMemory(level: level, swapBytes: swapBytes) }
        }
    }

    /// Looks the item up again before the press acts. `done` gets nil when it is over.
    func find(_ id: String, _ done: @escaping @MainActor (AlertItem?) -> Void) {
        _ = timeline.after(0) { [self] in
            let item = writes ? monitor.current(id) : read().items.first { $0.id == id }.flatMap { monitor.isOver($0) ? nil : $0 }
            answer(item == nil ? .tooLate : .shown, id)
            Task { @MainActor in done(item) }
        }
    }

    func mute(_ id: String, _ done: @escaping @MainActor (AlertItem?) -> Void) {
        _ = timeline.after(0) { [self] in
            let isOver = monitor.current(id) == nil
            let item = writes && !isOver ? monitor.mute(id) : nil
            if isOver { answer(.tooLate, id) }
            if item != nil {
                answer(.muted, id)
                center.withdraw([id])
                show()
            }
            Task { @MainActor in done(item) }
        }
    }

    /// The person closed the notification. Only the log uses it.
    func dismissed(_ id: String) { _ = timeline.after(0) { [self] in answer(.dismissed, id) } }

    private func openItem(_ id: String) -> AlertItem? { monitor.state?.items.first { $0.id == id && $0.openedAt != nil } }

    private func answer(_ answer: AlertTrialLog.Answer, _ id: String) {
        if writes, let item = openItem(id) { log?.add(answer, item, at: timeline.now(), awake: monitor.awake) }
    }

    private func send(_ item: AlertItem) {
        center.send(item) { [self] accepted in
            _ = timeline.after(0) { [self] in
                let open = openItem(item.id)
                log?.add(accepted: accepted, item, isOpen: open != nil, at: timeline.now(), awake: monitor.awake)
                // It ended before macOS had the notification.
                if open == nil { center.withdraw([item.id]) }
            }
        }
    }

    private var delivery: Alerts.Delivery { trial ? .trial : allowed ? .send : .hold }

    private func tick() {
        guard enabled else { return }
        writes = claim()
        if writes {
            let events = monitor.check(delivery: delivery)
            log?.checked(monitor.state?.items ?? [], at: timeline.now(), awake: monitor.awake)
            handle(events)
            if sampleLoad() { cancelLoad = timeline.after(Self.loadSampleGap) { [self] in checkLoad() } }
            checks += 1
            if checks % 60 == 0 { monitor.state?.items.forEach { log?.add("hourly", $0, at: timeline.now(), awake: monitor.awake) } }
        }
        show()
        if writes, question == nil, monitor.asksForHolds {
            questions += 1
            let id = questions
            // Set first, because the answer can come at once.
            question = (id, {})
            let cancel = holds { [self] answer in
                _ = timeline.after(0) { [self] in
                    guard question?.id == id else { return }
                    question = nil
                    guard writes else { return }
                    handle(monitor.add(answer, delivery: delivery))
                    show()
                }
            }
            question?.cancel = cancel
        }
        cancel = timeline.after(Alerts.interval) { [self] in tick() }
        center.allowed { [self] now in
            _ = timeline.after(0) { [self] in
                guard now != allowed else { return }
                allowed = now
                if enabled { show() }
            }
        }
    }

    private func handle(_ events: [AlertEvent]) {
        for event in events {
            log?.add(event, at: timeline.now(), awake: monitor.awake)
            switch event {
            case .notify(let item): send(item)
            case .closed(let item, _): center.withdraw([item.id])
            case .opened, .wouldNotify: break
            }
        }
    }

    private func show() {
        if writes {
            publish(AlertList(source: .own, allowed: allowed, complete: monitor.isComplete, items: monitor.state?.open ?? []))
        } else {
            let report = read()
            publish(AlertList(source: .other(available: report.reason == nil || report.reason == .checkFailed), allowed: allowed,
                              complete: report.reason == nil, items: report.items))
        }
    }
}

/// The switch. While it is off there is no watch, no wake and no reading for it, so the app does what it did before.
@MainActor
final class AlertSwitch {
    private let model: AppModel
    private let make: @MainActor () -> AlertWatch
    private(set) var watch: AlertWatch?

    init(model: AppModel, make: @escaping @MainActor () -> AlertWatch) { self.model = model; self.make = make }

    func set(_ on: Bool) {
        guard on else {
            model.memoryRead = nil
            watch?.setEnabled(false)
            return
        }
        let watch = watch ?? make()
        self.watch = watch
        model.memoryRead = { watch.addMemory(level: $0, swapBytes: $1) }
        watch.setEnabled(true)
    }
}

extension AlertWatch.Center {
    static let categoryPrefix = "cydeck.review"
    static let showAction = "cydeck.review.show", muteAction = "cydeck.review.mute"
    static let itemKey = "review"

    static func live(dismissals: Bool) -> AlertWatch.Center { AlertWatch.Center(
        allowed: { answer in
            guard OriginAlertRule.supportsNotifications else { return answer(false) }
            UNUserNotificationCenter.current().getNotificationSettings { answer($0.authorizationStatus == .authorized) }
        },
        send: { item, answer in
            guard OriginAlertRule.supportsNotifications else { return answer(false) }
            let text = AlertText.notification(item, now: Date())
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            content.categoryIdentifier = category(item.kind)
            content.interruptionLevel = .active
            content.userInfo = [itemKey: item.id]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier(item.id), content: content, trigger: nil)) { answer($0 == nil) }
        },
        withdraw: { ids in
            guard OriginAlertRule.supportsNotifications else { return }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map(identifier))
        },
        register: {
            if OriginAlertRule.supportsNotifications { UNUserNotificationCenter.current().setNotificationCategories(categories(dismissals: dismissals)) }
        },
        clear: {
            guard OriginAlertRule.supportsNotifications else { return }
            let center = UNUserNotificationCenter.current()
            center.setNotificationCategories([])
            center.getDeliveredNotifications { all in
                UNUserNotificationCenter.current().removeDeliveredNotifications(
                    withIdentifiers: all.map(\.request.identifier).filter { $0.hasPrefix(categoryPrefix + ".") })
            }
        }) }

    /// Stable, so a repeated request replaces the notification.
    static func identifier(_ id: String) -> String { "\(categoryPrefix).\(id)" }
    static func category(_ kind: Alerts.Kind) -> String { "\(categoryPrefix).\(kind.rawValue)" }

    /// `dismissals` tells the app when the person closes a notification. macOS can start the app for that, so only the log asks for it.
    static func categories(dismissals: Bool) -> Set<UNNotificationCategory> {
        let options: UNNotificationCategoryOptions = dismissals ? .customDismissAction : []
        let show = UNNotificationAction(identifier: showAction, title: L10n.text("review.show"), options: .foreground)
        let mute = UNNotificationAction(identifier: muteAction, title: L10n.text("review.muteGroup"))
        let muteDevice = UNNotificationAction(identifier: muteAction, title: L10n.text("review.muteDevice"))
        return [
            UNNotificationCategory(identifier: category(.leftProcesses), actions: [show, mute], intentIdentifiers: [], options: options),
            UNNotificationCategory(identifier: category(.simulatorLowCPU), actions: [show, muteDevice], intentIdentifiers: [], options: options),
            UNNotificationCategory(identifier: category(.processMemory), actions: [show], intentIdentifiers: [], options: options),
            UNNotificationCategory(identifier: category(.memoryPressure), actions: [show], intentIdentifiers: [], options: options),
        ]
    }
}

/// The texts of one item. They say what Cydeck saw, with the source, and never what a person intended.
enum AlertText {
    static func notification(_ i: AlertItem, now: Date) -> (title: String, body: String) {
        switch i.kind {
        case .simulatorLowCPU:
            let relation = i.relation.map { L10n.text("review.simRelated", $0.process, $0.program) } ?? L10n.text("review.simNoSession")
            return (simulator(i),
                    [L10n.text("review.simBooted", elapsedText(now.timeIntervalSince(i.bootedAt ?? i.since)), Format.bytes(i.memoryBytes ?? 0)), relation,
                     L10n.text(i.appOpen == true ? "review.simOpen" : "review.simShutdown")].joined(separator: "\n"))
        case .leftProcesses:
            let end = i.lastSeen.map { L10n.text("orphan.lastSeen", elapsedText(now.timeIntervalSince($0))) }
                ?? L10n.text("orphan.ended", elapsedText(now.timeIntervalSince(i.since)))
            return (L10n.text("orphan.count", i.count ?? 0),
                    [L10n.text("review.session", i.session ?? "", end), L10n.text("review.largest", Format.bytes(i.memoryBytes ?? 0), i.name ?? ""),
                     L10n.text("review.keep")].joined(separator: "\n"))
        case .processMemory:
            let title = "\(i.name ?? "–") · PID \(i.process?.pid ?? 0)"
            let footprint = Format.bytes(i.memoryBytes ?? 0)
            let total = Format.bytes(i.physicalMemoryBytes ?? 0)
            return (title, "\(L10n.text("bay.mech.memory")) \(footprint) / RAM \(total)")
        case .memoryPressure:
            return (L10n.text("strain.memoryWarning"),
                    L10n.text("review.pressure", "\(Int(((i.highShare ?? 0) * 100).rounded()))%", elapsedText(PressureWindow.length), level(i.level),
                              i.swapBytes.map(Format.bytes) ?? "–"))
        }
    }

    private static func lasted(_ i: AlertItem) -> String { elapsedText(TimeInterval(i.awakeSeconds ?? 0)) }

    private static func simulator(_ i: AlertItem) -> String {
        let quiet = lasted(i)
        return i.name.map { L10n.text("review.sim", $0, quiet) } ?? L10n.text("review.simUnnamed", quiet)
    }

    static func level(_ level: String?) -> String {
        switch level {
        case "normal": return L10n.text("review.level.normal")
        case "warning": return L10n.text("review.level.warning")
        case "critical": return L10n.text("review.level.critical")
        default: return L10n.text("review.level.unknown")
        }
    }

    static func row(_ i: AlertItem, now: Date) -> String {
        switch i.kind {
        case .simulatorLowCPU: return simulator(i) + " · " + Format.bytes(i.memoryBytes ?? 0)
        case .leftProcesses: return L10n.text("review.row", i.count ?? 0, i.session ?? "", Format.bytes(i.memoryBytes ?? 0))
        case .processMemory:
            let text = notification(i, now: now)
            return "\(text.title) · \(text.body)"
        case .memoryPressure: return L10n.text("strain.memoryWarning") + " · " + lasted(i)
        }
    }

    /// Why there was no notification.
    static func note(_ i: AlertItem) -> String? {
        let reason: String? = switch i.listedOnly {
        case .leaseUnknown: L10n.text("review.lease")
        case .agentService: L10n.text("review.service", i.name ?? "")
        case .backgroundTool: L10n.text("review.tool")
        case .usesCPU: L10n.text("review.usesCPU")
        case nil: nil
        }
        let parts = [reason, i.muted ? L10n.text("review.muted") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The items of the status menu: the switch, and the list while the switch is on.
@MainActor
enum AlertMenu {
    /// `on` is the saved switch. The list follows it only after the first check.
    static func items(_ list: AlertList, on: Bool, now: Date, target: AnyObject?, toggle: Selector, show: Selector,
                      mute: Selector) -> [NSMenuItem] {
        let main = NSMenuItem(title: L10n.text("review.switch"), action: toggle, keyEquivalent: "")
        main.target = target
        main.state = on ? .on : .off
        main.subtitle = L10n.text("review.checks")
        guard on else { return [main] }
        guard list.source != .off else {
            return [main]
        }
        main.subtitle = switch list.source {
        case .other(available: false): L10n.text("review.otherUnknown")
        case _ where !list.complete: L10n.text("review.incomplete")
        case .other: L10n.text("review.otherCopy")
        default: L10n.text(list.allowed ? "review.checks" : "review.notAllowed")
        }
        guard list.isKnown || !list.items.isEmpty else { return [main] }
        let heading = NSMenuItem(title: list.items.isEmpty ? L10n.text("review.none") : L10n.text("review.heading", list.items.count),
                                 action: nil, keyEquivalent: "")
        heading.isEnabled = false
        return [main, heading] + list.items.map { item in
            let row = NSMenuItem(title: AlertText.row(item, now: now), action: nil, keyEquivalent: "")
            row.subtitle = AlertText.note(item)
            row.indentationLevel = 1
            let actions = NSMenu()
            actions.autoenablesItems = false
            let open = actions.addItem(withTitle: L10n.text("review.show"), action: show, keyEquivalent: "")
            open.target = target
            open.representedObject = item.id
            if item.kind == .simulatorLowCPU || item.kind == .leftProcesses, list.source == .own, !item.muted {
                let quiet = actions.addItem(withTitle: L10n.text(item.kind == .simulatorLowCPU ? "review.muteDevice" : "review.muteGroup"), action: mute, keyEquivalent: "")
                quiet.target = target
                quiet.representedObject = item.id
            }
            row.submenu = actions
            return row
        }
    }
}

/// `alerts-trial.jsonl`: what was sent or, in a trial, would have been sent, how quiet each item was, how long it stayed open
/// and what happened after a notification. Confined to the timeline.
final class AlertTrialLog {
    /// What the person did, in the notification or in the menu.
    enum Answer: String, Encodable {
        case shown, muted, dismissed
        /// Show or Mute after the last process or the device was gone.
        case tooLate = "too_late"
    }

    private struct Line: Encodable {
        var at: Date, event: String, id: String, kind: Alerts.Kind, name: String?, listedOnly: Alerts.ListedOnly?, held: Bool?
        /// Checks of the last hour that were busy or held, per reason. The hourly lines count each check once.
        var reasons: [String: Int]?
        var memoryBytes: UInt64?, highShare: Double?, quietChecks: Int, validChecks: Int, longestQuietRun: Int
        /// Without sleep.
        var openMinutes: Int?
        /// macOS accepted a notification for this item.
        var notified: Bool
        /// Left processes that worked again after the notification.
        var usedAgain: Bool?
        /// `closed` lines only.
        var end: AlertEnd?
        /// What the person did since the notification. Empty means nothing. Missing when this start of the app did not send one.
        var answers: [Answer]?
    }

    /// A notification that macOS accepted and whose item is still in the list.
    private struct Sent { var isHourOver = false; var usedAgain = false; var answers: [Answer] = [] }
    private var sent: [String: Sent] = [:]
    /// Items whose notification macOS refused. They are marked as notified in the file.
    private var refused: Set<String> = []

    private static let full = #""event":"log_full""#
    let url: URL
    private let maxBytes: UInt64

    init(home: URL, maxBytes: UInt64 = 1024 * 1024) { url = home.appendingPathComponent("alerts-trial.jsonl"); self.maxBytes = maxBytes }

    static func isOn(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: Alerts.trialKey) || defaults.bool(forKey: Alerts.logKey) }

    func add(_ event: AlertEvent, at now: Date, awake: UInt64) {
        switch event {
        case .opened(let i): add("opened", i, at: now, awake: awake)
        case .closed(let i, let end):
            add("closed", i, at: now, awake: awake, end: end)
            sent[i.id] = nil
            refused.remove(i.id)
        // The line comes with the answer of macOS.
        case .notify: break
        case .wouldNotify(let i): add("would_notify", i, at: now, awake: awake)
        }
    }

    /// The answer of macOS to a notification. Without an open item nothing follows it.
    func add(accepted: Bool, _ item: AlertItem, isOpen: Bool, at now: Date, awake: UInt64) {
        if accepted { sent[item.id] = Sent() } else { refused.insert(item.id) }
        add(accepted ? "notified" : "refused", item, at: now, awake: awake)
        if !isOpen { sent[item.id] = nil; refused.remove(item.id) }
    }

    /// The same answer to one notification counts once.
    func add(_ answer: Answer, _ item: AlertItem, at now: Date, awake: UInt64) {
        guard sent[item.id]?.answers.contains(answer) != true else { return }
        sent[item.id]?.answers.append(answer)
        add(answer.rawValue, item, at: now, awake: awake)
    }

    /// Call it after each check, before its events. An item that is still in the list one hour after its notification gets a line.
    func checked(_ items: [AlertItem], at now: Date, awake: UInt64) {
        for item in items where item.openedAt != nil {
            guard let known = sent[item.id] else { continue }
            if item.listedOnly == .usesCPU, !known.usedAgain {
                sent[item.id]?.usedAgain = true
                add("used_again", item, at: now, awake: awake)
            }
            if !known.isHourOver, item.notifiedChecks ?? 0 >= 60 {
                sent[item.id]?.isHourOver = true
                add("hour_after", item, at: now, awake: awake)
            }
        }
    }

    /// `hourly` lines hold every tracked item, so they also show what stayed silent and how close it was. The other lines of a
    /// sent notification count only the checks since then.
    func add(_ event: String, _ item: AlertItem, at now: Date, awake: UInt64, end: AlertEnd? = nil) {
        let sent = sent[item.id]
        let reasons = item.busyReasons(last: event == "hourly" || sent == nil ? 60 : min(60, item.notifiedChecks ?? 60))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(Line(at: now, event: event, id: item.id, kind: item.kind, name: item.name, listedOnly: item.listedOnly, held: item.held,
                                                  reasons: reasons.isEmpty ? nil : reasons,
                                                  memoryBytes: item.memoryBytes, highShare: item.highShare, quietChecks: item.quietChecks,
                                                  validChecks: item.validChecks, longestQuietRun: item.longestQuietRun,
                                                  openMinutes: item.openedAwake.map { Int((awake - min($0, awake)) / 60_000_000_000) },
                                                  notified: sent != nil || (item.notifiedAt != nil && !refused.contains(item.id)),
                                                  usedAgain: sent?.usedAgain == true ? true : nil, end: end, answers: sent?.answers)) else { return }
        data.append(10)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forUpdating: url), let end = try? handle.seekToEnd() else { return }
        // Nothing follows the line that says that the log is full.
        try? handle.seek(toOffset: end - min(end, 128))
        guard let tail = try? handle.readToEnd() ?? Data(), !String(decoding: tail, as: UTF8.self).contains(Self.full) else { return }
        // 128 bytes stay free for it.
        if end + UInt64(data.count) + 128 > maxBytes {
            data = Data("{\"at\":\"\(now.ISO8601Format())\",\(Self.full)}\n".utf8)
        }
        try? handle.write(contentsOf: data)
        try? handle.close()
    }
}
