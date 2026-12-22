import AppKit
import CydeckCore
import Swiftal

/// What one Confirmation Dialog shows (ADR 0007, generalized by ADR 0009).
struct DialogContent: Equatable, Sendable {
    struct Detail: Equatable, Sendable { let label: String; let value: String }
    let title: String
    let message: String
    let details: [Detail]
    let note: String
    let destructiveLabel: String
}

/// A consent value captured at presentation: the dialog text and the action that runs after an explicit confirmation.
protocol Consent {
    var dialog: DialogContent { get }
    /// The row or action that gets focus back when the dialog closes and the Host remains open (ADR 0007).
    var focus: FocusTarget { get }
    @MainActor func confirm(_ model: AppModel)
}

struct ReplacementConsent: Consent {
    let target: AgentTarget
    let summary: String
    let fingerprint: String

    init?(target: AgentTarget, row: AppModel.AgentRow?) {
        guard row?.busy == false, case .nameConflict(let summary)? = row?.state,
              let fingerprint = row?.fingerprint, fingerprint.utf8.count == 12,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }) else { return nil }
        self.target = target
        self.summary = summary
        self.fingerprint = fingerprint
    }

    var dialog: DialogContent {
        DialogContent(title: L10n.text("replace.title", target.displayName), message: L10n.text("replace.message"),
                      details: [.init(label: L10n.text("replace.current"), value: summary), .init(label: L10n.text("replace.fingerprint"), value: fingerprint)],
                      note: L10n.text("replace.note"),
                      destructiveLabel: L10n.text("replace.confirm"))
    }

    var focus: FocusTarget { .agent(target) }

    @MainActor func confirm(_ model: AppModel) { model.perform(.replace(fingerprint: fingerprint), target) }
}

/// Pure-Swiftal Metal confirmation dialog (`SwiftalHostView` + `SwiftalMetalContext.shared()`), retiring its
/// surface to 0 retained GPU bytes on close.
@MainActor
final class ConfirmationDialog: NSObject, NSWindowDelegate {
    let content: DialogContent
    private let panel: CancelOnReturnPanel
    private let themeSignal: Signal<Theme>
    private let size: CGSize
    private var hostView: SwiftalHostView?
    private var active = false

    init(_ content: DialogContent, theme: Theme, appearance: PanelAppearance, screen: NSScreen?) {
        self.content = content
        self.themeSignal = Signal(theme)
        let size = S.fit(CGSize(width: S.dialogWidth, height: S.dialogHeight), on: screen)
        self.size = size
        panel = CancelOnReturnPanel(contentRect: CGRect(origin: .zero, size: size),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.title = "Cydeck"
        panel.setAccessibilityLabel(content.title)
        let ground = SwiftalDialogView.ground(appearance)
        panel.backgroundColor = NSColor(srgbRed: CGFloat(ground.r), green: CGFloat(ground.g), blue: CGFloat(ground.b), alpha: 1)

        let signal = themeSignal
        // Resolved here: the host builds its content off the caller's task, outside any `L10n` override.
        let cancelLabel = L10n.text("action.cancel")
        let cancel: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.finish(.cancel) }
        }
        let confirm: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.finish(.OK) }
        }
        if let context = try? SwiftalMetalContext.shared(),
           let host = try? SwiftalHostView(clearColor: ground, context: context, content: {
               SwiftalDialogView(content: content, theme: signal.value, appearance: appearance, size: size,
                                 cancelLabel: cancelLabel, cancel: cancel, confirm: confirm)
           }) {
            host.frame = CGRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            host.allowsKeyboardFocus = true
            host.onEscape = { [weak self] in self?.finish(.cancel) }
            host.setFocus(id: "dialog.cancel")
            panel.contentView = host
            hostView = host
        }
        panel.cancel = { [weak self] in self?.finish(.cancel) }
        if let visible = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.midY - panel.frame.height / 2))
        } else {
            panel.center()
        }
    }

    func settings(_ theme: Theme) {
        themeSignal.value = theme
        PanelTrace.event("Display options applied", "dialog")
    }

    func run() -> Bool {
        active = true
        panel.makeKeyAndOrderFront(nil)
        if let host = hostView {
            panel.makeFirstResponder(host.metalView)
            host.setFocus(id: "dialog.cancel")
        }
        let result = NSApp.runModal(for: panel)
        active = false
        panel.orderOut(nil)
        hostView?.retire()
        hostView = nil
        panel.contentView = nil
        return result == .OK
    }

    func cancel() { finish(.cancel) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
        return false
    }

    private func finish(_ result: NSApplication.ModalResponse) {
        guard active else { return }
        active = false
        NSApp.stopModal(withCode: result)
    }

    private final class CancelOnReturnPanel: NSPanel {
        var cancel: (() -> Void)?

        override func sendEvent(_ event: NSEvent) {
            // Return, keypad Enter, and Escape cancel irrespective of focus.
            if event.type == .keyDown, [36, 76, 53].contains(event.keyCode) {
                cancel?()
                return
            }
            super.sendEvent(event)
        }

        override func cancelOperation(_ sender: Any?) { cancel?() }
    }
}

