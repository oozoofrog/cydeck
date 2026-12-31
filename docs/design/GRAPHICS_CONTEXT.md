# Cydeck Graphics & Visual Architecture Context

This document preserves Cydeck's graphics architecture, visual language, shared-element morphing, app icon system, and verification gates so any coding agent can extend UI/graphics without regressing performance or visual consistency.

- **Machine-readable tokens**: `docs/design/tokens.json` (mirrored from `CydeckMenu/Theme.swift`)
- **Authoritative ADR**: `docs/adr/0014-swiftal-pure-metal-and-gpu-motion.md` (supersedes ADR 0002 & ADR 0003)
- **Deus Ex theme**: `docs/design/DEUS_EX_MACHINA.md` (baroque form, automata behaviour, mechanical engineering, steampunk material: how to choose and judge a part), `docs/design/DEUS_EX_BOARD.md` (parts, states, layers, cost), and section 3, "Deus Ex design constraints". `docs/design/archive/deus-ex/` describes art that was removed on 2026-12-23. Do not implement from it.
- **Low-Load Visual Language v1.1**: `docs/design/LOW_LOAD_VISUAL_LANGUAGE.md`. Fans and gears slow down as load falls. A suspended host uses `.onDemand`. By default the expanded CYDECK panel uses `.capped(30)` at rest and `.capped(60)` only during a `CRTTransition` or `ThemeShift`. The compact HUD uses `.capped(60)` and deck flight uses `.capped(120)`. Deus Ex uses `.capped(30)` when calm and `.capped(60)` when busy, shifting or moving parts, figures or the camera (`HistoryCadence`). `LoadPace` maps the strain score to a drive pace (level 0…8, 0.3×…1×) that re-times the gear trains and the steam, pin and contact flows of the Deus Ex board; fans follow measured RPM. Run `LowLoadVisualLanguageTests` with the graphics suite.

---

## 1. Non-Negotiable Graphics Invariants

