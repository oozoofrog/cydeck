import Foundation
import Testing
@testable import CydeckCore

private typealias Reducer = CollaborationReducer

private let second: UInt64 = 1_000_000_000

/// A record as a server of this build writes it.
private func presence(_ id: UUID, name: String = "client", pid: Int32 = 100, token: String? = "7", boot: String? = "boot",
                      phase: LinkPhase? = .connected, connected: TimeInterval = 1000,
                      impulses: [CollaborationImpulse] = [], reply: UInt64? = nil) -> ActivityStore.Presence {
    let at = Date(timeIntervalSince1970: connected)
    var p = ActivityStore.Presence(name: name, pid: pid, client: name, connectedAt: at, lastSeen: at, startToken: token)
    p.schema = ActivityStore.Presence.schemaVersion
    p.peerID = id.uuidString
    p.bootID = boot
    p.phase = phase
    p.evidence = .unknown
    p.protocolVersion = "2025-06-18"
    p.impulses = impulses
    // The awake time of the last answer that was written after the client confirmed the handshake.
    p.lastReplyUptimeNS = reply
    p.lastReplyAt = reply.map { Date(timeIntervalSince1970: TimeInterval($0 / second)) }
    return p
}

private func impulse(_ id: UUID, _ sequence: UInt64, _ exchange: Exchange, at uptime: UInt64 = second, count: UInt16 = 1) -> CollaborationImpulse {
    CollaborationImpulse(peerID: id, sequence: sequence, uptimeNS: uptime, exchange: exchange, count: count)
}

private func input(_ records: [Reducer.Record]?, boot: String = "boot", uptime: UInt64 = 2 * second,
                   coverage: ScanCoverage = ScanCoverage(), registrations: [RegistrationHint] = [], build: String? = nil) -> Reducer.Input {
    Reducer.Input(bootID: boot, uptimeNS: uptime, records: records, coverage: coverage, registrations: registrations, siblingCLIBuildID: build)
}

private func verified(_ presence: ActivityStore.Presence) -> Reducer.Record { .init(presence: presence, proof: .verified) }

/// A process table that a test wrote, behind the probe whose `check` a reader gives to the reducer. A pid that is not
/// in it is gone.
private func probe(_ table: [Int32: Proc.Observation]) -> ProcessProbe {
    ProcessProbe(bootID: "boot", uid: geteuid(), observe: { table[$0] ?? .gone })
}

private func running(_ start: UInt64?) -> Proc.Observation { .running(start: start, uid: geteuid()) }

struct ImpulseBufferTests {
    @Test func aBurstCostsOneSlotAndACount() {
        let id = UUID()
        var buffer = ImpulseBuffer(peerID: id)
        for i in 1...300 { buffer.record(.inboundRequest(.tool), uptimeNS: UInt64(i)) }
        buffer.record(.outboundTelemetry(.tool), uptimeNS: 301)
        #expect(buffer.slots.count == 2)
        #expect(buffer.slots[0] == impulse(id, 300, .inboundRequest(.tool), at: 300, count: 300))
        #expect(buffer.slots[1] == impulse(id, 301, .outboundTelemetry(.tool), at: 301))
        #expect(buffer.sequence == 301)
    }

    @Test func theCountStopsAtItsLimitAndRestartsAfterAWrite() {
        var buffer = ImpulseBuffer(peerID: UUID())
        for _ in 0..<70_000 { buffer.record(.inboundRequest(.ping), uptimeNS: 1) }
        #expect(buffer.slots.map(\.count) == [.max] && buffer.sequence == 70_000)
        buffer.acknowledge(buffer.snapshot())
        #expect(buffer.slots.map(\.count) == [.max], "what is on disk stays in its slot")
        buffer.record(.inboundRequest(.ping), uptimeNS: 2)
        #expect(buffer.slots.map(\.count) == [1], "the exchanges before the write were reported with it")
        buffer.record(.inboundRequest(.ping), uptimeNS: 3)
        #expect(buffer.slots.map(\.count) == [2] && buffer.slots[0].sequence == 70_002)
    }

    /// A count starts again only when the write that carried it worked, and then only by what that write carried.
    @Test func countsRestartOnlyByWhatAWriteThatWorkedCarried() {
        let id = UUID()
        var buffer = ImpulseBuffer(peerID: id)
        for i in 1...5 { buffer.record(.inboundRequest(.tool), uptimeNS: UInt64(i)) }
        buffer.record(.handshake, uptimeNS: 5)
        // A write starts with these slots. Three more exchanges arrive while it is with the disk.
        let carried = buffer.snapshot()
        #expect(carried.impulses == buffer.slots && carried.sequence == 6)
        for i in 6...8 { buffer.record(.inboundRequest(.tool), uptimeNS: UInt64(i)) }
        #expect(buffer.slots.map(\.count) == [8, 1], "a write that failed is never acknowledged: the next one carries all eight")

        buffer.acknowledge(carried)
        #expect(buffer.slots.map(\.count) == [3, 1], "a reader got five of them with the write, and three are new to it")
        #expect(buffer.slots[0].sequence == 9 && buffer.slots[1] == carried.impulses[1], "a slot that did not change stays as the reader knows it")
        buffer.acknowledge(carried)
        #expect(buffer.slots.map(\.count) == [3, 1], "one write is acknowledged once")
        buffer.record(.inboundRequest(.tool), uptimeNS: 9)
        #expect(buffer.slots.map(\.count) == [4, 1])

        // The next write carries the four and works: the count after it starts at one.
        buffer.acknowledge(buffer.snapshot())
        #expect(buffer.slots.map(\.count) == [4, 1], "what is on disk stays in its slot")
        buffer.record(.inboundRequest(.tool), uptimeNS: 10)
        buffer.record(.handshake, uptimeNS: 10)
        #expect(buffer.slots.map(\.count) == [1, 1] && buffer.sequence == 12)
        // A write that started before one that worked says nothing new, and neither does one that carried nothing.
        buffer.acknowledge(carried)
        buffer.acknowledge(ImpulseBuffer(peerID: id).snapshot())
        #expect(buffer.slots.map(\.count) == [1, 1])
    }

    /// A count that shows its limit is still exact inside: 65,534 exchanges went with a write and one more came
    /// while it ran. When the write worked that one is the count, and when it failed all of them stay.
    @Test(arguments: [true, false]) func aFullCountLosesExactlyWhatItsWriteCarried(worked: Bool) {
        let id = UUID()
        var buffer = ImpulseBuffer(peerID: id)
        for _ in 0..<65_534 { buffer.record(.inboundRequest(.ping), uptimeNS: 1) }
        let carried = buffer.snapshot()
        #expect(carried.impulses.map(\.count) == [65_534])
        buffer.record(.inboundRequest(.ping), uptimeNS: 2)
        #expect(buffer.slots.map(\.count) == [.max], "65,534 and one")

        if worked { buffer.acknowledge(carried) }
        #expect(buffer.slots.map(\.count) == [worked ? 1 : .max], "the limit is never shown a second time for exchanges a reader has")
        #expect(buffer.slots[0].sequence == 65_535 && buffer.slots[0].uptimeNS == 2)
        // The write after it carries what is left, and one more exchange counts from there.
        buffer.record(.inboundRequest(.ping), uptimeNS: 3)
        #expect(buffer.slots.map(\.count) == [worked ? 2 : .max])
        let next = buffer.snapshot()
        buffer.acknowledge(next)
        buffer.record(.inboundRequest(.ping), uptimeNS: 4)
        #expect(buffer.slots.map(\.count) == [1] && buffer.sequence == 65_537)

        // Far beyond the limit the count is exact too: 70,000 went with a write, 70,000 came while it ran.
        var wide = ImpulseBuffer(peerID: id)
        for _ in 0..<70_000 { wide.record(.inboundRequest(.tool), uptimeNS: 1) }
        let first = wide.snapshot()
        for _ in 0..<70_000 { wide.record(.inboundRequest(.tool), uptimeNS: 2) }
        if worked { wide.acknowledge(first) }
        #expect(wide.slots.map(\.count) == [.max], "70,000 or 140,000: more than a count shows")
        let second = wide.snapshot()
        for _ in 0..<3 { wide.record(.inboundRequest(.tool), uptimeNS: 3) }
        wide.acknowledge(second)
        #expect(wide.slots.map(\.count) == [3])
    }

