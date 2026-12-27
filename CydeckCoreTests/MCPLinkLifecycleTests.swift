import Darwin
import Foundation
import Synchronization
import Testing
@testable import CydeckCore

private typealias Object = [String: Any]

private func peerFiles(_ home: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("agents").path)) ?? []).sorted()
}

private func onDisk(_ home: URL) -> [ActivityStore.Presence] {
    ActivityStore(directory: home).scanPeers(prune: false)?.records.map(\.presence) ?? []
}

private func initialize(_ h: MCPHarness, id: Int = 0, version: String = "2025-06-18", capabilities: Object = [:],
                        client: Object = ["name": "test", "version": "1.0"]) {
    h.send(["jsonrpc": "2.0", "id": id, "method": "initialize",
            "params": ["protocolVersion": version, "capabilities": capabilities, "clientInfo": client]])
}

private let confirmation: Object = ["jsonrpc": "2.0", "method": "notifications/initialized"]

/// A switch that a write closure reads from any task.
private final class Flag: Sendable {
    private let value = Atomic<Bool>(false)
    var isOn: Bool { value.load(ordering: .sequentiallyConsistent) }
    func turnOn() { value.store(true, ordering: .sequentiallyConsistent) }
}

@Suite(.serialized) struct MCPLinkLifecycleTests {
    @Test(arguments: ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"])
    func everySupportedProtocolVersionIsAnsweredAndRecorded(_ version: String) async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        initialize(h, version: version, capabilities: ["roots": ["listChanged": true]], client: ["name": "client\u{7}-x", "version": " 2.5.1\n"])
        let answer = try #require(await h.response(0)?["result"] as? Object)
        #expect(answer["protocolVersion"] as? String == version)
        #expect((answer["instructions"] as? String)?.contains("\nHealth on demand: get_health\n") == true)
        #expect((answer["capabilities"] as? Object)?.keys.sorted() == ["tools"], "no resources, no subscriptions")
        let record = try #require(await h.record)
        #expect(record.protocolVersion == version && record.requestedProtocol == version && record.evidence == .unknown)
        #expect(record.phase == .checking && record.readyAt == nil && record.initializeAt != nil)
        #expect(record.client == "client-x" && record.clientVersion == "2.5.1")
        #expect(record.supportsRoots == true && record.rootsListChanged == true)
        #expect(record.pid == getpid() && record.bootID == Alerts.bootID() && record.schema == 2 && record.managed == false)
        #expect(record.serverVersion == CydeckVersion.current && record.pathMatch == .different && record.buildMatch == .unknown)
        #expect(record.reverseReplyAt == nil, "the server asks the client nothing")
        // The record is on disk when the answer is.
        let file = try #require(onDisk(home).first)
        #expect(file.peerID == record.peerID && file.phase == .checking && file.protocolVersion == version && file.startToken == record.startToken)
        #expect(peerFiles(home) == ["peer-\(h.server.session.launch.peerID.uuidString).json"])
        #expect(try filePermissions(home.appendingPathComponent("agents")) == 0o700)
        #expect(try filePermissions(home.appendingPathComponent("agents/" + peerFiles(home)[0])) == 0o600)
    }

    @Test func anUnknownVersionGetsADefaultAndCountsAsAMismatchUntilTheClientAcceptsIt() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        initialize(h, version: "1999-01-01", capabilities: ["roots": Object()], client: ["name": "old"])
        #expect((await h.response(0)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18")
        var record = try #require(await h.record)
        #expect(record.requestedProtocol == "1999-01-01" && record.protocolVersion == "2025-06-18")
        #expect(record.evidence == .degraded(.protocolMismatch) && record.impulses?.map(\.exchange) == [.degradedFault(.protocolMismatch)])
        #expect(record.supportsRoots == true && record.rootsListChanged == false && record.clientVersion == nil)
        #expect(onDisk(home).first?.evidence == .degraded(.protocolMismatch))
        await h.ready()
        record = try #require(await h.record)
        #expect(record.evidence == .unknown && record.phase == .connected)

