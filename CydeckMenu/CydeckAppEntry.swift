import AppKit
import Combine
import UserNotifications
import CydeckCore
import Swiftal

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let model = AppModel()
    private let updates = SoftwareUpdate(storage: .live())
    private let storage = StorageScheduler.live()
    private let lineage = LineageController.live()
    private lazy var alerts = AlertSwitch(model: model) { [weak self, lineage] in
        AlertWatch.live(lineage: lineage) { [weak self] list in
            self?.alertList = list
            self?.updateButton()
            self?.settings.refresh()
        }
    }
    private var alertList = AlertList()
    private var closedPanelRecording = LineageController.closedPanelRecording(.standard)
    private var theme = Theme(options: .current)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var statusPresentation: StatusPresentation?
    private var statusReadingsWritten: TimeInterval?
    private var dialog: ConfirmationDialog?
    private weak var statusMenu: NSMenu?
    private var observers = Set<AnyCancellable>()
    private var appearanceObservation: NSKeyValueObservation?
    private var eventMonitor: Any?
    /// One window, one host, one view: the compact HUD and the Main Panel are states of the same deck.
    private lazy var deck = DeckHost(model: model, theme: theme, panel: makeHost("deck", standalone: true))
    private lazy var commands = AppCommands(
        model: model, panel: deck.panel, open: { [weak self] in self?.openDeck($0) },
        openSettings: { [weak self] in self?.openSettings() },
        toggleResourceAlerts: { [weak self] in self?.toggleAlerts() },
        toggleAutomaticUpdates: { [weak self] in self?.toggleUpdateChecks() },
        checkForUpdates: { [weak self] in self?.checkForUpdates() },
        openReleaseNotes: { [weak self] in self?.openReleaseNotes() },
        toggleLoadAlert: { [weak self] in self?.toggleLoadAlert($0) },
        removeLoadAlert: { [weak self] in self?.removeLoadAlert($0) },
        addLoadAlert: { [weak self] in self?.addLoadAlert($0, threshold: $1) })
    private lazy var settings = SettingsModel(commands: commands, perform: { [deck, commands, updates] command in
        guard !updates.updateOwnsInput else { return }
        deck.withoutKey { commands.perform(command) }
    }) { [weak self] in
        guard let self else { return }
        $0.resourceAlerts = UserDefaults.standard.bool(forKey: Alerts.enabledKey)
        $0.notificationsAllowed = alertList.allowed
        $0.automaticUpdates = updates.automaticChecks
        $0.updating = updates.updateOwnsInput
        let rules = try? LoadAlertStore().readRules()
        $0.loadAlertRules = rules ?? []
        $0.loadAlertRulesUnreadable = rules == nil
    }
    private lazy var settingsWindow = SettingsWindow(settings)

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let category = notification.request.content.categoryIdentifier
        if category.hasPrefix(AlertWatch.Center.categoryPrefix) || category == "cydeck.load" { return [.banner, .list] }
        return UserDefaults.standard.bool(forKey: "originAlerts") ? [.banner, .list] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo[AlertWatch.Center.itemKey] as? String else { return }
        switch response.actionIdentifier {
        case AlertWatch.Center.muteAction: await muteReview(id)
        case AlertWatch.Center.showAction, UNNotificationDefaultActionIdentifier: await showReview(id)
        case UNNotificationDismissActionIdentifier: await reviewDismissed(id)
        default: break
        }
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        updates.registeredForUpdates(token)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("Cydeck APNs registration failed (%ld)", (error as NSError).code)
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        updates.receivedPush(userInfo)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if OriginAlertRule.supportsNotifications {
            UNUserNotificationCenter.current().delegate = self
        }
        _ = PanelFonts.shared
        storage.observeConditions()
        storage.start()
        model.exposureChanged = { [lineage] exposed in lineage.update { $0.exposed = exposed } }
        model.sessionsChanged = { [lineage] in lineage.sessionsChanged() }
        lineage.sessionsChanged()
        if UserDefaults.standard.bool(forKey: Alerts.enabledKey) { alerts.set(true) }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                let on = LineageController.closedPanelRecording(.standard)
                guard on != self.closedPanelRecording else { return }
                self.closedPanelRecording = on
                self.lineage.update { $0.closedPanel = on }
            }
            .store(in: &observers)
        if let button = statusItem.button {
            button.setAccessibilityIdentifier("cydeck.statusItem")
            button.setAccessibilityHelp(L10n.text("menu.help"))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.action = #selector(handleStatusItemClick)
            button.font = S.statusFont
            appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.updateButton() }
            }
        }
        model.statusUpdates.sink { [weak self] in
            guard let self else { return }
            updateButton()
            statusMenu.map { StatusMenu.show(self.model.screen.launchAtLogin, in: $0.items) }
        }.store(in: &observers)
        updateButton()
        deck.statusItemFrame = { [weak self] in self?.statusItemFrame }
        deck.onUpdateTakeover = { [weak self] in
            self?.statusMenu?.cancelTracking()
            self?.dialog?.cancel()
            self?.settings.refresh()
        }
        deck.enableContinuity(.live())
        var restored = false
        updates.start(panel: deck.panel, open: {
            deck.restore()
            restored = true
            openDeck()
        }, restore: { origin in
            let focus = deck.restoreUpdate(origin)
            restored = focus != nil
            return focus
        })
        if !restored { deck.restore() }

        DisplayOptions.observeChanges { [weak self] in self?.updateSettings() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: NSNotification.Name.NSProcessInfoPowerStateDidChange)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.dialog?.settings(Theme(options: self.deck.panel.effectiveDisplayOptions))
                }
            }
            .store(in: &observers)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.updates.didWake() } }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.model.refreshLaunchAtLogin() }
            .store(in: &observers)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
            if let self, event.window === self.deck.window {
                self.deck.panel.interact()
                if event.type == .rightMouseDown, self.deck.panel.handleSecondaryClick() {
                    return nil
                }
            }
            return event
        }
        if ProcessInfo.processInfo.environment["CYDECK_OPEN_WINDOW"] == "1" { openDeck() }
    }

    private func makeHost(_ id: String, standalone: Bool = false, bezelless: Bool = false) -> PanelHost {
        PanelHost(id: id, model: model, theme: theme, standalone: standalone, bezelless: bezelless,
                  openSettings: { [weak self] in self?.openSettings() },
                  confirm: { [weak self] in self?.confirmReplace(from: $0, target: $1) },
                  terminate: { [weak self] in self?.confirmTermination(from: $0, row: $1) })
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        updates.shouldTerminate(sender) { [lineage] in await lineage.shutdown() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        deck.flushMotion()
        model.shutdown()
    }

    private func updateSettings() {
        let next = DisplayOptions.current
        guard theme.options != next else { return }
        theme = Theme(options: next)
        deck.settings(theme)
        dialog?.settings(Theme(options: deck.panel.effectiveDisplayOptions))
        updateButton()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDeck()
        return false
    }

    private var statusItemFrame: CGRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// Menu "Open", app reopen and `CYDECK_OPEN_WINDOW`: the HUD expands in place, or (HUD off) the deck opens
    /// under the status item.
    private func openDeck(_ stratum: PanelStratum? = nil) {
        guard !updates.updateOwnsInput else { return }
        guard dialog == nil else { return }
        deck.open(stratum, statusItemFrame: statusItemFrame, screen: statusItem.button?.window?.screen)
    }

    private func openSettings() {
        guard !updates.updateOwnsInput, dialog == nil else { return }
        settingsWindow.show(beside: deck.openAreas)
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let next = StatusPresentation(model: model, increaseContrast: theme.options.increaseContrast, isDarkAppearance: isDark,
                                      reviewCount: alertList.reviewCount)
            .holdingTitle(of: statusPresentation, writtenAt: statusReadingsWritten, now: now)
        guard next != statusPresentation else { return }
        if next.readingSignature != statusPresentation?.readingSignature { statusReadingsWritten = now }
        next.apply(to: button, after: statusPresentation)
        statusPresentation = next
    }

    @objc private func handleStatusItemClick() {
        guard !updates.updateOwnsInput else { return }
        guard let event = NSApp.currentEvent,
              event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) else {
            toggleDeck()
            return
        }
        guard dialog == nil, let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in StatusMenu.items(.init(model: model, panel: deck.panel), target: self, action: #selector(performMenuCommand(_:))) {
            menu.addItem(item)
        }
        model.refreshLaunchAtLogin()
        for item in AlertMenu.items(alertList, on: UserDefaults.standard.bool(forKey: Alerts.enabledKey), now: Date(), target: self, toggle: #selector(toggleAlerts), show: #selector(showReviewItem(_:)),
                                    mute: #selector(muteReviewItem(_:))) { menu.addItem(item) }
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: L10n.text("settings.title") + "…", action: #selector(performMenuCommand(_:)), keyEquivalent: ",")
        settings.target = self
        settings.representedObject = AppCommand.settings
        let automatic = menu.addItem(withTitle: L10n.text("update.autoCheck"), action: #selector(toggleUpdateChecks), keyEquivalent: "")
        automatic.target = self
        automatic.state = updates.automaticChecks ? .on : .off
        // DEM draws no update of its own, so the status menu reports it and offers the install.
        if !deck.panel.chosenAppearance.usesAltUpdates, let notice = updates.notice {
            menu.addItem(Self.updateItem(notice, target: self, action: #selector(installUpdate(_:))))
        }
        if updates.notice?.release != nil {
            menu.addItem(withTitle: L10n.text("update.releaseNotes"), action: #selector(openReleaseNotes), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: L10n.text("update.check"), action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.text("action.starLabel"), action: #selector(openGitHubRepository), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.text("action.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        statusMenu = menu
        defer { statusMenu = nil }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    /// The list works without the permission, so a denied request does not turn the switch off.
    @objc private func toggleAlerts() {
        let on = !UserDefaults.standard.bool(forKey: Alerts.enabledKey)
        UserDefaults.standard.set(on, forKey: Alerts.enabledKey)
        guard on else { return alerts.set(false) }
        Task { @MainActor [alerts] in
            if OriginAlertRule.supportsNotifications { _ = try? await OriginAlertRule.requestPermission() }
            // The switch can change while the permission dialog is open.
            alerts.set(UserDefaults.standard.bool(forKey: Alerts.enabledKey))
        }
    }

    @objc private func showReviewItem(_ sender: NSMenuItem) { (sender.representedObject as? String).map(showReview) }
    @objc private func muteReviewItem(_ sender: NSMenuItem) { (sender.representedObject as? String).map(muteReview) }

    private func showReview(_ id: String) {
        guard let watch = alerts.watch else { return reviewIsOver() }
        watch.find(id) { [weak self] item in
            guard let self, let item else { self?.reviewIsOver(); return }
            switch item.kind {
            case .leftProcesses: openDeck(deck.panel.reviewProcesses(.orphan))
            case .simulatorLowCPU: openDeck(deck.panel.reviewProcesses(.trace))
            case .processMemory: openDeck(deck.panel.reviewProcesses(.trace, metric: .memory))
            case .memoryPressure: openDeck()
            }
        }
    }

    private func muteReview(_ id: String) {
        guard let watch = alerts.watch else { return reviewIsOver() }
        watch.mute(id) { [weak self] item in if item == nil { self?.reviewIsOver() } }
    }

    private func reviewDismissed(_ id: String) { alerts.watch?.dismissed(id) }

    private func reviewIsOver() {
        let alert = NSAlert()
        alert.messageText = L10n.text("review.over")
        NSApp.activate()
        alert.runModal()
    }

    @objc private func toggleUpdateChecks() {
        updates.automaticChecks.toggle()
        if updates.automaticChecks { Task { await updates.check() } }
    }

    static func updateItem(_ notice: UpdateNotice, target: AnyObject?, action: Selector) -> NSMenuItem {
        let title = notice.canInstall ? L10n.text("update.installAction") : notice.phase.title
        let detail = notice.canInstall ? notice.versionLine : notice.detail
        let item = NSMenuItem(title: "\(title)  \(detail)", action: notice.canInstall ? action : nil, keyEquivalent: "")
        item.target = target
        item.representedObject = notice
        item.isEnabled = notice.canInstall
        return item
    }

    /// `act` accepts the notice only while it is still the current offer.
    @objc private func installUpdate(_ sender: NSMenuItem) {
        guard let notice = sender.representedObject as? UpdateNotice else { return }
        updates.act(notice)
    }

    @objc private func checkForUpdates() {
        if deck.panel.chosenAppearance.hasPanelUpdates { deck.presentUpdate() }
        Task { await updates.check(manual: true) }
    }

    @objc private func openReleaseNotes() {
        let version = updates.notice?.release?.version ?? CydeckVersion.current
        if let url = URL(string: "https://github.com/oozoofrog/cydeck/releases/tag/v\(version)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func toggleLoadAlert(_ metric: LoadAlertMetric) {
        let store = LoadAlertStore()
        guard let existing = store.loadRules().first(where: { $0.metric == metric }) else { return }
        _ = try? store.upsertRule(metric: metric, threshold: existing.threshold, enabled: !existing.enabled, updatedBy: "Settings")
    }

    private func removeLoadAlert(_ metric: LoadAlertMetric) {
        let store = LoadAlertStore()
        _ = try? store.removeRule(metric: metric)
    }

    private func addLoadAlert(_ metric: LoadAlertMetric, threshold: Double) {
        let store = LoadAlertStore()
        // A session can have made the rule while the value was typed. The window then shows that one.
        guard !store.loadRules().contains(where: { $0.metric == metric }) else { return }
        _ = try? store.upsertRule(metric: metric, threshold: threshold, enabled: true, updatedBy: "Settings")
    }

    @objc private func performMenuCommand(_ sender: NSMenuItem) {
        (sender.representedObject as? AppCommand).map(commands.perform)
    }

    @objc private func openGitHubRepository() {
        CyberSoundPlayer.shared.play(.select)
        if UserDefaults.standard.bool(forKey: GitHubStarService.starredDefaultsKey) {
            NSWorkspace.shared.open(PanelHost.gitHubRepositoryURL)
            return
        }
        GitHubStarService.live.star { [weak self] outcome in
            switch outcome {
            case .starredViaAPI:
                UserDefaults.standard.set(true, forKey: GitHubStarService.starredDefaultsKey)
                CyberSoundPlayer.shared.play(.success)
                self?.deck.panel.syncGitHubStarState()
            case .fallbackToBrowser:
                NSWorkspace.shared.open(PanelHost.gitHubRepositoryURL)
            }
        }
    }

    /// Status item click. HUD on: compact ↔ expanded in place. HUD off: open under the status item ↔ hidden.
    @objc private func toggleDeck() {
        guard !updates.updateOwnsInput else { return }
        guard dialog == nil else { return }
        deck.toggle(statusItemFrame: statusItemFrame, screen: statusItem.button?.window?.screen)
    }

    private func confirmReplace(from host: PanelHost, target: AgentTarget) {
        guard let consent = ReplacementConsent(target: target, row: model.screen.registrations[target]) else { return }
        present(consent.dialog, focus: consent.focus, from: host) { consent.confirm(model) }
    }

    private func confirmTermination(from host: PanelHost, row: OrphanReport.Row) {
        let consent = TerminationConsent(row: row)
        present(consent.dialog, focus: consent.focus, from: host) { consent.confirm(model) }
    }

    /// One app-modal panel per action (ADR 0007). `confirm` runs only after an explicit confirmation.
    /// `focus`, the initiating row or action, gets focus back if the Host remains open.
    private func present(_ content: DialogContent, focus: FocusTarget, from host: PanelHost, confirm: () -> Void) {
        guard !updates.updateOwnsInput, dialog == nil, host.isExposed, !host.isClosingCRT else { return }
        let modal = ConfirmationDialog(content, theme: Theme(options: host.effectiveDisplayOptions),
                                       screen: host.window?.screen)
        let presentation = host.presentation
        dialog = modal
        deck.setModalSuspended(true)
        let confirmed = modal.run()
        dialog = nil
        deck.setModalSuspended(false)
        guard !updates.updateOwnsInput else { return }
        if confirmed { confirm() }
        Task { @MainActor [weak host] in
            guard let host, !host.updateOwnsInput else { return }
            host.restoreFocus(focus, presentation: presentation)
        }
    }
}

public enum CydeckAppEntry {
    @MainActor
    public static func run() {
    let arguments = CommandLine.arguments
    if arguments.dropFirst() == ["--verify-fonts"] { exit(verifyPanelFonts()) }
    if arguments.count == 2, ["--bench-overlay", "--bench-panel"].contains(arguments[1]) {
        let app = NSApplication.shared
        Task { @MainActor in
            do {
                if arguments[1] == "--bench-panel" {
                    try await PanelBenchmark.run()
                } else {
                    try await PanelFixtures.benchmarkOverlay()
                }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Benchmark failed: \(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(1)
    }
    if arguments.dropFirst().first == "--render-fixtures" {
        let language = arguments.count == 5 && arguments[3] == "--locale"
            ? L10n.Language(rawValue: arguments[4]) : nil
        guard arguments.count == 3 || language != nil else {
            FileHandle.standardError.write(Data("Usage: --render-fixtures DIRECTORY [--locale \(L10n.Language.allCases.map(\.rawValue).joined(separator: "|"))]\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: arguments[2], isDirectory: true)
        Task { @MainActor in
            do {
                try await PanelFixtures.render(to: dir, language: language)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(1)
    }
    if arguments.dropFirst().first == "--render-unified" {
        guard arguments.count == 3 else {
            FileHandle.standardError.write(Data("Usage: --render-unified DIRECTORY\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: arguments[2], isDirectory: true)
        Task { @MainActor in
            do {
                try await PanelFixtures.renderUnifiedSnapshots(to: dir)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(1)
    }
    if arguments.dropFirst().first == "--render-showcase" {
        // `--frames 90,420` renders single frames.
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard arguments.count >= 3, let language = L10n.Language(rawValue: value("--locale") ?? "en") else {
            FileHandle.standardError.write(Data("Usage: --render-showcase DIRECTORY [--locale en] [--frames 90,420]\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let frames = value("--frames").map { Set($0.split(separator: ",").compactMap { Int($0) }) }
        Task { @MainActor in
            do {
                try await L10n.withLocale(language.rawValue) { try await ShowcaseMedia.render(to: dir, language: language, frames: frames) }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(1)
    }
    if arguments.dropFirst().first == "--render-demo" {
        let language = arguments.count == 5 && arguments[3] == "--locale"
            ? (L10n.Language(rawValue: arguments[4]) ?? .en) : .en
        guard arguments.count == 3 || (arguments.count == 5 && arguments[3] == "--locale") else {
            FileHandle.standardError.write(Data("Usage: --render-demo DIRECTORY [--locale \(L10n.Language.allCases.map(\.rawValue).joined(separator: "|"))]\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: arguments[2], isDirectory: true)
        Task { @MainActor in
            do {
                try await PanelFixtures.renderDemoFrames(to: dir, language: language)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
        exit(1)
    }
    let app = NSApplication.shared
    // Xcode hosts menu tests and canvas previews in the app. Don't start a second sampler or status item.
    let environment = ProcessInfo.processInfo.environment
    if environment["XCTestConfigurationFilePath"] != nil || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
        app.run()
        return
    }
    GPUMotionClock.usePersistentTimeline()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
    }
}

/// Submit the full scene offscreen so the display link cannot coalesce benchmark frames.
@MainActor
private enum PanelBenchmark {
    enum Failure: Error { case invalidUpdate, emptyFrame }

    static func run() async throws {
        _ = PanelFonts.shared
        var sample = try PanelFixtures.cyberpsychosisScreen()
        let streams = SwiftalPanelChartStreams(sample)
        let state = SwiftalPanelState(data: PanelData(sample), size: CGSize(width: S.panelWidth, height: S.panelHeight))
        let root = SwiftalMainPanelView(state: state, streams: streams)
        let host = try root.makeHost(context: SwiftalMetalContext.shared())
        host.engine.setViewport(host.engine.viewport, scale: 2)
        await host.engine.waitUntilIdle()
        guard let scene = host.engine.latestScene, scene.scale == 2,
              scene.primitives.contains(where: { $0.streamID == streams.cpu.id }),
              scene.accessibilityNodes.contains(where: { $0.identifier == "panel.quit" }) else { throw Failure.invalidUpdate }
        var effect = CRTScreenEffect.screen(glitch: 0.22, time: 0, options: .init())
        effect.clockDriven = true
        host.setScreenEffect(effect)
        let count = 60
        func mean(_ total: Double) -> String {
            String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), total / Double(count))
        }
        print("| Main Panel | Frames | Main ms/frame | BG layout ms/frame | Encode ms/frame | GPU ms/frame | Wall ms/frame | Layout passes |")
        print("|---|---:|---:|---:|---:|---:|---:|---:|")
        for burst in [false, true] {
            var main = 0.0, layout = 0.0, encode = 0.0, gpu = 0.0, elapsed = 0.0
            let initial = host.engine.layoutPassCount
            // Offscreen measurement defaults to time zero. Advance a deterministic 60 Hz clock
            // and restart the GPU glitch on its own timeline throughout the burst sample.
            let origin = GPUMotionClock.now()
            for i in 1...(count + 8) {
                let time = origin + Double(i - 1) / 60
                if burst && i % 16 == 1 {
                    var transition = CRTMath.transition(.glitch)
                    transition.timeline.startTime = time
                    host.playCRTTransition(transition)
                }
                let before = host.engine.layoutPassCount
                let start = CACurrentMediaTime()
                let point = CPUPoint(id: UInt64(100 + i), value: Double(i * 13 % 100))
                sample.cpuHistory = Array((sample.cpuHistory + [point]).suffix(AppModel.sparklineLength))
                sample.gpuHistory = Array((sample.gpuHistory + [point]).suffix(AppModel.sparklineLength))
                streams.update(sample)
                let submitted = CACurrentMediaTime()
                await host.engine.waitUntilIdle()
                let metrics = try await host.metalView.renderer.measureSubmittedFrame(animationClock: time)
                guard metrics.primitiveCount > 0 else { throw Failure.emptyFrame }
                if i > 8 {
                    if host.engine.layoutPassCount != before { layout += (host.engine.latestScene?.layoutDurationUs ?? 0) / 1000 }
                    main += (submitted - start) * 1000
                    encode += metrics.cpuEncodeMS
                    gpu += metrics.gpuMS
                    elapsed += (CACurrentMediaTime() - start) * 1000
                }
            }
            let passes = host.engine.layoutPassCount - initial
            print("| \(burst ? "CRT burst" : "Ambient") | \(count) | \(mean(main)) | \(mean(layout)) | \(mean(encode)) | \(mean(gpu)) | \(mean(elapsed)) | \(passes) |")
            guard passes == 0 else { throw Failure.invalidUpdate }
        }
    }
}
