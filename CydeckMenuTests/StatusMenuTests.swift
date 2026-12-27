import AppKit
import CydeckCore
import Testing
@testable import CydeckMenu

@MainActor
struct StatusMenuTests {
    private final class Target: NSObject { @objc func act(_ sender: Any?) {} }
    private let target = Target()

    private func items(_ state: AppSettings) -> [NSMenuItem] {
        L10n.withLocale("en") { StatusMenu.items(state, target: target, action: #selector(Target.act)) }
    }

    private func commands(_ items: [NSMenuItem]) -> [AppCommand] {
        items.flatMap { item in
            [item.representedObject as? AppCommand].compactMap { $0 } + commands(item.submenu?.items ?? [])
        }
    }

    private func find(_ title: String, in items: [NSMenuItem]) throws -> NSMenuItem {
        try #require(items.first { $0.title == title }, "\(title)")
    }

    private func checked(_ title: String, in items: [NSMenuItem]) throws -> [String] {
        try #require(try find(title, in: items).submenu).items.filter { $0.state == .on }.map(\.title)
    }

    /// A person who learned the menu in one theme finds every option at the same place in the other.
    @Test func bothThemesNameTheSameOptionsInTheSameOrder() {
        let cydeck = items(AppSettings(appearance: .cydeck)), dem = items(AppSettings(appearance: .dem))
        #expect(dem.map(\.title) == cydeck.map(\.title))
        let all = commands(cydeck)
        for expected in PanelAppearance.allCases.map(AppCommand.theme) + DeckSurfaceLock.allCases.map(AppCommand.surface)
            + PanelStratum.allCases.map(AppCommand.show) + OverlayStyle.allCases.map(AppCommand.style)
            + OverlayCorner.allCases.map(AppCommand.corner) + ICEShieldLevel.allCases.map(AppCommand.shield)
            + MenuBarMetric.allCases.map(AppCommand.metric) + [.open, .hud, .sound, .zoneLabels, .login, .loginSettings, .originAlerts] {
            #expect(all.contains(expected), "\(expected)")
        }
        #expect(!cydeck.contains { $0.title == "CRT Mode" } && !dem.contains { $0.title == "CRT Mode" })
    }

    @Test func anOptionThatCannotBeUsedSaysWhy() throws {
        let dem = items(AppSettings(appearance: .dem, overlay: .init(isEnabled: true)))
        // Each theme has its own screens for the processes and the agents.
        for title in ["System", "Processes", "Agents"] { #expect(try find(title, in: dem).isEnabled, "\(title)") }
        for title in ["Surface Lock", "Overlay HUD"] {
            let item = try find(title, in: dem)
            #expect(!item.isEnabled && item.subtitle == "Available in the CYDECK theme.", "\(title)")
        }
        let hud = try find("Overlay HUD", in: dem)
        #expect(hud.state == .off, "DEM never floats a HUD")
        // Nothing under it can run, so the HUD options that CYDECK saved stay as they are.
        #expect(try #require(hud.submenu).items.allSatisfy { !$0.isEnabled })
        let noHUD = items(AppSettings(appearance: .cydeck, overlay: .init(isEnabled: false)))
        #expect(try find("Overlay HUD", in: noHUD).isEnabled)
        let lock = try find("Surface Lock", in: noHUD)
        #expect(!lock.isEnabled && lock.subtitle == "Turn on Overlay HUD to use this.")
        let options = try #require(try find("Overlay HUD", in: noHUD).submenu).items.filter { $0.representedObject != nil }
        #expect(options.map(\.isEnabled) == [true] + Array(repeating: false, count: options.count - 1), "only the switch works")
        #expect(options.dropFirst().allSatisfy { $0.subtitle == "Turn on Overlay HUD to use this." })
        let labels = try find("Debug Zone Labels", in: noHUD)
        #expect(!labels.isEnabled && labels.subtitle == "Available in the Deus Ex Machina theme.")
        #expect(try find("Debug Zone Labels", in: dem).isEnabled)
    }

    @Test func theMenuShowsThePresentChoice() throws {
        var state = AppSettings(appearance: .cydeck)
        state.menuBar.metrics = [.cpu, .network]
        state.overlay = OverlayHUDOptions(isEnabled: true, corner: .topLeft, style: .strip, surfaceLock: .panel)
        state.soundEnabled = false
        state.iceShield = .damp
        state.login.status = .enabled
        let menu = items(state)
        #expect(try checked("Theme", in: menu) == ["CYDECK"])
        #expect(try checked("Surface Lock", in: menu) == ["Panel"])
        #expect(try find("Surface Lock", in: menu).subtitle == "Panel")
        // The settings window names the same style.
        #expect(try checked("Overlay HUD", in: menu) == ["Overlay HUD", "Minimal", "Top Left"])
        #expect(try find("Overlay HUD", in: menu).state == .on)
        #expect(try checked("Show in Menu Bar", in: menu) == ["CPU", "NET"])
        #expect(try checked("ICE Shield", in: menu) == [ICEShieldLevel.damp].map { level in L10n.withLocale("en") { level.title } })
        #expect(try find("Sound Effects", in: menu).state == .off)
        #expect(!menu.contains { $0.title == "CRT Mode" })
        #expect(try find("Launch at Login", in: menu).state == .on)

        state.menuBar.metrics = []
        #expect(try find("Show in Menu Bar", in: items(state)).subtitle == "Chip Icon")
    }

    /// System Settings can change the login item while the menu is open.
    @Test func anOpenMenuTakesTheNewLoginState() throws {
        let menu = items(AppSettings())
        let login = try find("Launch at Login", in: menu), settings = try find("Open Login Items Settings", in: menu)
        #expect(login.state == .off && settings.isHidden)
        L10n.withLocale("en") { StatusMenu.show(.refreshed(from: .requiresApproval), in: menu) }
        #expect(login.state == .off && login.subtitle?.isEmpty == false && !settings.isHidden)
        StatusMenu.show(.refreshed(from: .enabled), in: menu)
        #expect(login.state == .on && login.subtitle == nil && login.isEnabled && settings.isHidden)
        var busy = LaunchAtLoginState()
        busy.busy = true
        StatusMenu.show(busy, in: menu)
        #expect(!login.isEnabled)
    }

    @Test func theZoneLabelShortcutIsInTheMenu() throws {
        #expect(try find("Debug Zone Labels", in: items(AppSettings(appearance: .dem))).keyEquivalent == "d")
    }

    /// The switch of the origin alerts was only in CYDECK, while the alerts also went out under DEM.
    @Test(arguments: PanelAppearance.allCases) func originAlertsCanBeSwitchedInBothThemes(_ appearance: PanelAppearance) throws {
        var process = SwiftalProcessPanelState()
        process.metric = .memory
        process.alerts = true
        let item = try find("Alert at Threshold", in: items(AppSettings(appearance: appearance, process: process)))
        #expect(item.isEnabled && item.state == .on && item.subtitle?.hasSuffix("≥ 1024 MiB") == true)
        process.alerts = false
        process.alertMessage = "alerts.allow"
        process.offerSettings = true
        let menu = items(AppSettings(appearance: appearance, process: process))
        let denied = try find("Alert at Threshold", in: menu)
        #expect(denied.state == .off && denied.subtitle?.contains("Cydeck") == true)
        #expect(try find("Open Notification Settings", in: menu).representedObject as? AppCommand == .alertSettings)
    }
}

private final class VisibleDeckPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

/// Every command changes the option it names, and the deck goes where the menu sends it.
@MainActor
struct AppCommandTests {
    private struct Deck {
        let fixture: ThemeHostFixture
        let deck: DeckHost
        let window: VisibleDeckPanel
        let commands: AppCommands
        var model: AppModel { fixture.model }

        @MainActor func perform(_ command: AppCommand) { commands.perform(command) }

        @MainActor func tearDown() {
            deck.hide()
            window.orderOut(nil)
            fixture.tearDown()
        }
    }

    private func deck(_ appearance: PanelAppearance, hud: Bool = false, reduceMotion: Bool = true,
                      launchAtLogin: LaunchAtLoginOperations = .live, openSettings: @escaping () -> Void = {}) async throws -> Deck {
        let fixture = try ThemeHostFixture(appearance, hud: hud, launchAtLogin: launchAtLogin)
        try await waitUntil { fixture.model.screen.sample != nil }
        let window = VisibleDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: reduceMotion)), window: window)
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        deck.pointerButtons = { 0 }
        deck.restore()
        let commands = AppCommands(model: fixture.model, panel: deck.panel,
                                   open: { deck.open($0, statusItemFrame: nil, screen: NSScreen.main) }, openSettings: openSettings)
        return Deck(fixture: fixture, deck: deck, window: window, commands: commands)
    }