        let none = MCPHarness()
        defer { none.close() }
        none.send(["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["capabilities": ["roots": true]]])
        #expect((await none.response(0)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18")
        let bare = try #require(await none.record)
        #expect(bare.requestedProtocol == "" && bare.evidence == .unknown && bare.supportsRoots == false && bare.client == nil)
    }

    @Test func theLinkIsConnectedOnlyAfterTheClientConfirms() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        initialize(h)
        _ = await h.response(0)
        #expect(await h.record?.phase == .checking && onDisk(home).first?.phase == .checking)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await h.record?.phase == .checking, "an answered initialize is not a completed handshake")
        await h.ready()
        let record = try #require(await h.record)
        #expect(record.phase == .connected && record.readyAt != nil)
        #expect(record.impulses?.map(\.exchange) == [.handshake])
        try #require(await eventually(10) { onDisk(home).first?.phase == .connected })
        #expect(onDisk(home).first?.impulses?.map(\.exchange) == [.handshake], "written at once, not with the next exchange")
    }

    @Test func aConfirmationThatFollowsInOneBurstCompletesTheHandshakeInOrder() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        // The three lines are in the pipe before the first one is answered.
        initialize(h)
        h.send(confirmation)
        h.send(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        try #require(await h.response(1) != nil)
        let record = try #require(await h.record)
        #expect(record.phase == .connected, "the request after the confirmation does not make an older client of it")
        #expect(record.readyAt != nil && record.impulses?.contains { $0.exchange == .handshake } == true)
        try #require(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.discovery) } == true })
        #expect(onDisk(home).first?.phase == .connected)
    }

    @Test func aConfirmationBeforeInitializeMeansNothing() async throws {
        let h = MCPHarness()
        defer { h.close() }
        h.send(confirmation)
        h.send(["jsonrpc": "2.0", "id": 7, "method": "ping"])
        #expect(await h.response(7) != nil)
        #expect(await h.record == nil, "no record before initialize")
        initialize(h)
        _ = await h.response(0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await h.record?.phase == .checking, "the early confirmation was not kept")
        h.send(["jsonrpc": "2.0", "id": 8, "method": "ping"])
        #expect(await h.response(8) != nil)
        #expect(await h.record?.phase == .observedWithoutReady)
    }