1. **Pure Swiftal 0.27.1 Metal UI**: Both the Main Panel (menu bar dropdown & standalone window) and the X-Ray Overlay HUD render inside `SwiftalHostView` backed by the single shared `SwiftalMetalContext.shared()`. Do not reintroduce SwiftUI panels, `NSHostingController` panel shells, or per-widget offscreen image caches (`PanelHost.ensureSurface()`, `OverlayHost.swift`).
2. **Zero-Layout GPU Motion**: Continuous motion (fan rotors, CRT scanlines/glitches/transitions, grid/shimmer/hazard/spark procedural effects, vertical scroll, sparkline GPU streams) MUST execute on the GPU via `Swiftal` primitives without triggering layout passes or main-run-loop animation timers.
3. **Never Shed Animations at 100% CPU**: `HighLoadPolicy` throttles heavy process-table scans (2s/4s/6s backoff) and acquires a latency-critical `ActivityLease` (`HighLoadPolicy.swift:53-65`), but MUST NOT pause or drop UI animations under CPU saturation. Motion pauses only for visibility/occlusion, sleep, Low Power Mode, or `Reduce Motion`.
4. **Zero Retained GPU Resources When Hidden**: Closing or hiding a panel/HUD host MUST detach its `SwiftalHostView`, release recreatable Metal resources back to `0 bytes`, and discard snapshots. Guarded by the 100-cycle regression test (`PanelLifecycleTests.swift`).
5. **Panel and HUD backgrounds**. Swiftal draws the bezel inside the Metal scene so the CRT shader can transform it together with the controls. See the [archived window glass comparison](experiments/crt-window-glass/README.md).
6. **Alt belongs to the default Cyberpunk theme** (`.cydeck`). Gate the update projection, sound and assembly delay with `PanelAppearance.usesAltUpdates`. Only this theme lets `UpdateNotice.ownsInput` reserve the deck for the update. Render one update layer above every surface, including HUD transitions. Keep progress, retry and installation inside the existing deck window. Start gathering screen fragments at the first eligible newer-version hint, or when a lookup without a hint returns a new release. Preserve that time across transfers and retries. Limit formation to the latest confirmed transfer milestone. At 50% begin rotation and reveal the fingertips. Hold the extended hands through verification. Finish lighting the prism before enabling input. Clear the effect and input capture if the release disappears or preparation fails. Each incoming fragment settles into a tile of the depth-resolved glyph mesh. Keep shadows transparent. For the full ready pose, use a thin crimson surface between glyphs on exposed planes only. See [pose and light checks](../../CydeckMenuTests/OfferingReachTests.swift). Center the assembly in the viewport, with only the two hands and cube in narrow HUDs. The cube becomes interactive at the end of assembly. Use the same clock for its pulse and the blue reflection on orbiting particles and the cube-facing surfaces of both hands. Hovering over the verified cube shows a pointing hand and transforms only its artwork and glow on the GPU. Keep the hit target fixed. Use `holdsScreen` for Cyberpunk visual effects. Only a fresh activation of the verified cube can install. Check `UpdateNotice.canInstall` and the verification deadline when accepting input. Block underlying controls, scrolling, hover expansion, dragging and dismissal until the transition ends or preparation fails. A HUD install must relaunch directly into the HUD. Keep this behavior with Reduce Motion, Reduce Transparency and Increase Contrast.

   **Agent requests.** In the same theme Alt also carries the MCP request of an agent to the instrument that it asks for, and carries the answer back. Only her two open hands are shown. They stay still below the cutaway, and the light goes through them. `SwiftalPanelState.altCarrier` decides whether she can. An update owns her first, then the overload ghost; without her the signal goes straight to the instrument. See section 7.3 of the [load VFX specification](CYDECK_LOAD_VFX_SPEC.md). Look at the effect in Xcode with the `요청 · …` previews in `Cydeck/Previews.swift`; there is no separate demo app for it.

   **Deus Ex updates.** The board shows no update state and never blocks input. The status item menu shows the phase and installs a verified update (`AppDelegate.updateItem`). A new update effect for this theme is planned. The persisted theme key is `dem`; a stored `his` migrates to `dem` on load. Use `PanelAppearance.title` for the display name.

---

### Restoring motion after process exit

The app opts into `GPUMotionClock.usePersistentTimeline()` before creating any hosts. The launch epoch comes from the system date. A continuous clock advances it across sleep. Swiftal maps display-link timestamps into that timebase and splits absolute times into 256-second epochs and offsets for the GPU.

`MotionJournal` stores visual state under Application Support, separately for each installed app path. Save the input and start time when an action starts. On restore, evaluate active tracks at the current time, settle expired tracks and skip completed CRT, decode, flash and burst effects. Keep pointer input live. The journal coalesces pending writes and retains no textures or window references.

`UpdateStorage` records the release identity, optional signal time, capped motion clock, first verification, install action, arrival geometry and deadlines. Transfer progress comes from the file length. Only a matching staging record and an explicit install action may resume an interrupted exchange. The installer validates the signed candidate and the installed version at exchange time. The receiving app owns the unfolding screen once it schedules the handoff.

### CRT pointer coordinates

Swiftal maps native pointer locations through the CRT shader's sampling equation before hit testing. Cydeck's tracking area and deck window handle raw events separately, so each uses `renderer.scenePoint(fromDisplay:)` at its input boundary. The engine, scrolling and 3D hit testing already use scene coordinates. Never apply the barrel correction again to a stored scene point.

### Update particles and sound

Review the update artwork against a dark background. Composite previews over #020307 and use dark charcoal behind matte model studies. Keep the actual app and alpha-test inputs transparent.

