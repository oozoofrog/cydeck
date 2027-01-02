import Combine
import CydeckCore
import SwiftUI

/// What the settings window shows. It follows the app while the window is open and writes only through `AppCommands`.
@MainActor @Observable final class SettingsModel {
    private(set) var settings: AppSettings
    @ObservationIgnored private let commands: AppCommands
    @ObservationIgnored private let perform: (AppCommand) -> Void
    /// The settings that live outside `AppModel` and the panel.
    @ObservationIgnored private let complete: (inout AppSettings) -> Void
    @ObservationIgnored private var observers = Set<AnyCancellable>()
    @ObservationIgnored fileprivate(set) weak var window: NSWindow?

    init(commands: AppCommands, perform: ((AppCommand) -> Void)? = nil,
         complete: @escaping (inout AppSettings) -> Void = { _ in }) {
        self.commands = commands
        self.perform = perform ?? commands.perform
        self.complete = complete
        settings = AppSettings()
        refresh()
    }

    func send(_ command: AppCommand) {
        perform(command)
        refresh()
    }

    func refresh() {
        var next = AppSettings(model: commands.model, panel: commands.panel)
        complete(&next)
        if next != settings { settings = next }
    }

    /// The status menu, a shortcut or System Settings can change an option while the window is open.
    func opened() {
        refresh()
        commands.model.statusUpdates.sink { [weak self] in self?.refresh() }.store(in: &observers)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { @Sendable [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &observers)
        commands.panel.processController.observe { [weak self] in self?.refresh() }.store(in: &observers)
        commands.model.refreshLaunchAtLogin()
    }

    func closed() {
        observers.removeAll()
        Self.giveBackKeyboard()
    }

    /// Without this, Cydeck stays the active app with no window, and the person must click before typing again.
    /// Cydeck owns no menu bar, so the owner is still the app that was in use before.
    private static func giveBackKeyboard() {
        guard NSApp.isActive, let owner = NSWorkspace.shared.menuBarOwningApplication, owner != .current else { return }
        NSApp.yieldActivation(to: owner)
        owner.activate()
    }
}

enum SettingsPane: String, CaseIterable {
    case general, overlay, effects, alerts

    var title: String {
        switch self {
        case .general: L10n.text("settings.general")
        case .overlay: L10n.text("settings.hud")
        case .effects: L10n.text("settings.effects")
        case .alerts: L10n.text("menu.alerts")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .overlay: "macwindow.on.rectangle"
        case .effects: "sparkles.tv"
        case .alerts: "bell.badge"
        }
    }
}

/// Opens the settings through the system's own settings scene, so macOS owns the title, the toolbar and the buttons.
@MainActor final class SettingsWindow {
    private let scene: NSHostingSceneRepresentation<Settings<SettingsView>>
    private let model: SettingsModel

    init(_ model: SettingsModel) {
        self.model = model
        scene = NSHostingSceneRepresentation { Settings { SettingsView(model: model) } }
        NSApp.addSceneRepresentation(scene)
    }

    /// The deck floats above other windows, so the window opens beside `deck`, the places that the open deck can take.
    func show(beside deck: [CGRect]) {
        // Another app is active when the choice comes from the status menu. macOS 27 refuses `activate()` there, so the
        // window would open without the keyboard.
        NSApp.activate(ignoringOtherApps: true)
        if NSApp.mainMenu == nil { NSApp.mainMenu = Self.keys() }
        scene.environment.openSettings()
        guard let window = model.window, let visible = window.screen?.visibleFrame else { return }
        window.setFrameOrigin(Self.origin(of: window.frame, beside: deck, in: visible))
    }

