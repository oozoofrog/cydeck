import CydeckCore

/// The app settings as a plain value. The status menu and the settings window both show it.
struct AppSettings: Equatable {
    var appearance = PanelAppearance.cydeck
    var menuBar = MenuBarOptions()
    var overlay = OverlayHUDOptions()
    var soundEnabled = true
    var iceShield = ICEShieldLevel.standard
    var zoneLabelsEnabled = false
    var login = LaunchAtLoginState()
    var process = SwiftalProcessPanelState()
    var resourceAlerts = false
    /// False after a check found that macOS shows no Cydeck notification.
    var notificationsAllowed = true
    var automaticUpdates = true
    /// A running update owns all input. A theme change now would take the update screen away.
    var updating = false
    /// Shared 6-axis load alert rules (`load-alerts.json`) configured by MCP agents, CLI, or CydeckMenu.
    var loadAlertRules: [LoadAlertRule] = []
    /// The rules file is there and cannot be read. No rule can be changed then.
    var loadAlertRulesUnreadable = false
}

extension AppSettings {
    @MainActor init(model: AppModel, panel: PanelHost) {
        self.init(appearance: panel.chosenAppearance, menuBar: model.menuBarOptions, overlay: model.overlayOptions,
                  soundEnabled: model.soundEnabled, iceShield: model.iceShield,
                  zoneLabelsEnabled: model.debugZoneLabelsEnabled, login: model.screen.launchAtLogin,
                  process: panel.processController.state.peek())
    }

    /// Why this theme cannot use the HUD. `nil` when it can.
    var overlayReason: String? {
        appearance.allowsHUD ? nil : L10n.text("menu.themeOnly", PanelAppearance.cydeck.title)
    }

    /// Why this theme shows no zone labels. `nil` when it can.
    var zoneLabelsReason: String? {
        appearance == .dem ? nil : L10n.text("menu.themeOnly", PanelAppearance.dem.title)
    }

    /// When an origin alert goes out: `CPU ≥ 85 %`.
    var alertCondition: String {
        "\(process.metric.label) ≥ \(ThresholdStepper.readout(process.threshold)) \(process.metric.thresholdUnit)"
    }
}

/// One choice of the person, from the status menu or the settings window.
enum AppCommand: Equatable {
    case open, settings
    case show(PanelStratum)
    case theme(PanelAppearance)
    case surface(DeckSurfaceLock)
    case hud
    case style(OverlayStyle)
    case corner(OverlayCorner)
    case metric(MenuBarMetric)
    case sound, zoneLabels
    case shield(ICEShieldLevel)
    case login, loginSettings
    case originAlerts, alertSettings
    case originMetric(OriginMetric)
    case originThreshold(Double)
    case closedPanelRecording
    case resourceAlerts, automaticUpdates, checkForUpdates, openReleaseNotes
    case toggleLoadAlert(LoadAlertMetric)
    case removeLoadAlert(LoadAlertMetric)
    case addLoadAlert(LoadAlertMetric, Double)
}

/// The one place that carries out an `AppCommand`.
@MainActor struct AppCommands {
    let model: AppModel
    let panel: PanelHost
    /// Shows the deck, at a stratum or where it opens by itself.
    let open: (PanelStratum?) -> Void
    var openSettings: () -> Void = {}
    var toggleResourceAlerts: () -> Void = {}
    var toggleAutomaticUpdates: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var openReleaseNotes: () -> Void = {}
    var toggleLoadAlert: (LoadAlertMetric) -> Void = { _ in }
    var removeLoadAlert: (LoadAlertMetric) -> Void = { _ in }
    var addLoadAlert: (LoadAlertMetric, Double) -> Void = { _, _ in }

    func perform(_ command: AppCommand) {
        var overlay = model.overlayOptions
        switch command {
        case .open: open(nil)
        case .settings: openSettings()
        case let .show(stratum): open(stratum)
        case let .theme(appearance):
            // The deck opens on the new theme, so the choice is visible also when only the HUD or nothing was there.
            panel.chooseAppearance(appearance)
            open(nil)
        case let .surface(lock):
            overlay.surfaceLock = lock
            model.setOverlayOptions(overlay)
        case .hud:
            overlay.isEnabled.toggle()
            model.setOverlayOptions(overlay)
        case let .style(style):
            overlay.style = style
            model.setOverlayOptions(overlay)
        case let .corner(corner): model.setOverlayOptions(overlay.pinned(to: corner))
        case let .metric(metric): model.setMenuBarOptions(model.menuBarOptions.toggling(metric))
        case .sound: model.setSoundEnabled(!model.soundEnabled)
        case .zoneLabels: model.setDebugZoneLabelsEnabled(!model.debugZoneLabelsEnabled)
        case let .shield(level): model.setICEShield(level)
        case .login: model.setLaunchAtLogin(!model.screen.launchAtLogin.isEnabled)
        case .loginSettings: model.openLoginItemsSettings()
        case .originAlerts: panel.processController.toggleAlerts()
        case .alertSettings: OriginAlertRule.openSettings()
        case let .originMetric(metric): panel.chooseOriginMetric(metric)
        case let .originThreshold(value):
            panel.processController.update { $0.thresholds[$0.metric] = ThresholdStepper.clamp(value, $0.metric) }
        case .closedPanelRecording: panel.processController.update { $0.closedPanel.toggle() }
        case .resourceAlerts: toggleResourceAlerts()
        case .automaticUpdates: toggleAutomaticUpdates()
        case .checkForUpdates: checkForUpdates()
        case .openReleaseNotes: openReleaseNotes()
        case let .toggleLoadAlert(metric): toggleLoadAlert(metric)
        case let .removeLoadAlert(metric): removeLoadAlert(metric)
        case let .addLoadAlert(metric, threshold): addLoadAlert(metric, threshold)
        }
    }
}