`UpdateProjection.swift` configures the same Swiftal `ParticleAttraction.PrismTransition` for the default theme’s main panel and both HUD sizes. Through tab changes and restart, keep the 39° forward lean and both palms open below the cube. Solve the elbows separately from the turned shoulders. The hairline and jaw define the silhouette. Soft light catches the upper orbital ridges and nose. Leave the eyes and mouth in shadow. Use `UpdateModel.swift` to sample the body, cupped hands and articulated fingers on `CydeckMenu/Resources/Alt.glb`. Keep the front of the suit plain and matte. Use particle density to pick out the left temple and shoulder. Keep the face and chin crimson without prism reflections. Let the fabric fade into shadow below the hands. Use the same model-space lighting in every inspection view. For the full ready pose, UpdateLightField adds broken cyan rows and asymmetric hair filaments to the glyph mesh. Depth hides the rear rows even between strokes. Measure the exposure height before adding these rows. Keep both hands clear of the field in compact mode. Use `ReliefInk.anchoredGlyphs` for the entire figure, including the hands in the narrow HUD. Only a minority of deposited marks tremble within their own cells. The GLB contains the lifted crown and both long curls. Use its geometry directly for the glyphs and the handoff. Reduce Motion freezes the highlights. Pulse the emitter independently of the mesh. See [Alt model checks](../../CydeckMenuTests/UpdateModelTests.swift) for the geometry tolerances. Compact hand poses preserve the same cube center. The first contact offsets come from the projected fingertip vertices.

`UpdateMotion` rebases the eight-second assembly clock at each update milestone. The initial indentation stops after 0.5 seconds. While the download is below 50%, the nearest corner of the prism comes into focus first. Its rear edges resolve through the running interface. The prism keeps turning during a stall. Verification unlocks the last 20% of the timeline. Only a completed offer exposes the install action. Reuse the receipt and authorization checks on every restore.

`UpdateOffering` solves both arm poses on the same rig and curls the fingers in the palm frame. `UpdateRelief` projects both poses and sends two displacement tracks to Swiftal 0.27.1. Both wrists advance from 45% to 76.5% of assembly. Fingers open from 54.5% to 80%. The two motions together last 2.8 seconds on the active clock. A download pause extends wall time. The final pose holds through verification and hover.

Use `PrismTransition.depthCrossing` for the outgoing scene. Scale the near and far values by the projected relief size, including the compact HUD scale. The window begins between the 49% and 50% download limits and finishes before the verification hold. Live text remains legible over the recessed wrists while the fingertips cross in front of it. The head and its illuminated strands share a depth delay on the second track. Screen-space glints belong to the settled pose. Leave `contactWake` off. During withdrawal the mesh itself supplies the last visible fingers. `OfferingReachTests` samples the crown and hands on entry, checks the final pose, compares both sides against a cube-only frame and checks for zero alpha at release.

`UpdateEcho.arrival` draws just the glass and the new live raster. The departing process withdraws the relief during the 1.55 seconds following the receiving process’s first presentation. Both processes project the same glass at the handoff focus and use a common clock. Starting at the shared release instant the new renderer straightens the folded raster over 3.2 seconds. The normal interface regains input after that interval. Reduced motion, reduced transparency and increased contrast retain the existing inline or stationary paths.

`SoftwareUpdate` owns a single `UpdateSoundPlayer` across surfaces. The signal starts the intake track. Only the receiving process schedules the stereo cue at the shared release timestamp. Restoration seeks to the current offset and skips expired audio. Sound follows the app's sound effects setting and the visibility of the animation.

Run `UpdateSignalTests` with `CYDECK_SIGNAL_SHOTS` set to an existing directory to export transparent frames. `CYDECK_FOLD_FILM` optionally records 18 seconds per host in BGRA at 30 fps, composited on #020307. The test supplies transfer events and draws the outgoing and incoming app scenes with independent Metal renderers. It never replaces the installed app.

## 2. File & Component Map