    /// A slot that was given up while a write ran and made again for the same exchange is another slot: the write
    /// carried nothing of it, so nothing of it is taken away, whether the write worked or failed.
    @Test(arguments: [true, false]) func aSlotThatWasMadeAgainKeepsAllOfItsOwn(worked: Bool) {
        let id = UUID()
        var buffer = ImpulseBuffer(peerID: id)
        let ordinary: [Exchange] = ExchangeKind.allCases.map { .inboundRequest($0) } + ExchangeKind.allCases.map { .outboundTelemetry($0) }
        let first = ordinary[0]
        // The slot that will go: the oldest ordinary one, with three exchanges.
        for i in 1...3 { buffer.record(first, uptimeNS: UInt64(i)) }
        for (i, exchange) in ordinary[1..<8].enumerated() { buffer.record(exchange, uptimeNS: UInt64(4 + i)) }
        #expect(buffer.slots.count == ImpulseBuffer.capacity && buffer.slots[0].count == 3)

        // A write starts and carries the three.
        let carried = buffer.snapshot()
        #expect(carried.impulses.first { $0.exchange == first }?.count == 3)
        // While it runs a ninth exchange takes the place of the oldest slot ...
        buffer.record(ordinary[8], uptimeNS: 20)
        #expect(!buffer.slots.contains { $0.exchange == first })
        // ... and the exchange of that slot arrives twice again: it takes the place of the slot that is oldest now.
        buffer.record(first, uptimeNS: 21)
        buffer.record(first, uptimeNS: 22)
        #expect(buffer.slots.count == ImpulseBuffer.capacity)
        #expect(buffer.slots.first { $0.exchange == first }?.count == 2)

        if worked { buffer.acknowledge(carried) }
        let again = buffer.slots.first { $0.exchange == first }
        #expect(again?.count == 2 && again?.sequence == buffer.sequence, "the write carried the slot before it, not this one")
        // A slot the write did carry lost its count only when the write worked: one more exchange then starts at one.
        let kept = ordinary[7]
        buffer.record(kept, uptimeNS: 23)
        #expect(buffer.slots.first { $0.exchange == kept }?.count == (worked ? 1 : 2))

        // The next write carries the two, and then they are with a reader.
        buffer.acknowledge(buffer.snapshot())
        buffer.record(first, uptimeNS: 24)
        #expect(buffer.slots.first { $0.exchange == first }?.count == 1)
    }

    @Test func eightSlotsKeepAFaultAndDropTheOldestOrdinaryExchange() {
        var buffer = ImpulseBuffer(peerID: UUID())
        let ordinary: [Exchange] = ExchangeKind.allCases.map { .inboundRequest($0) } + ExchangeKind.allCases.map { .outboundTelemetry($0) }
        for (i, exchange) in ordinary.prefix(8).enumerated() { buffer.record(exchange, uptimeNS: UInt64(i)) }
        #expect(buffer.slots.count == ImpulseBuffer.capacity && ImpulseBuffer.capacity == 8)
        buffer.record(.degradedFault(.outputFailed), uptimeNS: 9)
        #expect(buffer.slots.count == 8)
        #expect(buffer.slots.contains { $0.exchange == .degradedFault(.outputFailed) })
        #expect(!buffer.slots.contains { $0.exchange == ordinary[0] }, "the oldest ordinary exchange left")
        buffer.record(ordinary[8], uptimeNS: 10)
        buffer.record(ordinary[9], uptimeNS: 11)
        buffer.record(.handshake, uptimeNS: 12)
        #expect(buffer.slots.count == 8)
        #expect(buffer.slots.contains { $0.exchange == .degradedFault(.outputFailed) } && buffer.slots.contains { $0.exchange == .handshake })
        #expect(Set(buffer.slots.map(\.sequence)).count == 8)
    }

    @Test func exchangesHaveOneTagEach() throws {
        var all: [Exchange] = [.handshake, .mutualHealthCheck, .peerDetached]
        all += ExchangeKind.allCases.map { .inboundRequest($0) } + ExchangeKind.allCases.map { .outboundTelemetry($0) }
        all += [CollaborationFault.outputFailed, .registryUnavailable, .clientCheckFailed, .protocolMismatch].map { .degradedFault($0) }
        let data = try JSONEncoder().encode(all)
        #expect(try JSONDecoder().decode([Exchange].self, from: data) == all)
        #expect(Set(all.map(\.tag)).count == all.count)
        #expect(String(decoding: data, as: UTF8.self).contains("\"inbound:ping\""))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Exchange].self, from: Data(#"["inbound:telepathy"]"#.utf8)) }
        #expect(Exchange.degradedFault(.outputFailed).priority > Exchange.handshake.priority)
        #expect(Exchange.peerDetached.priority > Exchange.mutualHealthCheck.priority)
        #expect(Exchange.mutualHealthCheck.priority > Exchange.inboundRequest(.health).priority)
    }

    @Test func tagsOfALaterVersionReadAsUnknown() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode([LinkEvidence].self, from: Data(#"["healthy","degraded:outputFailed","degraded:new","glowing"]"#.utf8))
                == [.healthy, .degraded(.outputFailed), .unknown, .unknown])
        #expect(try decoder.decode([IdentityMatch].self, from: Data(#"["same","different","maybe"]"#.utf8)) == [.same, .different, .unknown])
        #expect(try decoder.decode([RegistrationHint.State].self, from: Data(#"["registered","later"]"#.utf8)) == [.registered, .unknown])
        #expect(IdentityMatch(true) == .same && IdentityMatch(false) == .different && IdentityMatch(nil) == .unknown)
        #expect(IdentityMatch.same.bool == true && IdentityMatch.different.bool == false && IdentityMatch.unknown.bool == nil)
    }
}

struct CollaborationReducerTests {
    @Test func theFirstPassOnlyNotesWhatExists() {
        let id = UUID()
        var reducer = Reducer()
        let handshake = impulse(id, 1, .handshake)
        let first = reducer.reduce(input([.init(presence: presence(id, impulses: [handshake]), proof: .verified)]))
        #expect(first.impulses.isEmpty, "a panel that opens does not replay history")
        #expect(first.peers.map(\.peerID) == [id] && first.activePeerCount == 1 && first.registryAvailable)

        var replaying = Reducer(replaysFirstPass: true)
        #expect(replaying.reduce(input([.init(presence: presence(id, impulses: [handshake]), proof: .verified)])).impulses == [handshake])
    }

    @Test func eachExchangeIsReportedOnceInOrderOfPriority() {
        let id = UUID(), other = UUID()
        var reducer = Reducer()
        _ = reducer.reduce(input([.init(presence: presence(id, impulses: [impulse(id, 1, .handshake)]), proof: .verified)]))
        let request = impulse(id, 2, .inboundRequest(.tool), at: 3 * second, count: 3)
        let answer = impulse(id, 3, .outboundTelemetry(.tool), at: 4 * second)
        let health = impulse(id, 4, .mutualHealthCheck, at: 5 * second)
        let fault = impulse(id, 5, .degradedFault(.registryUnavailable), at: 6 * second)
        let forged = impulse(other, 9, .handshake, at: 6 * second)
        let late = impulse(id, 6, .inboundRequest(.ping), at: 99 * second)
        let record = Reducer.Record(presence: presence(id, impulses: [impulse(id, 1, .handshake), request, answer, health, fault, forged, late]), proof: .verified)
        let next = reducer.reduce(input([record], uptime: 7 * second))
        #expect(next.impulses == [fault, health, answer, request], "no old one, no impulse of another peer, none from the future")
        #expect(next.omittedImpulses == 0)
        #expect(reducer.reduce(input([record], uptime: 8 * second)).impulses.isEmpty, "reported once")
        #expect(reducer.reduce(input([record], uptime: 100 * second)).impulses == [late], "it counts when its time has come")
    }

