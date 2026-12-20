import AppKit
import SwiftalPreview
import Testing
@testable import CydeckPreview

/// Exercises the file boundary and Swiftal's actual receiving view without
/// publishing to the user's catalog or depending on Design Studio.
@MainActor
struct RemotePreviewTests {
    // The SwiftPM runner has no AppKit event loop to deliver occlusion changes.
    private final class TestWindow: NSWindow {
        override var occlusionState: NSWindow.OcclusionState { [.visible] }
    }

    private let files = FileManager.default

    private func wait(sourceLocation: SourceLocation = #_sourceLocation, for condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        Issue.record("Timed out waiting for the remote preview", sourceLocation: sourceLocation)
        throw URLError(.timedOut)
    }

    @Test func refusesSharedDirectory() async throws {
        _ = NSApplication.shared
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        let window = NSWindow()
        await #expect(throws: CocoaError.self) {
            try await SwiftalPreviewPublisher.serve(projectDirectory: directory, targetID: "panel",
                                                    targetName: "Panel", window: window, directory: directory)
        }
        #expect(try files.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func selectionDeliversFramesAndReturnsTapsToThePreview() async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        let window = TestWindow(contentViewController: studio)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 540, height: 850))
        window.center()
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.close(); studio.suspend() }

        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let server = Task {
            try await SwiftalPreviewPublisher.serve(projectDirectory: directory, targetID: "panel",
                                                    targetName: "Panel", window: window, directory: directory)
        }
        defer { server.cancel() }
        func offer() -> URL? {
            (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
                .first { $0.pathExtension == "json" }
        }
        try await wait { offer() != nil }
        let first = try #require(offer())
        #expect(try files.attributesOfItem(atPath: first.path)[.posixPermissions] as? Int == 0o600)
        let metadata = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: first)) as? [String: Any])
        #expect(Set(metadata.keys) == ["projectDir", "targetId", "targetName", "pid"])
        #expect(metadata["targetId"] as? String == "panel")
        #expect(metadata["projectDir"] as? String == directory.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(metadata["pid"] as? Int32 == getpid())
        let base = first.deletingPathExtension()
        let request = base.appendingPathExtension("request")
        let reply = base.appendingPathExtension("reply")
        try files.moveItem(at: first, to: request)
        try await wait { files.fileExists(atPath: reply.path) }
        #expect(try files.attributesOfItem(atPath: reply.path)[.posixPermissions] as? Int == 0o600)
        struct Invitation: Decodable { let port: UInt16; let key: String }
        let invitation = try JSONDecoder().decode(Invitation.self, from: Data(contentsOf: reply))
        try files.removeItem(at: reply)
        try files.removeItem(at: request)
        #expect(offer() == nil)

        let host = try #require(studio.panel?.swiftalHostView)
        let client = PreviewLiveSession(transport: .tcpVideo)
        let viewer = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        viewer.isReleasedWhenClosed = false
        defer { viewer.close() }
        let connection = Task {
            try await client.connect(host: "127.0.0.1", port: invitation.port, key: invitation.key) {
                viewer.contentViewController = $0
                viewer.setContentSize(host.bounds.size)
            }
        }
        defer { client.stop(); connection.cancel() }
        try await wait { viewer.contentViewController?.view.layer?.contents != nil }
        let remote = try #require(viewer.contentViewController?.view)
        func tap(_ id: String) throws {
            let scene = host.engine.buildSceneSync()
            guard let rect = scene.accessibilityNodes.first(where: { $0.identifier == id })?.frame else {
                throw CocoaError(.featureUnsupported)
            }
            let point = NSPoint(x: CGFloat(rect.x + rect.width / 2), y: CGFloat(rect.y + rect.height / 2))
            let location = remote.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: 0, windowNumber: viewer.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 1, pressure: 1) else { throw CocoaError(.featureUnsupported) }
                if type == .leftMouseDown { remote.mouseDown(with: event) }
                else { remote.mouseUp(with: event) }
            }
        }
        try tap("embedded.choice.1.4")
        try await wait { studio.source.lowLoadStage?.phase == .fanStopped }
        try tap("embedded.choice.2.1")
        try await wait { studio.panel?.appearance == .cydeck }
        try tap("embedded.choice.0.1")
        try await wait { studio.mode == .recorded }
        #expect(studio.panel?.swiftalHostView === host)
        #expect(offer() == nil)

        client.stop()
        try await connection.value
        try await wait { offer() != nil }
        #expect(offer() != first)
        server.cancel()
        _ = await server.result
        #expect(try files.contentsOfDirectory(atPath: directory.path).isEmpty)
    }
}