| Layer | File | Responsibility |
|---|---|---|
| **Design tokens & fonts** | `CydeckMenu/Theme.swift` | `Theme.Ink` (14 sRGB hex colors + `focus` alias), `Theme.TypeRole`, `Theme.Size`, `Theme.Effect`, `Theme.Motion`, `PanelFonts` (`Orbitron`, `JetBrainsMono` from `Cydeck_CydeckMenu.bundle/Fonts`). |
| **Shared visual primitives** | `CydeckMenu/SwiftalSharedComponents.swift` | Single source of truth for components shared across Overlay HUD, Main Panel, and the Morph layer (`SwiftalStrainGauge`, `SwiftalMetricCell`, `SwiftalMacSchematic`, `lerp` helpers). Any visual change to anatomy/cells/gauge MUST live here so HUD↔Panel morph endpoints match pixel-for-pixel. |
| **Main Panel root & state** | `CydeckMenu/SwiftalMainPanelView.swift` | `SwiftalPanelState` (custom `==` skips history-only revisions so sparklines stream directly to GPU), `SwiftalPanelActions`, root layout composition. |
| **Deus Ex theme** | `CydeckMenu/HistoryBoard.swift`, `HistoryDieTiles.swift`, `HistoryOrnament.swift`, `HistoryRegister.swift`, `HistoryTachometer.swift`, `HistoryGlideDrive.swift`, the seven tile mechanisms, `HistoryMovement.swift`, `HistoryMovementDrive.swift`, `HistoryCoreDial.swift`, `HistoryTrains.swift`, `HistoryCaliber.swift`, `HistoryPhysicalLoad.swift`, `HistoryFoundry.swift`, `SwiftalHistoryScreen.swift` | `HistoryBoard` places `B1` (fan rotors, P/E core movements) and `B2` (six die tiles). `HistoryMovement` and `HistoryCoreDial` draw the cores, `HistoryTrains` and `HistoryCaliber` turn and place the wheels. `HistoryDieTiles` draws the tiles and picks the mechanism of each one; `HistoryTachometer` draws the speed of a fan, `HistoryRegister` the number wheels, and `HistoryGlideDrive` moves the parts and turns the wheels on the GPU. `HistoryPhysicalLoad` draws heat, steam and contacts, `HistoryFoundry` the metal parts. |
| **Mac Anatomy section** | `CydeckMenu/SwiftalMacAnatomySection.swift` | 3-column Mac cutaway (`CPU/GPU/NET \| Chassis \| MEM/DISK/PWR`), GPU fan rotors, interactive metric selection, and inspector panel. |
| **Agent requests** | `CydeckMenu/AgentRequest.swift`, `AgentRequestMarks.swift`, `AltRequestView.swift`, `AgentRequestPreviews.swift` | `AgentRequestTracker` joins the call log with the replies of the peer files. `AgentRequestMarks` picks the instruments, the ways and the time that Alt is on screen. `CydeckRequest` draws the scene of a request with start times on the GPU clock. `AltRequestView` is the pair of hands below the cutaway. |
| **Process module** | `CydeckMenu/SwiftalProcessModuleView.swift` | Kiroshi 3-tab module (`SCAN`, `TRACE`, `ORPHAN`), expandable process tree with GPU scroll, and persistent orphan danger card. |
| **Panel sections & footer** | `CydeckMenu/SwiftalPanelSections.swift` | Registrations, active agents, recent calls, and footer (`Cydeck v…`, `★ Star` / `★ Starred` button `panel.githubStar`, `Quit ⌘Q`). |
| **Panel host lifecycle** | `CydeckMenu/PanelHost.swift` | `MainPanelWindow`, `PanelHost` (single `SwiftalHostView` containing `ZStack` of `SwiftalMainPanelView` + `SwiftalMorphView`), `extractMorphTargets()`, `setHideSharedElements(_:)`, hidden-host GPU purge. |
| **Overlay HUD host** | `CydeckMenu/OverlayHost.swift` | Floating X-Ray / Minimal HUD, transparent Metal host, 0.45s in-place hover bloom (`bloomDuration = 0.45`, compensated for `CAMetalLayer.anchorPoint`), GPU rotor bank. |
| **Status menu** | `CydeckMenu/StatusMenu.swift` | The right-click menu that both themes share. It lists every screen and option with the same names in the same order. An option that the theme or the HUD setting cannot use stays visible, disabled, with the reason. |
| **Settings** | `CydeckMenu/AppSettings.swift`, `SettingsWindow.swift` | `AppSettings` is the value that the status menu and the settings window show. `AppCommands.perform` carries out every `AppCommand`. `SettingsWindow` is the standard macOS settings window for both themes and the only SwiftUI screen (ADR 0016). Add a new option to `AppCommand` first, then to the menu and the window. |
| **Theme change** | `CydeckMenu/ThemeShift.swift`, `HistoryAssembly.swift` | `PanelHost` runs the change of an open panel in two halves around one hot point on the shaft of the DEM fan. The CYDECK half is the CRT power transition, which Core Animation carries from the center of the view to the shaft. The DEM half is `HistoryAssembly`: the board in sections that `SpatialTransition` flies. The window changes its size between the halves. Metal shows a picture two or three frames after its time, and Core Animation at once. So the slide closes later than the picture, and `ThemeShift.HotPoint`, a Core Animation layer, shows the point while the window and the pictures change places. The second half starts after the renderer has drawn the new screen once (`startWhenReady`). Until then `shift.isWaiting` is true and the Metal layer is hidden. `PanelHost.takesInput` blocks clicks and panel actions while the screen moves or is hidden, except on the rising machine. While the CRT effect is on, `updateEffect` stamps `reduceMotion` on the screen effect of a running change, because the tube raster of Swiftal does not end on the shaft. |
| **Screens under the DEM board** | `CydeckMenu/HistoryPlinth.swift`, `HistoryTraceScales.swift`, `HistoryAgentClutch.swift`, `HistoryStopBar.swift` | Process tracing, agent registration and origin alerts of the DEM theme (`DEUS_EX_BOARD.md`, section 5.10). `PanelHost.openPlinth` and `closePlinth` own the state; the window has its full height before the leaves come down and shrinks after they have folded. `HistoryPlinthDrive` swings the two leaves and `HistoryGlideDrive` moves the parts (prefix `history.glide.`), both with `SpatialTransition`. `AppModel.setProcessScreen` lets the process scan run only while a screen is open. All words are computed before a `Canvas` draws, because the drawing runs outside the locale of the panel. |
| **Shared-element morph** | `CydeckMenu/SwiftalMorphOverlay.swift` | `MorphTargets`, `HUDElementGeometry`, `SwiftalMorphState`, `SwiftalMorphView`, `SwiftalMorphController`. Drives masked single-surface morph (`0.32s` expand / `0.26s` collapse (`Theme.Motion.deckExpand` / `deckCollapse`, `OverlayHost.swift`)) with `setHideSharedElements(true)` preventing double-draw ghosting. |
| **Menu bar pixel HUD** | `CydeckMenu/PixelMenuBarRenderer.swift`, `StatusItem.swift` | 1px integer-grid bitmap glyphs, monochrome template in normal state, selective color break on agent pulse or fault badges. |
| **CRT & procedural SFX** | `CydeckMenu/CRTTransition.swift`, `CyberSound.swift` | GPU CRT beam/glitch controller and off-MainActor procedural WAV cues (`crtOn`, `crtOff`, `select`, `toggle`, `success`, `warning`). |
| **App icon generator** | `scripts/make-icon.swift` | CoreGraphics generator for the Cyberdeck armored-chassis icon (`Cydeck/AppIcon.icns`, `Cydeck/AppIcon.png`). Regenerate via `swift scripts/make-icon.swift <tmp> && iconutil -c icns <tmp>/AppIcon.iconset -o Cydeck/AppIcon.icns`. |

