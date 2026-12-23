import AppKit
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

        // Verify direct routing for every Deus Ex Machina detail panel.
        for target in DeusExPreviewTarget.allCases {
            studio.applyPreviewTarget(target)
            #expect(studio.activeTarget == target)
            #expect(!studio.compact)
            let panel = try #require(studio.panel)
            #expect(panel.isSettingsSheetOpen == target.opensSettings)
            if target != .panel { #expect(panel.appearance == .dem) }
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
        #expect(studio.panel?.appearance == .dem && studio.panel?.isSettingsSheetOpen == false)

        struct Invitation: Decodable { let port: UInt16; let key: String }
        let boardInvite = try JSONDecoder().decode(Invitation.self, from: Data(contentsOf: boardReply))
        try files.removeItem(at: boardReply)
        try files.removeItem(at: boardReq)

        let host = try #require(studio.panel?.swiftalHostView)
        let client1 = PreviewLiveSession(transport: .tcpVideo)
        let viewer = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        viewer.isReleasedWhenClosed = false
        defer { viewer.close() }
        let conn1 = Task {
            try await client1.connect(host: "127.0.0.1", port: boardInvite.port, key: boardInvite.key) {
                viewer.contentViewController = $0
                viewer.setContentSize(host.bounds.size)
            }
        }
        defer { client1.stop(); conn1.cancel() }
        try await wait { viewer.contentViewController?.view.layer?.contents != nil }

        // Switch directly to `deus-settings` while `deus-board` is connected.
        let cfgOffer = try #require(offers().first { $0.targetId == DeusExPreviewTarget.deusSettings.targetID })
        let cfgBase = cfgOffer.url.deletingPathExtension()
        let cfgReq = cfgBase.appendingPathExtension("request")
        let cfgReply = cfgBase.appendingPathExtension("reply")
        try files.moveItem(at: cfgOffer.url, to: cfgReq)
        try await wait { files.fileExists(atPath: cfgReply.path) }
        #expect(studio.activeTarget == .deusSettings)
        #expect(studio.panel?.appearance == .dem && studio.panel?.isSettingsSheetOpen == true)
        // Previous target (`deus-board`) re-publishes automatically.
        try await wait { offers().contains { $0.targetId == DeusExPreviewTarget.deusBoard.targetID } }

        try? files.removeItem(at: cfgReply)
        try? files.removeItem(at: cfgReq)
        client1.stop()
        _ = await conn1.result

        server.cancel()
        _ = await server.result
        #expect(try files.contentsOfDirectory(atPath: directory.path).isEmpty)
    }
}
