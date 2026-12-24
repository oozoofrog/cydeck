import Darwin
import Foundation
import Testing
@testable import CydeckCore

@Suite(.serialized)
struct SessionIntegrationTests {
    @Test func eightLiveSessionsReportTheirCallerWithinTheListBudget() async throws {
        let fixture = try IntegrationFixture()
        var servers: [ProbeSession] = []
        for i in 0..<8 { servers.append(try await ProbeSession(fixture, client: "probe", name: "probe-\(i)")) }
        let caller = servers[7]
        let expectedPIDs = Set(servers.map { $0.child.pid })
        try await waitForFreeThreads()
        for _ in 0..<10 {
            let start = ContinuousClock.now
            let report = try await caller.content("get_agent_sessions", ["attribute": false])
            let elapsed = start.duration(to: .now)
            let sessions = try report.field("sessions", [ProbeObject].self)
            #expect(elapsed < .milliseconds(300))
            #expect(report["caller"] as? String == "probe-7")
            #expect(report["busy"] == nil)
            #expect(Set(sessions.compactMap { $0["serverPid"] as? Int32 }) == expectedPIDs)
            #expect(sessions.allSatisfy { $0["agentPid"] as? Int32 == getpid() })
        }
        let worker = try ProbeChild(URL(fileURLWithPath: "/usr/bin/yes"), [], discardOutput: true)
        let ranked = try await caller.content("get_agent_sessions", ["limit": 15, "calls": 20], verifyText: true)
        #expect(caller.lastWireBytes <= 4096)
        #expect(try ranked.field("sessions", [ProbeObject].self).contains { $0["name"] as? String == "probe-7" })
        let rows = try ranked.field("busy", [ProbeObject].self)
        #expect(!rows.isEmpty)
        for row in rows {
            #expect(!(try row.field("startToken", String.self)).isEmpty)
            #expect((row["agentPid"] == nil) != (row["unattributed"] == nil), "\(row)")
        }
        // Only the busiest processes of the whole Mac fit above. The whole ranking holds the worker at any load.
        let all = try #require(await AgentSessions.collect(store: ActivityStore(directory: fixture.home), limit: .max).busy)
        let workerRow = try #require(all.first { $0.pid == worker.pid })
        #expect(workerRow.agentPid == getpid())
        #expect(workerRow.startToken == Proc.usage(worker.pid).map { String($0.start) })
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.cpuPercent >= $1.cpuPercent })
        worker.signal(SIGTERM)
        try await worker.wait(3)
        for server in servers { try await server.close() }
    }

    @Test func stoppedTrackResumesFromItsPrivateCursorInANewServer() async throws {
        let fixture = try IntegrationFixture()
        let first = try await ProbeSession(fixture, client: "first")
        let tool = "track_processes"
        let track = try await first.content(tool, ["action": "start", "pid": getpid()]).field("trackId", String.self)
        _ = try await first.content(tool, ["action": "stop", "trackId": track])
        let status: ProbeObject = ["action": "status", "trackId": track]
        let base = try await first.content(tool, status)
        let cursor = try base.field("cursor", String.self)
        try await first.close()

        let second = try await ProbeSession(fixture, client: "second")
        var resume = status
        resume["since"] = cursor
        let delta = try await second.content(tool, resume, verifyText: true)
        #expect(delta["delta"] as? Bool == true)
        #expect(try delta.field("state", String.self) == base.field("state", String.self))
        #expect(Set(try delta.field("unchanged", [String].self)) == ["config", "instances", "members", "events", "spikes", "spawn", "notes"])
        #expect(try JSONSerialization.data(withJSONObject: delta, options: .withoutEscapingSlashes).count <= 800)
        for _ in 0..<8 { _ = try await second.content(tool, status) }
        let expired = try await second.content(tool, resume)
        #expect(expired["deltaReset"] as? String == "expired")
        let index = fixture.home.appendingPathComponent("tracks/\(track).cursors/index.json")
        #expect(try filePermissions(index) == 0o600)
        #expect(try (JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [Any])?.count == 8)
        try await second.close()
    }

    @Test func diskWriterIsAttributedThroughItsLiveParent() async throws {
        let fixture = try IntegrationFixture()
        let server = try await ProbeSession(fixture, client: "origin")
        let file = fixture.home.appendingPathComponent("writer-output")
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_SYNC, 0o600)
        try #require(fd >= 0)
        let destination = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let input = Pipe()
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/usr/bin/time")
        parent.arguments = ["/bin/cat"]
        parent.standardInput = input
        parent.standardOutput = destination
        parent.standardError = FileHandle.nullDevice
        try parent.run()
        defer {
            try? input.fileHandleForWriting.close()
            parent.waitForExit()
        }
        let parentPID = parent.processIdentifier
        func writerPID() -> Int32? {
            Proc.currentUserTable()?.first { $0.ppid == parentPID && $0.comm == "cat" }?.pid
        }
        try #require(await eventually(5) { writerPID() != nil })
        let writer = try #require(writerPID())
        let identity = try await server.content("find_processes", ["pid": writer]).field("processes", [ProbeObject].self)
        let token = try #require(identity.first?["startToken"] as? String)
        let bytes = Data(repeating: 0x72, count: 4096)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let writing = Task {
            while !Task.isCancelled {
                try? input.fileHandleForWriting.write(contentsOf: bytes)
                try? await Task.sleep(for: .milliseconds(15), tolerance: .zero)
            }
        }
        defer { writing.cancel(); await writing.value }

        let selector: ProbeObject = ["pid": writer, "startToken": token]
        let report = try await server.content("get_agent_sessions", [
            "origin": true, "ancestor": selector, "sort": "disk", "limit": 1
        ], verifyText: true)
        let row = try #require(try report.field("busy", [ProbeObject].self).first)
        let chain = try row.field("chain", [ProbeObject].self)
        #expect(chain.compactMap { $0["pid"] as? Int32 } == [writer, parentPID, getpid()])
        #expect(row["pid"] as? Int32 == writer)
        #expect(row["agentPid"] as? Int32 == getpid())
        #expect(try row.field("writtenBytes", Double.self) > 0)
        #expect(try row.field("diskBytesPerSecond", Double.self) > 0)
        try await server.close()
    }
}
