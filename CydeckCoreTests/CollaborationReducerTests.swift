import Foundation
import Testing
@testable import CydeckCore

private typealias Reducer = CollaborationReducer

private let second: UInt64 = 1_000_000_000

/// A record as a server of this build writes it.
private func presence(_ id: UUID, name: String = "client", pid: Int32 = 100, token: String? = "7", boot: String? = "boot",
                      phase: LinkPhase? = .connected, connected: TimeInterval = 1000,
                      impulses: [CollaborationImpulse] = []) -> ActivityStore.Presence {
    let at = Date(timeIntervalSince1970: connected)
    var p = ActivityStore.Presence(name: name, pid: pid, client: name, connectedAt: at, lastSeen: at, startToken: token)
    p.schema = ActivityStore.Presence.schemaVersion
    p.peerID = id.uuidString
    p.bootID = boot
    p.phase = phase
    p.evidence = .unknown
    p.protocolVersion = "2025-06-18"
    p.impulses = impulses
    return p
}

private func impulse(_ id: UUID, _ sequence: UInt64, _ exchange: Exchange, at uptime: UInt64 = second, count: UInt16 = 1) -> CollaborationImpulse {
    CollaborationImpulse(peerID: id, sequence: sequence, uptimeNS: uptime, exchange: exchange, count: count)
}

private func input(_ records: [Reducer.Record]?, boot: String = "boot", uptime: UInt64 = 2 * second,
                   registrations: [RegistrationHint] = [], build: String? = nil) -> Reducer.Input {
    Reducer.Input(bootID: boot, uptimeNS: uptime, records: records, registrations: registrations, referenceBuildID: build)
}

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
        buffer.markWritten()
        buffer.record(.inboundRequest(.ping), uptimeNS: 2)
        #expect(buffer.slots.map(\.count) == [1], "the exchanges before the write were reported with it")
        buffer.record(.inboundRequest(.ping), uptimeNS: 3)
        #expect(buffer.slots.map(\.count) == [2] && buffer.slots[0].sequence == 70_002)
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
        #expect(next.impulses == [fault, health, request, answer], "no old one, no impulse of another peer, none from the future")
        #expect(reducer.reduce(input([record], uptime: 8 * second)).impulses.isEmpty, "reported once")
    }

    @Test func evidenceNeedsProofACompletedHandshakeAndRecentTraffic() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        var faulty = presence(d, pid: 104, connected: 4)
        faulty.evidence = .degraded(.protocolMismatch)
        let records: [Reducer.Record] = [
            .init(presence: presence(a, pid: 101, connected: 1, impulses: [impulse(a, 1, .inboundRequest(.ping), at: 95 * second)]), proof: .verified),
            .init(presence: presence(b, pid: 102, connected: 2, impulses: [impulse(b, 1, .inboundRequest(.ping), at: 80 * second)]), proof: .verified),
            .init(presence: presence(c, pid: 103, phase: .checking, connected: 3, impulses: [impulse(c, 1, .inboundRequest(.ping), at: 99 * second)]), proof: .verified),
            .init(presence: faulty, proof: .verified),
            .init(presence: presence(e, pid: 105, connected: 5, impulses: [impulse(e, 1, .inboundRequest(.ping), at: 99 * second)]), proof: .unverified,
                  parent: ProcessKey(pid: 1, startToken: "1")),
        ]
        var reducer = Reducer()
        let snapshot = reducer.reduce(input(records, uptime: 100 * second))
        #expect(snapshot.peers.map(\.evidence) == [.healthy, .unknown, .unknown, .degraded(.protocolMismatch), .unknown])
        #expect(snapshot.peers.map(\.phase) == [.connected, .connected, .checking, .connected, .connected])
        // A process that could not be read is neither alive nor a completed link.
        #expect(snapshot.peers[4].server == nil && snapshot.peers[4].parent == nil && !snapshot.peers[4].isActive)
        #expect(snapshot.peers[0].server == ProcessKey(pid: 101, startToken: "7"))
        #expect(snapshot.activePeerCount == 3)
        #expect(snapshot.layout.peers.map(\.verified) == [true, true, true, true, false])
    }

    @Test func aRecordOfAnOlderBuildIsObservedWithoutReady() {
        let at = Date(timeIntervalSince1970: 50)
        let old = ActivityStore.Presence(name: "old-client", pid: 77, client: nil, connectedAt: at, lastSeen: at, startToken: "9")
        let bare = ActivityStore.Presence(name: "", pid: 78, client: nil, connectedAt: at.addingTimeInterval(1), lastSeen: at)
        var reducer = Reducer()
        let snapshot = reducer.reduce(input([.init(presence: old, proof: .legacy), .init(presence: bare, proof: .legacy)]))
        #expect(snapshot.peers.map(\.phase) == [.observedWithoutReady, .observedWithoutReady])
        #expect(snapshot.peers.map(\.clientName) == ["old-client", "unknown"])
        #expect(snapshot.peers.map(\.protocolVersion) == ["unknown", "unknown"])
        #expect(snapshot.peers[0].peerID == Reducer.legacyPeerID(pid: 77, startToken: "9"))
        #expect(snapshot.peers[0].server == ProcessKey(pid: 77, startToken: "9") && snapshot.peers[1].server == nil)
        #expect(snapshot.activePeerCount == 0, "never a completed handshake")
        #expect(Reducer.legacyPeerID(pid: 77, startToken: "9") != Reducer.legacyPeerID(pid: 77, startToken: "10"))
        #expect(Reducer.legacyPeerID(pid: 77, startToken: nil) != Reducer.legacyPeerID(pid: 78, startToken: nil))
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
        #expect(reducer.reduce(input(Array(busy))).impulses.count == 1)
    }

    @Test func aTargetWithoutAHintIsUnknownAndOneIdIsOnePeer() {
        let id = UUID()
        var reducer = Reducer()
        let snapshot = reducer.reduce(input([.init(presence: presence(id, name: "first"), proof: .verified, target: "antigravity"),
                                            .init(presence: presence(id, name: "second"), proof: .verified, target: "codex")]))
        #expect(snapshot.peers.map(\.clientName) == ["first"])
        #expect(snapshot.targets == [TargetLinks(target: "antigravity", registration: .unknown, peerCount: 1, activePeerCount: 1)])
    }

    @Test func theBuildOfTheReaderSettlesAnUnknownBuildMatch() {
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
        let read = try decoder.decode(CollaborationSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(read.peers.count == 1 && read.omittedPeers == 1, "the row it cannot read is counted")
        #expect(read.peers[0].evidence == .unknown && read.peers[0].phase == .connected)
        #expect(read.impulses == snapshot.impulses && read.registryAvailable && read.activePeerCount == 1)
        #expect(try decoder.decode(CollaborationSnapshot.self, from: Data("{}".utf8)) == CollaborationSnapshot(bootID: ""))
    }
}
