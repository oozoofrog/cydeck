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

/// Counts calls from any task.
private final class Counter: Sendable {
    private let count = Atomic<Int>(0)
    var value: Int { count.load(ordering: .sequentiallyConsistent) }
    func add() { count.wrappingAdd(1, ordering: .sequentiallyConsistent) }
}

/// Stands where the reader of stdin is right after it admitted a request: it notes the method, and holds the reader
/// there for the method a test picks.
private actor Hop {
    private var held: String?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// The methods of the requests that were admitted, in order.
    private(set) var seen: [String] = []

    func hold(_ method: String) { held = method }
    var waiting: Int { waiters.count }

    func pass(_ method: String) async {
        seen.append(method)
        if method == held { await withCheckedContinuation { waiters.append($0) } }
    }

    func release() {
        held = nil
        let all = waiters
        waiters = []
        for waiter in all { waiter.resume() }
    }
}

/// The record of a session has nothing in work: no write runs, none is planned, nothing waits.
private func settled(_ h: MCPHarness) async -> Bool {
    await eventually(10) { await h.server.session.load == PeerSession.Load(writing: false, dirty: false, planned: false, waiting: 0) }
}

private func isFault(_ event: PresenceDisk.Event) -> Bool {
    if case .write(let record) = event { record.evidence == .degraded(.outputFailed) } else { false }
}

private func structured(_ response: Object?) -> Object? { (response?["result"] as? Object)?["structuredContent"] as? Object }

/// Runs `body`, then `cleanup`, whatever `body` did: a requirement that failed leaves nothing waiting in a barrier of
/// the test.
private func always(_ cleanup: () async -> Void, _ body: () async throws -> Void) async throws {
    let result: Result<Void, Error>
    do { result = .success(try await body()) } catch { result = .failure(error) }
    await cleanup()
    try result.get()
}