    @Test func everyOptionChangesWhatItNames() async throws {
        let status = Box(LaunchAtLoginState.Status.notRegistered)
        var settingsOpened = 0
        let it = try await deck(.cydeck, hud: true, launchAtLogin: .init(
            status: { await status.value }, setEnabled: { await status.set($0 ? .enabled : .notRegistered) },
            openSettings: { settingsOpened += 1 }))
        defer { it.tearDown() }
        let model = it.model
        func state() -> AppSettings { AppSettings(model: model, panel: it.deck.panel) }
        let start = state()

        it.perform(.surface(.hud))
        #expect(model.overlayOptions.surfaceLock == .hud && state().overlay.surfaceLock == .hud)
        it.perform(.style(.strip))
        #expect(model.overlayOptions.style == .strip && state().overlay.style == .strip)
        it.perform(.corner(.topLeft))
        #expect(model.overlayOptions.preset == .topLeft && model.overlayOptions.surfaceLock == .hud)
        it.perform(.metric(.gpu))
        #expect(state().menuBar == start.menuBar.toggling(.gpu))
        let initialCRT = model.crtEffectEnabled
        it.perform(.sound)
        #expect(state().soundEnabled != start.soundEnabled && model.crtEffectEnabled == initialCRT)
        it.perform(.sound)
        #expect(state().soundEnabled == start.soundEnabled && model.crtEffectEnabled == initialCRT)
        it.perform(.zoneLabels)
        #expect(state().zoneLabelsEnabled != start.zoneLabelsEnabled)
        let shield = try #require(ICEShieldLevel.allCases.first { $0 != start.iceShield })
        it.perform(.shield(shield))
        #expect(state().iceShield == shield)
        it.perform(.login)
        try await waitUntil { state().login.isEnabled && !state().login.busy }
        it.perform(.loginSettings)
        #expect(settingsOpened == 1)
        it.perform(.hud)
        #expect(!state().overlay.isEnabled)
    }

