import AppKit
import CydeckCore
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

    /// VoiceOver asks the window and keeps only a weak hold on the answer.
    @Test func voiceOverReachesTheQuitButton() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let panel = PanelHost(id: "voiceover", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), confirm: { _, _ in })
        let window = NSWindow(contentViewController: panel.controller)
        window.isReleasedWhenClosed = false
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        weak var quit: NSAccessibilityElement?
        autoreleasepool {
            quit = (host.metalView.accessibilityChildren() as? [NSAccessibilityElement])?.first { $0.accessibilityIdentifier() == PanelFocus.quit.id }
        }
        let frame = try #require(quit?.accessibilityFrame())
        #expect(!frame.isEmpty)
        let found = window.accessibilityHitTest(NSPoint(x: frame.midX, y: frame.midY)) as? NSAccessibilityElement
        #expect(found?.accessibilityIdentifier() == PanelFocus.quit.id)
    }

    /// The buttons of a confirmation dialog end its nested run loop from a main-actor job. A second click opens no second dialog.
    @Test func aConfirmationLetsItsButtonsRun() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        try Data(#"{"mcpServers":{"cydeck":{"command":"/usr/bin/true","args":["other"]}}}"#.utf8)
            .write(to: home.appendingPathComponent(".cursor/mcp.json"))
        let environment = RegistrationEnvironment(home: home, variables: [:], cliSearchPaths: [], appSearchPaths: [])
        let fixture = try ThemeHostFixture(.cydeck, registration: .init(AgentRegistrar(binaryPath: "/fixtures/cydeck", environment: environment)))
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        var opened = 0, jobRanInside = false, done = false
        let panel = PanelHost(id: "confirm", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), confirm: { _, _ in
            opened += 1
            var jobRan = false
            Task { jobRan = true }
            let limit = Date(timeIntervalSinceNow: 3)
            while !jobRan, Date() < limit { RunLoop.main.run(mode: .modalPanel, before: limit) }
            jobRanInside = jobRan
            done = true
        })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()
        panel.selectStratum(.agents)
        let host = try #require(panel.swiftalHostView)
        let id = PanelFocus.action(.cursor, L10n.text("agent.replace")).id
        var button: NSAccessibilityElement?
        try await waitUntil(seconds: 10) {
            await host.engine.waitUntilIdle()
            button = (host.metalView.accessibilityChildren() as? [NSAccessibilityElement])?.first { $0.accessibilityIdentifier() == id }
            return button != nil
        }
        #expect(button?.accessibilityPerformPress() == true)
        #expect(button?.accessibilityPerformPress() == true)
        try await waitUntil(seconds: 10) { done }
        #expect(jobRanInside)
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened == 1)
    }

    @Test func theEndOfAnUpdateLetsTheReplyRun() async throws {
        try await expectReply { SoftwareUpdate.Operations().terminate() }
    }
}
