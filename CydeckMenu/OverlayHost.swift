import AppKit
import Combine
import CydeckCore
import Darwin
import Swiftal

/// The ONE Cydeck window. A borderless, non-activating floating panel that is the compact HUD at
/// `expansion = 0` and the full Main Panel at `expansion = 1`; it never swaps for another window.
/// It becomes key (Spotlight-style, without activating the app) only once the deck is more than half open.
class CydeckDeckPanel: NSPanel {
    nonisolated static let cornerRadius: CGFloat = 12
    /// Mirrors the deck's `expansion`; `canBecomeKey` follows it.
    var expansion: Float = 0
    var updateOwnsInput = false {
        didSet { isMovableByWindowBackground = !updateOwnsInput }
    }
    /// Panel shortcuts (`⌘1`–`⌘3`, `⌘,`, `⌘[`, `⌃Tab`), consulted before the key event reaches the Swiftal host.
    var shortcutHandler: ((NSEvent) -> Bool)?
    /// Compact HUD click / drag gesture, consulted before AppKit dispatches left-mouse events. Returns `true` when
    /// the deck consumed the event.
    var pointerHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { expansion > 0.5 }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Cydeck"
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hidesOnDeactivate = false
        canHide = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = false
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityIdentifier("cydeck.deck")
    }

    /// Borderless windows have no close button: route `performClose` (× / `Esc` / `⌘W`) through the delegate.
    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
            if pointerHandler?(event) == true { return }
        case .scrollWheel, .swipe, .magnify, .rotate, .pressure, .smartMagnify,
             .rightMouseDown, .rightMouseDragged, .rightMouseUp, .otherMouseDown, .otherMouseDragged, .otherMouseUp:
            if updateOwnsInput { return }
        case .keyDown:
            // Preserve Tab and keyboard activation of the cube. Arrow keys and
            // page scrolling must not reach a previously focused table.
            if updateOwnsInput {
                if ![48, 36, 76, 49].contains(event.keyCode) { return }
                if event.isARepeat && event.keyCode != 48 { return }
            }
            if shortcutHandler?(event) == true { return }
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard expansion > 0.5, flags == .command, let key = event.commandKey else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "w":
            performClose(nil)
            return true
        case "q":
            NSApp.terminate(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

extension NSEvent {
    /// The key of a Command shortcut. `charactersIgnoringModifiers` gives the letter of the input source instead, such
    /// as `ᇂ` for ⌘1 with the three-set Korean one.
    var commandKey: String? { characters?.lowercased() }
}

/// Compact HUD pointer gesture: a press that travels less than `dragThreshold` is a click (expand), anything
/// further is a window drag that snaps magnetically to a corner on release.
struct HUDPointerGesture: Equatable, Sendable {
    static let dragThreshold: CGFloat = 4

    enum Outcome: Equatable, Sendable {
        case click
        case drag(CGRect)
    }

    let start: CGPoint
    let startFrame: CGRect
    private(set) var dragging = false

    init(at point: CGPoint, frame: CGRect) {
        start = point
        startFrame = frame
    }

    /// The dragged window frame, or `nil` while the press is still a click.
    mutating func move(to point: CGPoint) -> CGRect? {
        let dx = point.x - start.x, dy = point.y - start.y
        if !dragging, hypot(dx, dy) >= Self.dragThreshold { dragging = true }
        return dragging ? startFrame.offsetBy(dx: dx, dy: dy) : nil
    }

    mutating func end(at point: CGPoint) -> Outcome {
        move(to: point).map(Outcome.drag) ?? .click
    }
}

/// One window, one host, one view. `DeckHost` owns the `CydeckDeckPanel` and the single `PanelHost` whose one
/// `SwiftalHostView` renders `SwiftalDeckView` across `expansion ∈ [0, 1]`:
/// - compact (`0`): the window is the exact HUD frame; no panel exposure, no process sampling;
/// - flight (`0 < e < 1`): the window is the panel frame, one bezel and the shared components interpolate;
/// - expanded (`1`): the full interactive Main Panel.
/// With the HUD off the deck is hidden (host retired, `0 B` GPU) or opened from the menu bar at `expansion = 1`.
@MainActor
final class DeckHost: NSObject, NSWindowDelegate {
    enum Mode: String, Equatable, Sendable, Codable { case hidden, compact, expanding, expanded, collapsing }
    enum Origin: Equatable, Sendable { case hud, menuBar }

    let window: CydeckDeckPanel
    let panel: PanelHost
    private let model: AppModel
    private var theme: Theme
    private let container = NSView()
    private(set) var mode: Mode = .hidden
    private(set) var origin: Origin = .hud
    private(set) var expansion: Float = 0
    private(set) var presentation: OverlayPresentation?
    private(set) var transition: CRTTransitionKind?
    private var placement: OverlayHUDOptions?
    private var enabled = false
    private var suspended = false
    private var asleep = false
    private(set) var inactive = false
    private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var positioning = false
    private var pendingLaunch = false
    private var transitionID: UInt64 = 0
    private var generation: UInt64 = 0
    private var gesture: HUDPointerGesture?
    private var updatePress: (notice: UpdateNotice, start: CGPoint)?
    private var updateOwnsInput: Bool { panel.updateOwnsInput }
    private var expandedFrame: CGRect?
    private var flight: Flight?
    private var pendingFlight: (@MainActor () -> Void)?
    private var link: CADisplayLink?
    private var observers = Set<AnyCancellable>()
    private var outsideClickMonitor: AnyCancellable?
    /// Where the opening panel lands. `nil` keeps the screen it opens on.
    private var destination: PanelStratum?
    /// False while the settings window makes a choice. See `withoutKey`.
    private var takesKey = true
    /// An open request that arrived while the deck folded. It runs when the fold ends.
    private var reopen: (() -> Void)?
    /// The deck was opened from the menu, so the pointer is not on it yet. It folds only after the pointer came and left.
    private var awaitsPointer = false
    private var hoverMonitor: AnyCancellable?
    private var hoverExpandTask: Task<Void, Never>?
    private var autoCollapseTask: Task<Void, Never>?
    private var requirePointerExitBeforeHoverExpand = false
    private var lastSurfaceLock: DeckSurfaceLock = .auto
    static let maxBloomScale: CGFloat = 1.07
    private(set) var bloomScale: CGFloat = 1
    private var bloomLink: CADisplayLink?
    private var bloomRestFrame: CGRect?
    private var bloomStartTime: CFTimeInterval = 0
    private var bloomDuration: CFTimeInterval = 0.45
    private var bloomFrom: CGFloat = 0
    private var bloomTo: CGFloat = 0
    private var bloomProgress: CGFloat = 0
    private let hudFocus = ProximityFocusController()
    // Low-Load Visual Language: the compact HUD's tier and drive pace, evaluated on telemetry samples.
    private var pace = LoadPace()
    private var compactOverloadDynamics = OverloadDynamics()
    private var compactOverloadPrimed = false
    private(set) var loadTier: LoadTier = .active
    /// Drive pace level of the compact HUD's works (`LoadPace.nominal` at and above elevated strain).
    var paceLevel: Int { pace.level ?? LoadPace.nominal }
    /// Clock of the drive pace (injectable for deterministic unit tests).
    var loadClock: () -> Double = { GPUMotionClock.now() }
    var hoveredHUDFocusKey: String? { hudFocus.hoveredFocusKey }
    /// Dwell time over the compact HUD before auto-expanding into the Main Panel (`surfaceLock == .auto`).
    var hoverExpandDelay: Duration = .milliseconds(450)
    /// Delay after the pointer leaves the expanded deck before auto-collapsing back to the compact HUD.
    var autoCollapseDelay: Duration = .milliseconds(1600)
    /// Screen point of a pointer event (live: the global mouse location, immune to the window moving under it).
    var pointerLocation: (NSEvent) -> CGPoint = { _ in NSEvent.mouseLocation }
    /// Live screen pointer position used by hover-expand and auto-collapse timers.
    var currentPointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// Current pressed mouse buttons (injectable for deterministic unit tests).
    var pointerButtons: () -> Int = { NSEvent.pressedMouseButtons }
    /// Status item button frame in screen coordinates (an outside click there toggles instead of dismissing).
    var statusItemFrame: () -> CGRect? = { nil }
    var onUpdateTakeover: (() -> Void)?
    var isHoverExpandPending: Bool { hoverExpandTask != nil }
    var isAutoCollapsePending: Bool { autoCollapseTask != nil }
    var isBloomAnimating: Bool { bloomLink != nil }

    private struct Flight {
        let from: Float
        let to: Float
        let start: CFTimeInterval
        let duration: CFTimeInterval
        let bloomScale: CGFloat
        let corner: OverlayCorner
        let completion: @MainActor (Bool) -> Void
    }

    /// Animated HUD frame resize (Minimal ↔ X-Ray, agent badge). The window lands on its final frame at once;
    /// Core Animation eases the Metal layer from the old size anchored on the fixed corner (zero layout passes).
    static let frameAnimationKey = "cydeck.hudFrame"
    var isFrameAnimating: Bool { panel.swiftalHostView?.metalView.layer?.animation(forKey: Self.frameAnimationKey) != nil }
    var hostingView: SwiftalHostView? { panel.swiftalHostView }
    var isFlightRunning: Bool { flight != nil || pendingFlight != nil }
    var isMotionRunning: Bool { mode == .compact && (hostingView?.isAnimating ?? false) }
    var currentFanRotors: [GPURotor] { panel.currentFanRotors }
    private var allowsMotion: Bool { !theme.options.reduceMotion && !lowPower && !inactive && !asleep }
    private var allowsCompactCRT: Bool { panel.appearance.allowsHUD && presentation != nil && !lowPower }
    /// The HUD option as this theme honors it. DEM ignores the saved option without changing it.
    private var wantsHUD: Bool { model.overlayOptions.isEnabled && panel.appearance.allowsHUD }
    private var isCompactVisible: Bool {
        enabled && mode == .compact && !asleep && !inactive && window.isVisible && window.occlusionState.contains(.visible)
    }

    init(model: AppModel, theme: Theme, panel: PanelHost? = nil, window: CydeckDeckPanel? = nil,
         workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         sessionActive: @escaping () -> Bool? = {
             (CGSessionCopyCurrentDictionary() as? [String: Any])?[kCGSessionOnConsoleKey as String] as? Bool
         }) {
        self.model = model
        self.theme = theme
        self.lastSurfaceLock = model.overlayOptions.surfaceLock
        self.window = window ?? CydeckDeckPanel()
        self.panel = panel ?? PanelHost(id: "deck", model: model, theme: theme, standalone: true,
                                        starDefaults: model.defaults, processDefaults: model.defaults,
                                        confirm: { _, _ in })
        super.init()
        self.window.delegate = self
        container.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        container.wantsLayer = true
        self.window.contentView = container
        let content = self.panel.controller.view
        content.frame = container.bounds
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        self.panel.managesWindowSize = false
        self.panel.lowPower = lowPower
        self.panel.window = self.window
        self.panel.onOpenPanel = { [weak self] in self?.expand() }
        self.panel.onUpdatePresentationChange = { [weak self] in
            guard let self else { return }
            self.window.updateOwnsInput = self.updateOwnsInput
            self.updatePress = nil
            // Let launch restoration choose its surface before revealing a saved update.
            if self.mode == .hidden {
                Task { @MainActor [weak self] in
                    guard let self, self.updateOwnsInput || self.panel.altUpdate?.signalPhase != nil else { return }
                    self.presentUpdate()
                }
            }
            guard self.updateOwnsInput else { return }
            self.panel.settleTheme()
            self.onUpdateTakeover?()
            if let gesture = self.gesture, gesture.dragging {
                self.setWindowFrame(gesture.startFrame)
            }
            self.gesture = nil
            self.cancelHoverTasks(animateBloomBack: false)
            self.finishFrameAnimation()
            self.hudFocus.resetState()
        }
        self.panel.onCompactUpdate = { [weak self] in
            guard let self, self.mode == .compact, self.enabled, !self.asleep, !self.inactive,
                  self.panel.swiftalHostView != nil else { return }
            self.refreshCompact(reposition: false)
        }
        self.panel.onContentSizeChange = { [weak self] in self?.fitPanelWindow() }
        self.window.pointerHandler = { [weak self] event in self?.handlePointer(event) ?? false }
        shownAppearance = self.panel.appearance
        self.panel.allowsThemeShift = { [weak self] in
            guard let self else { return false }
            return self.mode == .expanded && !self.isFlightRunning && self.allowsMotion && !self.updateOwnsInput
        }
        self.panel.onThemeChange = { [weak self] in
            self?.followTheme()
            self?.sync()
        }
        model.statusUpdates.sink { [weak self] in
            guard let self else { return }
            self.panel.followTheme()
            self.followTheme()
            self.sync()
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: self.window)
            .sink { [weak self] _ in self?.occlusionChanged() }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.sync(reposition: true) }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSNotification.Name.NSProcessInfoPowerStateDidChange)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                    self.panel.lowPower = self.lowPower
                    if self.lowPower && self.isFlightRunning { self.completeFlight() }
                    self.sync()
                }
            }.store(in: &observers)
        let (changes, sender) = AsyncStream<Notification.Name>.makeStream()
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.publisher(for: name).sink { _ in sender.yield(name) }.store(in: &observers)
        }
        let consumer = Task { @MainActor [weak self] in
            for await change in changes {
                guard let self else { return }
                switch change {
                case NSWorkspace.screensDidSleepNotification: self.asleep = true
                case NSWorkspace.screensDidWakeNotification:
                    self.asleep = false
                    if let active = sessionActive() { self.inactive = !active }
                case NSWorkspace.sessionDidResignActiveNotification: self.inactive = true
                default: self.inactive = false
                }
                let away = self.asleep || self.inactive
                // Land first, so that the panel and the HUD hand over their one surface.
                if away && self.isFlightRunning { self.completeFlight() }
                self.panel.setAway(away)
                self.sync(reposition: true)
            }
        }
        AnyCancellable { sender.finish(); consumer.cancel() }.store(in: &observers)
    }

    // MARK: - Public entry points

    /// The theme that the window and the HUD follow.
    private var shownAppearance = PanelAppearance.cydeck
    private var journal: MotionJournal?
    private var restoringMotion = false
    private var resumeFlightAt: Double?
    private var hudCRT: CRTTransition?
    private var resizeMotion: DeckMotion.Resize?

    func enableContinuity(_ storage: UpdateStorage?) {
        journal = storage.map(MotionJournal.init)
        if storage == nil { panel.onMotionChange = nil }
        else { panel.onMotionChange = { [weak self] in self?.checkpoint() } }
    }

    func flushMotion() { journal?.flush() }

    private func checkpoint() {
        guard let journal, !restoringMotion, panel.softwareUpdate?.phase != .restarting else { return }
        let bloom = bloomLink == nil ? nil : DeckMotion.Bloom(start: bloomStartTime, duration: bloomDuration,
                                                             from: bloomFrom, to: bloomTo)
        journal.save(DeckMotion(mode: mode, frame: window.frame, flightStart: flight?.start,
                                flightScale: flight?.bloomScale ?? 1, bloom: bloom, resize: resizeMotion,
                                crt: mode == .compact ? hudCRT : panel.activeCRT, panel: panel.motionSnapshot()))
    }

    func restore() {
        guard mode == .hidden, let saved = journal?.load() else { sync(restoring: true); return }
        restoringMotion = true
        defer { restoringMotion = false; checkpoint() }
        let time = GPUMotionClock.now()
        enabled = wantsHUD
        // A saved power-off can keep a disabled HUD alive solely to finish its beam.
        let skipClose = !enabled && panel.appearance == .dem && saved.crt?.kind == .powerOff
        let target = skipClose ? .hidden : saved.destination(at: time, hud: enabled, motion: allowsMotion)
        let effect = panel.appearance == .cydeck && allowsMotion ? saved.activeCRT(at: time) : nil
        panel.restoreMotion(saved.panel, at: time, expanded: target == .expanded || target == .collapsing)
        switch target {
        case .hidden:
            sync(restoring: true)
        case .compact:
            let turningOff = !enabled && effect?.kind == .powerOff
            if turningOff { enabled = true }
            showCompact(launch: false)
            if turningOff {
                enabled = false
                powerOffCompact(resuming: effect)
                return
            }
            if effect?.kind == .powerOn, let host = hostingView { playLaunch(on: host, resuming: effect) }
            if allowsMotion, let resize = saved.resize, resize.start <= time, time < resize.start + Motion.hudFrame {
                startFrameAnimation(from: resize.from, to: window.frame, start: resize.start)
            }
            if !updateOwnsInput, allowsMotion, let bloom = saved.bloom, bloom.duration > 0, bloom.duration <= 2,
               bloom.start <= time, time < bloom.start + bloom.duration,
               bloom.to == 0 || window.frame.contains(currentPointer()) {
                bloomRestFrame = window.frame
                bloomProgress = bloom.from
                startBloomAnimation(to: bloom.to, duration: bloom.duration, start: bloom.start)
                advanceBloom(to: time)
            }
            if model.overlayOptions.surfaceLock == .panel { expand() }
        case .expanding:
            showCompact(launch: false)
            resumeFlightAt = saved.flightEpoch
            bloomScale = min(Self.maxBloomScale, max(1, saved.flightScale))
            expand()
        case .collapsing, .expanded:
            let request = UpdateHandoff(frame: saved.frame, focus: .zero)
            let screen = NSScreen.screens.first { $0.frame.intersects(saved.frame) } ?? NSScreen.main
            guard let screen else { return }
            panel.resize(on: screen)
            let place = request.placement(size: panel.size, in: screen.visibleFrame)
            presentExpanded(frame: place.frame, screen: screen, receiving: true)
            if target == .collapsing {
                mode = .collapsing
                stopOutsideClickMonitor()
                if !enabled, let effect {
                    panel.resumeCRT(effect) { [weak self] in self?.finishHide() }
                } else {
                    resumeFlightAt = saved.flightEpoch
                    panel.afterStratumTransition { [weak self] in self?.flyToHUD() }
                }
            } else if let effect, effect.kind != .powerOff {
                panel.resumeCRT(effect)
            }
        }
        reconcileHoverMonitor()
    }

    /// Prime the receiving surface before ordering the window in. Suppress the
    /// normal HUD launch and power-on since the burst owns this transition.
    func restoreUpdate(_ request: UpdateHandoff) -> Point2D? {
        guard mode == .hidden, !suspended else { return nil }
        if panel.appearance.usesMechanicalUpdates {
            // Only restore our v1.23+ DEM Service Bay handoffs; legacy pre-1.18 history handoffs open cleanly without art.
            guard request.isDEMUpdate, !request.isHUD, !lowPower, !theme.options.reduceMotion,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(request.cube) }) ?? NSScreen.main else {
                return nil
            }
            enabled = false
            let initialFocus = Point2D(x: Float(S.panelWidth / 2), y: HistoryPlinth.top + HistoryUpdateBay.height / 2)
            panel.softwareUpdate = UpdateNotice(phase: .complete, release: nil,
                transit: .arriving(origin: initialFocus, release: .greatestFiniteMagnitude))
            panel.resize(on: screen)
            let placement = request.placement(size: panel.size, in: screen.visibleFrame)
            panel.softwareUpdate = UpdateNotice(phase: .complete, release: nil,
                transit: .arriving(origin: placement.focus, release: .greatestFiniteMagnitude))
            presentExpanded(frame: placement.frame, screen: screen, receiving: true)
            panel.beginDEMUpdateArrival()
            sync(restoring: true)
            return placement.focus
        }
        guard panel.appearance.usesAltUpdates else { return nil }
        let animate = !lowPower && !theme.options.reduceMotion && theme.options.gutterEffects
        if request.isHUD {
            guard wantsHUD else { return nil }
            enabled = true
            let next = makePresentation()
            let size = next.estimatedSize()
            let focus = makeState(next, width: size.width).updatePose.focus
            if animate {
                panel.softwareUpdate = UpdateNotice(phase: .complete, release: nil,
                    transit: .arriving(origin: focus, release: .greatestFiniteMagnitude))
            }
            showCompact(launch: false)
            guard mode == .compact else { panel.softwareUpdate = nil; return nil }
            return animate ? focus : nil
        }
        guard animate,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(request.cube) }) ?? NSScreen.main else { return nil }
        if let saved = journal?.load() {
            panel.restoreMotion(saved.panel, at: GPUMotionClock.now(), expanded: true)
        }
        enabled = wantsHUD
        panel.resize(on: screen)
        let placement = request.placement(size: panel.size, in: screen.visibleFrame)
        panel.softwareUpdate = UpdateNotice(phase: .complete, release: nil,
            transit: .arriving(origin: placement.focus, release: .greatestFiniteMagnitude))
        presentExpanded(frame: placement.frame, screen: screen, receiving: true)
        sync(restoring: true)
        return placement.focus
    }

    func settings(_ theme: Theme) {
        self.theme = theme
        panel.settings(theme)
        if theme.options.reduceMotion, isFlightRunning { completeFlight() }
        if !allowsMotion {
            finishFrameAnimation()
            resetBloomImmediate()
        }
        presentation = nil
        sync()
    }

    /// A consent dialog is up: the deck ignores clicks, drags, the status item and dismissal.
    func setModalSuspended(_ suspended: Bool) {
        self.suspended = suspended
        if suspended {
            updatePress = nil
            gesture = nil
            cancelHoverTasks()
        } else if updateOwnsInput {
            presentUpdate()
        }
        reconcileHoverMonitor()
    }

    /// Keep the current surface. With the deck hidden, show its normal HUD
    /// or anchor the existing main panel under the menu bar item.
    func presentUpdate() {
        guard !suspended, !asleep, !inactive, mode == .hidden else { return }
        enabled = wantsHUD
        if enabled && model.overlayOptions.surfaceLock != .panel {
            showCompact(launch: false)
        } else {
            let button = statusItemFrame()
            let screen = button.flatMap { frame in NSScreen.screens.first { $0.frame.contains(frame.origin) } } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? .zero
            let anchor = button ?? CGRect(x: visible.maxX, y: visible.maxY, width: 0, height: 0)
            openFromMenuBar(under: anchor, screen: screen)
        }
    }

    /// Status item click. HUD on: compact ↔ expanded in place. HUD off: open under the status item ↔ hidden.
    func toggle(statusItemFrame buttonFrame: CGRect?, screen: NSScreen?) {
        // The chosen theme decides whether the panel folds into a HUD or closes.
        panel.settleTheme()
        guard !suspended, !updateOwnsInput || mode == .hidden else { return }
        if enabled {
            switch mode {
            case .compact, .hidden: expand(menuBarFallback: buttonFrame, screen: screen)
            case .expanding, .expanded: collapse(manual: true)
            case .collapsing: break
            }
        } else {
            switch mode {
            case .hidden: openFromMenuBar(under: buttonFrame ?? .zero, screen: screen)
            case .expanded, .expanding: hide()
            case .compact, .collapsing: break
            }
        }
    }

    /// Open the full panel (menu item, app reopen): expands the HUD in place, or opens under the status item.
    /// A panel that unfolds from the HUD always lands on `Z0`, so it goes to `next` after that.
    func open(_ next: PanelStratum? = nil, statusItemFrame buttonFrame: CGRect?, screen: NSScreen?) {
        guard !suspended, !updateOwnsInput || mode == .hidden else { return }
        switch mode {
        case .expanded, .expanding:
            orderFront()
        case .compact, .hidden:
            if enabled {
                expand(menuBarFallback: buttonFrame, screen: screen)
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                openFromMenuBar(under: buttonFrame ?? .zero, screen: screen)
                if let next { destination = next }
                if mode == .expanded { showDestination() }
                CATransaction.commit()
                awaitsPointer = true
                cancelAutoCollapse()
                return
            }
        case .collapsing:
            reopen = again { $0.open(next, statusItemFrame: buttonFrame, screen: screen) }
            return
        }
        awaitsPointer = true
        cancelAutoCollapse()
        if let next { destination = next }
        if mode == .expanded { showDestination() }
    }

    /// A choice in the settings window can open the deck. The settings window keeps the keyboard.
    func withoutKey(_ work: () -> Void) {
        let saved = takesKey
        takesKey = false
        defer { takesKey = saved }
        work()
    }

    /// The same request later, with the keyboard rule of now.
    private func again(_ request: @escaping (DeckHost) -> Void) -> () -> Void {
        { [weak self, takesKey] in
            guard let self else { return }
            if takesKey { request(self) } else { self.withoutKey { request(self) } }
        }
    }

    private func orderFront() {
        if takesKey { window.makeKeyAndOrderFront(nil) } else { window.orderFrontRegardless() }
    }

    private func showDestination() {
        guard let next = destination else { return }
        destination = nil
        panel.selectStratum(next)
    }

    /// Runs the request that arrived during the fold.
    private func runReopen() {
        guard let request = reopen else { return }
        reopen = nil
        request()
    }

    /// × / `Esc` / `⌘W`: collapse to the compact HUD, or hide when the HUD is off.
    func dismiss() {
        panel.settleTheme()
        guard !suspended, !updateOwnsInput else { return }
        if enabled { collapse(manual: true) } else { hide() }
    }

    // MARK: - HUD state

    // Reconcile visibility before checking occlusion. An ordered-out panel is always occluded.
    private func sync(restoring: Bool = false, reposition: Bool = false) {
        let options = model.overlayOptions
        let toggled = enabled != wantsHUD
        let lockChanged = lastSurfaceLock != options.surfaceLock
        enabled = wantsHUD
        lastSurfaceLock = options.surfaceLock
        if options.surfaceLock != .auto { cancelHoverExpand() }
        if options.surfaceLock == .panel || !enabled { cancelAutoCollapse() }
        if toggled && !restoring && model.soundEnabled && panel.appearance == .cydeck && !lowPower {
            CyberSoundPlayer.shared.play(enabled ? .crtOn : .crtOff)
        }
        switch mode {
        case .hidden:
            if updateOwnsInput {
                presentUpdate()
                break
            }
            guard enabled else {
                model.setOverlayVisible(false)
                reconcileHoverMonitor()
                return
            }
            showCompact(launch: options.surfaceLock != .panel)
            if options.surfaceLock == .panel && (restoring || lockChanged || toggled) {
                expand()
            }
        case .compact:
            guard enabled else {
                powerOffCompact()
                return
            }
            if toggled || !allowsMotion { cancelHUDTransition() }
            // Re-enabled during its power-off: the HUD powers back on in place.
            if toggled { pendingLaunch = true }
            refreshCompact(reposition: reposition)
            if options.surfaceLock == .panel && (restoring || lockChanged) {
                expand()
            }
        case .expanding, .expanded, .collapsing:
            model.setOverlayVisible(false)
            if mode == .collapsing, enabled, lockChanged, options.surfaceLock == .panel {
                reopen = again { $0.expand() }
            }
            followHUD()
            if mode == .expanded {
                if options.surfaceLock == .panel {
                    cancelAutoCollapse()
                } else if lockChanged {
                    handlePointerMoved(currentPointer())
                }
            }
        }
        reconcileHoverMonitor()
    }

    private func makePresentation() -> OverlayPresentation {
        // The revision drives the fixture blade step and spark phase. Live motion comes from the GPU clock, so
        // identical samples must reuse the scene.
        var screen = model.screen
        screen.revision = 0
        var options = theme.options
        options.lowPower = lowPower
        options.load = allowsMotion ? .active : .stasis
        return OverlayPresentation(screen: screen, agentActiveRecently: model.agentActiveRecently, options: options)
    }

    /// Low-Load Visual Language: the HUD is locked only when motion is not allowed. Otherwise its works run
    /// at the full loop rate and their speed follows the strain score.
    private func evaluateLoad(_ next: OverlayPresentation) {
        loadTier = allowsMotion ? .active : .stasis
        pace.update(score: next.strain.score, at: loadClock())
    }

    /// The theme a HUD scene is built with: the user's options plus this surface's tier and drive pace.
    private var loadedTheme: Theme {
        var loaded = theme
        loaded.options.lowPower = lowPower
        loaded.options.load = loadTier
        loaded.options.pace = paceLevel
        return loaded
    }

    private var requestTracker = AgentRequestTracker()

    private func resolvedCompactOverload(_ next: OverlayPresentation) -> OverloadDynamicsSnapshot? {
        if let live = panel.overloadDynamicsSnapshot { return live }
        let screen = model.screen
        let now = loadClock()
        if !compactOverloadPrimed {
            compactOverloadDynamics.prime(sample: screen.sample, formFactor: screen.hardware.formFactor,
                                          strain: next.strain, at: now)
            compactOverloadPrimed = true
        } else {
            compactOverloadDynamics.ingest(sample: screen.sample, formFactor: screen.hardware.formFactor,
                                           strain: next.strain, ice: next.ice, options: theme.options,
                                           lowPower: lowPower, at: now)
        }
        return compactOverloadDynamics.snapshot
    }

    private func makeState(_ next: OverlayPresentation, width: CGFloat) -> SwiftalOverlayState {
        evaluateLoad(next)
        let fans = next.style == .xray ? MacAnatomyLayout(next.formFactor).fans.count : 0
        let bank = panel.hudFanRotors(fanCount: fans, readings: next.cutaway, allowMotion: allowsMotion,
                                      blades: SwiftalMacSchematic.bladeCount)
        let rotors: [GPURotor] = (fans > 0 && !theme.options.reduceMotion) ? bank : []
        return SwiftalOverlayState(presentation: next, theme: loadedTheme, availableWidth: width, fanRotors: rotors,
                                   sparkPhaseOverride: allowsMotion ? nil : next.sparkPhase,
                                   update: panel.softwareUpdate,
                                   overloadDynamics: resolvedCompactOverload(next))
    }

    private func compactLayer(_ next: OverlayPresentation, width: CGFloat) -> SwiftalDeckLayer {
        var state = makeState(next, width: width)
        if next.style == .xray, model.screen.panelAppearance == .cydeck {
            requestTracker.ingest(model.screen, now: Date(), uptimeNS: Proc.nowNs(), gpuNow: GPUMotionClock.now(),
                                  animated: !CollaborationPresentation.usesStatic(loadedTheme.options))
            state.requests.active = requestTracker.requests.active
        }
        return SwiftalDeckLayer(expansion: 0, hud: state, corner: model.overlayOptions.corner)
    }

    /// The persisted compact HUD frame for `size` (corner + inward offset on the saved display).
    private func compactFrame(for size: CGSize) -> CGRect? {
        let options = model.overlayOptions
        guard let screen = NSScreen.screens.first(where: { $0.overlayID == options.displayID })
                ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
        return OverlayPlacement.frame(size: size, corner: options.corner,
                                      offset: CGPoint(x: options.offsetX, y: options.offsetY),
                                      visibleFrame: screen.visibleFrame)
    }

    /// The places that the open panel can take, at the size of the taller theme: first where it is or opens from the HUD,
    /// then under the status item, where a theme without a HUD opens.
    var openAreas: [CGRect] {
        func size(on screen: NSScreen) -> CGSize { S.fit(CGSize(width: S.panelWidth, height: S.panelHeight), on: screen) }
        let button = statusItemFrame() ?? .zero
        var areas: [CGRect] = []
        if mode != .hidden, let screen = window.screen {
            let size = size(on: screen), visible = screen.visibleFrame
            areas.append(mode == .compact
                ? OverlayPanelPlacement.morphFrame(for: size, over: window.frame, corner: model.overlayOptions.corner,
                                                   visibleFrame: visible)
                : CGRect(x: window.frame.minX, y: max(visible.minY, window.frame.maxY - size.height),
                         width: size.width, height: size.height))
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(button) }) ?? NSScreen.main {
            let size = size(on: screen)
            areas.append(CGRect(origin: OverlayPanelPlacement.menuBarOrigin(for: size, under: button,
                                                                            visibleFrame: screen.visibleFrame), size: size))
        }
        return areas
    }

    private func showCompact(launch: Bool) {
        defer { checkpoint() }
        guard enabled, !asleep, !inactive else { return }
        let next = makePresentation()
        guard let frame = compactFrame(for: next.estimatedSize()), let host = panel.attachCompactSurface() else { return }
        generation &+= 1
        origin = .hud
        mode = .compact
        requestTracker = AgentRequestTracker()
        setExpansion(0)
        panel.onSurfaceBecameVisible?()
        host.engine.withBatchedUpdates {
            setWindowFrame(frame)
            presentation = next
            placement = model.overlayOptions
            panel.setDeck(compactLayer(next, width: frame.width))
        }
        configureCompactSurface(host, next)
        panel.syncWindowShadow()
        pendingLaunch = launch && allowsCompactCRT
        window.orderFrontRegardless()
        hudFocus.resetState()
        updateCompactEffect(next)
        reconcileHoverMonitor()
    }

    private func refreshCompact(reposition: Bool) {
        guard let host = panel.swiftalHostView ?? panel.attachCompactSurface() else { return }
        let options = model.overlayOptions
        let next = makePresentation()
        let size = next.estimatedSize()
        host.engine.withBatchedUpdates {
            let restSize = bloomRestFrame?.size ?? window.frame.size
            if reposition || placement != options || restSize != size {
                resetBloomImmediate()
                // Style and badge changes resize in place; corner, display and offset moves stay instant.
                let samePlace = placement.map { var anchored = $0; anchored.style = options.style; return anchored == options } ?? false
                position(size, animated: !reposition && samePlace)
            }
            if presentation != next {
                presentation = next
                configureCompactSurface(host, next)
            }
            let layer = compactLayer(next, width: (bloomRestFrame ?? window.frame).width)
            if panel.deck != layer { panel.setDeck(layer) }
        }
        updateCompactEffect(next)
    }

    private func position(_ size: CGSize, animated: Bool) {
        guard let frame = compactFrame(for: size) else { return }
        placement = model.overlayOptions
        syncDrawableGravity(on: panel.swiftalHostView, corner: model.overlayOptions.corner)
        let previous = window.frame
        let canAnimate = animated && !updateOwnsInput && isCompactVisible && allowsMotion && previous.size != frame.size
        finishFrameAnimation()
        if window.frame != frame { setWindowFrame(frame) }
        if canAnimate { startFrameAnimation(from: previous, to: window.frame) }
    }

    private func updateCompactEffect(_ next: OverlayPresentation) {
        let visible = isCompactVisible
        model.setOverlayVisible(visible)
        guard visible, let host = panel.swiftalHostView else {
            stopCompactMotion()
            return
        }
        let cyber = allowsCompactCRT
        if !cyber { cancelHUDTransition() }
        if cyber && pendingLaunch && allowsMotion {
            playLaunch(on: host)
        }
        pendingLaunch = false
        let power = transition == .powerOn || transition == .powerOff
        let overdrive = next.strain.tier == .cyberpsychosis
        let viewport = CGSize(width: window.frame.width, height: next.estimatedSize().height)
        let tear = cyber && next.style == .xray ? Self.schematicTearRect(viewport: viewport) : .zero
        let overload = panel.overloadDynamicsSnapshot?.cascade
            ?? (compactOverloadPrimed ? compactOverloadDynamics.snapshot.cascade : nil)
        var effect: CRTScreenEffect = cyber && model.crtEffectEnabled
            ? .overlay(options: theme.options, launching: false,
                       overdrive: overdrive && allowsMotion && !power,
                       strain: power ? nil : next.strain, tearRect: tear,
                       ice: model.iceShield, overload: overload) : .off
        // X-Ray HUD caps fury vignette at 0.45 at Stage 4 so compact metrics stay crisp (§5.1).
        if next.style == .xray && effect.furyVignette > 0.45 { effect.furyVignette = 0.45 }
        host.setScreenEffect(effect)
        host.animationSuspended = !allowsMotion
        // Never a reduced loop rate: motion runs at the full loop rate or is locked and drawn on demand.
        if !allowsMotion {
            host.frameRatePolicy = .onDemand
        } else if let override = Self.configuredOverlayFPS {
            host.frameRatePolicy = .capped(override)
        } else {
            host.frameRatePolicy = .capped(Int(Motion.loopFPS))
        }
    }

    /// X-Ray miniature cutaway in HUD UV. The gauge (x ≥ 90) and every metric cell stay outside the tear.
    static func schematicTearRect(viewport: CGSize) -> SIMD4<Float> {
        guard viewport.width > 100, viewport.height > 90 else { return .zero }
        let w = Float(viewport.width), h = Float(viewport.height)
        return SIMD4(4 / w, 5 / h, 86 / w, 83 / h)
    }

    private static let configuredOverlayFPS: Int? = {
        guard let raw = ProcessInfo.processInfo.environment["CYDECK_OVERLAY_FPS"],
              let fps = Int(raw), (1...120).contains(fps) else { return nil }
        return fps
    }()

    private func playLaunch(on host: SwiftalHostView, resuming: CRTTransition? = nil) {
        guard allowsCompactCRT, allowsMotion else { return }
        transition = .powerOn
        transitionID &+= 1
        let effect = resuming ?? CRTMath.transition(.powerOn)
        hudCRT = effect
        checkpoint()
        host.playCRTTransition(effect) { [weak self, transitionID] in
            guard let self, self.enabled, self.mode == .compact, self.transitionID == transitionID,
                  let next = self.presentation, self.panel.swiftalHostView != nil else { return }
            self.transition = nil
            self.hudCRT = nil
            self.updateCompactEffect(next)
        }
    }

    private func cancelHUDTransition() {
        guard transition != nil else { return }
        transitionID &+= 1
        panel.swiftalHostView?.stopCRTTransition()
        transition = nil
        hudCRT = nil
    }

    /// HUD turned off while compact: a CRT power-off, then the deck hides (`0 B` GPU retained).
    private func powerOffCompact(resuming: CRTTransition? = nil) {
        resetBloomImmediate()
        model.setOverlayVisible(false)
        guard allowsCompactCRT, allowsMotion, isCompactVisible || window.isVisible && window.occlusionState.contains(.visible),
              let host = panel.swiftalHostView else {
            finishHide()
            return
        }
        guard transition != .powerOff else { return }
        transition = .powerOff
        host.setScreenEffect(model.crtEffectEnabled
            ? .overlay(options: theme.options, launching: false, overdrive: false) : .off)
        host.animationSuspended = false
        host.frameRatePolicy = .capped(Int(Motion.loopFPS))
        transitionID &+= 1
        let effect = resuming ?? CRTMath.transition(.powerOff)
        hudCRT = effect
        checkpoint()
        host.playCRTTransition(effect) { [weak self, transitionID] in
            guard let self, self.transitionID == transitionID else { return }
            self.transition = nil
            self.hudCRT = nil
            if self.enabled { self.sync() } else { self.finishHide() }
        }
    }

    private func stopCompactMotion() {
        guard mode == .compact else { return }
        finishFrameAnimation()
        cancelHUDTransition()
        panel.freezeFanRotors()
        panel.swiftalHostView?.animationSuspended = true
        panel.swiftalHostView?.frameRatePolicy = .onDemand
    }

    private func configureCompactSurface(_ host: SwiftalHostView, _ next: OverlayPresentation) {
        let opaque = !theme.options.gutterEffects && !next.isLowPower
        host.updateClearColor(opaque ? Ink.ground.rgba : .clear)
        host.layer?.cornerRadius = next.isLowPower ? 0 : next.style.cornerRadius
        syncDrawableGravity(on: host, corner: model.overlayOptions.corner)
        window.setAccessibilityLabel(L10n.text("hud.label"))
    }

    /// Pins both AppKit `layerContentsPlacement` and Core Animation `contentsGravity` to the anchored corner
    /// (never `.scaleAxesIndependently` / `.resize`). Without `layerContentsPlacement`, AppKit silently resets
    /// `CAMetalLayer.contentsGravity` back to `.resize` inside `NSView.setFrameSize`, squashing/stretching the
    /// retained frontbuffer for 1 frame on window resize.
    private func syncDrawableGravity(on host: SwiftalHostView?, corner: OverlayCorner) {
        guard let host, let layer = host.metalView.layer else { return }
        let placement = corner.layerContentsPlacement
        host.layerContentsPlacement = placement
        host.metalView.layerContentsPlacement = placement
        layer.contentsGravity = corner.contentsGravity
        layer.masksToBounds = true
    }

    private func configurePanelSurface(_ host: SwiftalHostView?) {
        host?.updateClearColor(.clear)
        host?.layer?.cornerRadius = CydeckDeckPanel.cornerRadius
        syncDrawableGravity(on: host, corner: .topLeft)
        window.setAccessibilityLabel(L10n.text("menu.popover"))
    }

    /// Keeps the Metal host layer corner radius aligned 1:1 with the single pure-Swiftal `.glassPanel` bezel
    /// on every flight frame (`hudRadius → panelRadius`), with zero AppKit glass sibling views.
    private func syncHostCornerRadius(for layer: SwiftalDeckLayer) {
        let g = SwiftalMorphState.geometry(layer.expansion)
        let hudRadius = Float((layer.hud?.presentation.style ?? model.overlayOptions.style).cornerRadius)
        let panelRadius = Float(CydeckDeckPanel.cornerRadius)
        panel.swiftalHostView?.layer?.cornerRadius = CGFloat(SwiftalSharedComponents.lerp(hudRadius, panelRadius, g))
    }

    private func setWindowFrame(_ frame: CGRect) {
        positioning = true
        defer { positioning = false }
        window.setFrame(frame, display: false)
    }

    private func setExpansion(_ value: Float) {
        expansion = value
        window.expansion = value
    }

    // MARK: - Compact gestures

    // Only a press that starts and ends on the same action may activate it.
    // A HUD status button uses the same routing without blocking the rest of the HUD.
    private func handleUpdatePointer(_ event: NSEvent, notice: UpdateNotice) -> Bool {
        let exclusive = updateOwnsInput
        let captured = updatePress != nil
        let point = pointerLocation(event)
        let display = Point2D(x: Float(point.x - window.frame.minX), y: Float(window.frame.maxY - point.y))
        let id = notice.phase == .ready ? "update.install" : "update.retry"
        guard !suspended, mode == .compact || mode == .expanded, notice.phase.action != nil, !notice.assembling,
              let host = panel.swiftalHostView,
              let box = host.engine.latestScene?.accessibilityNodes.first(where: { $0.identifier == id })?.frame
        else { updatePress = nil; return exclusive || captured }
        let local = host.metalView.renderer.scenePoint(fromDisplay: display)
        guard box.contains(local) else {
            updatePress = nil
            return exclusive || captured
        }
        if event.type == .leftMouseDown {
            updatePress = (notice, point)
            return true
        }
        guard let press = updatePress, press.notice == notice,
              hypot(point.x - press.start.x, point.y - press.start.y) < HUDPointerGesture.dragThreshold
        else { updatePress = nil; return exclusive || captured }
        if event.type == .leftMouseUp {
            updatePress = nil
            _ = host.engine.handleTap(at: local)
        }
        return true
    }

    private func handlePointer(_ event: NSEvent) -> Bool {
        if let notice = panel.altUpdate, updateOwnsInput || (mode == .compact && notice.phase.action != nil),
           handleUpdatePointer(event, notice: notice) { return true }
        guard mode == .compact else { return event.type == .leftMouseDown && panel.swallows(event) }
        guard !suspended else { return true }
        let point = pointerLocation(event)
        switch event.type {
        case .leftMouseDown:
            // Pause hover dwell & bloom without snapping back yet: a click hands off smoothly from the swollen rect,
            // while crossing the drag threshold immediately snaps back to the unscaled rest frame.
            hoverExpandTask?.cancel()
            hoverExpandTask = nil
            stopBloomDisplayLink()
            finishFrameAnimation()
            gesture = HUDPointerGesture(at: point, frame: bloomRestFrame ?? window.frame)
        case .leftMouseDragged:
            cancelHoverExpand(animateBloomBack: false)
            guard var next = gesture else { return true }
            if let frame = next.move(to: point) {
                positioning = true
                window.setFrameOrigin(frame.origin)
                positioning = false
            }
            gesture = next
        case .leftMouseUp:
            guard var next = gesture else { return true }
            gesture = nil
            switch next.end(at: point) {
            case .click: expand()
            case .drag(let frame):
                resetBloomImmediate()
                commitDrag(frame)
            }
        default:
            return false
        }
        return true
    }

    /// Snap magnetically to the nearest corner and persist the inward offset in `OverlayHUDOptions`.
    private func commitDrag(_ frame: CGRect) {
        if window.frame.origin != frame.origin { setWindowFrame(CGRect(origin: frame.origin, size: window.frame.size)) }
        guard let screen = window.screen ?? NSScreen.main else { return }
        let snap = OverlayPlacement.snapped(frame: window.frame, visibleFrame: screen.visibleFrame)
        let next = OverlayHUDOptions(isEnabled: true, corner: snap.corner, offsetX: Double(snap.offset.x),
                                     offsetY: Double(snap.offset.y), displayID: screen.overlayID,
                                     style: model.overlayOptions.style, surfaceLock: model.overlayOptions.surfaceLock)
        if next == model.overlayOptions {
            refreshCompact(reposition: true)
        } else {
            model.setOverlayOptions(next)
        }
    }

    // MARK: - Expand / collapse

    /// Compact → expanded in place: one frame change to `panelFrame`, then `expansion 0 → 1`.
    func expand(menuBarFallback buttonFrame: CGRect? = nil, screen fallbackScreen: NSScreen? = nil) {
        guard !suspended, !updateOwnsInput || mode == .hidden else { return }
        destination = nil
        awaitsPointer = false
        if mode == .hidden {
            guard enabled else {
                openFromMenuBar(under: buttonFrame ?? .zero, screen: fallbackScreen)
                return
            }
            showCompact(launch: false)
        }
        guard mode == .compact, let screen = window.screen ?? NSScreen.main,
              let host = panel.swiftalHostView, let hud = presentation else {
            if mode == .hidden { openFromMenuBar(under: buttonFrame ?? .zero, screen: fallbackScreen) }
            return
        }
        generation &+= 1
        gesture = nil
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        cancelAutoCollapse()
        stopCompactMotion()
        model.setOverlayVisible(false)
        let restHudFrame = bloomRestFrame ?? window.frame
        let flightBloomScale = max(1, bloomScale)
        let corner = model.overlayOptions.corner
        panel.resize(on: screen)
        let panelFrame = OverlayPanelPlacement.morphFrame(for: panel.size, over: restHudFrame, corner: corner,
                                                          visibleFrame: screen.visibleFrame)
        origin = .hud
        mode = .expanding
        expandedFrame = panelFrame
        // The standard deck lands on `Z0 SYS` at its top, so the flight meets live Z0 nodes 1:1.
        panel.prepareForHUDExpand()
        panel.open(on: screen, suppressCRTTransition: true)
        let rect = HUDElementGeometry.hudRectInPanel(hudFrame: restHudFrame, panelFrame: panelFrame)
        let gen = generation
        let panelViewport = Size2D(width: Float(panelFrame.width), height: Float(panelFrame.height))

        panel.reconcile()
        let canFly = allowsMotion && panel.isExposed
        guard canFly else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncDrawableGravity(on: host, corner: corner)
            clearBloomStateWithoutReposition(on: host)
            hudFocus.update(pointer: nil, on: host, options: theme.options,
                            panelHeight: Float(restHudFrame.height), compactHUD: true, animatedExit: false)
            host.layer?.cornerRadius = hud.style.cornerRadius
            setWindowFrame(panelFrame)
            host.frame = panel.controller.view.bounds
            CATransaction.commit()
            settleExpanded()
            return
        }
        // Build flight HUD presentation from the panel's exact live snapshot so CPU/GPU/NET values never jump.
        let syncedHUD: OverlayPresentation
        if var snapshot = panel.appliedData?.screen {
            snapshot.revision = 0
            syncedHUD = OverlayPresentation(screen: snapshot, agentActiveRecently: model.agentActiveRecently,
                                            options: theme.options)
        } else {
            syncedHUD = hud
        }
        let settle = again { $0.settleExpanded() }
        pendingFlight = { [weak self] in
            guard let self, self.generation == gen, self.mode == .expanding else { return }
            self.generation &+= 1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.syncDrawableGravity(on: host, corner: corner)
            self.clearBloomStateWithoutReposition(on: host)
            self.hudFocus.update(pointer: nil, on: host, options: self.theme.options,
                                 panelHeight: Float(restHudFrame.height), compactHUD: true, animatedExit: false)
            host.layer?.cornerRadius = hud.style.cornerRadius
            self.setWindowFrame(panelFrame)
            host.frame = self.panel.controller.view.bounds
            CATransaction.commit()
            settle()
        }
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen, self.mode == .expanding else { return }
            let targets = await self.panel.extractMorphTargets()
            guard self.generation == gen, self.mode == .expanding else { return }
            let flightLayer = SwiftalDeckLayer(expansion: 0, hud: self.makeState(syncedHUD, width: restHudFrame.width),
                                               hudRectInPanel: rect, corner: corner,
                                               startScale: 1, targets: targets,
                                               isCollapsing: false)
            await host.engine.update(viewport: panelViewport) {
                self.panel.setDeck(flightLayer)
            } apply: { commit in
                guard self.generation == gen, self.mode == .expanding else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncDrawableGravity(on: host, corner: corner)
                self.clearBloomStateWithoutReposition(on: host)
                self.hudFocus.update(pointer: nil, on: host, options: self.theme.options,
                                     panelHeight: Float(restHudFrame.height), compactHUD: true, animatedExit: false)
                host.layer?.cornerRadius = hud.style.cornerRadius
                self.window.hasShadow = false
                self.setWindowFrame(panelFrame)
                host.frame = self.panel.controller.view.bounds
                _ = commit()
                self.applyCornerScale(flightBloomScale, corner: corner, on: host)
                self.syncHostCornerRadius(for: self.panel.deck)
                CATransaction.commit()
            }
            guard self.generation == gen, self.mode == .expanding, self.panel.deck.isFlying else {
                if self.generation == gen, self.mode == .expanding {
                    self.pendingFlight = nil
                    settle()
                }
                return
            }
            self.pendingFlight = nil
            self.startFlight(from: 0, to: 1, duration: Motion.deckExpand, bloomScale: flightBloomScale, corner: corner) { [weak self] _ in
                guard self?.generation == gen else { return }
                settle()
            }
        }
    }

    private func settleExpanded() {
        defer { checkpoint() }
        stopFlight()
        mode = .expanded
        setExpansion(1)
        let host = panel.swiftalHostView
        if let host {
            host.engine.withBatchedUpdates { panel.setDeck(SwiftalDeckLayer()) }
            host.engine.startLayout()
        } else {
            panel.setDeck(SwiftalDeckLayer())
        }
        configurePanelSurface(host)
        panel.syncWindowShadow()
        window.invalidateShadow()
        followHUD()
        orderFront()
        if let host { window.makeFirstResponder(host.metalView) }
        reconcileHoverMonitor()
        handlePointerMoved(currentPointer())
        showDestination()
    }

    /// Expanded → compact: the `0.12 s` Z-return to `Z0` (from Z1/Z2), then `expansion 1 → 0`, then one frame
    /// change to the exact HUD frame. With the HUD off the deck hides instead.
    func collapse(manual: Bool = false) {
        panel.settleTheme()
        guard !suspended, !updateOwnsInput else { return }
        switch mode {
        case .expanded:
            break
        case .expanding:
            stopFlight()
        default:
            return
        }
        cancelHoverTasks()
        if manual { requirePointerExitBeforeHoverExpand = true }
        guard enabled else {
            hide()
            return
        }
        generation &+= 1
        let gen = generation
        reopen = nil
        mode = .collapsing
        stopOutsideClickMonitor()
        reconcileHoverMonitor()
        panel.returnToSystemStratum { [weak self] in
            guard let self, self.generation == gen, self.mode == .collapsing else { return }
            self.flyToHUD()
        }
    }

    private func flyToHUD() {
        let next = makePresentation()
        let size = next.estimatedSize()
        let options = model.overlayOptions
        let deckFrame = window.frame
        let screen = window.screen ?? NSScreen.main
        var target = compactFrame(for: size) ?? CGRect(origin: deckFrame.origin, size: size)
        var corner = options.corner
        let moved = expandedFrame.map { hypot($0.minX - deckFrame.minX, $0.minY - deckFrame.minY) > 0.5 } ?? false
        if origin == .hud, moved, let screen {
            // The user moved the expanded deck: the HUD lands in the same corner of the moved deck, snapped and
            // persisted like a compact drag.
            let visible = screen.visibleFrame
            let anchored = OverlayPanelPlacement.hudFrame(for: size, anchoredIn: deckFrame, corner: corner,
                                                          visibleFrame: visible)
            let snap = OverlayPlacement.snapped(frame: anchored, visibleFrame: visible)
            corner = snap.corner
            let persisted = OverlayHUDOptions(isEnabled: true, corner: snap.corner, offsetX: Double(snap.offset.x),
                                              offsetY: Double(snap.offset.y), displayID: screen.overlayID,
                                              style: options.style, surfaceLock: options.surfaceLock)
            model.setOverlayOptions(persisted)
            target = OverlayPlacement.frame(size: size, corner: snap.corner, offset: snap.offset, visibleFrame: visible)
        }
        guard let host = panel.swiftalHostView, panel.isExposed, allowsMotion,
              deckFrame.contains(target) else {
            landCompact(target, next)
            return
        }
        let departure = model.overlayOptions
        let rect = HUDElementGeometry.hudRectInPanel(hudFrame: target, panelFrame: deckFrame)
        let gen = generation
        let finalTarget = target
        let finalCorner = corner
        pendingFlight = { [weak self] in
            guard let self, self.generation == gen, self.mode == .collapsing else { return }
            self.generation &+= 1
            let moved = self.model.overlayOptions != departure
            self.landCompact(moved ? self.compactFrame(for: size) ?? finalTarget : finalTarget, next, immediate: true)
        }
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen, self.mode == .collapsing else { return }
            let targets = await self.panel.extractMorphTargets()
            guard self.generation == gen, self.mode == .collapsing else { return }
            let collapseLayer = SwiftalDeckLayer(expansion: 1, hud: self.makeState(next, width: finalTarget.width),
                                                 hudRectInPanel: rect, corner: finalCorner, targets: targets,
                                                 isCollapsing: true)
            await host.engine.update {
                self.panel.setDeck(collapseLayer)
            } apply: { commit in
                guard self.generation == gen, self.mode == .collapsing else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncDrawableGravity(on: host, corner: finalCorner)
                self.window.hasShadow = false
                self.syncHostCornerRadius(for: collapseLayer)
                _ = commit()
                CATransaction.commit()
            }
            guard self.generation == gen, self.mode == .collapsing else { return }
            self.pendingFlight = nil
            self.startFlight(from: 1, to: 0, duration: Motion.deckCollapse) { [weak self] immediate in
                guard let self, self.generation == gen else { return }
                // The person can choose another corner during the flight.
                let moved = self.model.overlayOptions != departure
                self.landCompact(moved ? self.compactFrame(for: size) ?? finalTarget : finalTarget, next, immediate: immediate)
            }
        }
    }

    private func landCompact(_ target: CGRect, _ departure: OverlayPresentation, immediate: Bool = false) {
        stopFlight()
        guard enabled, let host = panel.swiftalHostView ?? panel.attachCompactSurface() else {
            finishHide()
            return
        }
        let changed = departure.isLowPower != lowPower
        let next = changed ? makePresentation() : departure
        let frame = changed ? compactFrame(for: next.estimatedSize()) ?? target : target
        let compactViewport = Size2D(width: Float(frame.width), height: Float(frame.height))
        // The panel has shown the requests until now.
        requestTracker = AgentRequestTracker()
        let layer = compactLayer(next, width: frame.width)

        func finishCompact() {
            panel.syncWindowShadow()
            window.invalidateShadow()
            window.orderFrontRegardless()
            hudFocus.resetState()
            updateCompactEffect(next)
            reconcileHoverMonitor()
            checkpoint()
            runReopen()
        }

        if immediate || !allowsMotion || !window.isVisible || window.frame == frame {
            panel.endExposureKeepingSurface()
            mode = .compact
            origin = .hud
            setExpansion(0)
            presentation = next
            placement = model.overlayOptions
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncDrawableGravity(on: host, corner: model.overlayOptions.corner)
            setWindowFrame(frame)
            host.engine.setViewport(compactViewport)
            host.engine.withBatchedUpdates { panel.setDeck(layer) }
            host.engine.startLayout()
            configureCompactSurface(host, next)
            CATransaction.commit()
            finishCompact()
            return
        }

        let gen = generation
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen else { return }
            await host.engine.update(viewport: compactViewport) {
                self.panel.setDeck(layer)
            } apply: { commit in
                guard self.generation == gen else { return }
                self.panel.endExposureKeepingSurface()
                self.mode = .compact
                self.origin = .hud
                self.setExpansion(0)
                self.presentation = next
                self.placement = self.model.overlayOptions
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncDrawableGravity(on: host, corner: self.model.overlayOptions.corner)
                self.setWindowFrame(frame)
                _ = commit()
                self.configureCompactSurface(host, next)
                CATransaction.commit()
            }
            guard self.generation == gen, self.mode == .compact else { return }
            finishCompact()
        }
    }

    /// HUD off: open the full deck anchored under the status item (`expansion = 1`). An outside click closes CYDECK,
    /// not the DEM board.
    func openFromMenuBar(under buttonFrame: CGRect, screen: NSScreen?) {
        guard !suspended, mode == .hidden else { return }
        let screen = screen ?? NSScreen.main
        panel.resize(on: screen)
        let visible = screen?.visibleFrame ?? CGRect(origin: .zero, size: panel.size)
        let origin = OverlayPanelPlacement.menuBarOrigin(for: panel.size, under: buttonFrame, visibleFrame: visible)
        presentExpanded(frame: CGRect(origin: origin, size: panel.size), screen: screen, receiving: false)
    }

    private func presentExpanded(frame: CGRect, screen: NSScreen?, receiving: Bool) {
        defer { checkpoint() }
        generation &+= 1
        origin = receiving && enabled ? .hud : .menuBar
        mode = .expanded
        expandedFrame = origin == .hud ? frame : nil
        setExpansion(1)
        panel.setDeck(SwiftalDeckLayer())
        setWindowFrame(frame)
        panel.syncWindowShadow()
        panel.open(on: screen, suppressCRTTransition: receiving)
        if receiving { window.orderFrontRegardless() }
        else { orderFront() }
        panel.reconcile()
        configurePanelSurface(panel.swiftalHostView)
        window.invalidateShadow()
        if origin == .menuBar { startOutsideClickMonitor() }
    }

    /// HUD off: close the deck (CRT power-off when animated), then order it out and retire the one host view.
    func hide() {
        panel.settleTheme()
        guard mode != .hidden else { return }
        generation &+= 1
        reopen = nil
        stopFlight()
        stopOutsideClickMonitor()
        let gen = generation
        guard !theme.options.reduceMotion, panel.shown, panel.isExposed, window.isVisible else {
            finishHide()
            return
        }
        mode = .collapsing
        panel.requestClose { [weak self] in
            guard let self, self.generation == gen else { return }
            self.finishHide()
        }
    }

    private func finishHide() {
        defer { checkpoint() }
        stopFlight()
        stopOutsideClickMonitor()
        cancelHoverTasks(animateBloomBack: false)
        stopHoverMonitor()
        resetBloomImmediate()
        hudFocus.resetState()
        requirePointerExitBeforeHoverExpand = false
        transitionID &+= 1
        transition = nil
        hudCRT = nil
        gesture = nil
        mode = .hidden
        setExpansion(0)
        window.orderOut(nil)
        panel.retireSurface()
        panel.setDeck(SwiftalDeckLayer())
        presentation = nil
        placement = nil
        compactOverloadDynamics.reset()
        compactOverloadPrimed = false
        model.setOverlayVisible(false)
        if updateOwnsInput { presentUpdate() }
        runReopen()
    }

    // MARK: - Flight

    private func startFlight(from: Float, to: Float, duration: CFTimeInterval,
                             bloomScale: CGFloat = 1, corner: OverlayCorner = .bottomRight,
                             completion: @escaping @MainActor (Bool) -> Void) {
        stopFlight()
        if let host = panel.swiftalHostView {
            host.animationSuspended = false
            host.frameRatePolicy = .capped(Int(Motion.oneShotFPS))
        }
        let epoch = resumeFlightAt.map { min(GPUMotionClock.now(), $0) }
        resumeFlightAt = nil
        flight = Flight(from: from, to: to, start: epoch ?? GPUMotionClock.now(), duration: duration,
                        bloomScale: bloomScale, corner: corner, completion: completion)
        let link = window.displayLink(target: self, selector: #selector(stepFlight(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        checkpoint()
        if epoch != nil { advanceFlight(to: GPUMotionClock.now()) }
    }

    @objc private func stepFlight(_ link: CADisplayLink) {
        advanceFlight(to: GPUMotionClock.now())
    }

    /// Advances the running flight to `time` (the display link calls this every frame).
    /// Uses a single cubic ease-out (`geometry` is linear in `expansion`) so both expand and collapse respond
    /// immediately on frame 1 and cushion smoothly into their endpoints with zero double-easing.
    func advanceFlight(to time: CFTimeInterval) {
        guard let flight else { return }
        let raw = min(1, max(0, (time - flight.start) / flight.duration))
        var layer = panel.deck
        let eased = 1 - pow(1 - raw, 3)
        let value = flight.from + (flight.to - flight.from) * Float(eased)
        setExpansion(value)
        layer.expansion = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let host = panel.swiftalHostView {
            host.engine.withBatchedUpdates { panel.setDeck(layer) }
            host.engine.startLayout()
            if flight.bloomScale > 1.0005 {
                let settle = CGFloat(SwiftalSharedComponents.smoothstep(0, 0.24, value))
                let s = flight.bloomScale + (1 - flight.bloomScale) * settle
                applyCornerScale(s, corner: flight.corner, on: host)
            }
        } else {
            panel.setDeck(layer)
        }
        syncHostCornerRadius(for: layer)
        CATransaction.commit()
        if raw >= 1 {
            stopFlight()
            flight.completion(false)
        }
    }

    /// Lands the running flight on its endpoint at once (Reduce Motion turned on mid-flight, tests).
    func completeFlight() {
        if let pending = pendingFlight {
            pendingFlight = nil
            pending()
            return
        }
        guard let flight else { return }
        stopFlight()
        flight.completion(true)
    }

    private func stopFlight() {
        pendingFlight = nil
        link?.invalidate()
        link = nil
        if let f = flight, f.bloomScale > 1.0005 {
            panel.swiftalHostView?.layer?.transform = CATransform3DIdentity
        }
        flight = nil
    }

    /// Scales `host.layer` uniformly around the HUD's anchored window corner (AppKit bottom-left coordinates).
    private func applyCornerScale(_ scale: CGFloat, corner: OverlayCorner, on host: SwiftalHostView) {
        guard let layer = host.layer else { return }
        if abs(scale - 1) < 0.0005 {
            layer.transform = CATransform3DIdentity
            return
        }
        let w = layer.bounds.width, h = layer.bounds.height
        let px: CGFloat = (corner == .topRight || corner == .bottomRight) ? w : 0
        let py: CGFloat = (corner == .topLeft || corner == .topRight) ? h : 0
        let ax = w * layer.anchorPoint.x
        let ay = h * layer.anchorPoint.y
        var transform = CATransform3DMakeTranslation((px - ax) * (1 - scale), (py - ay) * (1 - scale), 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        layer.transform = transform
    }

    // MARK: - Frame animation (compact)

    private func startFrameAnimation(from old: CGRect, to new: CGRect, start: Double = GPUMotionClock.now()) {
        guard let metal = panel.swiftalHostView?.metalView, let layer = metal.layer,
              new.width > 0, new.height > 0, old.width > 0, old.height > 0 else { return }
        let sx = old.width / new.width, sy = old.height / new.height
        // The anchored HUD corner stays fixed: right/top edges that did not move pin the scale there.
        func pin(_ minEqual: Bool, _ maxEqual: Bool) -> CGFloat { maxEqual ? 1 : minEqual ? 0 : 0.5 }
        let fx = pin(abs(old.minX - new.minX) < 0.5, abs(old.maxX - new.maxX) < 0.5)
        let upward = pin(abs(old.minY - new.minY) < 0.5, abs(old.maxY - new.maxY) < 0.5)
        let fy = metal.superview?.isFlipped == true ? 1 - upward : upward
        let size = metal.bounds.size
        let anchor = layer.anchorPoint
        let tx = (fx - anchor.x) * size.width * (1 - sx)
        let ty = (fy - anchor.y) * size.height * (1 - sy)
        let from = CATransform3DScale(CATransform3DMakeTranslation(tx, ty, 0), sx, sy, 1)
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: from)
        animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        resizeMotion = DeckMotion.Resize(start: start, from: old)
        checkpoint()
        animation.timeOffset = max(0, GPUMotionClock.now() - start)
        animation.duration = Motion.hudFrame
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.isRemovedOnCompletion = true
        layer.add(animation, forKey: Self.frameAnimationKey)
    }

    /// Lands the HUD resize on its final frame at once (drag, expand, hide, Reduce Motion).
    private func finishFrameAnimation() {
        resizeMotion = nil
        panel.swiftalHostView?.metalView.layer?.removeAnimation(forKey: Self.frameAnimationKey)
    }

    // MARK: - Window events

    private func occlusionChanged() {
        switch mode {
        case .compact: sync()
        case .expanded, .expanding, .collapsing:
            let hadHost = panel.swiftalHostView != nil
            panel.reconcile()
            if !hadHost, mode == .expanded { configurePanelSurface(panel.swiftalHostView) }
        case .hidden: break
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss()
        return false
    }

    func windowDidMove(_ notification: Notification) {
        if mode == .expanded && !positioning { checkpoint() }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        guard mode == .expanded, let screen = window.screen else { return }
        panel.resize(on: screen)
        let frame = window.frame
        guard frame.size != panel.size else { return }
        // Keep the top-left corner where the user left it.
        setWindowFrame(CGRect(x: frame.minX, y: frame.maxY - panel.size.height,
                              width: panel.size.width, height: panel.size.height))
        panel.reconcile()
    }

    private func followTheme() {
        guard panel.appearance != shownAppearance else { return }
        shownAppearance = panel.appearance
        pendingLaunch = false
        cancelHUDTransition()
        if mode == .compact || shownAppearance == .dem { hostingView?.setScreenEffect(.off) }
        themeChanged()
        panel.updateAppearanceChanged()
    }

    /// The theme decides whether a HUD may exist, before `sync()` compares the HUD option.
    private func themeChanged() {
        enabled = wantsHUD
        if !enabled && isFlightRunning { completeFlight() }
        guard mode == .expanded else { return }
        followHUD()
        fitPanelWindow()
    }

    /// An open panel folds into the HUD while there is one. Without a HUD it closes like one from the menu bar.
    private func followHUD() {
        guard mode == .expanded, (origin == .hud) != enabled else { return }
        origin = enabled ? .hud : .menuBar
        expandedFrame = nil
        if enabled { stopOutsideClickMonitor() } else { startOutsideClickMonitor() }
    }

    /// The panels of the two themes differ in height. The top-left corner stays, unless the panel would
    /// leave the display.
    private func fitPanelWindow() {
        guard mode == .expanded, let screen = window.screen ?? NSScreen.main else { return }
        let host = panel.swiftalHostView
        let old = window.frame
        let size = panel.prepareResize(on: screen)
        guard old.size != size else {
            panel.syncSurface()
            return
        }
        let visible = screen.visibleFrame
        // A theme change that turned back gives the window the place that it had before.
        let top = old.maxY - panel.pointDrop
        let y = max(visible.minY, min(top - size.height, visible.maxY - size.height))
        let targetFrame = CGRect(x: old.minX, y: y, width: size.width, height: size.height)

        if let host, panel.shift == nil, panel.isExposed, allowsMotion, !panel.lowPower,
           window.isVisible, window.occlusionState.contains(.visible) {
            let gen = generation
            let nextViewport = Size2D(width: Float(size.width), height: Float(size.height))
            Task { @MainActor [weak self] in
                // Another screen may have asked for another size in the meantime.
                guard let self, self.generation == gen, self.mode == .expanded, self.panel.size == size else { return }
                await host.engine.update(viewport: nextViewport) {
                    self.panel.syncSurface()
                } apply: { commit in
                    guard self.generation == gen, self.mode == .expanded, self.panel.size == size else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.syncDrawableGravity(on: host, corner: .topLeft)
                    self.setWindowFrame(targetFrame)
                    host.frame = self.panel.controller.view.bounds
                    self.syncDrawableGravity(on: host, corner: .topLeft)
                    _ = commit()
                    CATransaction.commit()
                }
                if self.window.hasShadow { self.window.invalidateShadow() }
                self.checkpoint()
            }
            return
        } else {
            // A theme change, hidden/occluded panel, or still mode resizes synchronously without waiting for an async scene pass.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncDrawableGravity(on: host, corner: .topLeft)
            setWindowFrame(targetFrame)
            host?.frame = panel.controller.view.bounds
            panel.syncSurface()
            CATransaction.commit()
        }
        if window.hasShadow { window.invalidateShadow() }
        checkpoint()
    }

    private func startOutsideClickMonitor() {
        stopOutsideClickMonitor()
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClick(at: NSEvent.mouseLocation, window: nil) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            if let self, event.window !== self.window {
                let point = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
                self.outsideClick(at: point, window: event.window)
            }
            return event
        }
        outsideClickMonitor = AnyCancellable {
            if let global { NSEvent.removeMonitor(global) }
            if let local { NSEvent.removeMonitor(local) }
        }
    }

    func outsideClick(at point: CGPoint, window other: NSWindow?) {
        guard panel.appearance.closesOnOutsideClick, origin == .menuBar, mode == .expanded, !updateOwnsInput,
              !suspended, window.isVisible, !window.frame.contains(point) else { return }
        // The status item toggles on its own (mouse-up); a dismiss here would reopen it.
        if let button = statusItemFrame(), button.contains(point) { return }
        // Other status items and their menus are controls owned by this app.
        // Global clicks from other applications arrive without a local window.
        if let other, other.level == .statusBar || other.level == .popUpMenu { return }
        hide()
    }

    private func stopOutsideClickMonitor() {
        outsideClickMonitor = nil
    }

    // MARK: - Hover expand & auto-collapse

    /// Evaluates a pointer screen position against the current deck mode and `surfaceLock` policy.
    func handlePointerMoved(_ screenPoint: CGPoint) {
        guard !updateOwnsInput, enabled, !suspended, !asleep, !inactive, window.isVisible else {
            cancelHoverTasks()
            return
        }
        let lock = model.overlayOptions.surfaceLock
        switch mode {
        case .compact:
            cancelAutoCollapse()
            if let host = panel.swiftalHostView {
                let wf = window.frame
                let rest = bloomRestFrame ?? wf
                let inside = wf.contains(screenPoint)
                if gesture == nil, inside {
                    let sx = wf.width > 0 ? rest.width / wf.width : 1
                    let sy = wf.height > 0 ? rest.height / wf.height : 1
                    let local = Point2D(x: Float((screenPoint.x - wf.minX) * sx),
                                        y: Float((wf.maxY - screenPoint.y) * sy))
                    let scene = host.metalView.renderer.scenePoint(fromDisplay: local)
                    hudFocus.update(pointer: scene, on: host, options: theme.options,
                                    panelHeight: Float(rest.height), compactHUD: true)
                } else {
                    hudFocus.update(pointer: nil, on: host, options: theme.options,
                                    panelHeight: Float(rest.height), compactHUD: true)
                }
            }
            guard lock == .auto, gesture == nil else {
                cancelHoverExpand()
                return
            }
            if !window.frame.contains(screenPoint) {
                requirePointerExitBeforeHoverExpand = false
                cancelHoverExpand()
                return
            }
            guard !requirePointerExitBeforeHoverExpand, pointerButtons() == 0 else {
                cancelHoverExpand()
                return
            }
            guard hoverExpandTask == nil else { return }
            let delay = hoverExpandDelay
            if allowsMotion {
                finishFrameAnimation()
                if bloomRestFrame == nil { bloomRestFrame = window.frame }
                let seconds = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
                startBloomAnimation(to: 1, duration: max(0.08, seconds))
            }
            hoverExpandTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, self.mode == .compact, self.enabled, !self.suspended, !self.asleep, !self.inactive,
                      !self.updateOwnsInput, self.gesture == nil, self.model.overlayOptions.surfaceLock == .auto,
                      !self.requirePointerExitBeforeHoverExpand, self.pointerButtons() == 0,
                      self.window.isVisible, self.window.frame.contains(self.currentPointer()) else {
                    self?.cancelHoverExpand()
                    return
                }
                self.hoverExpandTask = nil
                self.expand()
            }
        case .expanded:
            cancelHoverExpand()
            guard origin == .hud, lock != .panel else {
                cancelAutoCollapse()
                return
            }
            let activeBounds = window.frame.insetBy(dx: -10, dy: -10)
            let isInside = activeBounds.contains(screenPoint)
            if isInside { awaitsPointer = false }
            if isInside || awaitsPointer || pointerButtons() != 0 {
                cancelAutoCollapse()
                return
            }
            guard autoCollapseTask == nil else { return }
            let delay = autoCollapseDelay
            autoCollapseTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, self.mode == .expanded, self.enabled, self.origin == .hud,
                      !self.suspended, !self.asleep, !self.inactive, !self.updateOwnsInput,
                      self.model.overlayOptions.surfaceLock != .panel, self.pointerButtons() == 0,
                      self.window.isVisible,
                      !self.window.frame.insetBy(dx: -10, dy: -10).contains(self.currentPointer()) else {
                    self?.autoCollapseTask = nil
                    return
                }
                self.autoCollapseTask = nil
                self.collapse(manual: false)
            }
        case .hidden, .expanding, .collapsing:
            cancelHoverTasks()
        }
    }

    private func reconcileHoverMonitor() {
        let shouldMonitor = enabled && !suspended && !asleep && !inactive && (mode == .compact || mode == .expanded)
        if shouldMonitor {
            guard hoverMonitor == nil else { return }
            let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.handlePointerMoved(self.currentPointer())
                }
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                if let self { self.handlePointerMoved(self.currentPointer()) }
                return event
            }
            hoverMonitor = AnyCancellable {
                if let global { NSEvent.removeMonitor(global) }
                if let local { NSEvent.removeMonitor(local) }
            }
        } else {
            cancelHoverTasks()
            stopHoverMonitor()
        }
    }

    private func stopHoverMonitor() {
        hoverMonitor = nil
    }

    private func cancelHoverExpand(animateBloomBack: Bool = true) {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        if animateBloomBack, allowsMotion, mode == .compact, bloomProgress > 0 {
            startBloomAnimation(to: 0, duration: 0.16)
        } else if bloomProgress > 0 || bloomRestFrame != nil {
            resetBloomImmediate()
        }
    }

    private func cancelAutoCollapse() {
        autoCollapseTask?.cancel()
        autoCollapseTask = nil
    }

    private func cancelHoverTasks(animateBloomBack: Bool = true) {
        cancelHoverExpand(animateBloomBack: animateBloomBack)
        cancelAutoCollapse()
    }

    // MARK: - Compact HUD hover bloom (zero layout passes)

    private func startBloomAnimation(to target: CGFloat, duration: CFTimeInterval, start: Double = GPUMotionClock.now()) {
        stopBloomDisplayLink()
        guard let rest = bloomRestFrame, let host = panel.swiftalHostView else { return }
        host.autoresizingMask = []
        host.frame = CGRect(origin: .zero, size: rest.size)
        bloomFrom = bloomProgress
        bloomTo = target
        bloomDuration = max(0.01, duration)
        bloomStartTime = start
        let link = window.displayLink(target: self, selector: #selector(stepBloom(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        bloomLink = link
        checkpoint()
    }

    @objc private func stepBloom(_ link: CADisplayLink) {
        advanceBloom(to: GPUMotionClock.now())
    }

    /// Advances the compact HUD hover-enlargement animation (testable without waiting on real display ticks).
    func advanceBloom(to time: CFTimeInterval) {
        guard bloomLink != nil, let rest = bloomRestFrame, let screen = window.screen ?? NSScreen.main else {
            resetBloomImmediate()
            return
        }
        let raw = min(1.0, max(0.0, (time - bloomStartTime) / bloomDuration))
        let eased = CGFloat(1 - pow(1 - raw, 3))
        bloomProgress = bloomFrom + (bloomTo - bloomFrom) * eased
        let scale = 1 + (Self.maxBloomScale - 1) * bloomProgress
        bloomScale = scale
        let targetFrame = HUDElementGeometry.bloomedScreenFrame(rest, corner: model.overlayOptions.corner,
                                                                scale: scale, visibleFrame: screen.visibleFrame)
        applyBloomGeometry(frame: targetFrame, restSize: rest.size)
        if raw >= 1.0 {
            stopBloomDisplayLink()
            if bloomTo == 0 {
                resetBloomImmediate()
            }
        }
    }

    private func applyBloomGeometry(frame: CGRect, restSize: CGSize) {
        guard restSize.width > 0, restSize.height > 0 else { return }
        let sx = frame.width / restSize.width
        let sy = frame.height / restSize.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        positioning = true
        window.setFrame(frame, display: true)
        positioning = false
        if let host = panel.swiftalHostView, let layer = host.layer {
            host.frame = CGRect(origin: .zero, size: restSize)
            let anchor = layer.anchorPoint
            let tx = (frame.width - restSize.width) * anchor.x
            let ty = (frame.height - restSize.height) * anchor.y
            var transform = CATransform3DMakeTranslation(tx, ty, 0)
            transform = CATransform3DScale(transform, sx, sy, 1)
            layer.transform = transform
        }
        CATransaction.commit()
    }

    private func stopBloomDisplayLink() {
        bloomLink?.invalidate()
        bloomLink = nil
    }

    /// Resets hover-bloom state and host layer transform without moving the window (used during expand handoff).
    private func clearBloomStateWithoutReposition(on host: SwiftalHostView) {
        stopBloomDisplayLink()
        bloomRestFrame = nil
        bloomProgress = 0
        bloomScale = 1
        host.layer?.transform = CATransform3DIdentity
        host.autoresizingMask = [.width, .height]
    }

    private func resetBloomImmediate() {
        stopBloomDisplayLink()
        let rest = bloomRestFrame
        bloomRestFrame = nil
        bloomProgress = 0
        bloomScale = 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let host = panel.swiftalHostView {
            host.layer?.transform = CATransform3DIdentity
            host.autoresizingMask = [.width, .height]
            host.frame = panel.controller.view.bounds
        }
        if let rest, mode == .compact, window.frame != rest {
            positioning = true
            window.setFrame(rest, display: true)
            positioning = false
            if let host = panel.swiftalHostView { host.frame = panel.controller.view.bounds }
        }
        CATransaction.commit()
    }
}

private extension NSScreen {
    var overlayID: UInt32? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
}

private extension OverlayCorner {
    /// Core Animation `contentsGravity` pinning the unscaled Metal drawable to this HUD corner on macOS.
    var contentsGravity: CALayerContentsGravity {
        switch self {
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
    }

    /// Matching AppKit `NSView.LayerContentsPlacement` so `NSView.setFrameSize` never resets `contentsGravity` to `.resize`.
    var layerContentsPlacement: NSView.LayerContentsPlacement {
        switch self {
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
    }
}