    /// The settings open in their own window, so the deck stays as it is.
    @Test(arguments: PanelAppearance.allCases) func settingsLeaveTheDeckAsItIs(_ appearance: PanelAppearance) async throws {
        var opened = 0
        let it = try await deck(appearance, openSettings: { opened += 1 })
        defer { it.tearDown() }
        it.perform(.settings)
        #expect(opened == 1 && it.deck.mode == .hidden)
    }

    /// An embedded panel keeps its process options in memory, so the test leaves the options of the installed app alone.
    @Test func theAlertOptionsChangeTheProcessScreen() throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "alerts", model: fixture.model, theme: Theme(),
                              embedded: .init(collapse: {}, unavailable: {}), confirm: { _, _ in })
        let commands = AppCommands(model: fixture.model, panel: panel, open: { _ in })
        func process() -> SwiftalProcessPanelState { AppSettings(model: fixture.model, panel: panel).process }
        for metric in OriginMetric.allCases {
            commands.perform(.originMetric(metric))
            #expect(process().metric == metric)
            let range = ThresholdStepper.range(metric)
            commands.perform(.originThreshold(range.upperBound * 10))
            #expect(process().threshold == range.upperBound)
            commands.perform(.originThreshold(range.lowerBound))
            #expect(process().threshold == range.lowerBound)
        }
        commands.perform(.closedPanelRecording)
        #expect(process().closedPanel)
        commands.perform(.originAlerts)
        #expect(process().alerts)

        // The way back restores the earlier screen, not the earlier alert metric.
        commands.perform(.originMetric(.cpu))
        panel.selectStratum(.processes)
        panel.jumpToAgent(.claudeCode)
        #expect(panel.breadcrumbs.map(\.stratum) == [.processes])
        commands.perform(.originMetric(.memory))
        panel.goBack()
        #expect(panel.stratum == .processes && process().metric == .memory)
    }

    /// The person removes the login item in System Settings while no panel is open.
    @Test func theLoginStateIsReadAgainWithoutAnOpenPanel() async throws {
        let status = Box(LaunchAtLoginState.Status.enabled)
        let it = try await deck(.cydeck, launchAtLogin: .init(status: { await status.value }, setEnabled: { _ in }, openSettings: {}))
        defer { it.tearDown() }
        try await waitUntil { it.model.screen.launchAtLogin.isEnabled }
        await status.set(.notRegistered)
        it.model.refreshLaunchAtLogin()
        try await waitUntil { !it.model.screen.launchAtLogin.isEnabled }
        #expect(it.deck.mode == .hidden)
    }

    @Test(arguments: [false, true], [false, true])
    func theDeckLandsWhereTheMenuSendsIt(hud: Bool, reduceMotion: Bool) async throws {
        let it = try await deck(.cydeck, hud: hud, reduceMotion: reduceMotion)
        defer { it.tearDown() }
        let deck = it.deck
        #expect(deck.mode == (hud ? .compact : .hidden))
        for stratum in [PanelStratum.agents, .processes, .system] {
            deck.dismiss()
            try await waitUntil {
                if deck.isFlightRunning { deck.completeFlight() }
                return deck.mode == (hud ? .compact : .hidden)
            }
            it.perform(.show(stratum))
            if deck.isFlightRunning { deck.completeFlight() }
            #expect(deck.mode == .expanded && deck.panel.stratum == stratum)
        }
        // The panel is open: the next command moves it.
        it.perform(.show(.agents))
        #expect(deck.mode == .expanded && deck.panel.stratum == .agents)
    }

    @Test(arguments: [false, true]) func aThemeOpensTheDeckOnTheNewTheme(hud: Bool) async throws {
        let it = try await deck(.cydeck, hud: hud)
        defer { it.tearDown() }
        let saved = it.model.overlayOptions
        it.perform(.theme(.dem))
        #expect(it.deck.mode == .expanded && it.deck.origin == .menuBar && it.deck.panel.appearance == .dem)
        #expect(it.window.frame.height == HistoryBoard.panelHeight)
        it.deck.dismiss()
        #expect(it.deck.mode == .hidden)
        it.perform(.theme(.cydeck))
        #expect(it.deck.mode == .expanded && it.deck.origin == (hud ? .hud : .menuBar) && it.deck.panel.appearance == .cydeck)
        #expect(it.model.overlayOptions == saved)
    }

    /// The panel folds by itself while the person is still in the menu, so a choice can arrive during the fold.
    @Test func aChoiceDuringTheFoldIsNotLost() async throws {
        let it = try await deck(.cydeck, hud: true, reduceMotion: false)
        defer { it.tearDown() }
        let deck = it.deck
        func unfold() { if deck.isFlightRunning { deck.completeFlight() } }
        for command in [AppCommand.show(.agents), .surface(.panel)] {
            it.perform(.open)
            unfold()
            try #require(deck.mode == .expanded)
            deck.collapse()
            try #require(deck.mode == .collapsing)
            it.perform(command)
            try await waitUntil {
                unfold()
                return deck.mode == .expanded
            }
            if case let .show(stratum) = command { #expect(deck.panel.stratum == stratum) }
        }
        #expect(it.model.overlayOptions.surfaceLock == .panel)
    }

    /// The pointer is still at the menu when the deck opens, so leaving it is not a reason to fold.
    @Test func theDeckWaitsForThePointerAfterAMenuCommand() async throws {
        let it = try await deck(.cydeck, hud: true)
        defer { it.tearDown() }
        let deck = it.deck, away = CGPoint(x: -8000, y: -8000)
        it.perform(.show(.processes))
        deck.handlePointerMoved(away)
        #expect(deck.mode == .expanded && !deck.isAutoCollapsePending)
        deck.handlePointerMoved(CGPoint(x: it.window.frame.midX, y: it.window.frame.midY))
        deck.handlePointerMoved(away)
        #expect(deck.isAutoCollapsePending)
        // A new command keeps the panel that was about to fold.
        it.perform(.show(.agents))
        #expect(!deck.isAutoCollapsePending)
    }
}