    @Test func aSecondInitializeIsRefusedAndChangesNothing() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home, name: nil)
        defer { h.close() }
        initialize(h)
        _ = await h.response(0)
        await h.ready()
        let before = try #require(await h.record)
        initialize(h, id: 9, version: "2024-11-05", capabilities: ["roots": Object()], client: ["name": "other", "version": "66"])
        let refusal = try #require(await h.response(9)?["error"] as? Object)
        #expect(refusal["code"] as? Int == -32600)
        #expect(refusal["message"] as? String == "Invalid Request: initialize was already answered in this session")
        let after = try #require(await h.record)
        #expect(after == before && after.name == "test" && after.client == "test" && after.clientVersion == "1.0")
        #expect(after.protocolVersion == "2025-06-18" && after.phase == .connected && after.supportsRoots == false)
        #expect(after.initializeAt == before.initializeAt && after.readyAt == before.readyAt)
        #expect(peerFiles(home).count == 1)
        h.send(["jsonrpc": "2.0", "id": 10, "method": "tools/list"])
        #expect((await h.response(10)?["result"] as? Object)?["tools"] != nil, "the session goes on")
    }

    @Test func aRepeatedConfirmationChangesNothing() async throws {
        let h = MCPHarness()
        defer { h.close() }
        await h.initialize()
        await h.ready()
        let before = try #require(await h.record)
        for _ in 0..<200 { h.send(confirmation) }
        h.send(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        try #require(await h.response(1) != nil)
        let after = try #require(await h.record)
        #expect(after.readyAt == before.readyAt && after.phase == .connected)
        let handshakes = after.impulses?.filter { $0.exchange == .handshake } ?? []
        #expect(handshakes.count == 1 && handshakes[0].count == 1 && handshakes[0].sequence == before.impulses?.first?.sequence)
        #expect(await h.rawLines.count == 2, "a notification is never answered")
    }

    @Test func aClientThatNeverConfirmsIsObservedWithoutReady() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        await h.initialize()
        h.send(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        try #require(await h.response(1) != nil)
        let served = await h.record
        #expect(served?.phase == .observedWithoutReady && served?.readyAt == nil)
        try #require(await eventually(10) { onDisk(home).first?.phase == .observedWithoutReady })
        h.call(2, "get_environment", ["includeToolchain": false])
        try #require(await h.response(2) != nil)
        #expect(await h.record?.phase == .observedWithoutReady)
        #expect(ActivityStore(directory: home).connectedAgents().map(\.name) == ["test-agent"], "it is a session all the same")
        // A confirmation that comes late still completes the handshake.
        await h.ready()
        #expect(await h.record?.phase == .connected)
    }

    @Test func aPingIsNotedWithoutTheQueuesAndWithoutAFile() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        await h.initialize()
        await h.ready()
        // The work lane is busy for a second, and a wait is pending behind it.
        h.call(1, "get_agent_sessions", ["attribute": true])
        h.call(2, "wait_for", ["condition": "process_exit", "pid": Int(getpid()), "timeoutSeconds": 50])
        try #require(await eventually(10) { await h.record?.lastToolCallAt != nil })
        let before = try #require(await h.record)
        let seen = try #require(before.lastSeenAt)
        try await Task.sleep(for: .milliseconds(20))
        h.send(["jsonrpc": "2.0", "id": 3, "method": "ping"])
        let pong = try #require(await h.response(3, timeout: 5))
        #expect((pong["result"] as? Object)?.isEmpty == true)
        #expect(await !h.hasResponse(1), "the ping did not wait for the call before it")
        let after = try #require(await h.record)
        #expect(try #require(after.lastSeenAt) > seen, "every accepted message counts")
        #expect(after.lastSeen == before.lastSeen && after.lastToolCallAt == before.lastToolCallAt, "the old field follows tool calls only")
        #expect(after.impulses?.contains { $0.exchange == .inboundRequest(.ping) } == true)
        #expect(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true })
        #expect(after.phase == .connected)
        try #require(await h.response(1) != nil)
        h.cancel(2)
    }

    @Test func nothingIsSentThatTheClientDidNotAskFor() async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        initialize(h, capabilities: ["roots": ["listChanged": true], "sampling": Object(), "elicitation": Object()])
        _ = await h.response(0)
        await h.ready()
        // Longer than the interval of the planned writes.
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await h.rawLines.count == 1, "no ping, no roots/list, no notification")
        let quiet = try #require(onDisk(home).first)
        h.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        _ = await h.response(1)
        try await Task.sleep(for: .milliseconds(1500))
        let lines = await h.rawLines
        #expect(lines.count == 2 && lines.allSatisfy { !$0.contains("\"method\"") })
        #expect(onDisk(home).first?.reverseReplyAt == nil && quiet.reverseReplyAt == nil)
        // The resource list stays as it was, empty. Nothing reads or follows a health resource.
        h.send(["jsonrpc": "2.0", "id": 10, "method": "resources/list"])
        #expect(((await h.response(10)?["result"] as? Object)?["resources"] as? [Any])?.isEmpty == true)
        for (id, method) in [(11, "resources/read"), (12, "resources/subscribe"), (13, "resources/templates/list")] {
            h.send(["jsonrpc": "2.0", "id": id, "method": method, "params": ["uri": "cydeck://health"]])
            let error = try #require(await h.response(id)?["error"] as? Object)
            #expect(error["code"] as? Int == -32601, "\(method): no health resource in this version")
        }
        #expect(await h.rawLines.count == 6)
        // A batch stays refused as before.
        h.sendRaw(#"[{"jsonrpc":"2.0","id":50,"method":"ping"}]"#)
        try #require(await eventually(10) { await h.rawLines.count == 7 })
        #expect(await h.rawLines.last?.contains("-32600") == true)
        #expect(await !h.hasResponse(50))
    }

    @Test func theEndOfInputRemovesOnlyTheRecordOfThisSession() async throws {
        let home = TestTemp.dir()
        let first = MCPHarness(home: home), second = MCPHarness(home: home)
        defer { second.close() }
        await first.initialize()
        await second.initialize()
        await first.ready()
        await second.ready()
        let store = ActivityStore(directory: home)
        #expect(store.connectedAgents().map(\.name) == ["test-agent", "test-agent"], "two sessions of one process keep one name")
        #expect(Set(peerFiles(home)) == Set([first, second].map { "peer-\($0.server.session.launch.peerID.uuidString).json" }))
        first.call(1, "wait_for", ["condition": "process_exit", "pid": Int(getpid()), "timeoutSeconds": 50])
        try #require(await eventually(10) { await first.record?.waitUntil.map { $0 > Date() } == true })
        first.close()
        #expect(await first.ended(within: 10))
        #expect(peerFiles(home) == ["peer-\(second.server.session.launch.peerID.uuidString).json"])
        // The cleanup of the wait that was dropped at the end runs after the record is gone.
        try await Task.sleep(for: .milliseconds(300))
        #expect(peerFiles(home).count == 1 && store.connectedAgents().map(\.peerID) == [second.server.session.launch.peerID.uuidString])
        second.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        #expect(await second.response(1) != nil)
        second.close()
        #expect(await second.ended(within: 10))
        #expect(peerFiles(home).isEmpty && store.connectedAgents().isEmpty)
    }

    @Test func aClientThatStopsReadingEndsTheSession() async throws {
        let home = TestTemp.dir()
        let gone = Flag(), ended = Inbox<Bool>()
        let h = MCPHarness(home: home, outputFailed: { ended.add(true) }, accept: { _ in !gone.isOn })
        await h.initialize()
        await h.ready()
        h.call(1, "wait_for", ["condition": "process_exit", "pid": Int(getpid()), "timeoutSeconds": 50])
        try #require(await eventually(10) { await h.record?.waitUntil.map { $0 > Date() } == true })
        #expect(peerFiles(home).count == 1 && onDisk(home).first?.phase == .connected)
        gone.turnOn()
        h.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        #expect(await ended.first(within: 10) == true, "the write that failed ends the session without the end of input")
        #expect(peerFiles(home).isEmpty, "the record of this launch is gone")
        // Input still arrives. Nothing is admitted and nothing is written.
        h.send(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
        h.call(4, "get_environment", ["includeToolchain": false])
        h.send(["jsonrpc": "2.0", "id": 5, "method": "ping"])
        try await Task.sleep(for: .milliseconds(300))
        #expect(await h.rawLines.count == 1 && peerFiles(home).isEmpty)
        #expect(ActivityStore(directory: home).recentCalls(limit: 50).map(\.tool) == ["wait_for"])
        h.close()
        #expect(await h.ended(within: 10))
        #expect(peerFiles(home).isEmpty)
    }

    @Test func aCallIsLoggedWithThePeerOfItsSession() async throws {
        let home = TestTemp.dir()
        let one = MCPHarness(home: home), two = MCPHarness(home: home)
        defer { one.close(); two.close() }
        await one.initialize()
        await two.initialize()
        two.call(1, "get_environment", ["includeToolchain": false])
        try #require(await two.response(1) != nil)
        let call = try #require(ActivityStore(directory: home).recentCalls(limit: 5).last)
        #expect(call.agent == "test-agent" && call.peer == two.server.session.launch.peerID.uuidString)
        // Both sessions have one name. The caller is the one with the peer id of the call.
        two.call(2, "get_agent_sessions", ["attribute": false])
        let sessions = try #require(((await two.response(2)?["result"] as? Object)?["structuredContent"] as? Object)?["sessions"] as? [Object])
        #expect(sessions.count == 2 && sessions.allSatisfy { $0["name"] as? String == "test-agent" && $0["peerID"] == nil })
        let report = await AgentSessions.collect(store: ActivityStore(directory: home), caller: "test-agent", attribute: false,
                                                 callerPeer: two.server.session.launch.peerID.uuidString)
        #expect(report.callerPeer == two.server.session.launch.peerID.uuidString)
        let unknown = await AgentSessions.collect(store: ActivityStore(directory: home), caller: "test-agent", attribute: false, callerPeer: UUID().uuidString)
        #expect(unknown.callerPeer == nil, "a caller without a record is found by name as before")
    }

    @Test func exchangesAreNamedByWhatTheRequestIs() {
        #expect(MCPServer.exchangeKind(method: "ping", params: [:]) == .ping)
        #expect(MCPServer.exchangeKind(method: "tools/list", params: [:]) == .discovery)
        #expect(MCPServer.exchangeKind(method: "tools/call", params: ["name": "get_health"]) == .health)
        #expect(MCPServer.exchangeKind(method: "tools/call", params: ["name": "get_alerts"]) == .tool)
        #expect(MCPServer.exchangeKind(method: "tools/call", params: [:]) == .tool)
        #expect(MCPServer.exchangeKind(method: "initialize", params: [:]) == nil && MCPServer.exchangeKind(method: "nope", params: [:]) == nil)
    }
}