---

## 3. Visual Language & Styling Rules

### Deus Ex design constraints

- The theme shows one board: `B1` and `B2`. Add no header, tabs, footer, strain gauge, grid, chart or device silhouette.
- The theme has no HUD. `PanelAppearance.allowsHUD` decides this at runtime. Never write to the saved HUD options, so CYDECK finds them unchanged.
- The board stays above the other windows. A click outside does not close it (`PanelAppearance.closesOnOutsideClick`). The status item, `Esc` and `⌘W` close it.
- The window fits the board (`HistoryBoard.panelHeight`). The background stays transparent.
- The board has no settings and no toolbar. Each tile is one element with one spoken text that has every measurement it shows, also when another one is missing. A tile of `B2` is also a button that opens and closes its process bay. ⌘, opens the settings window and ⌘D shows the zone labels. The status item menu and the settings window change the theme, so the user can always return to CYDECK.
- Every reading comes from the live sample. A missing tile reading prints `—` and its gauge rests at zero. One exception: a Mac without a battery that reports no watts prints `AC`, and its engine stands. Without both core readings the board draws no core movement.
- The board is one watch movement (`docs/design/DEUS_EX_BOARD.md`). Wheels are line primitives inside `PrimitiveEmitter.rotating`, with phases from `HistoryTrains`. `HistoryMovementDrive` declares the flights of the escapement and the dial rings, `HistoryGlideDrive` those of the parts that follow a tile reading, `HistoryChange` those that ease colors, sparks and the speed of a wheel, and `HistoryClockDrive` that of the second hand. A layer cannot draw outside `HistoryBoard.size`. The other layers only set a height. Never redraw a wheel per frame.
- Each tile holds the machine that does the job of its metric (sections 5.1 to 5.7 of the same document): `HistoryCalculator`, `HistoryCamStack`, `HistoryProjector`, `HistoryCrossbar`, `HistoryPost`, and `HistoryEngine` or `HistoryFusee`. `HistoryWork` has one case for each machine. Judge a new part with the six questions in `DEUS_EX_MACHINA.md`.
- The machine says the load, and the digits stay small. With the digits hidden, low, middle and full load must look different: metal takes the color of `HistoryFoundry.glow`, parts move and wheels turn faster.
- Never show a figure as text alone. An instrument beside it shows the same value, and the digits stand on the wheels of a `HistoryRegister`. `HistoryFigures` keeps the last change of each figure, and `HistoryGlideDrive` turns the changed wheels.
- One lamp from the upper left gives the board its depth. Use `HistoryFoundry.lit`, `hollow` and `cast` for new parts, and `raised` for a part with its own height. The board follows the pointer by at most `HistoryBoard.maxTilt` (7°).
- Under Low Power Mode and Reduce Motion the board keeps its pose and its readings continue to update. One exception: a core at `100 %` runs away in Low Power Mode too, because its locked rings have no numeral for it. Under Reduce Motion the window prints `100`.
- Swiftal uses downward screen Y. Apply negative rotor rates for counterclockwise fan motion in both themes, including the CYDECK HUD, flights and static fixture steps. Keep the RPM magnitude and continuous phase when speed changes.
- A theme choice reaches the model, the status menu and the settings window at once. Only the picture follows later: `PanelHost.appearance` is the theme on the screen, and `chosenAppearance` is the chosen one. Read `appearance` for drawing and window behavior, and `chosenAppearance` for menus and settings. Anything that closes, covers or takes over the panel must call `settleTheme()`, which ends the change in the chosen theme.
- Only an explicit choice changes the persisted theme: in the settings window or in the status item menu. Never store a theme in a navigation breadcrumb or motion snapshot.
- Run `ThemeShiftTests`, `StatusMenuTests`, `AppCommandTests`, `SettingsWindowTests`, `DeusExBoardTests`, `HistoryDieTilesTests`, `HistoryCoreDialTests`, `HistoryMovementTests`, `HistoryClockTests`, `HistoryPlinthTests`, `OverlayHUDTests` and `StrataNavigationTests` with the graphics suite. Set `CYDECK_PLINTH_SNAPSHOTS` to a directory to write every state of the screens under the DEM board. `Cydeck --render-unified <dir>` writes `dem_board.png` and nine moments of the rise and the fold for Macs with one, no and two fans (`dem_rise_*`, `dem_fold_*`). Set `CYDECK_HISTORY_SNAPSHOTS` to an existing directory to write the board under overload, Low Power Mode, Increase Contrast, no fan and missing readings, and both themes at moments of a rising and a falling load (`load-dem-*`, `load-cydeck-*`).

