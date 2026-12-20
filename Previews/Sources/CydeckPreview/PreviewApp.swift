import AppKit
import SwiftalPreview

/// Only this development process publishes the preview. The product does not
/// have a listener, and the preview never launches its production AppDelegate.
@MainActor
final class PreviewDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let preview = CydeckStudioController()
    private var window: NSWindow?
    private var sharing: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentViewController: preview)
        self.window = window
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.contentMinSize = NSSize(width: 480, height: 560)
        window.setContentSize(NSSize(width: 540, height: 940))
        window.title = "Cydeck · Panel & HUD"
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        guard CommandLine.arguments.dropFirst().contains("--share") else { return }
        window.subtitle = L10n.language == .ko
            ? "Swiftal · 페어링된 기기에서 이 프리뷰를 보고 조작할 수 있습니다."
            : "Swiftal · Paired devices can view and control this preview"
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CydeckPreview
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Previews
            .deletingLastPathComponent()
        sharing = Task {
            do {
                try await SwiftalPreviewPublisher.serve(
                    projectDirectory: project, targetID: "panel", targetName: window.title, window: window
                )
            } catch is CancellationError {
            } catch {
                window.subtitle = error.localizedDescription
                FileHandle.standardError.write(Data("Swiftal preview: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        sharing?.cancel()
        preview.suspend()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        sharing?.cancel()
        preview.suspend()
    }
}

@main
enum PreviewApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = PreviewDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}