    /// Moves only a window that the deck would cover. Without room beside every place, the first places count.
    static func origin(of frame: CGRect, beside deck: [CGRect], in visible: CGRect) -> CGPoint {
        let gap: CGFloat = 12
        for count in stride(from: deck.count, to: 0, by: -1) {
            let places = deck.prefix(count)
            let free = ([frame.minX] + places.flatMap { [$0.maxX + gap, $0.minX - gap - frame.width] }).first { x in
                let moved = CGRect(x: x, y: frame.minY, width: frame.width, height: frame.height)
                return (x == frame.minX || (x >= visible.minX && moved.maxX <= visible.maxX))
                    && !places.contains { $0.intersects(moved) }
            }
            if let free { return CGPoint(x: free, y: frame.minY) }
        }
        return frame.origin
    }

    /// macOS shows no menu bar for an app without a Dock icon, but it still takes the standard keys from this menu.
    static func keys() -> NSMenu {
        let main = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        for (key, action) in [("w", #selector(NSWindow.performClose)), ("z", Selector(("undo:"))), ("Z", Selector(("redo:"))),
                              ("x", #selector(NSText.cut)), ("c", #selector(NSText.copy(_:))), ("v", #selector(NSText.paste)),
                              ("a", #selector(NSText.selectAll))] {
            menu.addItem(withTitle: key, action: action, keyEquivalent: key)
        }
        item.submenu = menu
        main.addItem(item)
        return main
    }
}

/// The standard macOS settings window that both themes share (ADR 0016). It is the only SwiftUI screen of the app.
struct SettingsView: View {
    let model: SettingsModel
    @AppStorage("settingsPane") private var pane = SettingsPane.general

    var body: some View {
        TabView(selection: $pane) {
            ForEach(SettingsPane.allCases, id: \.self) { pane in
                Tab(pane.title, systemImage: pane.symbol, value: pane) { SettingsPaneView(pane: pane, model: model) }
            }
        }
        .disabled(model.settings.updating)
        .background(WindowReader { model.window = $0 })
        .onAppear(perform: model.opened)
        .onDisappear(perform: model.closed)
    }
}

private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    final class Reader: NSView {
        var found: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() { if let window { found?(window) } }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.found = found
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}

/// One pane. An option that the present theme or HUD setting cannot use stays in its place, disabled, and says why.
struct SettingsPaneView: View {
    let pane: SettingsPane
    let model: SettingsModel
    @State private var newRuleMetric: LoadAlertMetric?
    /// What was typed for `newRuleMetric`. Nil stands for the default of the metric that the picker shows.
    @State private var newRuleThreshold: String?
    private var settings: AppSettings { model.settings }

    var body: some View {
        Form {
            switch pane {
            case .general: general
            case .overlay: overlay
            case .effects: effects
            case .alerts: alerts
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - General

    @ViewBuilder private var general: some View {
        Section {
            choices("settings.panelTheme", PanelAppearance.allCases, settings.appearance, title: \.title) { .theme($0) }
            LabeledContent(L10n.text("menu.items")) {
                HStack(spacing: 10) {
                    ForEach(MenuBarMetric.allCases, id: \.self) { metric in
                        Toggle(metric.tag, isOn: binding(settings.menuBar.metrics.contains(metric), .metric(metric)))
                            .accessibilityIdentifier("settings.metric." + metric.rawValue)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        Section {
            toggle("settings.login", settings.login.isEnabled, .login, note: L10n.text("login.help"))
                .disabled(settings.login.busy)
            if let message = settings.login.message { warning(message) }
            if settings.login.offerSettings { button("login.settings", .loginSettings) }
        }
        Section {
            toggle("update.autoCheck", settings.automaticUpdates, .automaticUpdates)
            HStack(spacing: 12) {
                button("update.check", .checkForUpdates)
                button("update.releaseNotes", .openReleaseNotes)
            }
        }
    }

    // MARK: - Overlay HUD

    @ViewBuilder private var overlay: some View {
        let on = settings.overlay.isEnabled && settings.appearance.allowsHUD
        Section {
            toggle("settings.hud", on, .hud, note: settings.overlayReason).disabled(settings.overlayReason != nil)
        }
        Section {
            choices("settings.surfaceLock", DeckSurfaceLock.allCases, settings.overlay.surfaceLock, title: \.title,
                    note: L10n.text("settings.surfaceLockHelp")) { .surface($0) }
            choices("settings.style", OverlayStyle.allCases, settings.overlay.style, title: \.label) { .style($0) }
            Picker(L10n.text("settings.corner"), selection: Binding<OverlayCorner?>(
                get: { settings.overlay.preset }, set: { corner in corner.map { model.send(.corner($0)) } })) {
                // The person dragged the HUD away from the corners.
                if settings.overlay.preset == nil { Text(L10n.text("corner.custom")).tag(OverlayCorner?.none) }
                ForEach(OverlayCorner.allCases, id: \.self) { Text($0.label).tag(OverlayCorner?.some($0)) }
            }
            .accessibilityIdentifier("settings.corner")
        } footer: {
            if !on, settings.overlayReason == nil { Text(L10n.text("menu.needsHUD")) }
        }
        .disabled(!on)
    }

    // MARK: - Effects

    @ViewBuilder private var effects: some View {
        Section {
            toggle("settings.sound", settings.soundEnabled, .sound)
            choices("settings.ice", ICEShieldLevel.allCases, settings.iceShield, title: \.title,
                    note: L10n.text("settings.iceHelp")) { .shield($0) }
        }
        Section {
            toggle("settings.zoneLabels", settings.zoneLabelsEnabled, .zoneLabels,
                   note: settings.zoneLabelsReason)
                .disabled(settings.zoneLabelsReason != nil)
        }
    }

    // MARK: - Alerts

    @ViewBuilder private var alerts: some View {
        let process = settings.process, metric = process.metric
        Section {
            toggle("review.switch", settings.resourceAlerts, .resourceAlerts, note: L10n.text("review.checks"))
            if settings.resourceAlerts, !settings.notificationsAllowed {
                warning(L10n.text("alerts.notAllowed"))
                button("alerts.settings", .alertSettings)
            }
            // The resource alerts need the records, so they keep the recording on.
            toggle("orphan.record", process.closedPanel || settings.resourceAlerts, .closedPanelRecording)
                .disabled(settings.resourceAlerts)
        } footer: {
            Text(L10n.text("alerts.resourceFooter"))
        }
        Section {
            toggle("alerts.toggle", process.alerts, .originAlerts, note: settings.alertCondition).disabled(process.requesting)
            if let message = process.alertMessage { warning(L10n.text(message)) }
            if process.offerSettings { button("alerts.settings", .alertSettings) }
            choices("alerts.metric", OriginMetric.allCases, metric, title: \.label,
                    note: L10n.text("alerts.metricHelp")) { .originMetric($0) }
            LabeledContent(L10n.text("alerts.threshold", metric.label)) {
                let threshold = Binding(get: { process.threshold }, set: { model.send(.originThreshold($0)) })
                TextField(L10n.text("alerts.threshold", metric.label), value: threshold,
                          format: .number.precision(.fractionLength(0)).grouping(.never))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .accessibilityIdentifier("settings.threshold")
                Text(metric.thresholdUnit)
                Stepper(L10n.text("alerts.threshold", metric.label), value: threshold,
                        in: ThresholdStepper.range(metric), step: ThresholdStepper.step(metric))
                    .labelsHidden()
            }
        } footer: {
            Text(L10n.text("alerts.thresholdFooter"))
        }
        let configuredMetrics = Set(settings.loadAlertRules.map(\.metric))
        let availableMetrics = LoadAlertMetric.allCases.filter { !configuredMetrics.contains($0) }
        Section {
            if settings.loadAlertRules.isEmpty {
                Text(L10n.text(settings.loadAlertRulesUnreadable ? "alerts.loadRulesUnreadable" : "alerts.loadRulesEmpty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(settings.loadAlertRules) { rule in
                    HStack(spacing: 8) {
                        Toggle(isOn: binding(rule.enabled, .toggleLoadAlert(rule.metric))) {
                            Text("\(rule.metric.rawValue.uppercased()) ≥ \(Self.formatThreshold(rule.threshold)) \(rule.unit)")
                            if let by = rule.updatedBy, !by.isEmpty {
                                Text(by).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("settings.loadAlert." + rule.metric.rawValue)
                        Button(L10n.text("alerts.loadRulesRemove")) {
                            model.send(.removeLoadAlert(rule.metric))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.loadAlert.remove." + rule.metric.rawValue)
                    }
                }
            }
            if let fallback = availableMetrics.first, !settings.loadAlertRulesUnreadable {
                let activeMetric = newRuleMetric.flatMap { availableMetrics.contains($0) ? $0 : nil } ?? fallback
                // A rule from a session can take the metric away while a value is typed.
                let typed = (activeMetric == newRuleMetric ? newRuleThreshold : nil) ?? Self.formatThreshold(activeMetric.defaultThreshold)
                let threshold = Self.newThreshold(typed, activeMetric), range = activeMetric.range
                HStack(spacing: 8) {
                    Picker(L10n.text("alerts.metric"), selection: Binding(
                        get: { activeMetric },
                        set: { picked in
                            newRuleMetric = picked
                            newRuleThreshold = nil
                        }
                    )) {
                        ForEach(availableMetrics, id: \.self) { m in
                            Text(m.rawValue.uppercased()).tag(m)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    .accessibilityIdentifier("settings.loadAlert.addMetric")
                    // Text and not a number: a number would reach the state only at Return, and the button would add another value.
                    TextField(L10n.text("alerts.metric"), text: Binding(get: { typed }, set: { newRuleMetric = activeMetric; newRuleThreshold = $0 }))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                        .accessibilityIdentifier("settings.loadAlert.addThreshold")
                    Text(verbatim: "\(activeMetric.unit) (\(Self.formatThreshold(range.lowerBound))–\(Self.formatThreshold(range.upperBound)))")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button(L10n.text("alerts.loadRulesAdd")) {
                        guard let threshold else { return }
                        model.send(.addLoadAlert(activeMetric, threshold))
                        newRuleMetric = nil
                        newRuleThreshold = nil
                    }
                    .disabled(threshold == nil)
                    .accessibilityIdentifier("settings.loadAlert.add")
                }
            }
        } header: {
            Text(L10n.text("alerts.loadRulesTitle"))
        } footer: {
            if !settings.loadAlertRules.isEmpty {
                Text(L10n.text("alerts.loadRulesHelp"))
            }
        }
    }

    /// A whole number in the range of the metric. Anything else adds no rule, because it would watch something else than typed.
    static func newThreshold(_ text: String, _ metric: LoadAlertMetric) -> Double? {
        Int(text.trimmingCharacters(in: .whitespaces)).map(Double.init).flatMap { metric.range.contains($0) ? $0 : nil }
    }

    private static func formatThreshold(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - Rows

    private func binding(_ value: Bool, _ command: AppCommand) -> Binding<Bool> {
        Binding(get: { value }, set: { if $0 != value { model.send(command) } })
    }

    private func toggle(_ key: String, _ value: Bool, _ command: AppCommand, note: String? = nil) -> some View {
        Toggle(isOn: binding(value, command)) {
            Text(L10n.text(key))
            if let note { Text(note) }
        }
        .accessibilityIdentifier(key)
    }

    private func choices<Value: Hashable>(_ key: String, _ values: [Value], _ current: Value, title: @escaping (Value) -> String,
                                          note: String? = nil, command: @escaping (Value) -> AppCommand) -> some View {
        Picker(selection: Binding(get: { current }, set: { if $0 != current { model.send(command($0)) } })) {
            ForEach(values, id: \.self) { Text(title($0)).tag($0) }
        } label: {
            Text(L10n.text(key))
            if let note { Text(note) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier(key)
    }

    private func button(_ key: String, _ command: AppCommand) -> some View {
        Button(L10n.text(key)) { model.send(command) }.accessibilityIdentifier(key)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.secondary)
    }
}