    /// `healthy` is a live proven server, a handshake that the client confirmed, and an answer that was written after
    /// it a short while ago. Anything less is `unknown`.
    @Test func healthyNeedsProofACompletedHandshakeAndARecentAnswer() {
        let ids = (0..<10).map { _ in UUID() }
        let now = 100 * second
        var faulty = presence(ids[3], pid: 104, connected: 4, reply: 99 * second)
        faulty.evidence = .degraded(.protocolMismatch)
        var claims = presence(ids[9], pid: 110, connected: 10)
        claims.evidence = .healthy
        let old = ActivityStore.Presence(name: "old", pid: 109, client: nil, connectedAt: Date(timeIntervalSince1970: 9), lastSeen: Date(timeIntervalSince1970: 9), startToken: "7")
        var legacy = Reducer.Record(presence: old, proof: .legacy, fileName: "old.json")
        legacy.presence.lastReplyUptimeNS = 99 * second
        let records: [Reducer.Record] = [
            // An answer five seconds ago.
            verified(presence(ids[0], pid: 101, connected: 1, reply: 95 * second)),
            // The last answer is twenty seconds old.
            verified(presence(ids[1], pid: 102, connected: 2, reply: 80 * second)),
            // No confirmed handshake, whatever the record says about answers.
            verified(presence(ids[2], pid: 103, phase: .checking, connected: 3, reply: 99 * second)),
            verified(faulty),
            // The process could not be read.
            .init(presence: presence(ids[4], pid: 105, connected: 5, reply: 99 * second), proof: .unverified, parent: ProcessKey(pid: 1, startToken: "1")),
            // The handshake alone.
            verified(presence(ids[5], pid: 106, connected: 6, impulses: [impulse(ids[5], 1, .handshake, at: 99 * second)])),
            // Requests that arrived, a ping among them, and no answer written yet: the output is blocked.
            verified(presence(ids[6], pid: 107, connected: 7, impulses: [impulse(ids[6], 1, .inboundRequest(.ping), at: 99 * second),
                                                                        impulse(ids[6], 2, .inboundRequest(.tool), at: 99 * second)])),
            // An answer from a time that has not come.
            verified(presence(ids[7], pid: 108, connected: 8, reply: 101 * second)),
            legacy,
            // A record that calls itself healthy and names no answer.
            verified(claims),
        ]
        var reducer = Reducer()
        let snapshot = reducer.reduce(input(records, uptime: now))
        #expect(snapshot.peers.map(\.evidence) == [.healthy, .unknown, .unknown, .degraded(.protocolMismatch), .unknown, .unknown, .unknown, .unknown, .unknown, .unknown])
        #expect(snapshot.peers.map(\.phase) == [.connected, .connected, .checking, .connected, .connected, .connected, .connected, .connected,
                                                .observedWithoutReady, .connected])
        #expect(snapshot.peers.map { $0.lastReplyAt != nil } == [true, true, false, true, true, false, false, true, false, false],
                "an answer is shown only for a handshake that the client confirmed")
        // A process that could not be read is neither alive nor a completed link.
        #expect(snapshot.peers[4].server == nil && snapshot.peers[4].parent == nil && !snapshot.peers[4].isActive)
        #expect(snapshot.peers[0].server == ProcessKey(pid: 101, startToken: "7"))
        #expect(snapshot.activePeerCount == 7)
        #expect(snapshot.layout.peers.map(\.verified) == [true, true, true, true, false, true, true, true, true, true])

        // The same link ten seconds after its answer and one nanosecond later.
        let edge = verified(presence(ids[0], pid: 101, connected: 1, reply: 95 * second))
        #expect(reducer.reduce(input([edge], uptime: 105 * second)).peers.first { $0.peerID == ids[0] }?.evidence == .healthy)
        #expect(reducer.reduce(input([edge], uptime: 105 * second + 1)).peers.first { $0.peerID == ids[0] }?.evidence == .unknown,
                "an old answer says nothing about now")
        #expect(Reducer.recentNS == 10 * second)
    }

    @Test func aRecordOfAnOlderBuildIsObservedWithoutReady() {
        let at = Date(timeIntervalSince1970: 50)
        let old = ActivityStore.Presence(name: "old-client", pid: 77, client: nil, connectedAt: at, lastSeen: at, startToken: "9")
        let bare = ActivityStore.Presence(name: "", pid: 78, client: nil, connectedAt: at.addingTimeInterval(1), lastSeen: at)
        var reducer = Reducer()
        let snapshot = reducer.reduce(input([.init(presence: old, proof: .legacy, fileName: "old-client.json"), .init(presence: bare, proof: .legacy)]))
        #expect(snapshot.peers.map(\.phase) == [.observedWithoutReady, .observedWithoutReady])
        #expect(snapshot.peers.map(\.clientName) == ["old-client", "unknown"])
        #expect(snapshot.peers.map(\.protocolVersion) == ["unknown", "unknown"])
        #expect(snapshot.peers[0].peerID == Reducer.legacyPeerID(pid: 77, startToken: "9", key: "old-client.json"))
        #expect(snapshot.peers[1].peerID == Reducer.legacyPeerID(pid: 78, startToken: nil, key: ""), "without a file, the name inside")
        #expect(snapshot.peers[0].server == ProcessKey(pid: 77, startToken: "9") && snapshot.peers[1].server == nil)
        #expect(snapshot.activePeerCount == 0, "never a completed handshake")
        #expect(Reducer.legacyPeerID(pid: 77, startToken: "9", key: "a") != Reducer.legacyPeerID(pid: 77, startToken: "10", key: "a"))
        #expect(Reducer.legacyPeerID(pid: 77, startToken: nil, key: "a") != Reducer.legacyPeerID(pid: 78, startToken: nil, key: "a"))
    }

    /// Two records of an older build that name one process are two sessions, here as in a list of agents. Each has an
    /// id that depends on nothing but the record, so every reader and every pass gives the same one.
    @Test func recordsOfAnOlderBuildWithOneProcessStayApartWithStableIds() {
        let at = Date(timeIntervalSince1970: 50)
        let one = Reducer.Record(presence: .init(name: "review", pid: 77, client: nil, connectedAt: at, lastSeen: at, startToken: "9"),
                                 proof: .legacy, fileName: "review.json")
        let two = Reducer.Record(presence: .init(name: "build", pid: 77, client: nil, connectedAt: at.addingTimeInterval(1), lastSeen: at, startToken: "9"),
                                 proof: .legacy, fileName: "build.json")
        // The same label inside, under another file.
        let alias = Reducer.Record(presence: one.presence, proof: .legacy, fileName: "review-2.json")
        var reducer = Reducer(), other = Reducer()
        let snapshot = reducer.reduce(input([one, two, alias]))
        #expect(snapshot.peers.count == 3 && Set(snapshot.peers.map(\.peerID)).count == 3)
        #expect(Set(snapshot.peers.map(\.peerID)) == Set(["review.json", "build.json", "review-2.json"].map { Reducer.legacyPeerID(pid: 77, startToken: "9", key: $0) }))
        #expect(other.reduce(input([alias, two, one], uptime: 9 * second)).peers.map(\.peerID) == snapshot.peers.map(\.peerID), "another reader, another order")
        #expect(reducer.reduce(input([one, two, alias], uptime: 3 * second)).impulses.isEmpty, "nobody detached and came back")
        #expect(Reducer.peerID(of: one) == Reducer.legacyPeerID(pid: 77, startToken: "9", key: "review.json"))
        // Such an id is of UUID version 8, which no launch draws.
        let id = Reducer.peerID(of: one)
        #expect(id.uuid.6 >> 4 == 8 && id.uuid.8 >> 6 == 2)
        // One file read twice in a pass is one row.
        #expect(reducer.reduce(input([one, one], uptime: 4 * second)).peers.filter { $0.phase != .disconnected }.count == 1)
    }

    @Test func clientLabelsArePrintableShortAndNeverEmpty() {
        #expect(Reducer.label(nil) == "unknown" && Reducer.label(" \n\t ") == "unknown")
        #expect(Reducer.label("a\u{1B}[31mb\u{0}c") == "a[31mbc")
        #expect(Reducer.label(String(repeating: "가", count: 200)).count == 64)
        let id = UUID()
        var p = presence(id, name: "\u{7}")
        p.client = nil
        p.clientVersion = "1.2\u{0}.3"
        var reducer = Reducer()
        let link = reducer.reduce(input([.init(presence: p, proof: .verified)])).peers[0]
        #expect(link.clientName == "unknown" && link.clientVersion == "1.2.3")
    }

    @Test func aNewBootForgetsSequencesAndDetachesNobody() {
        let id = UUID(), later = UUID()
        var reducer = Reducer()
        _ = reducer.reduce(input([.init(presence: presence(id, impulses: [impulse(id, 5, .handshake)]), proof: .verified)]))
        let first = reducer.reduce(input([.init(presence: presence(later, boot: "boot-2", impulses: [impulse(later, 1, .handshake)]), proof: .verified)],
                                         boot: "boot-2", uptime: second))
        #expect(first.bootID == "boot-2" && first.impulses.isEmpty && first.peers.map(\.peerID) == [later])
        #expect(!first.peers.contains { $0.phase == .disconnected }, "a peer of the boot before does not detach")
        let low = impulse(later, 2, .inboundRequest(.tool))
        let next = reducer.reduce(input([.init(presence: presence(later, boot: "boot-2", impulses: [impulse(later, 1, .handshake), low]), proof: .verified)],
                                        boot: "boot-2"))
        #expect(next.impulses == [low], "a sequence below the mark of the boot before counts again")
        // A record that still names the boot before proves nothing in this one.
        let stale = reducer.reduce(input([.init(presence: presence(id, boot: "boot"), proof: .verified)], boot: "boot-2"))
        #expect(!stale.peers.contains { $0.peerID == id })
        // The same peer id in the new boot starts below the mark it had in the boot before, and counts.
        let again = impulse(id, 2, .inboundRequest(.ping))
        let reused = reducer.reduce(input([.init(presence: presence(id, boot: "boot-2", impulses: [again]), proof: .verified)], boot: "boot-2", uptime: 3 * second))
        #expect(reused.impulses.contains(again) && reused.peers.contains { $0.peerID == id && $0.phase == .connected })
    }

    /// A boot that could not be read is no new boot: nothing is forgotten, nobody detaches, nothing is reported, and
    /// nothing of this pass is used up.
    @Test func aBootThatCannotBeReadChangesNothing() {
        let id = UUID()
        var reducer = Reducer()
        let handshake = impulse(id, 5, .handshake), request = impulse(id, 6, .inboundRequest(.tool))
        let known = reducer.reduce(input([verified(presence(id, impulses: [handshake]))]))
        let busy = verified(presence(id, impulses: [handshake, request]))

        let blind = reducer.reduce(input([busy], boot: ""))
        #expect(blind.bootID == "boot" && blind.peers == known.peers && blind.activePeerCount == 1 && blind.impulses.isEmpty)
        #expect(!blind.scanComplete && blind.registryAvailable)
        // An empty registry in such a pass proves no absence either, and a read that failed says so.
        let empty = reducer.reduce(input([], boot: ""))
        #expect(empty.peers == known.peers && empty.impulses.isEmpty && empty.activePeerCount == 1)
        #expect(!reducer.reduce(input(nil, boot: "")).registryAvailable)
        // A record of another boot in such a pass resets nothing.
        let foreign = reducer.reduce(input([verified(presence(UUID(), boot: "boot-9"))], boot: ""))
        #expect(foreign.peers == known.peers && foreign.bootID == "boot")

        // The boot is known again and is the same: the marks stood, so the handshake is not replayed and the request
        // counts once.
        let back = reducer.reduce(input([busy], uptime: 3 * second))
        #expect(back.impulses == [request] && back.scanComplete && back.peers.map(\.peerID) == [id])

        // A reducer that never knew a boot learns nothing from such a pass, and its first real pass is its first.
        var fresh = Reducer()
        let nothing = fresh.reduce(input([busy], boot: ""))
        #expect(nothing.peers.isEmpty && nothing.bootID.isEmpty && !nothing.scanComplete && nothing.impulses.isEmpty)
        let first = fresh.reduce(input([busy]))
        #expect(first.peers.map(\.peerID) == [id] && first.impulses.isEmpty && first.bootID == "boot" && first.scanComplete)
    }

    /// A pass that did not cover the whole registry proves no absence: a peer it did not see stays as it was last
    /// known, keeps its mark, and is not reported a second time when it shows again.
    @Test func anIncompletePassDetachesNobodyAndReplaysNothing() {
        let seen = UUID(), hidden = UUID(), ended = UUID()
        var reducer = Reducer()
        let a = verified(presence(seen, pid: 101, connected: 1, impulses: [impulse(seen, 3, .handshake)]))
        let b = verified(presence(hidden, pid: 102, connected: 2, impulses: [impulse(hidden, 7, .handshake)]))
        let c = verified(presence(ended, pid: 103, connected: 3))
        let whole = reducer.reduce(input([a, b, c]))
        #expect(whole.scanComplete && whole.peers.map(\.peerID) == [seen, hidden, ended])

        // The pass could not read the record of `hidden`. It read the one of `ended` and proved that process dead.
        let partial = ScanCoverage(complete: false, omitted: 0, unreadableCount: 1)
        var gone = c
        gone.proof = .dead
        let short = reducer.reduce(input([a, gone], uptime: 3 * second, coverage: partial))
        #expect(short.peers.map(\.peerID) == [seen, ended, hidden], "a row that the pass did not read comes behind the ones it read")
        #expect(short.peers.map(\.phase) == [.connected, .disconnected, .connected], "only what the pass proved")
        #expect(short.impulses == [impulse(ended, 1, .peerDetached, at: 3 * second)])
        #expect(!short.scanComplete && short.registryAvailable && short.activePeerCount == 2)
        #expect(short.layout != whole.layout)

        for pass in 0..<5 {
            let again = reducer.reduce(input([a], uptime: UInt64(4 + pass) * second, coverage: ScanCoverage(complete: false, omitted: 3)))
            #expect(again.peers.map(\.peerID) == [seen, hidden] && again.impulses.isEmpty && again.activePeerCount == 2 && !again.scanComplete)
        }

        // It shows again, with what it reported before and one new exchange.
        let request = impulse(hidden, 8, .inboundRequest(.tool), at: 9 * second)
        let busy = verified(presence(hidden, pid: 102, connected: 2, impulses: [impulse(hidden, 7, .handshake), request]))
        let back = reducer.reduce(input([a, busy], uptime: 10 * second))
        #expect(back.impulses == [request] && back.scanComplete)
        // Only a pass that covered everything proves that it left.
        let left = reducer.reduce(input([a], uptime: 11 * second))
        #expect(left.impulses == [impulse(hidden, 9, .peerDetached, at: 11 * second)])
        #expect(left.peers.map(\.phase) == [.connected, .disconnected])
    }

    /// A peer that a scan proved dead detaches in that pass, also when the pass covered a part of the registry only
    /// and gave no row for it.
    @Test func aPeerThatIsProvenDeadDetachesInAnIncompletePass() {
        let stays = UUID(), dead = UUID(), hidden = UUID()
        var reducer = Reducer()
        let a = verified(presence(stays, pid: 101, connected: 1))
        let b = verified(presence(dead, pid: 102, connected: 2, impulses: [impulse(dead, 4, .handshake)]))
        let c = verified(presence(hidden, pid: 103, connected: 3))
        _ = reducer.reduce(input([a, b, c]))

        let partial = ScanCoverage(complete: false, omitted: 0, unreadableCount: 1)
        let pass = reducer.reduce(Reducer.Input(bootID: "boot", uptimeNS: 3 * second, records: [a], coverage: partial, endedPeerIDs: [dead, UUID()]))
        #expect(pass.impulses == [impulse(dead, 5, .peerDetached, at: 3 * second)], "an id that was never live detaches nothing")
        #expect(pass.peers.map(\.peerID) == [stays, dead, hidden] && pass.peers.map(\.phase) == [.connected, .disconnected, .connected])
        #expect(pass.activePeerCount == 2 && !pass.scanComplete && reducer.retained.peers == 2)
        // Once: the next pass names it again and nothing happens, and its row is gone.
        let next = reducer.reduce(Reducer.Input(bootID: "boot", uptimeNS: 4 * second, records: [a], coverage: partial, endedPeerIDs: [dead]))
        #expect(next.impulses.isEmpty && next.peers.map(\.peerID) == [stays, hidden])
        // A row that the scan still gives for a process it proved dead does not bring the peer back.
        let both = reducer.reduce(Reducer.Input(bootID: "boot", uptimeNS: 5 * second, records: [a, c], coverage: partial, endedPeerIDs: [hidden]))
        #expect(both.impulses == [impulse(hidden, 1, .peerDetached, at: 5 * second)] && both.activePeerCount == 1)
        #expect(reducer.retained.peers == 1 && reducer.retained.marks == 0)
        // A pass that does not know its boot judges no process: what it names as ended stays.
        let blind = reducer.reduce(Reducer.Input(bootID: "", uptimeNS: 6 * second, records: [], coverage: partial, endedPeerIDs: [stays]))
        #expect(blind.impulses.isEmpty && blind.peers.map(\.peerID) == [stays] && blind.peers[0].phase == .connected)
    }

    /// A peer that passes do not read is not healthy for ever: its last answer ages by the clock of the passes, and
    /// after `recentNS` without a proof its row names no process and counts as no active link.
    @Test func aPeerThatPassesDoNotReadAgesAndLosesItsProof() {
        let seen = UUID(), hidden = UUID()
        var reducer = Reducer()
        let a = verified(presence(seen, pid: 101, connected: 1, reply: 2 * second))
        let b = verified(presence(hidden, pid: 102, connected: 2, impulses: [impulse(hidden, 7, .handshake)], reply: 2 * second))
        let whole = reducer.reduce(input([a, b], uptime: 3 * second))
        #expect(whole.peers.map(\.evidence) == [.healthy, .healthy] && whole.activePeerCount == 2)

        let partial = ScanCoverage(complete: false, omitted: 0, unreadableCount: 1)
        func pass(_ at: UInt64, read: Bool = true) -> CollaborationSnapshot {
            // `seen` answers again and again, `hidden` is not read.
            var fresh = a
            fresh.presence.lastReplyUptimeNS = at * second
            return reducer.reduce(input(read ? [fresh] : nil, uptime: at * second, coverage: partial))
        }
        // Its answer is 10 s old: still recent.
        let recent = pass(12)
        #expect(recent.peers.map(\.peerID) == [seen, hidden] && recent.peers.map(\.evidence) == [.healthy, .healthy])
        #expect(recent.peers[1].server == ProcessKey(pid: 102, startToken: "7") && recent.activePeerCount == 2)
        // One nanosecond more than 10 s since its answer.
        let aged = reducer.reduce(input([a], uptime: 12 * second + 1, coverage: partial))
        #expect(aged.peers.map(\.evidence) == [.unknown, .unknown], "neither has an answer of the last 10 s")
        #expect(aged.peers[1].phase == .connected && aged.peers[1].server != nil && aged.activePeerCount == 2, "read 9 s ago: the proof holds")
        // More than 10 s since the pass that read its record: nothing proves its process now.
        let unproven = pass(14)
        #expect(unproven.peers.map(\.evidence) == [.healthy, .unknown] && unproven.peers[1].server == nil && unproven.peers[1].parent == nil)
        #expect(unproven.activePeerCount == 1 && unproven.layout != recent.layout && unproven.impulses.isEmpty)
        // It stays so however many passes follow, and a read that failed or an unknown boot ages it the same way.
        for at in 15..<40 { #expect(pass(UInt64(at)).peers.map(\.evidence) == [.healthy, .unknown]) }
        let failed = pass(41, read: false)
        #expect(!failed.registryAvailable && failed.peers.map(\.peerID) == [seen, hidden] && failed.peers.map(\.evidence) == [.healthy, .unknown])
        #expect(failed.peers[0].server != nil && failed.peers[1].server == nil && failed.activePeerCount == 1)
        let late = pass(60, read: false)
        #expect(late.peers.map(\.evidence) == [.unknown, .unknown] && late.activePeerCount == 0, "a registry that stays unreadable proves nobody")
        #expect(late.impulses.isEmpty && reducer.retained.peers == 2 && reducer.retained.marks == 1)

        // It shows again with what it reported before: nothing is replayed, and its row is proven again.
        let back = reducer.reduce(input([a, b], uptime: 61 * second))
        #expect(back.impulses.isEmpty && back.scanComplete && back.activePeerCount == 2 && back.peers[1].server != nil)
    }

    /// With a process check a peer that an incomplete pass did not read is settled at once: it detaches when its
    /// process ended and keeps its proof while it runs.
    @Test func aProcessCheckSettlesAPeerThatAPassDidNotRead() {
        let seen = UUID(), running = UUID(), ended = UUID(), unproven = UUID()
        var reducer = Reducer()
        let a = verified(presence(seen, pid: 101, connected: 1))
        let b = verified(presence(running, pid: 102, token: "22", connected: 2, reply: 2 * second))
        let c = verified(presence(ended, pid: 103, token: "33", connected: 3, impulses: [impulse(ended, 2, .handshake)]))
        // A record whose process could not be read has no process to check.
        let d = Reducer.Record(presence: presence(unproven, pid: 104, token: "44", connected: 4), proof: .unverified)
        _ = reducer.reduce(input([a, b, c, d], uptime: 3 * second))

        let partial = ScanCoverage(complete: false, omitted: 2, unreadableCount: 0)
        var asked: [ProcessKey] = []
        let pass = reducer.reduce(input([a], uptime: 4 * second, coverage: partial)) { key in
            asked.append(key)
            return key.pid == 103 ? .dead : .matched
        }
        #expect(Set(asked) == [ProcessKey(pid: 102, startToken: "22"), ProcessKey(pid: 103, startToken: "33")])
        #expect(pass.impulses == [impulse(ended, 3, .peerDetached, at: 4 * second)])
        #expect(pass.peers.map(\.peerID) == [seen, ended, running, unproven])
        #expect(pass.peers.map(\.phase) == [.connected, .disconnected, .connected, .connected] && pass.activePeerCount == 2)

        // While its process runs its row keeps the process, long after the last pass that read its record. Its last
        // answer ages all the same.
        asked = []
        let later = reducer.reduce(input([a], uptime: 60 * second, coverage: partial)) { asked.append($0); return .matched }
        #expect(asked == [ProcessKey(pid: 102, startToken: "22")])
        #expect(later.peers.map(\.peerID) == [seen, running, unproven] && later.impulses.isEmpty)
        #expect(later.peers[1].server == ProcessKey(pid: 102, startToken: "22") && later.peers[1].evidence == .unknown && later.activePeerCount == 2)
        // A read that failed still lets a process that ended detach.
        asked = []
        let failed = reducer.reduce(input(nil, uptime: 61 * second)) { asked.append($0); return $0.pid == 102 ? .dead : .matched }
        #expect(Set(asked) == [ProcessKey(pid: 101, startToken: "7"), ProcessKey(pid: 102, startToken: "22")])
        #expect(failed.impulses == [impulse(running, 1, .peerDetached, at: 61 * second)] && !failed.registryAvailable)
        #expect(failed.peers.map(\.peerID) == [running, seen, unproven] && failed.activePeerCount == 1)
        // A pass that does not know its boot and one that covered everything ask nothing.
        var other = Reducer()
        _ = other.reduce(input([a, b], uptime: 3 * second))
        asked = []
        let blind = other.reduce(input([a], boot: "", uptime: 4 * second)) { asked.append($0); return .dead }
        let whole = other.reduce(input([a], uptime: 5 * second)) { asked.append($0); return .matched }
        #expect(asked.isEmpty && blind.impulses.isEmpty && whole.impulses.map(\.exchange) == [.peerDetached])
    }

    private static let server = ProcessKey(pid: 102, startToken: "22"), parent = ProcessKey(pid: 50, startToken: "5")
    private static let unread = ScanCoverage(complete: false, omitted: 0, unreadableCount: 1)

    /// One verified, connected peer with a parent, read at 1 s. It reported a handshake with the sequence 7 and
    /// answered at 1 s.
    private static func held(_ id: UUID) -> (reducer: Reducer, record: Reducer.Record) {
        var record = verified(presence(id, pid: server.pid, token: server.startToken, connected: 1,
                                       impulses: [impulse(id, 7, .handshake)], reply: second))
        record.parent = parent
        var reducer = Reducer()
        let first = reducer.reduce(input([record], uptime: second))
        #expect(first.activePeerCount == 1 && first.peers.map(\.server) == [server] && first.peers.map(\.parent) == [parent])
        #expect(first.peers.map(\.evidence) == [.healthy] && first.impulses.isEmpty && first.scanComplete)
        return (reducer, record)
    }

    /// A look that proves nothing about the server renews no proof. `observation` is what the kernel gives for it
    /// from 2 s on, behind the probe that a reader uses.
    private func aServerThatALookDoesNotProve(_ observation: Proc.Observation) {
        let id = UUID(), server = Self.server, parent = Self.parent
        let held = Self.held(id), record = held.record
        var reducer = held.reducer
        // The parent can be read and runs: that alone proves nothing about a server that cannot be told.
        let table = probe([server.pid: observation, parent.pid: running(5)])
        #expect(table.check(server) == .unknown && table.check(parent) == .matched)

        var asked: [ProcessKey] = []
        func pass(_ uptime: UInt64) -> CollaborationSnapshot {
            reducer.reduce(input([], uptime: uptime, coverage: Self.unread)) { key in
                asked.append(key)
                return table.check(key)
            }
        }
        // 10 s after the pass that read its record: that proof still holds.
        let soon = pass(11 * second)
        #expect(soon.activePeerCount == 1 && soon.peers.map(\.server) == [server] && soon.peers.map(\.parent) == [parent])
        #expect(soon.peers.map(\.evidence) == [.healthy] && soon.impulses.isEmpty && !soon.scanComplete)
        // One nanosecond more, and every pass after that: the looks renewed nothing.
        for uptime in [11 * second + 1, 30 * second, 60 * second] {
            let late = pass(uptime)
            #expect(late.activePeerCount == 0 && late.peers.map(\.peerID) == [id], "\(uptime)")
            #expect(late.peers.map(\.server) == [nil] && late.peers.map(\.parent) == [nil], "\(uptime)")
            #expect(late.peers.map(\.evidence) == [.unknown] && late.peers.map(\.phase) == [.connected], "\(uptime)")
            #expect(late.impulses.isEmpty && reducer.retained.peers == 1 && reducer.retained.marks == 1, "nobody detached: \(uptime)")
        }
        #expect(asked == Array(repeating: server, count: 4), "the parent of a server that is not proven is not looked at")

        // It keeps its mark. Its record shows again with what it reported before: nothing is replayed.
        var shown = reducer
        let back = shown.reduce(input([record], uptime: 61 * second), revalidate: table.check)
        #expect(back.impulses.isEmpty && back.scanComplete && back.activePeerCount == 1)
        #expect(back.peers.map(\.server) == [server] && back.peers.map(\.parent) == [parent])
        // A look that matches proves it again, without its record.
        var matched = reducer
        let again = matched.reduce(input([], uptime: 61 * second, coverage: Self.unread),
                                   revalidate: probe([server.pid: running(22), parent.pid: running(5)]).check)
        #expect(again.activePeerCount == 1 && again.peers.map(\.server) == [server] && again.peers.map(\.parent) == [parent])
        #expect(again.peers.map(\.evidence) == [.unknown] && again.impulses.isEmpty, "its last answer is 60 s old")
        // And when its process is proven to have ended it detaches, one above what it reported last.
        var ended = reducer
        let left = ended.reduce(input([], uptime: 61 * second, coverage: Self.unread), revalidate: probe([parent.pid: running(5)]).check)
        #expect(left.impulses == [impulse(id, 8, .peerDetached, at: 61 * second)] && left.activePeerCount == 0)
        #expect(left.peers.map(\.phase) == [.disconnected] && ended.retained.peers == 0 && ended.retained.marks == 0)
        #expect(left.peers.map(\.server) == [nil] && left.peers.map(\.parent) == [nil] && left.layout.peers.map(\.verified) == [false])
    }

    /// The kernel refuses the read of a server that was verified (`EPERM`): neither alive nor gone. More than 10 s
    /// after its last proof its row names no process and counts as no active link. Nobody detached.
    @Test func aServerThatCanNoLongerBeReadLosesItsProof() { aServerThatALookDoesNotProve(.denied) }

    /// The same when the kernel gives the process and not its start time: its Start Token cannot be compared.
    @Test func aServerWhoseStartTimeCannotBeReadLosesItsProof() { aServerThatALookDoesNotProve(running(nil)) }

    /// Without a process check both proofs age the same way: the row loses its server and its parent together.
    @Test func withoutAProcessCheckTheServerAndTheParentAgeTogether() {
        let id = UUID()
        let held = Self.held(id), record = held.record
        var reducer = held.reducer
        let soon = reducer.reduce(input([], uptime: 11 * second, coverage: Self.unread))
        #expect(soon.activePeerCount == 1 && soon.peers.map(\.server) == [Self.server] && soon.peers.map(\.parent) == [Self.parent])
        let late = reducer.reduce(input([], uptime: 60 * second, coverage: Self.unread))
        #expect(late.activePeerCount == 0 && late.peers.map(\.server) == [nil] && late.peers.map(\.parent) == [nil])
        #expect(late.peers.map(\.evidence) == [.unknown] && late.impulses.isEmpty && reducer.retained.marks == 1)
        let back = reducer.reduce(input([record], uptime: 61 * second))
        #expect(back.impulses.isEmpty && back.activePeerCount == 1 && back.peers.map(\.parent) == [Self.parent])
    }

    /// The server runs and its parent ended: the row loses the parent in that pass, long before any proof is old,
    /// and the link stays active and proven.
    @Test func aParentThatEndedLeavesTheRowOfAServerThatRuns() {
        let server = Self.server, parent = Self.parent
        // Gone, a zombie, the pid in the hands of another user, the pid in the hands of another process.
        let endings: [Proc.Observation?] = [nil, .zombie, .running(start: 5, uid: geteuid() &+ 1), running(6)]
        for ending in endings {
            let id = UUID()
            let held = Self.held(id), record = held.record
            var reducer = held.reducer
            var processes: [Int32: Proc.Observation] = [server.pid: running(22)]
            processes[parent.pid] = ending
            let table = probe(processes)
            #expect(table.check(server) == .matched && table.check(parent) == .dead, "\(String(describing: ending))")

            var asked: [ProcessKey] = []
            func pass(_ uptime: UInt64) -> CollaborationSnapshot {
                reducer.reduce(input([], uptime: uptime, coverage: Self.unread)) { key in
                    asked.append(key)
                    return table.check(key)
                }
            }
            let first = pass(2 * second)
            #expect(first.activePeerCount == 1 && first.peers.map(\.server) == [server] && first.peers.map(\.parent) == [nil])
            #expect(first.peers.map(\.evidence) == [.healthy] && first.impulses.isEmpty, "the server answered 1 s ago and runs")
            #expect(asked == [server, parent])
            // Far past 10 s the server is still proven by every look, and a parent that ended is not asked for again.
            let late = pass(60 * second)
            #expect(late.activePeerCount == 1 && late.peers.map(\.server) == [server] && late.peers.map(\.parent) == [nil])
            #expect(late.peers.map(\.evidence) == [.unknown] && late.peers.map(\.phase) == [.connected] && late.impulses.isEmpty)
            #expect(asked == [server, parent, server] && reducer.retained.peers == 1 && reducer.retained.marks == 1)
            // A reader that reads the record again and proves a parent names it again. Nothing is replayed.
            let back = reducer.reduce(input([record], uptime: 61 * second), revalidate: table.check)
            #expect(back.impulses.isEmpty && back.peers.map(\.parent) == [parent] && back.activePeerCount == 1)
        }
    }

    /// The server runs and its parent cannot be told: the proof of the parent ages on its own. More than 10 s after
    /// it was last proven the row names the server alone, and the link stays active.
    @Test func aParentThatALookDoesNotProveExpiresOnItsOwn() {
        let server = Self.server, parent = Self.parent
        for observation in [Proc.Observation.denied, running(nil)] {
            let id = UUID()
            var (reducer, _) = Self.held(id)
            let table = probe([server.pid: running(22), parent.pid: observation])
            #expect(table.check(server) == .matched && table.check(parent) == .unknown, "\(observation)")
            func pass(_ uptime: UInt64, _ table: ProcessProbe) -> CollaborationSnapshot {
                reducer.reduce(input([], uptime: uptime, coverage: Self.unread), revalidate: table.check)
            }
            let soon = pass(11 * second, table)
            #expect(soon.activePeerCount == 1 && soon.peers.map(\.server) == [server] && soon.peers.map(\.parent) == [parent], "proved 10 s ago")
            for uptime in [11 * second + 1, 30 * second, 60 * second] {
                let late = pass(uptime, table)
                #expect(late.activePeerCount == 1 && late.peers.map(\.server) == [server], "the server matched in this pass: \(uptime)")
                #expect(late.peers.map(\.parent) == [nil] && late.peers.map(\.phase) == [.connected] && late.impulses.isEmpty, "\(uptime)")
            }
            #expect(reducer.retained.peers == 1 && reducer.retained.marks == 1)
            // The parent was never proven to have ended: a look that matches names it again.
            let readable = pass(61 * second, probe([server.pid: running(22), parent.pid: running(5)]))
            #expect(readable.peers.map(\.parent) == [parent] && readable.activePeerCount == 1 && readable.impulses.isEmpty)
            // And it ages again, by itself, from that proof on.
            #expect(pass(71 * second, table).peers.map(\.parent) == [parent])
            #expect(pass(71 * second + 1, table).peers.map(\.parent) == [nil])
        }
    }

    /// The work of a pass has a limit with parents too: one look at the server of each kept peer and, beside it, one
    /// at its parent.
    @Test func aPassLooksAtEachKeptServerAndItsParentOnce() {
        var reducer = Reducer()
        let records = (0..<(Reducer.maxRetainedPeers + 2)).map { i -> Reducer.Record in
            var record = verified(presence(UUID(), pid: Int32(1000 + i), token: "9", connected: TimeInterval(i)))
            record.parent = ProcessKey(pid: Int32(5000 + i), startToken: "5")
            return record
        }
        _ = reducer.reduce(input(records, uptime: second))
        var servers: [Int32] = [], parents: [Int32] = []
        let pass = reducer.reduce(input([], uptime: 2 * second, coverage: Self.unread)) { key in
            if key.pid < 5000 { servers.append(key.pid) } else { parents.append(key.pid) }
            return .matched
        }
        #expect(servers.count == Reducer.maxRetainedPeers && Set(servers).count == servers.count)
        #expect(parents == servers.map { $0 + 4000 }, "each parent right after its server")
        #expect(pass.activePeerCount == Reducer.maxRetainedPeers && reducer.retained.peers == Reducer.maxRetainedPeers)
        #expect(pass.omittedPeers == Reducer.maxRetainedPeers - Reducer.defaultPeerLimit + 2 && pass.impulses.isEmpty)
    }

    /// Passes that never cover the registry do not make the reducer grow: it keeps a fixed number of peers it did not
    /// read, gives up the ones read longest ago without a detach, and says how many.
    @Test func recurringPartialPassesKeepABoundedState() {
        var reducer = Reducer()
        let partial = ScanCoverage(complete: false, omitted: 0, unreadableCount: 1)
        let stays = UUID()
        let a = verified(presence(stays, pid: 50, connected: 0, impulses: [impulse(stays, 1, .handshake)]))
        var given = 0, checks = 0
        for round in 0..<200 {
            // Every pass reads four peers that no pass reads again.
            let wave = (0..<4).map { i -> Reducer.Record in
                let id = UUID()
                return verified(presence(id, pid: Int32(1000 + round * 4 + i), token: "\(round)", connected: TimeInterval(1 + round),
                                         impulses: [impulse(id, 1, .handshake, at: second)]))
            }
            let now = UInt64(2 + round) * second
            // Every second pass has a process check, and every process still runs.
            let pass = input([a] + wave, uptime: now, coverage: partial)
            let snapshot = round % 2 == 0 ? reducer.reduce(pass) : reducer.reduce(pass, revalidate: { _ in checks += 1; return .matched })
            given += snapshot.omittedPeers - max(0, min(1 + 4 + Reducer.maxRetainedPeers, 1 + 4 * (round + 1)) - Reducer.defaultPeerLimit)
            #expect(reducer.retained.peers <= 1 + 4 + Reducer.maxRetainedPeers && reducer.retained.marks <= reducer.retained.peers)
            #expect(!snapshot.impulses.contains { $0.exchange == .peerDetached }, "nobody is known to have left")
            #expect(snapshot.peers.first?.peerID == stays && snapshot.peers.count == min(Reducer.defaultPeerLimit, 5 + 4 * round))
        }
        #expect(reducer.retained.peers == 1 + 4 + Reducer.maxRetainedPeers)
        #expect(given == 200 * 4 - 4 - Reducer.maxRetainedPeers, "every peer that was given up was counted once")
        #expect(checks <= 100 * Reducer.maxRetainedPeers && checks > 0)

        // A pass that covers the registry settles it: every peer that is kept and absent detaches, once.
        let whole = reducer.reduce(input([a], uptime: 300 * second))
        #expect(whole.impulses.count + whole.omittedImpulses == 4 + Reducer.maxRetainedPeers && whole.scanComplete)
        #expect(whole.impulses.allSatisfy { $0.exchange == .peerDetached })
        #expect(reducer.retained.peers == 1 && reducer.retained.marks == 1)
        let after = reducer.reduce(input([a], uptime: 301 * second))
        #expect(after.impulses.isEmpty && after.peers.map(\.peerID) == [stays] && after.omittedPeers == 0)
    }

    /// An exchange counts once. One with a time that cannot be right is not accepted, and it does not move the mark
    /// that later ones are held against.
    @Test func anExchangeCountsOnceAndOnlyWithAValidTime() {
        let id = UUID()
        var reducer = Reducer(replaysFirstPass: true)
        let first = impulse(id, 3, .inboundRequest(.tool), at: 5 * second)
        // The same sequence a second time, as a damaged record has it.
        let twin = impulse(id, 3, .outboundTelemetry(.tool), at: 6 * second)
        // A high sequence from a time that has not come.
        let future = impulse(id, 90, .degradedFault(.outputFailed), at: 500 * second)
        // A later sequence from before the exchange that was accepted last.
        let early = impulse(id, 4, .inboundRequest(.ping), at: 2 * second)
        let pass = reducer.reduce(input([verified(presence(id, impulses: [future, twin, first, first, early]))], uptime: 10 * second))
        #expect(pass.impulses == [first] && pass.omittedImpulses == 0)

        // The one from the future moved no mark: a valid exchange with a lower sequence still counts.
        let next = impulse(id, 5, .inboundRequest(.ping), at: 11 * second)
        let record = verified(presence(id, impulses: [future, next, first, early]))
        #expect(reducer.reduce(input([record], uptime: 12 * second)).impulses == [next])
        #expect(reducer.reduce(input([record], uptime: 13 * second)).impulses.isEmpty)
        // Its time came: it counts, once.
        #expect(reducer.reduce(input([record], uptime: 600 * second)).impulses == [future])
        #expect(reducer.reduce(input([record], uptime: 601 * second)).impulses.isEmpty)
        // Below the mark now, valid or not.
        let below = impulse(id, 89, .handshake, at: 550 * second)
        #expect(reducer.reduce(input([verified(presence(id, impulses: [below]))], uptime: 602 * second)).impulses.isEmpty)
    }

    /// A list that is too long is cut after it is ordered: what matters most stays, then what belongs to a row that
    /// is shown, then what is newest. What is cut is counted and not reported later.
    @Test func aShortListKeepsWhatMattersMostAndCountsTheRest() {
        let a = UUID(), b = UUID(), c = UUID()
        let aFault = impulse(a, 1, .degradedFault(.outputFailed), at: 1 * second), aIn = impulse(a, 2, .inboundRequest(.tool), at: 2 * second)
        let aOut = impulse(a, 3, .outboundTelemetry(.tool), at: 9 * second)
        let bReady = impulse(b, 1, .handshake, at: 3 * second), bPing = impulse(b, 2, .inboundRequest(.ping), at: 8 * second)
        let cFault = impulse(c, 1, .degradedFault(.registryUnavailable), at: 4 * second), cHealth = impulse(c, 2, .mutualHealthCheck, at: 9 * second)
        let cIn = impulse(c, 3, .inboundRequest(.tool), at: 9 * second)
        // The row of `c` does not fit the list of peers.
        let records = [verified(presence(a, pid: 101, connected: 1, impulses: [aIn, aOut, aFault])),
                       verified(presence(b, pid: 102, connected: 2, impulses: [bPing, bReady])),
                       verified(presence(c, pid: 103, connected: 3, impulses: [cIn, cHealth, cFault]))]
        var reducer = Reducer(peerLimit: 2, impulseLimit: 6, replaysFirstPass: true)
        let snapshot = reducer.reduce(input(records, uptime: 10 * second))
        #expect(snapshot.impulses == [aFault, cFault, bReady, cHealth, aOut, bPing])
        #expect(snapshot.omittedImpulses == 2, "the oldest ordinary exchange of a shown row, and the ordinary one of a row nobody sees")
        let after = reducer.reduce(input(records, uptime: 11 * second))
        #expect(after.impulses.isEmpty && after.omittedImpulses == 0, "what was cut is not reported later")

        // Forty new exchanges and room for thirty-two: every fault stays, and the oldest ordinary ones go.
        var wide = Reducer(replaysFirstPass: true)
        let many = (0..<5).map { index -> Reducer.Record in
            let id = UUID()
            let ordinary = (1...7).map { impulse(id, UInt64($0), .inboundRequest(.tool), at: UInt64($0) * second) }
            return verified(presence(id, pid: Int32(200 + index), connected: TimeInterval(index),
                                     impulses: ordinary + [impulse(id, 8, .degradedFault(.outputFailed), at: 8 * second)]))
        }
        let cut = wide.reduce(input(many, uptime: 10 * second))
        #expect(cut.impulses.count == Reducer.defaultImpulseLimit && cut.omittedImpulses == 8)
        #expect(cut.impulses.prefix(5).allSatisfy { $0.exchange == .degradedFault(.outputFailed) })
        #expect(cut.impulses.count(where: { $0.uptimeNS == 1 * second }) == 0 && cut.impulses.count(where: { $0.uptimeNS == 2 * second }) == 2)
        #expect(cut.impulses.count(where: { $0.uptimeNS >= 3 * second }) == 30)
        #expect(Reducer(impulseLimit: 0).impulseLimit == 0)
    }

    @Test func aQuietPeerKeepsItsLayout() {
        let id = UUID()
        var reducer = Reducer()
        var p = presence(id, impulses: [impulse(id, 1, .handshake)])
        let first = reducer.reduce(input([.init(presence: p, proof: .verified)], uptime: 100 * second))
        p.lastSeenAt = Date(timeIntervalSince1970: 5000)
        p.lastToolCallAt = Date(timeIntervalSince1970: 5000)
        p.impulses = [impulse(id, 1, .handshake), impulse(id, 2, .inboundRequest(.ping), at: 50 * second)]
        let second = reducer.reduce(input([.init(presence: p, proof: .verified)], uptime: 101 * second))
        #expect(first != second && second.impulses.count == 1)
        #expect(first.layout == second.layout, "times and exchanges do not replace a view tree")
        #expect(first.layout.hashValue == second.layout.hashValue)
    }

    @Test func aReadThatFailedDetachesNobody() {
        let id = UUID()
        var reducer = Reducer()
        let record = Reducer.Record(presence: presence(id, impulses: [impulse(id, 1, .handshake)]), proof: .verified)
        let known = reducer.reduce(input([record]))
        let failed = reducer.reduce(input(nil))
        #expect(!failed.registryAvailable && failed.peers == known.peers && failed.activePeerCount == 1 && failed.impulses.isEmpty)
        #expect(reducer.reduce(input(nil)).peers == known.peers)
        let back = reducer.reduce(input([record]))
        #expect(back.registryAvailable && back.impulses.isEmpty && back.peers == known.peers)

        var empty = Reducer()
        let nothing = empty.reduce(input(nil))
        #expect(nothing.peers.isEmpty && !nothing.registryAvailable && nothing.bootID == "boot")
    }

    @Test func aPeerThatLeftDetachesOnceAndItsRowStaysOnePass() {
        let id = UUID(), stays = UUID()
        var reducer = Reducer()
        let other = Reducer.Record(presence: presence(stays, pid: 200, connected: 2000), proof: .verified)
        _ = reducer.reduce(input([.init(presence: presence(id, impulses: [impulse(id, 4, .handshake)]), proof: .verified), other]))
        let left = reducer.reduce(input([other], uptime: 9 * second))
        #expect(left.impulses == [impulse(id, 5, .peerDetached, at: 9 * second)])
        #expect(left.peers.map(\.phase) == [.disconnected, .connected] && left.peers[0].evidence == .unknown)
        #expect(left.activePeerCount == 1)
        let after = reducer.reduce(input([other], uptime: 10 * second))
        #expect(after.impulses.isEmpty && after.peers.map(\.peerID) == [stays])
        // A record that says so itself is not believed: only the reducer derives a detach.
        let forged = Reducer.Record(presence: presence(stays, pid: 200, connected: 2000, impulses: [impulse(stays, 1, .peerDetached)]), proof: .verified)
        #expect(reducer.reduce(input([forged], uptime: 11 * second)).impulses.isEmpty)
    }

    @Test func aRecordThatEndedCountsAsAbsent() {
        let id = UUID()
        var reducer = Reducer()
        _ = reducer.reduce(input([.init(presence: presence(id), proof: .verified)]))
        let gone = reducer.reduce(input([.init(presence: presence(id), proof: .dead)]))
        #expect(gone.impulses.map(\.exchange) == [.peerDetached] && gone.activePeerCount == 0)
    }

    @Test func activePeersAreCountedBeforeTheListIsCut() {
        let records = (0..<5).map { i in
            Reducer.Record(presence: presence(UUID(), pid: Int32(300 + i), connected: TimeInterval(i)), proof: .verified, target: i < 3 ? "claude-code" : nil)
        }
        var reducer = Reducer(peerLimit: 2, impulseLimit: 1)
        let snapshot = reducer.reduce(input(records, registrations: [.init(target: "codex", state: .registered), .init(target: "claude-code", state: .needsUpdate),
                                                                     .init(target: "codex", state: .conflict)]))
        #expect(snapshot.peers.count == 2 && snapshot.omittedPeers == 3 && snapshot.activePeerCount == 5)
        #expect(snapshot.peers.map(\.connectedAt) == [Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1)])
        #expect(snapshot.targets == [TargetLinks(target: "claude-code", registration: .needsUpdate, peerCount: 3, activePeerCount: 3),
                                     TargetLinks(target: "codex", registration: .registered, peerCount: 0, activePeerCount: 0)])
        #expect(snapshot.peers[0].target == "claude-code")
        // Two exchanges, room for one.
        let busy = records.prefix(2).map { r -> Reducer.Record in
            var r = r
            let id = UUID(uuidString: r.presence.peerID!)!
            r.presence.impulses = [impulse(id, 1, .handshake)]
            return r
        }
        // Two handshakes and three peers that left, with room for one.
        let cut = reducer.reduce(input(Array(busy)))
        #expect(cut.impulses.count == 1 && cut.omittedImpulses == 4)
    }

    @Test func aTargetWithoutAHintIsUnknownAndOneIdIsOnePeer() {
        let id = UUID()
        var reducer = Reducer()
        let snapshot = reducer.reduce(input([.init(presence: presence(id, name: "first"), proof: .verified, target: "antigravity"),
                                            .init(presence: presence(id, name: "second"), proof: .verified, target: "codex")]))
        #expect(snapshot.peers.map(\.clientName) == ["first"])
        #expect(snapshot.targets == [TargetLinks(target: "antigravity", registration: .unknown, peerCount: 1, activePeerCount: 1)])
    }

    /// `siblingCLIBuildID` is the build id of the `cydeck` CLI beside the reader, the one id that compares with the
    /// build id of a peer. Without it nothing is compared.
    @Test func theBuildOfTheSiblingCLISettlesAnUnknownBuildMatch() {
        let a = UUID(), b = UUID(), c = UUID()
        var same = presence(a, pid: 1, connected: 1), other = presence(b, pid: 2, connected: 2), known = presence(c, pid: 3, connected: 3)
        same.serverBuildID = "BUILD-1"
        other.serverBuildID = "BUILD-2"
        known.serverBuildID = "BUILD-2"
        known.buildMatch = .same
        known.pathMatch = .different
        var reducer = Reducer()
        let records = [same, other, known].map { Reducer.Record(presence: $0, proof: .verified) }
        #expect(reducer.reduce(input(records, build: "BUILD-1")).peers.map(\.buildMatch) == [.same, .different, .same])
        #expect(reducer.reduce(input(records)).peers.map(\.buildMatch) == [.unknown, .unknown, .same])
        #expect(reducer.reduce(input(records)).peers.map(\.pathMatch) == [.unknown, .unknown, .different])
    }

    @Test func aSnapshotOfAnotherVersionLosesOnlyWhatItCannotRead() throws {
        let id = UUID()
        var reducer = Reducer(replaysFirstPass: true)
        let snapshot = reducer.reduce(input([.init(presence: presence(id, impulses: [impulse(id, 1, .handshake)]), proof: .verified, target: "codex")],
                                            registrations: [.init(target: "codex", state: .registered)]))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        #expect(try decoder.decode(CollaborationSnapshot.self, from: data) == snapshot)

        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var peers = try #require(object["peers"] as? [[String: Any]])
        var strange = peers[0]
        strange["phase"] = "entangled"
        peers.append(strange)
        var newer = peers[0]
        newer["evidence"] = "radiant"
        newer["somethingNew"] = 3
        peers[0] = newer
        object["peers"] = peers
        var impulses = try #require(object["impulses"] as? [[String: Any]])
        var unknown = impulses[0]
        unknown["exchange"] = "inbound:telepathy"
        impulses.append(unknown)
        object["impulses"] = impulses
        object["registryAvailable"] = nil
        object["activePeerCount"] = nil
        object["scanComplete"] = nil
        object["omittedImpulses"] = nil
        let read = try decoder.decode(CollaborationSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(read.peers.count == 1 && read.omittedPeers == 1, "the row it cannot read is counted")
        #expect(read.peers[0].evidence == .unknown && read.peers[0].phase == .connected)
        #expect(read.impulses == snapshot.impulses && read.registryAvailable && read.activePeerCount == 1)
        #expect(read.omittedImpulses == 1 && read.scanComplete, "the exchange it cannot read is counted too")
        #expect(snapshot.omittedImpulses == 0 && snapshot.scanComplete)
        #expect(try decoder.decode(CollaborationSnapshot.self, from: Data("{}".utf8)) == CollaborationSnapshot(bootID: ""))
    }
}
