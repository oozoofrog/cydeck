import AppKit
import os
import SwiftalPreview

/// A preview process opts in for its own lifetime. Discovery advertises only
/// metadata. Swiftal creates the loopback invitation after a viewer selects it.
@MainActor
enum SwiftalPreviewPublisher {
    struct Descriptor: Equatable, Sendable {
        let id: String
        let name: String
    }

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

    private struct OfferSlot {
        let descriptor: Descriptor
        let offer: URL
        let request: URL
        let reply: URL
    }

    private final class ActiveSession {
        let id = UUID()
        let descriptor: Descriptor
        let request: URL
        let reply: URL
        var task: Task<Void, Never>?

        init(descriptor: Descriptor, request: URL, reply: URL) {
            self.descriptor = descriptor
            self.request = request
            self.reply = reply
        }
    }

    private final class FileTracker: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: Set<URL>())

        func add(_ urls: [URL]) {
            lock.withLock { state in
                for url in urls { state.insert(url) }
            }
        }

        func remove(_ urls: [URL]) {
            lock.withLock { state in
                for url in urls { state.remove(url) }
            }
        }

        func cleanupAll() {
            let urls = lock.withLock { state -> [URL] in
                let copy = Array(state)
                state.removeAll()
                return copy
            }
            let files = FileManager.default
            for url in urls { try? files.removeItem(at: url) }
        }
    }

    static func serve(
        projectDirectory: URL, targetID: String, targetName: String, window: NSWindow,
        directory: URL = URL.applicationSupportDirectory
            .appendingPathComponent("design-workbench/SwiftalPreviews", isDirectory: true)
    ) async throws {
        try await serve(
            projectDirectory: projectDirectory,
            targets: [Descriptor(id: targetID, name: targetName)],
            window: window,
            onClaim: { _ in },
            directory: directory
        )
    }

    static func serve(
        projectDirectory: URL,
        targets: [Descriptor],
        window: NSWindow,
        onClaim: @escaping @MainActor (Descriptor) async -> Void,
        directory: URL = URL.applicationSupportDirectory
            .appendingPathComponent("design-workbench/SwiftalPreviews", isDirectory: true)
    ) async throws {
        guard !targets.isEmpty else { return }
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        var statBuffer = stat()
        guard lstat(directory.path, &statBuffer) == 0, statBuffer.st_uid == getuid(),
              statBuffer.st_mode & S_IFMT == S_IFDIR, statBuffer.st_mode & 0o077 == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let canonicalDir = projectDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let pid = getpid()

        let tracker = FileTracker()
        let termination = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in tracker.cleanupAll() }

        var slots: [String: OfferSlot] = [:]
        var activeSession: ActiveSession?

        func publishOffer(for descriptor: Descriptor) throws {
            let target = Target(projectDir: canonicalDir, targetId: descriptor.id,
                                targetName: descriptor.name, pid: pid)
            let metadata = try JSONEncoder().encode(target)
            let base = directory.appendingPathComponent(UUID().uuidString)
            let offer = base.appendingPathExtension("json")
            let request = base.appendingPathExtension("request")
            let reply = base.appendingPathExtension("reply")
            tracker.add([offer, request, reply])
            do {
                try publish(metadata, to: offer)
            } catch {
                tracker.remove([offer, request, reply])
                throw error
            }
            slots[descriptor.id] = OfferSlot(descriptor: descriptor, offer: offer, request: request, reply: reply)
        }

        defer {
            activeSession?.task?.cancel()
            NotificationCenter.default.removeObserver(termination)
            tracker.cleanupAll()
        }

        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        let (events, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        watcher.setCancelHandler { close(fd) }
        watcher.setEventHandler { continuation.yield(()) }
        watcher.resume()
        defer { watcher.cancel(); continuation.finish() }

        for descriptor in targets {
            try publishOffer(for: descriptor)
        }
        continuation.yield(())

        var completedSessions: [ActiveSession] = []

        func reapCompleted() throws {
            let finished = completedSessions
            completedSessions.removeAll()
            for session in finished {
                if activeSession?.id == session.id {
                    activeSession = nil
                }
                for url in [session.request, session.reply] { try? files.removeItem(at: url) }
                tracker.remove([session.request, session.reply])
                if slots[session.descriptor.id] == nil {
                    try publishOffer(for: session.descriptor)
                }
            }
        }

        for await _ in events {
            if Task.isCancelled { break }
            try reapCompleted()

            var claimedSlot: OfferSlot?
            for descriptor in targets {
                guard let slot = slots[descriptor.id] else { continue }
                if !files.fileExists(atPath: slot.offer.path) {
                    slots.removeValue(forKey: descriptor.id)
                    if files.fileExists(atPath: slot.request.path) {
                        claimedSlot = slot
                        break
                    } else {
                        for url in [slot.offer, slot.request, slot.reply] { try? files.removeItem(at: url) }
                        tracker.remove([slot.offer, slot.request, slot.reply])
                        try publishOffer(for: descriptor)
                    }
                }
            }

            guard let slot = claimedSlot else { continue }
            try Task.checkCancellation()

            // If another target was streaming, cancel it cleanly before switching to the new target.
            if let previous = activeSession {
                previous.task?.cancel()
                await previous.task?.value
                try reapCompleted()
            }

            let session = ActiveSession(descriptor: slot.descriptor, request: slot.request, reply: slot.reply)
            activeSession = session
            session.task = Task { @MainActor in
                defer {
                    completedSessions.append(session)
                    continuation.yield(())
                }
                await onClaim(slot.descriptor)
                if Task.isCancelled || !files.fileExists(atPath: slot.request.path) { return }
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.orderFrontRegardless()
                for _ in 0..<40 where !LiveApplicationSharing.canShareSingleView {
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                do {
                    try await LiveApplicationSharing.shareApprovedView { port, key in
                        guard files.fileExists(atPath: slot.request.path) else { throw CancellationError() }
                        try publish(JSONEncoder().encode(Invitation(port: port, key: key)), to: slot.reply)
                    } onConnect: {
                        try? files.removeItem(at: slot.reply)
                    }
                } catch {
                    if !(error is CancellationError) {
                        NSLog("Swiftal preview (%@): %@", slot.descriptor.id, error.localizedDescription)
                    }
                }
            }
        }

        if let session = activeSession {
            session.task?.cancel()
            await session.task?.value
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
}
