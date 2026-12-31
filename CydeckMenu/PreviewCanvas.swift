#if DEBUG
import AppKit

extension NSWindow {
    /// The window of the Xcode canvas always says that it is covered, and a covered Swiftal view does not draw.
    func showCovered() {
        let visible: @convention(block) (NSWindow) -> UInt = { _ in NSWindow.OcclusionState.visible.rawValue }
        class_replaceMethod(type(of: self), #selector(getter: NSWindow.occlusionState), imp_implementationWithBlock(visible), "Q@:")
    }
}

/// Holds a live Swiftal view in the Xcode canvas. The title bar of the canvas window covers the top 32 pt, so the view
/// starts below it.
final class CanvasView: NSView {
    init(_ content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Ink.ground.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let area = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: area.topAnchor),
            content.bottomAnchor.constraint(equalTo: area.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: area.trailingAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        newWindow?.showCovered()
    }
}
#endif
