# ADR 0016 · One standard macOS settings window for both themes

Status: Accepted on 26 December 2026
Amends: [ADR 0014](0014-swiftal-pure-metal-and-gpu-motion.md), decision 1

## Context

The app had three settings screens inside the panel: one for CYDECK, one for Low Power Mode and one, named `CFG`, for Deus Ex Machina. Each drew its own switches, and an option could be in one and missing in another. The `CFG` screen no longer matched the board of the Deus Ex theme, which is an instrument without controls. The owner had to choose between a settings screen in the style of each theme and one that follows the Human Interface Guidelines.

## Decision

1. **Both themes share one standard settings window.** The three screens inside the panel are removed. `⌘,`, the gear of the panel and **Settings** in the status menu open the window.
2. **The window is the SwiftUI `Settings` scene,** added to the AppKit app with `NSHostingSceneRepresentation` (macOS 26). macOS owns the title, the toolbar with the panes and the window buttons. This is the only SwiftUI screen of the app. The panel, the HUD and the morph stay pure Swiftal (ADR 0014).
3. **The status menu and the window show the same settings value and send the same commands.** `AppSettings` is the value, `AppCommand` is one choice, and `AppCommands.perform` is the only place that carries it out.
4. **An option that cannot be used stays visible.** It is disabled and says why, for example that the HUD needs the CYDECK theme.
5. **A choice in the window does not take the keyboard away from it.** A theme choice shows the deck, but the deck does not become the key window.
6. **The window opens beside the deck.** The deck floats above normal windows. The window avoids each place where the deck can open, at the height of the taller theme, so a theme choice does not cover the choices.
7. **The window takes the keyboard when it opens and gives it back when it closes.** The status menu can be used while another app is active. There macOS 27.3 refused `NSApp.activate()` in all four forms that we tried, so the window uses `activate(ignoringOtherApps: true)`. The SDK marks this call "to be deprecated". Check it again with each macOS version. When the window closes, the app that owns the menu bar becomes active again.
8. **The app has a main menu that nobody sees.** Cydeck has no Dock icon, so macOS shows no menu bar for it. The menu holds only the standard keys (`⌘W`, undo, redo and the clipboard keys), because a settings window gets them from the main menu. The deck handles its own keys first.

## Consequences

- A new option needs an `AppCommand`, a menu item in `StatusMenu` and a row in `SettingsWindow`. It needs no drawing code for a theme.
- The names of the panes and the options must fit in all 11 languages. `SettingsWindowTests` lays out every pane in each language and theme.
- The motion file keeps the number 7 of the old settings screen free, because an older version can still write it.
- Do not use this window as a reason to add SwiftUI to the panel or the HUD.