/// A line that the reader of stdin answers by itself and that is no message of the session: when its answer is
/// there, the reader took every line before it.
private func mark(_ h: MCPHarness, _ id: Int) async -> Bool {
    h.sendRaw(#"{"jsonrpc":"1.0","id":\#(id),"method":"ping"}"#)
    return await h.response(id, timeout: 10) != nil
}

/// What a reader of the registry makes of the one record in `home` now.
private func linkOnDisk(_ home: URL) -> PeerLink? {
    var reducer = CollaborationReducer()
    return reducer.reduce(.init(bootID: Alerts.bootID(), uptimeNS: Proc.nowNs(), scan: ActivityStore(directory: home).scanPeers(prune: false))).peers.first
}

/// Where `get_health` reads in a test that holds the work lane: the first read of the clock blocks until `gate` opens.
private func heldHealth(_ home: URL, _ gate: Gate) -> HealthSources {
    HealthSources(installedApp: home.appendingPathComponent("no-such/Cydeck.app", isDirectory: true), now: {
        gate.pass()
        return Date()
    })
}

@Suite(.serialized) struct MCPLinkLifecycleTests {
    @Test(arguments: ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"])
    func everySupportedProtocolVersionIsAnsweredAndRecorded(_ version: String) async throws {
        let home = TestTemp.dir(), h = MCPHarness(home: home)
        defer { h.close() }
        initialize(h, version: version, capabilities: ["roots": ["listChanged": true]], client: ["name": "client\u{7}-x", "version": " 2.5.1\n"])
        let answer = try #require(await h.response(0)?["result"] as? Object)
        #expect(answer["protocolVersion"] as? String == version)
        #expect((answer["instructions"] as? String)?.contains("\nHealth: get_health\n") == true)
        #expect((answer["capabilities"] as? Object)?.keys.sorted() == ["logging", "tools"], "tools and logging only; no resources, no subscriptions")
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
        // The answer was written and noted, and nothing is in work for the record.
        try #require(await eventually(10) { await h.rawLines.count == 1 })
        try #require(await settled(h))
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
        try #require(await settled(h))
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
        // Every write of the record ran, the planned one too.
        try #require(await settled(h))
        #expect(await h.rawLines.count == 1, "no ping, no roots/list, no notification")
        let quiet = try #require(onDisk(home).first)
        h.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        _ = await h.response(1)
        // The answer was noted, which plans a write. That write ran.
        try #require(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true })
        try #require(await settled(h))
        #expect(onDisk(home).first?.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true)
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
        try #require(await eventually(10) { await first.server.openWaits == 0 })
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
        // The reader ends without the end of input: it stops at the first line it takes after the failure.
        #expect(await h.ended(within: 10))
        #expect(await h.rawLines.count == 1 && peerFiles(home).isEmpty)
        #expect(ActivityStore(directory: home).recentCalls(limit: 50).map(\.tool) == ["wait_for"])
        h.close()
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

    /// The client stops reading, and the disk does not answer the write of that fault. Admission closes in the step
    /// that notes the failure, before the fault is written: nothing is admitted while that write is with the disk,
    /// and every caller of the end returns when the session has ended.
    @Test func nothingIsAdmittedWhileTheFaultOfAFailedOutputIsWritten() async throws {
        let home = TestTemp.dir()
        let gone = Flag(), failed = Counter(), disk = PresenceDisk(), hop = Hop()
        let h = MCPHarness(home: home, outputFailed: { failed.add() }, accept: { _ in !gone.isOn }, disk: disk, admitted: { await hop.pass($0) })
        // Whatever fails below, nothing stays in the barriers of this test.
        try await always({ await disk.release(); await hop.release(); h.close() }) {
            let child = try Child("/bin/sleep", ["30"])
            defer { child.kill() }
            await h.initialize()
            await h.ready()
            #expect(await hop.seen == ["initialize"])
            await disk.hold { $0.evidence == .degraded(.outputFailed) }
            gone.turnOn()
            h.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
            // The answer could not be written. The write of the fault is with the disk and stays there.
            try #require(await eventually(10) { await disk.waiting == 1 })
            #expect(await h.server.session.load.waiting == 1, "the fault waits for its write")

            // What arrives now: a track, a wait, a call, a list and a handshake.
            h.call(10, "track_processes", ["action": "start", "pid": Int(child.pid), "durationSeconds": 60])
            h.call(11, "wait_for", ["condition": "process_exit", "pid": Int(child.pid), "timeoutSeconds": 50])
            h.call(12, "get_environment", ["includeToolchain": false])
            h.send(["jsonrpc": "2.0", "id": 13, "method": "tools/list"])
            initialize(h, id: 14)
            // Three more callers of the end, as a signal is one.
            let joined = Counter()
            let callers = (0..<3).map { _ in Task { await h.server.shutdown(); joined.add() } }
            // The end drained the work lane, stopped the tracks and closed the record: the fault no longer waits for
            // its write. The write itself is still with the disk.
            try #require(await eventually(10) { await h.server.session.load.waiting == 0 })
            #expect(await disk.waiting == 1)
            #expect(await hop.seen == ["initialize"], "nothing was admitted after the failure")
            #expect(await h.tracks.activeCount == 0)
            #expect(await h.tracks.list().isEmpty, "no track started")
            #expect(ActivityStore(directory: home).recentCalls(limit: 50).isEmpty, "no call ran")
            let held = await disk.events
            #expect(!held.contains(.remove), "the record is not removed before the write that runs")
            #expect(held.allSatisfy { $0 != .remove && !isFault($0) }, "and that write has not ended")
            #expect(joined.value == 0 && failed.value == 0, "the end waits for the one write that runs")
            #expect(peerFiles(home).count == 1)

            await disk.release()
            for caller in callers { await caller.value }
            #expect(joined.value == 3, "every caller of the end returned")
            try #require(await eventually(10) { failed.value == 1 })
            #expect(await h.ended(within: 10), "and so did the reader of the input")
            let events = await disk.events
            #expect(events.last == .remove && events.count { $0 == .remove } == 1)
            let faults = await disk.writes.filter { $0.evidence == .degraded(.outputFailed) }
            #expect(faults.count == 1 && faults[0].impulses?.contains { $0.exchange == .degradedFault(.outputFailed) } == true)
            #expect(events.dropLast().last == .write(faults[0]), "the fault, then the removal, and nothing after it")
            #expect(peerFiles(home).isEmpty)
            // No late job did anything: no request was admitted, no track runs, no call was logged, nothing was answered.
            #expect(await hop.seen == ["initialize"])
            #expect(await h.tracks.activeCount == 0)
            #expect(await h.tracks.list().isEmpty)
            #expect(ActivityStore(directory: home).recentCalls(limit: 50).isEmpty)
            #expect(await h.rawLines.count == 1, "only the answer to initialize ever went out")
            #expect(failed.value == 1)
            #expect(await disk.events == events)
            h.close()
        }
    }

    /// The end begins while the reader of stdin stands right behind an admission, where a request once waited to be
    /// queued. The request is on the work lane already: it runs before the end drains that lane, and the end stops
    /// what it started. Nothing starts after the drain.
    @Test func anAdmittedRequestIsOnTheLaneBeforeTheEndDrainsIt() async throws {
        let home = TestTemp.dir()
        let disk = PresenceDisk(), hop = Hop()
        let h = MCPHarness(home: home, disk: disk, admitted: { await hop.pass($0) })
        // Whatever fails below, nothing stays in the barriers of this test.
        try await always({ await hop.release(); await disk.release(); h.close() }) {
            let child = try Child("/bin/sleep", ["30"])
            defer { child.kill() }
            await h.initialize()
            await h.ready()
            await hop.hold("tools/call")
            let start: Object = ["action": "start", "pid": Int(child.pid), "durationSeconds": 60]
            h.call(1, "track_processes", start)
            // These are in the input behind it.
            h.call(2, "track_processes", start)
            h.call(3, "wait_for", ["condition": "process_exit", "pid": Int(child.pid), "timeoutSeconds": 50])
            try #require(await eventually(10) { await hop.waiting == 1 })
            #expect(await hop.seen == ["initialize", "tools/call"])

            // The end runs from its start to its end while the reader stands there.
            let joined = Counter()
            let callers = (0..<3).map { _ in Task { await h.server.shutdown(); joined.add() } }
            for caller in callers { await caller.value }
            #expect(joined.value == 3)
            #expect(await hop.waiting == 1, "the reader has not moved")
            // The admitted request ran before the drain: it was answered, its track started, and the end stopped it.
            let started = try #require(structured(await h.response(1, timeout: 1)))
            let id = try #require(started["trackId"] as? String)
            #expect(TrackManager.load(id, home: h.server.tracksHome)?.endReason == "session_ended")
            #expect(await h.tracks.activeCount == 0)
            #expect(ActivityStore(directory: home).recentCalls(limit: 50).map(\.tool) == ["track_processes"])
            let events = await disk.events
            #expect(events.last == .remove && peerFiles(home).isEmpty)

            // The reader goes on: it admits nothing more and ends.
            await hop.release()
            #expect(await h.ended(within: 10))
            #expect(await hop.seen == ["initialize", "tools/call"], "nothing was admitted after the end began")
            #expect(await !h.hasResponse(2))
            #expect(await !h.hasResponse(3))
            #expect(await h.tracks.activeCount == 0)
            #expect(await h.tracks.list().count == 1, "no second track")
            #expect(ActivityStore(directory: home).recentCalls(limit: 50).map(\.tool) == ["track_processes"])
            #expect(await disk.events == events, "and nothing wrote the record again")
            h.close()
        }
    }

    /// `initialize` and what follows it arrive together, while a call from before holds the work lane. What the
    /// reader takes before the handshake runs belongs to that handshake: it is kept with its times and written with
    /// the first write. The answer to the call from before the handshake belongs to none.
    @Test func whatArrivesBeforeTheHandshakeRanIsKeptForItsRecord() async throws {
        let home = TestTemp.dir(), gate = Gate(), disk = PresenceDisk(), hop = Hop()
        let h = MCPHarness(home: home, health: heldHealth(home, gate), disk: disk, admitted: { await hop.pass($0) })
        defer { h.close() }
        // A requirement that fails before the gate opens leaves no thread blocked in it.
        defer { gate.open() }
        // A health check before any handshake stands on the work lane.
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })
        initialize(h)
        try #require(await eventually(10) { await hop.seen == ["tools/call", "initialize"] })
        let admitted = Date()
        h.send(["jsonrpc": "2.0", "id": 5, "method": "ping"])
        h.send(["jsonrpc": "2.0", "id": 6, "method": "tools/list"])
        h.send(["jsonrpc": "2.0", "id": 7, "method": "ping"])
        // The reader took all of it and answered the pings. The handshake has not run.
        try #require(await h.response(7, timeout: 10) != nil)
        #expect(await hop.seen == ["tools/call", "initialize", "tools/list"])
        #expect(await h.record == nil)
        #expect(await !h.hasResponse(0))
        #expect(await disk.events.isEmpty, "no record before the handshake ran, and none was written")
        let opened = Proc.nowNs()
        gate.open()

        try #require(await h.response(6) != nil)
        #expect((await h.response(0)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18")
        let first = try #require(await disk.writes.first)
        #expect(first.phase == .observedWithoutReady, "a ping came before any confirmation")
        let slots = first.impulses ?? []
        let ping = try #require(slots.first { $0.exchange == .inboundRequest(.ping) })
        let list = try #require(slots.first { $0.exchange == .inboundRequest(.discovery) })
        #expect(ping.count == 2 && list.count == 1)
        #expect(slots.contains { $0.exchange == .outboundTelemetry(.ping) }, "the answer that was written before the record existed")
        #expect(ping.uptimeNS < opened && list.uptimeNS < opened, "with the times they came at, not the time of the handshake")
        let began = try #require(first.initializeAt), seen = try #require(first.lastSeenAt)
        #expect(began < admitted && seen > admitted, "the latest arrival")
        #expect(first.lastToolCallAt == nil && first.lastReplyAt == nil)

        // The health check came before the handshake: neither the request nor its answer is part of this link.
        try #require(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.discovery) } == true })
        let record = try #require(await h.record)
        #expect(record.impulses?.contains { $0.exchange == .mutualHealthCheck || $0.exchange == .inboundRequest(.health) || $0.exchange == .outboundTelemetry(.health) } == false)
        #expect(record.impulses?.first { $0.exchange == .outboundTelemetry(.ping) }?.count == 2)
        #expect(structured(await h.response(1)) != nil, "the call itself was answered")
        await h.ready()
        #expect(await h.record?.phase == .connected)
    }

    /// A handshake that was cancelled before it ran never happened: its confirmation and what came with it are
    /// forgotten, and the next one starts from nothing.
    @Test func anInitializeThatWasCancelledBeforeItRanLeavesNoHandshake() async throws {
        let home = TestTemp.dir(), gate = Gate(), disk = PresenceDisk()
        let h = MCPHarness(home: home, health: heldHealth(home, gate), disk: disk)
        defer { h.close() }
        // A requirement that fails before the gate opens leaves no thread blocked in it.
        defer { gate.open() }
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })
        initialize(h)
        h.send(confirmation)
        h.send(["jsonrpc": "2.0", "id": 5, "method": "ping"])
        h.cancel(0)
        // The reader took the cancellation when it answers the ping after it.
        h.send(["jsonrpc": "2.0", "id": 6, "method": "ping"])
        try #require(await h.response(6, timeout: 10) != nil)
        gate.open()
        // A request behind them on the lane: when it is answered, the cancelled handshake and its confirmation ran.
        h.send(["jsonrpc": "2.0", "id": 7, "method": "tools/list"])
        try #require(await h.response(7) != nil)
        #expect(await !h.hasResponse(0), "a cancelled request is not answered")
        #expect(await h.record == nil)
        #expect(await disk.events.isEmpty)
        #expect(peerFiles(home).isEmpty)

        initialize(h, id: 9)
        #expect((await h.response(9)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18", "this one is the first that ran")
        let first = try #require(await disk.writes.first)
        #expect(first.phase == .checking && first.readyAt == nil && first.impulses == [], "nothing of the cancelled handshake is in it")
        #expect(await h.record?.phase == .checking, "its confirmation does not count for this one")
        h.send(["jsonrpc": "2.0", "id": 10, "method": "ping"])
        try #require(await h.response(10) != nil)
        #expect(await h.record?.phase == .observedWithoutReady)
        #expect(await h.record?.impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 1, "the pings before it are not counted")
        await h.ready()
        #expect(await h.record?.phase == .connected)
    }

    /// `initialize` A, its confirmation and a ping arrive while a call holds the work lane. A is cancelled, and
    /// `initialize` B with its own confirmation follows at once, before the lane moves. B is a handshake of its own:
    /// it has its own place for its confirmation, takes over nothing that came for A, and nothing that A left on the
    /// lane touches it.
    @Test func aHandshakeBehindACancelledOneOnAHeldLaneIsItsOwn() async throws {
        let home = TestTemp.dir(), gate = Gate(), disk = PresenceDisk(), hop = Hop()
        let h = MCPHarness(home: home, health: heldHealth(home, gate), disk: disk, admitted: { await hop.pass($0) })
        defer { h.close() }
        defer { gate.open() }
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })

        initialize(h, id: 100, client: ["name": "first", "version": "1.0"])
        h.send(confirmation)
        h.send(["jsonrpc": "2.0", "id": 5, "method": "ping"])
        try #require(await h.response(5, timeout: 10) != nil)
        h.cancel(100)
        initialize(h, id: 200, client: ["name": "second", "version": "2.0"])
        h.send(confirmation)
        // The reader took all of it. The lane has not moved: the call from before still holds it.
        try #require(await mark(h, 77))
        #expect(await hop.seen == ["tools/call", "initialize", "initialize"])
        #expect(await h.record == nil)
        #expect(await !h.hasResponse(100))
        #expect(await !h.hasResponse(200))
        #expect(await disk.events.isEmpty && gate.arrivals == 1)

        gate.open()
        #expect((await h.response(200)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18", "B is the handshake that ran")
        try #require(await eventually(10) { await h.server.session.link.phase == .connected }, "the confirmation of B had a place of its own")
        try #require(await settled(h))
        #expect(await !h.hasResponse(100), "a cancelled request is not answered")
        let writes = await disk.writes
        let first = try #require(writes.first)
        #expect(first.client == "second" && first.clientVersion == "2.0" && first.phase == .checking && first.readyAt == nil)
        #expect(first.impulses == [] && first.lastReplyAt == nil, "nothing that came for A is in the record of B")
        #expect(writes.allSatisfy { $0.client == "second" } && writes.map(\.phase) == [.checking, .connected])
        let record = try #require(await h.record)
        #expect(record.phase == .connected && record.readyAt != nil && record.impulses?.map(\.exchange) == [.handshake])
        #expect(record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "the answer to the ping of A is no answer of this link")
        #expect(onDisk(home).map(\.phase) == [.connected] && peerFiles(home).count == 1)
        #expect(linkOnDisk(home)?.evidence == .unknown)

        // The link works from here on as any other: an answer is one of it, and a further initialize is refused.
        h.send(["jsonrpc": "2.0", "id": 6, "method": "ping"])
        try #require(await h.response(6) != nil)
        try #require(await eventually(10) { await h.record?.lastReplyUptimeNS != nil })
        #expect(await h.record?.impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 1, "the ping of A was never counted")
        initialize(h, id: 300)
        #expect((await h.response(300)?["error"] as? Object)?["message"] as? String == "Invalid Request: initialize was already answered in this session")
        #expect(await h.record?.phase == .connected)
    }

    /// An `initialize` that arrives while another one stands takes no part in a handshake. When the one that stood is
    /// cancelled before it ran, the second one is refused with a reason that says what to do, and the next one works.
    @Test func anInitializeBehindOneThatWasCancelledIsRefusedAndTheNextOneWorks() async throws {
        let home = TestTemp.dir(), gate = Gate(), disk = PresenceDisk()
        let h = MCPHarness(home: home, health: heldHealth(home, gate), disk: disk)
        defer { h.close() }
        defer { gate.open() }
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })
        initialize(h, id: 100, client: ["name": "first"])
        initialize(h, id: 200, client: ["name": "second"])
        h.send(confirmation)
        h.cancel(100)
        try #require(await mark(h, 77))
        gate.open()
        let refusal = try #require(await h.response(200)?["error"] as? Object)
        #expect(refusal["code"] as? Int == -32600)
        #expect(refusal["message"] as? String == "Invalid Request: another initialize was pending when this one arrived; send initialize again")
        #expect(await !h.hasResponse(100))
        #expect(await h.record == nil)
        #expect(await disk.events.isEmpty && peerFiles(home).isEmpty)

        initialize(h, id: 300, client: ["name": "third"])
        #expect((await h.response(300)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18")
        let first = try #require(await disk.writes.first)
        #expect(first.client == "third" && first.phase == .checking && first.impulses == [], "the confirmation from before is not its own")
        await h.ready()
        #expect(await h.record?.phase == .connected)
    }

    /// A cancellation that arrives after the handshake started changes nothing: the handshake is answered, so the
    /// client never holds a session that it got no answer for, and a retry is refused for the right reason.
    @Test func aCancellationAfterTheHandshakeStartedIsIgnored() async throws {
        let home = TestTemp.dir(), disk = PresenceDisk()
        let h = MCPHarness(home: home, disk: disk)
        try await always({ await disk.release(); h.close() }) {
            // The handshake runs and stands in the first write of its record.
            await disk.hold { $0.phase == .checking }
            initialize(h)
            try #require(await eventually(10) { await disk.waiting == 1 })
            h.cancel(0)
            try #require(await mark(h, 77))
            #expect(await !h.hasResponse(0))
            await disk.release()
            #expect((await h.response(0)?["result"] as? Object)?["protocolVersion"] as? String == "2025-06-18", "a handshake that ran is answered")
            #expect(await h.record?.phase == .checking)
            initialize(h, id: 1)
            #expect((await h.response(1)?["error"] as? Object)?["message"] as? String == "Invalid Request: initialize was already answered in this session")
            await h.ready()
            #expect(await h.record?.phase == .connected && onDisk(home).map(\.phase) == [.connected])
        }
    }

    /// The answer to a ping is written before the client confirms the handshake. The note of that write gets its
    /// turn only after the link is complete. What counts is when the write ended: it is no answer of the completed
    /// link, and the link is not healthy for it.
    @Test func anAnswerWrittenBeforeTheConfirmationIsNoReplyHoweverLateItIsNoted() async throws {
        let home = TestTemp.dir(), noted = Hop()
        let h = MCPHarness(home: home, stamped: { await noted.pass("written") })
        try await always({ await noted.release(); h.close() }) {
            await h.initialize()
            try #require(await settled(h))
            await noted.hold("written")
            h.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
            // The client has the answer. Its write ended and its time was taken, and the session has not heard of it.
            try #require(await h.response(1, timeout: 10) != nil)
            try #require(await eventually(10) { await noted.waiting == 1 })
            let written = Proc.nowNs()

            await h.ready()
            var record = try #require(await h.record)
            #expect(record.phase == .connected && record.lastReplyAt == nil && record.lastReplyUptimeNS == nil)
            #expect(record.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == false, "the note is still held up")
            await noted.release()
            try #require(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true })
            record = try #require(await h.record)
            #expect(record.phase == .connected && record.lastReplyAt == nil && record.lastReplyUptimeNS == nil,
                    "it was written before the client confirmed, whenever it was noted")
            try #require(await settled(h))
            #expect(onDisk(home).first?.lastReplyUptimeNS == nil && linkOnDisk(home)?.evidence == .unknown, "no reader calls this link healthy")

            // An answer that is written now is one of the completed link.
            h.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
            try #require(await h.response(2) != nil)
            try #require(await eventually(10) { await h.record?.lastReplyUptimeNS != nil })
            record = try #require(await h.record)
            let reply = try #require(record.lastReplyUptimeNS)
            #expect(reply > written && record.lastReplyAt != nil)
            try #require(await settled(h))
            #expect(linkOnDisk(home)?.evidence == .healthy)
        }
    }

    /// The other order: the client confirms, and the confirmation waits on the work lane behind a call. The answer
    /// to a ping is written meanwhile, after the confirmation arrived. It is the first answer of the completed link,
    /// with the time its write ended, although the link was not complete when it was noted.
    @Test func anAnswerWrittenAfterTheConfirmationCountsWhenTheLinkCompletes() async throws {
        let home = TestTemp.dir(), gate = Gate()
        let h = MCPHarness(home: home, health: heldHealth(home, gate))
        defer { h.close() }
        defer { gate.open() }
        await h.initialize()
        try #require(await settled(h))
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })
        let before = Proc.nowNs()
        h.send(confirmation)
        h.send(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        try #require(await h.response(2, timeout: 10) != nil)
        try #require(await eventually(10) { await h.record?.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true })
        let after = Proc.nowNs()
        var record = try #require(await h.record)
        #expect(record.phase == .observedWithoutReady && record.readyAt == nil, "the confirmation has not had its turn")
        #expect(record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "no link is complete yet")
        // The call that holds the lane is cancelled: it gets no answer, so no later answer stands in for the ping's.
        h.cancel(1)
        try #require(await mark(h, 77))
        gate.open()
        try #require(await eventually(10) { await h.server.session.link.phase == .connected })
        record = try #require(await h.record)
        let reply = try #require(record.lastReplyUptimeNS)
        #expect(reply > before && reply < after, "the time its write ended, not the time the link completed")
        #expect(record.lastReplyAt != nil && record.readyAt != nil)
        #expect(await !h.hasResponse(1))
        try #require(await settled(h))
        #expect(onDisk(home).first?.lastReplyUptimeNS == reply && linkOnDisk(home)?.evidence == .healthy)
    }

    /// A call is dated by its arrival, not by its turn on the work lane: it never looks newer than the last message.
    @Test func aToolCallIsDatedByItsArrival() async throws {
        let home = TestTemp.dir(), gate = Gate(), hop = Hop()
        let h = MCPHarness(home: home, health: heldHealth(home, gate), admitted: { await hop.pass($0) })
        defer { h.close() }
        // A requirement that fails before the gate opens leaves no thread blocked in it.
        defer { gate.open() }
        await h.initialize()
        await h.ready()
        // The first call holds the lane. The second one arrives and waits for its turn.
        h.call(1, "get_health")
        try #require(await eventually(10) { gate.arrivals == 1 })
        h.call(2, "get_environment", ["includeToolchain": false])
        try #require(await eventually(10) { await hop.seen == ["initialize", "tools/call", "tools/call"] })
        let arrived = Date()
        gate.open()
        try #require(await h.response(2) != nil)
        let record = try #require(await h.record)
        let called = try #require(record.lastToolCallAt), seen = try #require(record.lastSeenAt)
        #expect(called <= seen, "a call is a message too")
        #expect(called < arrived, "the time it came, not the time it ran")
        h.send(["jsonrpc": "2.0", "id": 3, "method": "ping"])
        try #require(await h.response(3) != nil)
        let later = try #require(await h.record)
        let afterPing = try #require(later.lastSeenAt)
        #expect(later.lastToolCallAt == called && afterPing > called)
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

    /// The client closes its end of the output and keeps the input open. Both ends are in the hands of the test, so
    /// nothing here waits for a time to pass.
    @Test func aClosedOutputEndsTheProcessBeforeTheEndOfInput() async throws {
        let fixture = try IntegrationFixture()
        var ends: [Int32] = [-1, -1]
        try #require(pipe(&ends) == 0)
        let input = Pipe(), process = Process()
        process.executableURL = fixture.cli
        process.arguments = ["mcp"]
        process.environment = ProcessInfo.processInfo.environment.merging(["CYDECK_HOME": fixture.home.path]) { $1 }
        process.standardInput = input
        process.standardOutput = FileHandle(fileDescriptor: ends[1], closeOnDealloc: false)
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        var reading = true
        do { try process.run() } catch {
            close(ends[0]); close(ends[1])
            throw error
        }
        // The server holds the only writing end from here on.
        close(ends[1])
        defer {
            if reading { close(ends[0]) }
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
            process.waitForExit()
        }
        func send(_ line: String) throws { try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) }
        try send(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"pipe"}}}"#)
        try send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        try #require(await eventually(10) { onDisk(fixture.home).first?.phase == .connected })
        #expect(onDisk(fixture.home).first?.pid == process.processIdentifier && process.isRunning)

        // The client is gone: nobody reads the output any more. The next answer cannot be written.
        close(ends[0])
        reading = false
        try send(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)
        #expect(await eventually(15) { peerFiles(fixture.home).isEmpty }, "the write that failed removed the record")
        #expect(await eventually(10) { !process.isRunning }, "and ended the process")
        #expect(process.terminationReason == .exit && process.terminationStatus == 0, "an end, not a crash and not a signal")
        // The input was open all the time: the test holds its writing end still.
        #expect(fcntl(input.fileHandleForWriting.fileDescriptor, F_GETFD) != -1)
    }
}