### Standard panel and HUD

- **Ground & Elevation**: `#090A15` deep midnight ground, `#111631` chamfered card surface, `#353761` neutral hairline stroke (`1pt`, `2pt` under Increase Contrast).
- **Semantic Color Assignment**:
  - `#FCEE09` (`yellow`): Brand header bar, primary CTA / selected tab, CPU accent, tactical Cyberdeck trim.
  - `#35F6FF` (`cyan`): Primary technical accent, X-Ray turbine rotor, memory/power telemetry, active CRT glow & corner brackets.
  - `#FF63BF` (`magenta`): Section eyebrows (`// SYSTEM`, `// PROCESSES`), GPU accent, high-load / overload peak.
  - `#39FFAA` (`green`): Healthy / connected / starred confirmation, network uplink, live sparkline baseline.
  - `#FFB000` (`amber`) & `#FF858A` (`danger`): Warning states, destructive actions (`Quit`, orphan SIGTERM).
- **Geometry**: Chamfered cards (`12pt` main, `7pt` compact, `16pt` dialog) with crisp `9pt × 2pt` corner HUD brackets and orthogonal 90°/45° PCB circuit traces linking the central Mac cutaway to peripheral slots.
- **Localization Fit**: Every UI control MUST fit cleanly in both **English** and **Korean** at **`320pt`** and **`380pt`** panel widths (enforced by `LocalizationTests.expandedControlsFitInPanel` and `englishPanelAndHUD`).
- **Notices in the Deus Ex bays**: A sentence that says what happened or what to do MUST NOT end in `…` in any of the 11 languages. Draw it with `plinthNotice` and give the box room for its lines (enforced by `HistoryPlinthTests.noNoticeIsCut`). `plinthText` is for one line, such as a name.

