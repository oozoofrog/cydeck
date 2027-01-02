import AppKit
import CydeckCore
import SwiftUI
import Testing
@testable import CydeckMenu

@MainActor
struct SettingsWindowTests {
    private func model(_ panel: PanelHost, _ fixture: ThemeHostFixture,
                       complete: @escaping (inout AppSettings) -> Void = { _ in }) -> SettingsModel {
        SettingsModel(commands: AppCommands(model: fixture.model, panel: panel, open: { _ in }), complete: complete)
    }

    private func panel(_ fixture: ThemeHostFixture) -> PanelHost {
        PanelHost(id: "settings", model: fixture.model, theme: Theme(), embedded: .init(collapse: {}, unavailable: {}),
                  confirm: { _, _ in })
    }

    /// The window shows a change that the status menu or a shortcut made, but only while it is open.
    @Test func theOpenWindowFollowsTheApp() async throws {
        let fixture = try ThemeHostFixture(.cydeck, hud: true)
        defer { fixture.tearDown() }
        let app = fixture.model, settings = model(panel(fixture), fixture)
        settings.opened()
        app.setOverlayOptions(OverlayHUDOptions(isEnabled: false, style: .strip))
        #expect(!settings.settings.overlay.isEnabled && settings.settings.overlay.style == .strip)
        app.setSoundEnabled(!app.soundEnabled)
        try await waitUntil { settings.settings.soundEnabled == app.soundEnabled }
        settings.closed()
        let last = settings.settings
        app.setICEShield(try #require(ICEShieldLevel.allCases.first { $0 != app.iceShield }))
        #expect(settings.settings == last)
        settings.opened()
        #expect(settings.settings.iceShield == app.iceShield)
        settings.closed()
    }

    /// A theme choice shows the deck. The settings window must not lose the keyboard to it.
    @Test(arguments: [false, true], [false, true])
    func aChoiceInTheWindowDoesNotGiveTheKeyboardToTheDeck(hud: Bool, reduceMotion: Bool) async throws {
        final class Deck: CydeckDeckPanel {
            var tookKey = 0
            override var occlusionState: NSWindow.OcclusionState { .visible }
            override func makeKeyAndOrderFront(_ sender: Any?) { tookKey += 1; super.makeKeyAndOrderFront(sender) }
        }
        let fixture = try ThemeHostFixture(.dem, hud: hud)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let window = Deck()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: reduceMotion)), window: window)
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { deck.hide(); window.orderOut(nil) }
        deck.restore()
        let commands = AppCommands(model: fixture.model, panel: deck.panel,
                                   open: { deck.open($0, statusItemFrame: nil, screen: NSScreen.main) })
        let settings = SettingsModel(commands: commands, perform: { command in deck.withoutKey { commands.perform(command) } })
        settings.send(.theme(.cydeck))
        if deck.isFlightRunning { deck.completeFlight() }
        #expect(deck.mode == .expanded && deck.panel.appearance == .cydeck && settings.settings.appearance == .cydeck)
        #expect(window.tookKey == 0)
        // A choice from the menu gives the keyboard to the deck, also when the deck is already open.
        commands.perform(.show(.processes))
        #expect(deck.mode == .expanded && window.tookKey == 1)
        deck.dismiss()
        try await waitUntil {
            if deck.isFlightRunning { deck.completeFlight() }
            return deck.mode == (hud ? .compact : .hidden)
        }
        commands.perform(.open)
        if deck.isFlightRunning { deck.completeFlight() }
        #expect(deck.mode == .expanded && window.tookKey == 2)
    }

    /// The deck floats above the settings window, so a theme choice must not cover the choices.
    @Test func theWindowOpensBesideTheDeck() async throws {
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1050), window = CGRect(x: 710, y: 370, width: 500, height: 360)
        func origin(_ deck: CGRect..., in area: CGRect? = nil) -> CGPoint {
            SettingsWindow.origin(of: window, beside: deck, in: area ?? visible)
        }
        let size = CGSize(width: S.panelWidth, height: S.panelHeight)
        #expect(origin(CGRect(origin: CGPoint(x: 1540, y: 0), size: size)) == window.origin, "nothing covers it")
        #expect(origin(CGRect(origin: CGPoint(x: 668, y: 360), size: size)).x == 668 + size.width + 12)
        #expect(origin(CGRect(origin: CGPoint(x: 1200, y: 360), size: size)).x == 1200 - 12 - window.width)
        // The HUD opens the deck at the right edge, and a change to DEM and back opens it under the status item.
        let hud = CGRect(origin: CGPoint(x: 1546, y: 340), size: size), menuBar = CGRect(origin: CGPoint(x: 667, y: 360), size: size)
        let between = CGRect(origin: origin(hud, menuBar), size: window.size)
        #expect(visible.contains(between) && !between.intersects(hud) && !between.intersects(menuBar))
        let close = CGRect(origin: CGPoint(x: 1200, y: 340), size: size)
        #expect(origin(close, menuBar).x == menuBar.minX - 12 - window.width, "no room between the two places")
        let half = CGRect(x: 600, y: 0, width: 960, height: 1050)
        #expect(origin(close, menuBar, in: half).x == 1200 - 12 - window.width, "room beside the first place only")
        let narrow = CGRect(x: 600, y: 0, width: 700, height: 1050)
        #expect(origin(CGRect(origin: CGPoint(x: 700, y: 360), size: size), in: narrow) == window.origin, "no room")

        // The open DEM board counts with the height of CYDECK, which it takes after a theme choice.
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let deckWindow = CydeckDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), window: deckWindow)
        defer { deck.hide(); deckWindow.orderOut(nil) }
        let hidden = deck.openAreas
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        let open = deck.openAreas
        deck.panel.chooseAppearance(.cydeck)
        #expect(hidden == [deckWindow.frame] && open == [deckWindow.frame, deckWindow.frame])
    }

    /// Every pane in every language: no segment is cut, and nothing is wider than the window.
    /// `CYDECK_SETTINGS_SHOTS` names a directory for pictures of the panes.
    @Test(arguments: L10n.Language.allCases) func everyPaneFits(_ language: L10n.Language) throws {
        try L10n.withLocale(language.rawValue) {
            for appearance in PanelAppearance.allCases {
                let fixture = try ThemeHostFixture(appearance, hud: true)
                defer { fixture.tearDown() }
                let settings = model(panel(fixture), fixture) {
                    $0.resourceAlerts = true
                    $0.notificationsAllowed = false
                    $0.login = .refreshed(from: .requiresApproval)
                    $0.process.alertMessage = "alerts.allow"
                    $0.process.offerSettings = true
                }
                for pane in SettingsPane.allCases {
                    let label = "\(language) \(appearance) \(pane)"
                    let view = NSHostingView(rootView: SettingsPaneView(pane: pane, model: settings))
                    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.contentView = view
                    window.setContentSize(view.fittingSize)
                    view.layoutSubtreeIfNeeded()
                    #expect(view.fittingSize.width == 500 && view.fittingSize.height > 100, "\(label) \(view.fittingSize)")
                    let controls = descendants(view)
                    let segments = controls.compactMap { $0 as? NSSegmentedControl }
                    #expect(segments.count == [.general: 1, .overlay: 2, .effects: 1, .alerts: 1][pane], "\(label)")
                    for control in controls.compactMap({ $0 as? NSControl }) where !(control is NSTextField) {
                        #expect(control.frame.width >= control.intrinsicContentSize.width - 0.5,
                                "\(label): \(type(of: control)) needs \(control.intrinsicContentSize.width) of \(control.frame.width)")
                        let frame = control.convert(control.bounds, to: view)
                        #expect(frame.minX >= 0 && frame.maxX <= 500, "\(label) \(frame)")
                    }
                    if pane == .effects {
                        #expect(!controls.contains { $0.accessibilityIdentifier() == "settings.crt" }, "\(label) must not show CRT toggle")
                    }
                    if let directory = ProcessInfo.processInfo.environment["CYDECK_SETTINGS_SHOTS"] {
                        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                        let png = try #require(bitmap.representation(using: .png, properties: [:]))
                        let name = "\(language.rawValue)-\(appearance.rawValue)-\(pane.rawValue).png"
                        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
                    }
                }
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    /// Populated 6-axis load alert rules render cleanly inside the 500pt Alerts pane across all 11 languages.
    @Test(arguments: L10n.Language.allCases) func loadAlertRulesFitInAlertsPane(_ language: L10n.Language) throws {
        try L10n.withLocale(language.rawValue) {
            let fixture = try ThemeHostFixture(.cydeck, hud: true)
            defer { fixture.tearDown() }
            let settings = model(panel(fixture), fixture) {
                $0.loadAlertRules = [
                    LoadAlertRule(metric: .gpu, threshold: 85, enabled: true, updatedBy: "claude-code"),
                    LoadAlertRule(metric: .power, threshold: 25, enabled: false, updatedBy: "Settings"),
                ]
            }
            let view = NSHostingView(rootView: SettingsPaneView(pane: .alerts, model: settings))
            let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            #expect(view.fittingSize.width == 500 && view.fittingSize.height > 100)
            for control in descendants(view).compactMap({ $0 as? NSControl }) where !(control is NSTextField) {
                #expect(control.frame.width >= control.intrinsicContentSize.width - 0.5)
                let frame = control.convert(control.bounds, to: view)
                #expect(frame.minX >= 0 && frame.maxX <= 500)
            }
        }
    }

    /// The row starts at the default of the metric that it shows, and is away while the rules file cannot be read.
    @Test func theNewRuleStartsAtTheDefaultOfItsMetric() throws {
        let fixture = try ThemeHostFixture(.cydeck, hud: true)
        defer { fixture.tearDown() }
        func fields(_ change: @escaping (inout AppSettings) -> Void) -> [String] {
            let view = NSHostingView(rootView: SettingsPaneView(pane: .alerts, model: model(panel(fixture), fixture, complete: change)))
            let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            // The first field is the threshold of the open panel.
            return descendants(view).compactMap { ($0 as? NSTextField).flatMap { $0.isEditable ? $0.stringValue : nil } }.dropFirst().map { $0 }
        }
        #expect(fields { _ in } == ["85"])
        #expect(fields { $0.loadAlertRules = [LoadAlertRule(metric: .cpu, threshold: 85), LoadAlertRule(metric: .gpu, threshold: 85)] } == ["1024"])
        #expect(fields { $0.loadAlertRulesUnreadable = true }.isEmpty)
    }

    /// A value that cannot be watched adds no rule instead of another one.
    @Test func onlyAValueInTheRangeAddsARule() {
        for metric in LoadAlertMetric.allCases {
            let low = Int(metric.range.lowerBound), high = Int(metric.range.upperBound)
            #expect(SettingsPaneView.newThreshold("\(low)", metric) == metric.range.lowerBound && SettingsPaneView.newThreshold(" \(high) ", metric) == metric.range.upperBound)
            for text in ["\(low - 1)", "\(high + 1)", "", "1,5", "x"] { #expect(SettingsPaneView.newThreshold(text, metric) == nil, "\(metric) \(text)") }
        }
    }

    /// The app has no main menu of its own, so the settings window gets the standard keys from this one.
    @Test func theStandardKeysReachTheWindow() throws {
        let items = try #require(SettingsWindow.keys().items.first?.submenu).items
        #expect(items.map(\.keyEquivalent) == ["w", "z", "Z", "x", "c", "v", "a"])
        #expect(items.first?.action == #selector(NSWindow.performClose) && items.allSatisfy { $0.target == nil })
    }

    /// An older version stored other choices or none. The window then opens on the first pane.
    @Test func thePanesKeepTheirStoredNames() {
        #expect(SettingsPane.allCases.map(\.rawValue) == ["general", "overlay", "effects", "alerts"])
        #expect(Set(SettingsPane.allCases.map(\.symbol)).allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }
}
