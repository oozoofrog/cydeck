import AppKit
@testable import CydeckMenu
import SwiftalPreview

/// Only this development process publishes the preview. The product does not
/// have a listener, and the preview never launches its production AppDelegate.
@MainActor
final class PreviewDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let preview = CydeckStudioController()
    private var window: NSWindow?
    private var sharing: Task<Void, Never>?

    private static func requestedTarget() -> DeusExPreviewTarget? {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let index = args.firstIndex(of: "--target"), args.indices.contains(index + 1) else { return nil }
        return DeusExPreviewTarget(rawValue: args[index + 1])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let initialTarget = Self.requestedTarget() ?? .panel
        let window = NSWindow(contentViewController: preview)
        self.window = window
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.contentMinSize = NSSize(width: 480, height: 560)
        window.setContentSize(NSSize(width: 540, height: 940))
        window.title = initialTarget.targetName
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        if initialTarget != .panel {
            preview.applyPreviewTarget(initialTarget)
        }
        NSApp.activate()
        guard CommandLine.arguments.dropFirst().contains("--share") else { return }
        window.subtitle = L10n.language == .ko
            ? "Swiftal · 페어링된 기기에서 12개 프리뷰 대상을 개별 선택해 보고 조작할 수 있습니다."
            : "Swiftal · Paired devices can view and switch all 12 preview targets"
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CydeckPreview
            .deletingLastPathComponent() // repository root
        let targets = DeusExPreviewTarget.allCases.map(\.descriptor)
        sharing = Task {
            do {
                try await SwiftalPreviewPublisher.serve(
                    projectDirectory: project,
                    targets: targets,
                    window: window,
                    onClaim: { [weak self] descriptor in
                        guard let self, let target = DeusExPreviewTarget(rawValue: descriptor.id) else { return }
                        self.preview.applyPreviewTarget(target)
                        try? await Task.sleep(for: .milliseconds(60))
                    }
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
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            application.run()
            return
        }
        let delegate = PreviewDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}