---

## 4. Selected Seamless Flow & External Device Implants (Concept B)

Cydeck already probes connected external hardware without root or TCC prompts in `CydeckCore/HardwareSensors.swift:87-108` (`ExternalPortProbe`: `IOThunderboltSwitch`, `IOUSBHostDevice`, external `mountedVolumeURLs`).

**Selected direction — Concept B (`Ripperdoc Chassis Bay`) with 100% shared-element continuity across all 4 responsive layout states (`S0 Minimal Strip → S1 X-Ray HUD → S2 Full Panel Internal → S3 Full Panel Implants B`):**
- **Interactive full-flow prototype** (continuous `0.00–3.00` morph scrubber, `320pt–440pt` responsive width slider, `0.5s` hover bloom, `100% CPU` overdrive & `Reduce Motion` toggles): `docs/design/mockups/cydeck-seamless-flow.html`
- **4-stage static contact sheet (1520×920 PNG)**: `docs/design/mockups/cydeck-seamless-flow.png`
- **Core continuity contract**:
  - Every primary element (`#chassis + #rotor`, `#strain`, `#slot[0..5]`, `#pcb-traces`, `#inspector`) keeps a single persistent identity across all 4 layouts (zero unmount/remount pops).
  - Switching `INTERNAL ↔ IMPLANTS (6)` adds `0pt` vertical height: the same 6 slot containers crossfade from `CPU/GPU/NET | MEM/SSD/PWR` to `TB5 DOCK/OPTICS/AUDIO | STORAGE/LINK/UPLINK` while PCB traces reroute from internal dies to the Mac's bottom I/O port LEDs and the shared inspector transitions from GPU sparkline to implant bus telemetry.