/// The built CLI as a client starts it.
@Suite(.serialized) struct MCPLinkProcessTests {
    @Test func aSignalRemovesTheRecordAndAKillLeavesItForTheNextReader() async throws {
        let fixture = try IntegrationFixture()
        let store = ActivityStore(directory: fixture.home)
        let session = try await ProbeSession(fixture, client: "signal-client")
        _ = try await session.request("ping")
        try #require(await eventually(10) { onDisk(fixture.home).first?.phase == .connected })
        let record = try #require(store.connectedAgents(pruneStale: false).first)
        #expect(record.pid == session.child.pid && record.client == "signal-client" && record.clientVersion == "1")
        #expect(record.bootID == Alerts.bootID() && record.protocolVersion == "2025-06-18" && record.managed == false)
        #expect(record.serverVersion == CydeckVersion.current)
        #expect(record.serverBuildID != nil && record.serverBuildID == MachOImage.buildID(file: fixture.cli), "the image in memory is the file on disk")
        #expect(record.startToken == Proc.usage(session.child.pid).map { String($0.start) })
        let file = try #require(record.peerID.map { "peer-\($0).json" })
        #expect(peerFiles(fixture.home) == [file])
        #expect(try filePermissions(fixture.home.appendingPathComponent("agents")) == 0o700)
        #expect(try filePermissions(fixture.home.appendingPathComponent("agents/" + file)) == 0o600)

        session.child.signal(SIGTERM)
        #expect(try await session.child.wait(10) == 0)
        #expect(peerFiles(fixture.home).isEmpty, "a signal ends the session as the end of input does")

        let killed = try await ProbeSession(fixture, client: "killed-client")
        _ = try await killed.request("ping")
        // A kill can fall into a write: then the temporary file of that write stays too, and it is no record.
        func records() -> [String] { peerFiles(fixture.home).filter { $0.hasPrefix("peer-") } }
        try #require(await eventually(10) { records().count == 1 })
        let victim = killed.child.pid
        killed.child.signal(SIGKILL)
        _ = try await killed.child.wait(10)
        #expect(records().count == 1, "nothing ran at the end")
        #expect(store.connectedAgents(pruneStale: false).isEmpty)
        #expect(records().count == 1, "a reader that only reads leaves the record")
        #expect(store.connectedAgents().isEmpty && records().isEmpty, "the next reader that may write removes it")
        #expect(peerFiles(fixture.home).allSatisfy { $0.hasPrefix(".peer-") && $0.hasSuffix(".tmp") && $0.contains(".\(victim).") },
                "\(peerFiles(fixture.home))")
    }

    @Test func theEndOfInputRemovesTheRecordOfTheProcess() async throws {
        let fixture = try IntegrationFixture()
        let one = try await ProbeSession(fixture, client: "same-name"), two = try await ProbeSession(fixture, client: "same-name")
        _ = try await one.request("ping")
        _ = try await two.request("ping")
        try #require(await eventually(10) { onDisk(fixture.home).count == 2 })
        #expect(Set(onDisk(fixture.home).map(\.pid)) == [one.child.pid, two.child.pid])
        try await one.close()
        #expect(onDisk(fixture.home).map(\.pid) == [two.child.pid] && peerFiles(fixture.home).count == 1)
        try await two.close()
        #expect(peerFiles(fixture.home).isEmpty)
    }

    @Test func aClosedOutputEndsTheProcessBeforeTheEndOfInput() async throws {
        let fixture = try IntegrationFixture()
        // `head` reads the answer to initialize and leaves. Input stays open for some seconds more.
        let script = #"""
        { printf '%s\n' '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"pipe"}}}'
          printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
          sleep 3
          printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"ping"}'
          sleep 15
        } | CYDECK_HOME="$1" "$0" mcp | head -n 1 >/dev/null
        """#
        let shell = try Child("/bin/sh", ["-c", script, fixture.cli.path, fixture.home.path])
        defer { shell.kill() }
        try #require(await eventually(10) { onDisk(fixture.home).first?.phase == .connected })
        let server = try #require(onDisk(fixture.home).first?.pid)
        #expect(await eventually(15) { peerFiles(fixture.home).isEmpty }, "the write that failed removed the record")
        #expect(await eventually(10) { Proc.observe(server) == .gone || Proc.observe(server) == .zombie }, "and ended the process")
        #expect(shell.process.isRunning, "the input was still open")
    }
}
