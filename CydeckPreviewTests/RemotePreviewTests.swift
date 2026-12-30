import AppKit
import Network
import SwiftalPreview
import Testing
@testable import CydeckMenu
@testable import CydeckPreview

/// Exercises the file boundary and Swiftal's actual receiving view without
/// publishing to the user's catalog or depending on Design Studio.
@Suite(.serialized)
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

    /// Shows the preview in `viewer` until the session ends, and returns why it ended. Swiftal gives out its QUIC port
    /// also when the TCP port with the same number is not open. A busy Mac can miss QUIC and be refused there, so the
    /// try repeats.
    private func watch(_ client: PreviewLiveSession, port: UInt16, key: String, in viewer: NSWindow, size: CGSize) async -> String {
        while !Task.isCancelled {
            do {
                try await client.connect(host: "127.0.0.1", port: port, key: key) {
                    viewer.contentViewController = $0
                    viewer.setContentSize(size)
                }
                return "no error"
            } catch NWError.posix(.ECONNREFUSED) {
                try? await Task.sleep(for: .milliseconds(30))
            } catch { return "\(error)" }
        }
        return "cancelled"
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
        let client = PreviewLiveSession()
        let viewer = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        viewer.isReleasedWhenClosed = false
        defer { viewer.close() }
        var ended: String?
        let connection = Task {
            ended = await watch(client, port: invitation.port, key: invitation.key, in: viewer, size: host.bounds.size)
        }
        defer { client.stop(); connection.cancel() }
        try await wait { ended != nil || viewer.contentViewController?.view.layer?.contents != nil }
        #expect(ended == nil, "The connection ended before the first frame")
        let remote = try #require(viewer.contentViewController?.view)
        func tap(_ id: String) async throws {
            let scene = await host.engine.buildScene()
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
        try await tap("embedded.choice.1.4")
        try await wait { studio.source.lowLoadStage?.phase == .fanStopped }
        try await tap("embedded.choice.2.1")
        try await wait { studio.panel?.appearance == .cydeck }
        // CYDECK is taller than the DEM board. Taps follow the shape of the last frame, so wait for a new one.
        window.contentView?.layoutSubtreeIfNeeded()
        viewer.setContentSize(host.bounds.size)
        try await wait {
            guard let contents = remote.layer?.contents.map({ $0 as CFTypeRef }) else { return false }
            let size = CFGetTypeID(contents) == IOSurfaceGetTypeID()
                ? CGSize(width: IOSurfaceGetWidth(contents as! IOSurfaceRef), height: IOSurfaceGetHeight(contents as! IOSurfaceRef))
                : CGSize(width: (contents as! CGImage).width, height: (contents as! CGImage).height)
            return abs(size.height / size.width - host.bounds.height / host.bounds.width) < 0.02
        }
        try await tap("embedded.choice.0.1")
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

    @Test func multiTargetCatalogPublishesEveryTargetAndRoutesTheClaimedOne() async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        let window = TestWindow(contentViewController: studio)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 540, height: 850))
        window.center()
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.close(); studio.suspend() }

        // Verify direct routing for every Deus Ex Machina detail panel (strictly one live host at a time).
        for target in DeusExPreviewTarget.allCases {
            studio.applyPreviewTarget(target)
            #expect(studio.activeTarget == target)
            #expect(!studio.compact)
            if target == .demBayUnify {
                #expect(studio.panel == nil && studio.bayUnifyHost != nil && studio.loadVFXHost == nil)
            } else if target == .loadVFX {
                #expect(studio.panel == nil && studio.bayUnifyHost == nil && studio.loadVFXHost != nil)
            } else {
                let panel = try #require(studio.panel)
                #expect(studio.bayUnifyHost == nil && studio.loadVFXHost == nil)
                if target != .panel { #expect(panel.appearance == .dem) }
            }
        }
        studio.applyPreviewTarget(.panel)

        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let descriptors = DeusExPreviewTarget.allCases.map(\.descriptor)
        let server = Task {
            try await SwiftalPreviewPublisher.serve(
                projectDirectory: directory,
                targets: descriptors,
                window: window,
                onClaim: { descriptor in
                    if let target = DeusExPreviewTarget(rawValue: descriptor.id) {
                        studio.applyPreviewTarget(target)
                    }
                },
                directory: directory
            )
        }
        defer { server.cancel() }

        func offers() -> [(url: URL, targetId: String, targetName: String)] {
            let urls = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            return urls.compactMap { url in
                guard url.pathExtension == "json",
                      let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = obj["targetId"] as? String,
                      let name = obj["targetName"] as? String else { return nil }
                return (url, id, name)
            }
        }

        try await wait { offers().count == descriptors.count }
        let allOffers = offers()
        #expect(Set(allOffers.map(\.targetId)) == Set(descriptors.map(\.id)))
        for item in allOffers {
            #expect(try files.attributesOfItem(atPath: item.url.path)[.posixPermissions] as? Int == 0o600)
        }

        // Claim `deus-board` and confirm it switches CydeckStudioController and delivers frames.
        let boardOffer = try #require(allOffers.first { $0.targetId == DeusExPreviewTarget.deusBoard.targetID })
        let boardBase = boardOffer.url.deletingPathExtension()
        let boardReq = boardBase.appendingPathExtension("request")
        let boardReply = boardBase.appendingPathExtension("reply")
        try files.moveItem(at: boardOffer.url, to: boardReq)
        try await wait { files.fileExists(atPath: boardReply.path) }
        #expect(studio.activeTarget == .deusBoard)
        #expect(studio.panel?.appearance == .dem)

        struct Invitation: Decodable { let port: UInt16; let key: String }
        let boardInvite = try JSONDecoder().decode(Invitation.self, from: Data(contentsOf: boardReply))
        try files.removeItem(at: boardReply)
        try files.removeItem(at: boardReq)

        let host = try #require(studio.panel?.swiftalHostView)
        let client1 = PreviewLiveSession()
        let viewer = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        viewer.isReleasedWhenClosed = false
        defer { viewer.close() }
        var ended: String?
        let conn1 = Task {
            ended = await watch(client1, port: boardInvite.port, key: boardInvite.key, in: viewer, size: host.bounds.size)
        }
        defer { client1.stop(); conn1.cancel() }
        try await wait { ended != nil || viewer.contentViewController?.view.layer?.contents != nil }
        #expect(ended == nil, "The connection ended before the first frame")

        // Switch directly to `panel` while `deus-board` is connected.
        let panelOffer = try #require(offers().first { $0.targetId == DeusExPreviewTarget.panel.targetID })
        let panelBase = panelOffer.url.deletingPathExtension()
        let panelReq = panelBase.appendingPathExtension("request")
        let panelReply = panelBase.appendingPathExtension("reply")
        try files.moveItem(at: panelOffer.url, to: panelReq)
        try await wait { files.fileExists(atPath: panelReply.path) }
        #expect(studio.activeTarget == .panel)
        // Previous target (`deus-board`) re-publishes automatically.
        try await wait { offers().contains { $0.targetId == DeusExPreviewTarget.deusBoard.targetID } }

        try? files.removeItem(at: panelReply)
        try? files.removeItem(at: panelReq)
        client1.stop()
        _ = await conn1.result

        server.cancel()
        _ = await server.result
        #expect(try files.contentsOfDirectory(atPath: directory.path).isEmpty)
    }
}
