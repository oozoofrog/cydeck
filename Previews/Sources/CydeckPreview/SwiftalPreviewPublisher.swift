import AppKit
import SwiftalPreview

/// A preview process opts in for its own lifetime. Discovery advertises only
/// metadata. Swiftal creates the loopback invitation after a viewer selects it.
@MainActor
enum SwiftalPreviewPublisher {
    private struct Target: Encodable {
        let projectDir: String
        let targetId: String
        let targetName: String
        let pid: Int32
    }

    private struct Invitation: Encodable {
        let port: UInt16
        let key: String
    }

    static func serve(
        projectDirectory: URL, targetID: String, targetName: String, window: NSWindow,
        directory: URL = URL.applicationSupportDirectory
            .appendingPathComponent("design-workbench/SwiftalPreviews", isDirectory: true)
    ) async throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        var statBuffer = stat()
        guard lstat(directory.path, &statBuffer) == 0, statBuffer.st_uid == getuid(),
              statBuffer.st_mode & S_IFMT == S_IFDIR, statBuffer.st_mode & 0o077 == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let target = Target(projectDir: projectDirectory.resolvingSymlinksInPath().standardizedFileURL.path,
                            targetId: targetID, targetName: targetName, pid: getpid())
        let metadata = try JSONEncoder().encode(target)
        while !Task.isCancelled {
            let base = directory.appendingPathComponent(UUID().uuidString)
            let offer = base.appendingPathExtension("json")
            let request = base.appendingPathExtension("request")
            let reply = base.appendingPathExtension("reply")
            let cleanup: @Sendable () -> Void = {
                for url in [offer, request, reply] { try? FileManager.default.removeItem(at: url) }
            }
            // AppKit can exit before a cancelled task resumes on the main actor.
            let termination = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { _ in cleanup() }
            defer {
                NotificationCenter.default.removeObserver(termination)
                cleanup()
            }
            try publish(metadata, to: offer)
            try await waitForClaim(in: directory, offer: offer)
            guard files.fileExists(atPath: request.path) else { continue }
            try Task.checkCancellation()
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFrontRegardless()
            for _ in 0..<40 where !LiveApplicationSharing.canShareSingleView {
                try await Task.sleep(for: .milliseconds(50))
            }
            do {
                try await LiveApplicationSharing.shareApprovedView { port, key in
                    guard files.fileExists(atPath: request.path) else { throw CancellationError() }
                    try publish(JSONEncoder().encode(Invitation(port: port, key: key)), to: reply)
                } onConnect: {
                    try? files.removeItem(at: reply)
                }
            } catch {
                try Task.checkCancellation()
                // A failed/expired session must not take the target offline.
                NSLog("Swiftal preview: %@", error.localizedDescription)
            }
        }
    }

    // Set owner-only permissions before the viewer can see the final name.
    private static func publish(_ data: Data, to url: URL) throws {
        let staging = url.appendingPathExtension("tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
        try data.write(to: staging, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        try FileManager.default.moveItem(at: staging, to: url)
    }

    // A single atomic rename by the viewer claims this offer. Watch before
    // checking the path so a selection during startup cannot be lost.
    private static func waitForClaim(in directory: URL, offer: URL) async throws {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watcher.setCancelHandler { close(fd) }
        watcher.setEventHandler { continuation.yield(()) }
        watcher.resume()
        defer { watcher.cancel(); continuation.finish() }
        continuation.yield(())
        for await _ in changes where !FileManager.default.fileExists(atPath: offer.path) { return }
        throw CancellationError()
    }
}