/// Dialog content for both panel themes. `.cydeck` is a neon glass card; `.his` is a cast Foundry plate.
struct SwiftalDialogView: SwiftalView {
    let content: DialogContent
    let theme: Theme
    let appearance: PanelAppearance
    let size: CGSize
    let cancelLabel: String
    let cancel: @Sendable () -> Void
    let confirm: @Sendable () -> Void

    static func ground(_ appearance: PanelAppearance) -> ColorRGBA {
        appearance == .his ? HistoryFoundry.sootCharcoal : Ink.ground.rgba
    }

    var body: some SwiftalView {
        appearance == .his ? AnySwiftalView(foundry) : AnySwiftalView(neon)
    }

    private var neon: some SwiftalView {
        let w = Float(size.width), h = Float(size.height)
        let inset = Float(S.dialogInset)
        let inner = max(120, w - 2 * inset)
        let detailColor = (theme.options.increaseContrast ? Ink.text : Ink.muted).rgba
        let boundary = Float(theme.boundary)
        return ZStack(alignment: .topLeading) {
            Canvas { frame, out in
                if theme.options.lowPower {
                    out.chamferRect(frame, cut: Float(S.dialogChamfer), fill: Ink.ground.rgba,
                                    border: Ink.amber.rgba, borderWidth: boundary, glow: 0)
                    return
                }
                let glass = theme.options.gutterEffects && !theme.options.increaseContrast
                out.emit(RenderPrimitive(frame: frame, kind: .glassPanel, fill: Ink.ground.rgba,
                                         cornerRadius: 0,
                                         param0: glass ? 0.42 : 0, param1: glass ? 0.94 : 1,
                                         param2: glass ? 8 : 0, param3: glass ? 4 : 0))
                out.chamferRect(frame, cut: Float(S.dialogChamfer), fill: .clear,
                                border: Ink.amber.rgba, borderWidth: boundary)
            }
            .frame(width: w, height: h)
            VStack(alignment: .leading, spacing: Float(S.sectionGap)) {
                Canvas { frame, out in
                    if theme.options.lowPower {
                        out.roundedRect(frame, fill: Ink.amber.rgba, cornerRadius: 1, glow: 0)
                    } else {
                        let hazard = GPUEffectDescriptor(kind: .stripes, parameters: SIMD4(6, 3, 0, 0), speed: 0)
                        out.effect(hazard, in: frame, color: Ink.amber.rgba)
                    }
                }
                .frame(width: inner, height: Float(S.hazardHeight))
                Text(content.title)
                    .font(FontSpec(family: "Orbitron-Bold", size: 14, tracking: 0.4))
                    .foregroundColor(Ink.text.rgba)
                    .frame(width: inner, alignment: .leading)
                    .accessibility(identifier: "dialog.title", label: content.title, role: .header)
                Text(content.message)
                    .font(FontSpec(size: 12))
                    .foregroundColor(Ink.text.rgba)
                    .frame(width: inner, alignment: .leading)
                Swiftal.ScrollView(.vertical, id: "dialog.details") {
                    VStack(alignment: .leading, spacing: Float(S.rowGap)) {
                        for item in content.details {
                            Text(item.label + item.value)
                                .font(FontSpec(size: 11, monospacedDigits: true))
                                .foregroundColor(Ink.cyan.rgba)
                                .frame(width: inner - 8, alignment: .leading)
                        }
                    }
                }
                .frame(width: inner, height: max(48, h - 220))
                Text(content.note)
                    .font(FontSpec(size: 11))
                    .foregroundColor(detailColor)
                    .frame(width: inner, alignment: .leading)
                HStack(spacing: Float(S.xxs)) {
                    Spacer()
                    dialogButton("dialog.cancel", cancelLabel, ink: .cyan,
                                 width: 92, boundary: boundary, action: cancel)
                    dialogButton("dialog.confirm", content.destructiveLabel, ink: .danger,
                                 width: 120, boundary: boundary, action: confirm)
                }
                .frame(width: inner, height: Float(S.buttonHeight))
            }
            .padding(inset)
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .frame(width: w, height: h)
    }

    private func dialogButton(_ id: String, _ title: String, ink: Ink, width: Float, boundary: Float,
                              action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        AnySwiftalView(Canvas { frame, out in
            out.fitted(title, Rect2D(x: frame.x + 4, y: frame.y + 5, width: width - 8, height: 16),
                       FontSpec(size: 11, weight: .semibold), ink.rgba, alignment: .center)
        }
        .frame(width: width, height: Float(S.buttonHeight))
        .background(Ink.surface.rgba)
        .chamfer(5, border: ink.rgba, borderWidth: boundary)
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: title, role: .button))
    }

