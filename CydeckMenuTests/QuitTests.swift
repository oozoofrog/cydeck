import AppKit
import Swiftal
import Testing

@testable import CydeckMenu

/// Delays the reply as `SoftwareUpdate.shouldTerminate` does, and refuses the quit so that the test process goes on.
@MainActor
private final class QuitDelegate: NSObject, NSApplicationDelegate {
    private(set) var asked = 0
    /// False when the reply job did not run before the timer ended the wait.
    private(set) var jobRan = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        asked += 1
        let limit = Timer(timeInterval: 3, repeats: false) { _ in
            MainActor.assumeIsolated { sender.reply(toApplicationShouldTerminate: false) }
        }
        RunLoop.main.add(limit, forMode: .common)
        RunLoop.main.add(limit, forMode: .modalPanel)
        Task {
            guard limit.isValid else { return }
            limit.invalidate()
            jobRan = true
            sender.reply(toApplicationShouldTerminate: false)
        }
        return .terminateLater
    }
}

/// `terminate` waits in a nested run loop for a reply that comes from a main-actor job. The Quit button and the end of an
/// update both run in such a job, and the reply never comes while one is on the stack.
@MainActor
@Suite(.serialized)
struct QuitTests {
    private func expectReply(_ quit: () async throws -> Void) async throws {
        let app = NSApplication.shared, previous = app.delegate, delegate = QuitDelegate()
        app.delegate = delegate
        defer { app.delegate = previous }
        try await quit()
        try await waitUntil(seconds: 10) { delegate.asked == 1 }
        try await waitUntil(seconds: 5) { delegate.jobRan }
    }

    @Test func theQuitButtonLetsTheReplyRun() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let panel = PanelHost(id: "quit", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        try await expectReply {
            let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            let quit = try #require(children.first { $0.accessibilityIdentifier() == PanelFocus.quit.id })
            #expect(quit.accessibilityPerformPress())
        }
    }

    @Test func theEndOfAnUpdateLetsTheReplyRun() async throws {
        try await expectReply { SoftwareUpdate.Operations().terminate() }
    }
}