- **Earlier 3-concept comparison**: `docs/design/mockups/implants-concepts.html`, `docs/design/mockups/implants-concepts.png`.
- **Visual reference assets**: `Cydeck/AppIcon.png`, `docs/assets/cydeck-panel-en.png`, `docs/assets/cydeck-overlay-en.png`.

---

## 5. Verification Gates for Graphics Changes

Always run builds and tests with `eyebuild` into `/Volumes/InternalFast/build/cydeck/...`:

```sh
# 1. Core graphics, layout, localization (320pt & 380pt EN/KO), morph, and 100-cycle 0-byte GPU retention
eyebuild lock "unit" -- xcodebuild test -project Cydeck.xcodeproj -scheme Cydeck -destination 'platform=macOS' -derivedDataPath /Volumes/InternalFast/build/cydeck/unit -parallel-testing-enabled NO -only-testing:CydeckMenuTests/CRTTransitionTests -only-testing:CydeckMenuTests/CyberStrainTests -only-testing:CydeckMenuTests/HighLoadResponsivenessTests -only-testing:CydeckMenuTests/LocalizationTests -only-testing:CydeckMenuTests/MacAnatomyAndCRTHostTests -only-testing:CydeckMenuTests/MenuBarPresentationTests -only-testing:CydeckMenuTests/OverlayHUDTests -only-testing:CydeckMenuTests/PanelLifecycleTests -only-testing:CydeckMenuTests/PanelTests -only-testing:CydeckMenuTests/ProcessModuleTests

# 2. Deus Ex theme
eyebuild lock "unit" -- xcodebuild test -project Cydeck.xcodeproj -scheme Cydeck -destination 'platform=macOS' -derivedDataPath /Volumes/InternalFast/build/cydeck/unit -parallel-testing-enabled NO -only-testing:CydeckMenuTests/DeusExBoardTests -only-testing:CydeckMenuTests/HistoryDieTilesTests -only-testing:CydeckMenuTests/HistoryCoreDialTests -only-testing:CydeckMenuTests/HistoryMovementTests -only-testing:CydeckMenuTests/StrataNavigationTests -only-testing:CydeckMenuTests/LowLoadVisualLanguageTests -only-testing:CydeckMenuTests/ThemeTokenParityTests

# 3. Regenerate & verify Cyberdeck app icon (when editing scripts/make-icon.swift)
swift scripts/make-icon.swift /Volumes/InternalFast/tmp/cydeck-icon \
  && iconutil -c icns /Volumes/InternalFast/tmp/cydeck-icon/AppIcon.iconset -o Cydeck/AppIcon.icns \
  && cp /Volumes/InternalFast/tmp/cydeck-icon/AppIcon.png Cydeck/AppIcon.png
```

When modifying visual layouts or icons, inspect rendered PNG snapshots (from `SwiftalSnapshot` or `AppIcon.png`) directly before finalizing.


## Archived design studies

These are interactive prototypes and comparison captures. The production flow is described above.

- [Archived update alert and installation](mockups/cydeck-update-flow.html)
- [Spatial desk](mockups/cydeck-3d-spatial-desk.html), [layered navigation](mockups/cydeck-3d-strata-layers.html) and [implant depth](mockups/spatial-implants-studio.html)
- [Menu bar matrix](menubar/a-dot-matrix.html), [chip](menubar/b-live-chip.html) and [ticker](menubar/c-tactical-ticker.html)
- [Process tabs](processes/a-kiroshi-tabs.html), [split view](processes/b-breach-split.html) and [inline console](processes/c-cyberdeck-console.html)