    // MARK: Deus Ex

    private var foundry: some SwiftalView {
        let w = Float(size.width), h = Float(size.height)
        let inset = Float(S.dialogInset)
        let inner = max(120, w - 2 * inset)
        let contrast = theme.options.increaseContrast
        let boundary = Float(theme.boundary)
        let rim = contrast ? HistoryFoundry.brassBright : HistoryFoundry.brass
        return ZStack(alignment: .topLeading) {
            Canvas { frame, out in
                let shell = frame.expanded(-2)
                HistoryFoundry.rivetedPlate(&out, shell, cut: 6, fill: HistoryFoundry.sootCharcoal,
                                            bevel: HistoryFoundry.castIron, rim: rim)
                if contrast {
                    out.chamferRect(shell, cut: 6, fill: .clear, border: rim, borderWidth: boundary)
                }
            }
            .frame(width: w, height: h)
            VStack(alignment: .leading, spacing: Float(S.sectionGap)) {
                Canvas { frame, out in
                    out.line(from: Point2D(x: frame.x, y: frame.midY), to: Point2D(x: frame.maxX, y: frame.midY),
                             color: rim, width: 1.6, glow: 0)
                    for x in [frame.x + 3, frame.maxX - 3] {
                        HistoryFoundry.rivet(&out, at: Point2D(x: x, y: frame.midY), radius: 1.8, cap: HistoryFoundry.copper)
                    }
                }
                .frame(width: inner, height: Float(S.hazardHeight))
                Text(content.title)
                    .font(HistoryFoundry.displayFont(16))
                    .foregroundColor(HistoryFoundry.ivory)
                    .frame(width: inner, alignment: .leading)
                    .accessibility(identifier: "dialog.title", label: content.title, role: .header)
                Text(content.message)
                    .font(HistoryFoundry.labelFont(12, weight: .medium))
                    .foregroundColor(HistoryFoundry.ivory)
                    .frame(width: inner, alignment: .leading)
                // Plain text: a PID or fingerprint is an identity, never a split-flap reading.
                Swiftal.ScrollView(.vertical, id: "dialog.details") {
                    VStack(alignment: .leading, spacing: Float(S.rowGap)) {
                        for item in content.details {
                            Text(item.label + item.value)
                                .font(HistoryFoundry.instrumentFont(11, weight: .medium))
                                .foregroundColor(HistoryFoundry.verdigrisBright)
                                .frame(width: inner - 16, alignment: .leading)
                        }
                    }
                    .padding(8)
                }
                .frame(width: inner, height: max(48, h - 236))
                .background(HistoryFoundry.rivetShadow)
                .border(rim, width: boundary)
                Text(content.note)
                    .font(HistoryFoundry.labelFont(11, weight: .medium))
                    .foregroundColor(contrast ? HistoryFoundry.ivory : HistoryFoundry.parchment)
                    .frame(width: inner, alignment: .leading)
                HStack(spacing: Float(S.md)) {
                    Spacer()
                    castButton("dialog.cancel", cancelLabel, width: 92, fill: HistoryFoundry.castIron,
                               rim: HistoryFoundry.brass, action: cancel)
                    castButton("dialog.confirm", content.destructiveLabel, width: 120, fill: HistoryFoundry.rustRed,
                               rim: HistoryFoundry.rustBright, action: confirm)
                }
                .frame(width: inner, height: Float(S.buttonHeight))
            }
            .padding(inset)
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .frame(width: w, height: h)
    }

    private func castButton(_ id: String, _ title: String, width: Float, fill: ColorRGBA, rim: ColorRGBA,
                            action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        AnySwiftalView(Canvas { frame, out in
            out.sheetText(title, Rect2D(x: frame.x + 4, y: frame.y + 5, width: width - 8, height: 18),
                          HistoryFoundry.labelFont(11, weight: .semibold), HistoryFoundry.ivory, alignment: .center)
        }
        .frame(width: width, height: Float(S.buttonHeight))
        .background(fill)
        .chamfer(4, border: rim, borderWidth: Float(theme.boundary))
        .focusable(id: id, action: action)
        .cursor(.pointingHand)
        .accessibility(identifier: id, label: title, role: .button))
    }
}
