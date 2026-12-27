import AppKit

/// Quick settings that both themes share. The menu names every screen and option in one order, whatever the panel
/// draws. An option that the present theme or HUD setting cannot use stays in its place, disabled, and says why.
@MainActor enum StatusMenu {
    static func items(_ state: AppSettings, target: AnyObject?, action: Selector) -> [NSMenuItem] {
        let builder = Builder(target: target, action: action)
        let themeReason = state.overlayReason
        let hudReason = themeReason ?? (state.overlay.isEnabled ? nil : L10n.text("menu.needsHUD"))
        var items = [
            builder.item(L10n.text("menu.open"), .open),
            .sectionHeader(title: L10n.text("menu.features")),
        ]
        items += PanelStratum.allCases.map { stratum in
            // The DEM board is its own system screen.
            builder.item(stratum.title, .show(stratum), reason: stratum == .system ? nil : themeReason)
        }
        items += [
            .sectionHeader(title: L10n.text("menu.view")),
            builder.choices(L10n.text("settings.panelTheme"), PanelAppearance.allCases, current: state.appearance,
                            title: \.title) { .theme($0) },
            builder.choices(L10n.text("settings.surfaceLock"), DeckSurfaceLock.allCases, current: state.overlay.surfaceLock,
                            title: \.title, reason: hudReason) { .surface($0) },
            builder.hud(state.overlay, themeReason: themeReason, reason: hudReason),
            builder.metrics(state.menuBar),
            .sectionHeader(title: L10n.text("settings.behavior")),
            builder.item(L10n.text("settings.sound"), .sound, on: state.soundEnabled),
            builder.item(L10n.text("settings.crt"), .crt, on: state.crtEffectEnabled),
            builder.choices(L10n.text("settings.ice"), ICEShieldLevel.allCases, current: state.iceShield,
                            title: \.title) { .shield($0) },
            builder.item(L10n.text("settings.login"), .login),
            builder.item(L10n.text("login.settings"), .loginSettings),
        ]
        show(state.login, in: items)
        items.append(builder.item(L10n.text("settings.zoneLabels"), .zoneLabels, on: state.zoneLabelsEnabled,
                                  reason: state.zoneLabelsReason, key: "d"))
        items.append(.sectionHeader(title: L10n.text("menu.alerts")))
        items.append(builder.item(L10n.text("alerts.toggle"), .originAlerts, on: state.process.alerts,
                                  note: state.process.alertMessage.map { L10n.text($0) } ?? state.alertCondition,
                                  enabled: !state.process.requesting))
        if state.process.offerSettings { items.append(builder.item(L10n.text("alerts.settings"), .alertSettings)) }
        return items
    }

    /// The person can change the login item in System Settings at any time, so an open menu takes a newer state too.
    static func show(_ login: LaunchAtLoginState, in items: [NSMenuItem]) {
        for item in items {
            switch item.representedObject as? AppCommand {
            case .login:
                item.state = login.isEnabled ? .on : .off
                item.subtitle = login.message
                item.isEnabled = !login.busy
            case .loginSettings: item.isHidden = !login.offerSettings
            default: break
            }
        }
    }

    private struct Builder {
        let target: AnyObject?
        let action: Selector

        @MainActor func item(_ title: String, _ command: AppCommand, on: Bool = false, note: String? = nil,
                             reason: String? = nil, enabled: Bool = true, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            item.representedObject = command
            item.state = on ? .on : .off
            item.subtitle = reason ?? note
            item.isEnabled = enabled && reason == nil
            return item
        }

        @MainActor func choices<Value: Equatable>(_ title: String, _ values: [Value], current: Value?,
                                                  title name: (Value) -> String, reason: String? = nil,
                                                  command: (Value) -> AppCommand) -> NSMenuItem {
            submenu(title, note: reason ?? current.map(name), enabled: reason == nil,
                    values.map { item(name($0), command($0), on: $0 == current) })
        }

        /// One row for the HUD keeps the menu short enough for a small display. Under DEM nothing in it can run, so the
        /// saved HUD options stay as CYDECK left them.
        @MainActor func hud(_ overlay: OverlayHUDOptions, themeReason: String?, reason: String?) -> NSMenuItem {
            let on = overlay.isEnabled && themeReason == nil, preset = overlay.preset
            let look = [overlay.style.label, preset?.label].compactMap { $0 }.joined(separator: " · ")
            let parent = submenu(L10n.text("settings.hud"), note: themeReason ?? (on ? look : nil), enabled: themeReason == nil,
                [item(L10n.text("settings.hud"), .hud, on: on, enabled: themeReason == nil),
                 .sectionHeader(title: L10n.text("settings.style"))]
                    + OverlayStyle.allCases.map { item($0.label, .style($0), on: $0 == overlay.style, reason: reason) }
                    + [.sectionHeader(title: L10n.text("settings.corner"))]
                    + OverlayCorner.allCases.map { item($0.label, .corner($0), on: $0 == preset, reason: reason) })
            parent.state = on ? .on : .off
            return parent
        }

        @MainActor func metrics(_ options: MenuBarOptions) -> NSMenuItem {
            submenu(L10n.text("menu.items"),
                    note: options.metrics.isEmpty ? L10n.text("menu.chip") : options.metrics.map(\.tag).joined(separator: " · "),
                    MenuBarMetric.allCases.map { item($0.tag, .metric($0), on: options.metrics.contains($0)) })
        }

        @MainActor private func submenu(_ title: String, note: String?, enabled: Bool = true, _ items: [NSMenuItem]) -> NSMenuItem {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            parent.subtitle = note
            parent.isEnabled = enabled
            let menu = NSMenu()
            menu.autoenablesItems = false
            items.forEach(menu.addItem)
            parent.submenu = menu
            return parent
        }
    }
}
