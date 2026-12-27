import Foundation

/// The words for how an MCP peer and Cydeck work together: who is linked, how sure that is, and which exchanges just
/// happened. Values only. Nothing here knows a theme, a color, a localized string or a motion parameter.
public enum Collaboration {
    public typealias Fault = CollaborationFault
    public typealias Match = IdentityMatch
    public typealias Impulse = CollaborationImpulse
}

/// One process instance as the registry names it: a pid and its Start Token.
public struct ProcessKey: Sendable, Equatable, Hashable, Codable {
    public let pid: Int32
    public let startToken: String

    public init(pid: Int32, startToken: String) { self.pid = pid; self.startToken = startToken }
}

/// What one look at the process table says about a `ProcessKey`.
public enum ProcessCheck: Sendable, Equatable {
    /// A live process of this user has that pid and that Start Token.
    case matched
    /// Proven to have ended: gone, a zombie, a process of another user, or another Start Token under that pid.
    case dead
    /// The look proved neither: the process could not be read, or it gave no start time.
    case unknown
}

public enum LinkPhase: String, Sendable, Equatable, Hashable, Codable {
    /// `initialize` was answered. The client has not confirmed it yet.
    case checking
    /// The client sent `notifications/initialized`.
    case connected
    /// The client works without `notifications/initialized`. Never a completed handshake.
    case observedWithoutReady
    /// The peer is gone. A row keeps this phase for one reconciliation.
    case disconnected
}

public enum CollaborationFault: String, Sendable, Equatable, Hashable, Codable {
    case outputFailed, registryUnavailable, clientCheckFailed, protocolMismatch
}

/// How much the last observations say about the link. Independent of `LinkPhase`.
public enum LinkEvidence: Sendable, Equatable, Hashable {
    case unknown, healthy, degraded(CollaborationFault), stale

    var tag: String {
        switch self {
        case .unknown: "unknown"
        case .healthy: "healthy"
        case .stale: "stale"
        case .degraded(let fault): "degraded:" + fault.rawValue
        }
    }

    init?(tag: String) {
        switch tag {
        case "unknown": self = .unknown
        case "healthy": self = .healthy
        case "stale": self = .stale
        default:
            guard tag.hasPrefix("degraded:"), let fault = CollaborationFault(rawValue: String(tag.dropFirst(9))) else { return nil }
            self = .degraded(fault)
        }
    }
}

extension LinkEvidence: Codable {
    /// A tag of a later version reads as `unknown`.
    public init(from decoder: Decoder) throws {
        self = LinkEvidence(tag: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(tag)
    }
}

public enum IdentityMatch: String, Sendable, Equatable, Hashable, Codable {
    case same, different, unknown

    public init(_ value: Bool?) { self = value.map { $0 ? .same : .different } ?? .unknown }
    public var bool: Bool? { self == .unknown ? nil : self == .same }

    /// A tag of a later version reads as `unknown`.
    public init(from decoder: Decoder) throws {
        self = IdentityMatch(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

public enum ExchangeKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case discovery, ping, health, tool, resource
}

public enum Exchange: Sendable, Equatable, Hashable {
    /// The client confirmed the handshake.
    case handshake
    /// A health query was answered and its answer was written.
    case mutualHealthCheck
    /// A request was admitted.
    case inboundRequest(ExchangeKind)
    /// A solicited result was written. Cydeck never sends traffic of its own to animate anything.
    case outboundTelemetry(ExchangeKind)
    case degradedFault(CollaborationFault)
    /// Derived by `CollaborationReducer` only. A peer never writes it.
    case peerDetached

    var tag: String {
        switch self {
        case .handshake: "handshake"
        case .mutualHealthCheck: "mutualHealthCheck"
        case .peerDetached: "peerDetached"
        case .inboundRequest(let kind): "inbound:" + kind.rawValue
        case .outboundTelemetry(let kind): "outbound:" + kind.rawValue
        case .degradedFault(let fault): "fault:" + fault.rawValue
        }
    }

    init?(tag: String) {
        switch tag {
        case "handshake": self = .handshake
        case "mutualHealthCheck": self = .mutualHealthCheck
        case "peerDetached": self = .peerDetached
        default:
            let parts = tag.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "inbound": guard let kind = ExchangeKind(rawValue: parts[1]) else { return nil }; self = .inboundRequest(kind)
            case "outbound": guard let kind = ExchangeKind(rawValue: parts[1]) else { return nil }; self = .outboundTelemetry(kind)
            case "fault": guard let fault = CollaborationFault(rawValue: parts[1]) else { return nil }; self = .degradedFault(fault)
            default: return nil
            }
        }
    }

    /// Which exchange keeps its slot and its place in a short list: a fault, a lifecycle change, a health check, then
    /// ordinary traffic.
    public var priority: Int {
        switch self {
        case .degradedFault: 3
        case .handshake, .peerDetached: 2
        case .mutualHealthCheck: 1
        case .inboundRequest, .outboundTelemetry: 0
        }
    }
}

extension Exchange: Codable {
    /// Throws for a tag of a later version, so a reader can drop that one impulse and keep the rest.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        guard let exchange = Exchange(tag: try value.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "unknown exchange")
        }
        self = exchange
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(tag)
    }
}

/// One or more equal exchanges of one peer. `(boot, peerID, sequence)` names it once. `uptimeNS` is `Proc.nowNs()` of the
/// writer, so a reader ages it with the same clock and never subtracts wall-clock dates.
public struct CollaborationImpulse: Sendable, Equatable, Hashable, Codable {
    public let peerID: UUID
    public let sequence: UInt64
    public let uptimeNS: UInt64
    public let exchange: Exchange
    /// How many exchanges this impulse stands for. It stops at `UInt16.max`.
    public let count: UInt16

    public init(peerID: UUID, sequence: UInt64, uptimeNS: UInt64, exchange: Exchange, count: UInt16 = 1) {
        self.peerID = peerID; self.sequence = sequence; self.uptimeNS = uptimeNS; self.exchange = exchange; self.count = count
    }
}

/// The exchanges of one peer since its last presence write: the latest per direction and kind, in at most `capacity`
/// slots. A burst costs one slot and a count, not one record per call.
///
/// A count is exact inside the buffer and stops at `UInt16.max` only where it is shown. A write takes a `snapshot`, and
/// `acknowledge` takes away exactly what that snapshot carried, slot by slot: what came while the write ran stays.
public struct ImpulseBuffer: Sendable, Equatable {
    public static let capacity = 8

    /// What one write carries: the slots as a reader sees them, and what each of them stood for at that moment.
    public struct Snapshot: Sendable, Equatable {
        public let impulses: [CollaborationImpulse]
        /// The last sequence the buffer had given out.
        public let sequence: UInt64
        fileprivate let sent: [Sent]
    }

    fileprivate struct Sent: Sendable, Equatable {
        var slotID: UInt64
        var count: UInt64
    }

    private struct Slot: Sendable, Equatable {
        /// Names this slot once. A slot that was given up and made again for the same exchange is another slot: a
        /// write that carried the old one says nothing about the new one.
        var id: UInt64
        var exchange: Exchange
        var sequence: UInt64
        var uptimeNS: UInt64
        /// Exchanges that no write that worked has carried. Exact, also beyond what a count can show.
        var unsent: UInt64
        /// What the last write that worked carried, shown while nothing new came.
        var shown: UInt16
    }

    public let peerID: UUID
    private var entries: [Slot] = []
    public private(set) var sequence: UInt64 = 0
    /// The sequence of the last snapshot that a write carried to disk.
    private var written: UInt64 = 0
    private var lastSlotID: UInt64 = 0

    public init(peerID: UUID) { self.peerID = peerID }

    /// The slots as a write carries them. A count above `UInt16.max` shows as that limit.
    public var slots: [CollaborationImpulse] {
        entries.map {
            CollaborationImpulse(peerID: peerID, sequence: $0.sequence, uptimeNS: $0.uptimeNS, exchange: $0.exchange,
                                 count: $0.unsent > 0 ? UInt16(clamping: $0.unsent) : $0.shown)
        }
    }

    public mutating func record(_ exchange: Exchange, uptimeNS: UInt64) {
        sequence &+= 1
        if let index = entries.firstIndex(where: { $0.exchange == exchange }) {
            // After a write that worked `unsent` is 0, so the count starts again at 1.
            entries[index].sequence = sequence
            entries[index].uptimeNS = uptimeNS
            if entries[index].unsent < .max { entries[index].unsent += 1 }
            return
        }
        lastSlotID &+= 1
        let slot = Slot(id: lastSlotID, exchange: exchange, sequence: sequence, uptimeNS: uptimeNS, unsent: 1, shown: 1)
        guard entries.count >= Self.capacity else { return entries.append(slot) }
        // Full: the oldest slot of the lowest priority goes, unless the new exchange ranks below all of them.
        let weakest = entries.indices.min { (entries[$0].exchange.priority, entries[$0].sequence) < (entries[$1].exchange.priority, entries[$1].sequence) }!
        if entries[weakest].exchange.priority <= exchange.priority { entries[weakest] = slot }
    }

    /// The state of this moment, for one write.
    public func snapshot() -> Snapshot {
        Snapshot(impulses: slots, sequence: sequence, sent: entries.map { Sent(slotID: $0.id, count: $0.unsent) })
    }

    /// The write that carried `snapshot` worked. Call it then and not before: until a write worked, every count stays
    /// and the next write carries it. Each slot loses exactly what the snapshot carried of it. A slot that took more
    /// exchanges while the write ran keeps those, also when its count showed the limit. A slot that was given up
    /// meanwhile is gone, and one that was made again for its exchange keeps all of its own.
    public mutating func acknowledge(_ snapshot: Snapshot) {
        // An older snapshot than the last one that worked carried nothing that still counts.
        guard snapshot.sequence > written else { return }
        for sent in snapshot.sent where sent.count > 0 {
            guard let index = entries.firstIndex(where: { $0.id == sent.slotID }) else { continue }
            entries[index].unsent -= min(entries[index].unsent, sent.count)
            if entries[index].unsent == 0 { entries[index].shown = UInt16(clamping: sent.count) }
        }
        written = snapshot.sequence
    }
}

/// How much of the registry one read covered.
public struct ScanCoverage: Sendable, Equatable, Hashable, Codable {
    /// False when a record can be missing although its peer lives: the folder was not read to its end, it holds more
    /// records than one pass reads, the system refused the read of a record, or a peer file holds no record of its
    /// peer (it is damaged).
    public var complete: Bool
    /// Records that were counted and not read.
    public var omitted: Int
    /// Records that exist and gave no record: the system refused the read, or a peer file is damaged. The peer of
    /// such a file is not known to have left.
    public var unreadableCount: Int

    public init(complete: Bool = true, omitted: Int = 0, unreadableCount: Int = 0) {
        self.complete = complete; self.omitted = omitted; self.unreadableCount = unreadableCount
    }
}

/// One live or just-ended link, as far as the registry and the process table prove it.
public struct PeerLink: Sendable, Equatable, Codable {
    public let peerID: UUID
    /// The server process. Nil when its identity is not proven (the process could not be read).
    public let server: ProcessKey?
    /// The process that started the server, while it lives. It can be a launcher and not the client.
    public let parent: ProcessKey?
    public let clientName: String
    public let clientVersion: String?
    public let protocolVersion: String
    public let managed: Bool
    public let phase: LinkPhase
    public let evidence: LinkEvidence
    public let pathMatch: IdentityMatch
    public let buildMatch: IdentityMatch
    public let connectedAt: Date
    public let lastSeenAt: Date
    public let lastToolCallAt: Date?
    public let reverseReplyAt: Date?
    /// The registration target the caller assigned to this peer. Core never guesses it.
    public let target: String?
    /// The last answer that was written to the peer after it confirmed the handshake. Nil before the first one.
    public let lastReplyAt: Date?

    public init(peerID: UUID, server: ProcessKey?, parent: ProcessKey?, clientName: String, clientVersion: String?,
                protocolVersion: String, managed: Bool, phase: LinkPhase, evidence: LinkEvidence, pathMatch: IdentityMatch,
                buildMatch: IdentityMatch, connectedAt: Date, lastSeenAt: Date, lastToolCallAt: Date?, reverseReplyAt: Date?,
                target: String? = nil, lastReplyAt: Date? = nil) {
        self.peerID = peerID; self.server = server; self.parent = parent; self.clientName = clientName
        self.clientVersion = clientVersion; self.protocolVersion = protocolVersion; self.managed = managed; self.phase = phase
        self.evidence = evidence; self.pathMatch = pathMatch; self.buildMatch = buildMatch; self.connectedAt = connectedAt
        self.lastSeenAt = lastSeenAt; self.lastToolCallAt = lastToolCallAt; self.reverseReplyAt = reverseReplyAt; self.target = target
        self.lastReplyAt = lastReplyAt
    }

    /// A proven server that completed the handshake.
    public var isActive: Bool { server != nil && phase == .connected }

    func with(phase: LinkPhase, evidence: LinkEvidence) -> PeerLink {
        with(phase: phase, evidence: evidence, serverProven: true, parentProven: true)
    }

    /// A row names a process only while that process is proven now. The two have a proof each: `serverProven` false
    /// names neither, because the parent of a server that is not proven is the parent of nothing, and `parentProven`
    /// false names the server alone.
    func with(phase: LinkPhase, evidence: LinkEvidence, serverProven: Bool, parentProven: Bool) -> PeerLink {
        PeerLink(peerID: peerID, server: serverProven ? server : nil, parent: serverProven && parentProven ? parent : nil,
                 clientName: clientName, clientVersion: clientVersion, protocolVersion: protocolVersion, managed: managed,
                 phase: phase, evidence: evidence, pathMatch: pathMatch, buildMatch: buildMatch, connectedAt: connectedAt,
                 lastSeenAt: lastSeenAt, lastToolCallAt: lastToolCallAt, reverseReplyAt: reverseReplyAt, target: target,
                 lastReplyAt: lastReplyAt)
    }

    /// The row without its parent: that process is proven to have ended.
    func withoutParent() -> PeerLink { with(phase: phase, evidence: evidence, serverProven: true, parentProven: false) }
}

/// What a registration check says about one agent target. Independent of every link: a registered target can have no
/// peer, and a peer can belong to no target.
public struct RegistrationHint: Sendable, Equatable, Hashable, Codable {
    public enum State: String, Sendable, Equatable, Hashable, Codable {
        case registered, needsUpdate, conflict, notRegistered, unknown

        /// A tag of a later version reads as `unknown`.
        public init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let target: String
    public let state: State

    public init(target: String, state: State) { self.target = target; self.state = state }
}

/// One registration target with the links assigned to it.
public struct TargetLinks: Sendable, Equatable, Hashable, Codable {
    public let target: String
    public let registration: RegistrationHint.State
    public let peerCount: Int
    public let activePeerCount: Int
}

public struct CollaborationSnapshot: Sendable, Equatable, Codable {
    public let bootID: String
    public let peers: [PeerLink]
    /// Distinct proven peers with a completed handshake, counted before `peers` was cut. A peer that this pass did
    /// not read counts only while its proof is at most `CollaborationReducer.recentNS` old.
    public let activePeerCount: Int
    /// Rows that `peers` leaves out, and peers that this pass gave up without knowing what became of them (see
    /// `CollaborationReducer.maxRetainedPeers`).
    public let omittedPeers: Int
    /// Exchanges not reported before: the highest `Exchange.priority` first, within one priority those of the rows in
    /// `peers` first, and then the newest first.
    public let impulses: [CollaborationImpulse]
    /// Exchanges that were new in this pass and did not fit `impulses`: the oldest of the lowest priority. No later
    /// snapshot reports them.
    public let omittedImpulses: Int
    public let targets: [TargetLinks]
    /// False when the last registry read failed. The peers are then the last known ones.
    public let registryAvailable: Bool
    /// False when the last pass did not cover the whole registry, or could not tell which boot this is. A peer that
    /// it did not see is then not gone: its row stays behind the rows that were read, `healthy` for as long as its
    /// last answer is recent and with its processes for as long as its proof is.
    public let scanComplete: Bool

    public init(bootID: String, peers: [PeerLink] = [], activePeerCount: Int = 0, omittedPeers: Int = 0,
                impulses: [CollaborationImpulse] = [], omittedImpulses: Int = 0, targets: [TargetLinks] = [],
                registryAvailable: Bool = true, scanComplete: Bool = true) {
        self.bootID = bootID; self.peers = peers; self.activePeerCount = activePeerCount; self.omittedPeers = omittedPeers
        self.impulses = impulses; self.omittedImpulses = omittedImpulses; self.targets = targets
        self.registryAvailable = registryAvailable; self.scanComplete = scanComplete
    }

    private enum CodingKeys: String, CodingKey {
        case bootID, peers, activePeerCount, omittedPeers, impulses, omittedImpulses, targets, registryAvailable, scanComplete
    }

    /// Reads a snapshot of another version: a peer, impulse or target it cannot decode is left out and counted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bootID = (try? c.decode(String.self, forKey: .bootID)) ?? ""
        let rows = (try? c.decode([Tolerant<PeerLink>].self, forKey: .peers)) ?? []
        peers = rows.compactMap(\.value)
        activePeerCount = (try? c.decode(Int.self, forKey: .activePeerCount)) ?? peers.count(where: \.isActive)
        omittedPeers = ((try? c.decode(Int.self, forKey: .omittedPeers)) ?? 0) + rows.count - peers.count
        let cues = (try? c.decode([Tolerant<CollaborationImpulse>].self, forKey: .impulses)) ?? []
        impulses = cues.compactMap(\.value)
        omittedImpulses = ((try? c.decode(Int.self, forKey: .omittedImpulses)) ?? 0) + cues.count - impulses.count
        targets = ((try? c.decode([Tolerant<TargetLinks>].self, forKey: .targets)) ?? []).compactMap(\.value)
        registryAvailable = (try? c.decode(Bool.self, forKey: .registryAvailable)) ?? true
        scanComplete = (try? c.decode(Bool.self, forKey: .scanComplete)) ?? true
    }

    /// What a panel lays out. It leaves out every time, sequence and impulse, so two snapshots that differ only in those
    /// compare equal and do not replace a view tree.
    public struct Layout: Sendable, Equatable, Hashable {
        public struct Peer: Sendable, Equatable, Hashable {
            public let peerID: UUID
            public let verified: Bool
            public let clientName: String
            public let clientVersion: String?
            public let protocolVersion: String
            public let managed: Bool
            public let phase: LinkPhase
            public let evidence: LinkEvidence
            public let pathMatch: IdentityMatch
            public let buildMatch: IdentityMatch
            public let target: String?
        }

        public let bootID: String
        public let peers: [Peer]
        public let activePeerCount: Int
        public let omittedPeers: Int
        public let targets: [TargetLinks]
        public let registryAvailable: Bool
        public let scanComplete: Bool
    }

    public var layout: Layout {
        Layout(bootID: bootID, peers: peers.map {
            .init(peerID: $0.peerID, verified: $0.server != nil, clientName: $0.clientName, clientVersion: $0.clientVersion,
                  protocolVersion: $0.protocolVersion, managed: $0.managed, phase: $0.phase, evidence: $0.evidence,
                  pathMatch: $0.pathMatch, buildMatch: $0.buildMatch, target: $0.target)
        }, activePeerCount: activePeerCount, omittedPeers: omittedPeers, targets: targets, registryAvailable: registryAvailable,
               scanComplete: scanComplete)
    }
}

/// Decodes to nil when the value is of another version.
struct Tolerant<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Turns registry reads into snapshots. It has no clock, no file and no process table of its own: the same inputs in the
/// same order give the same snapshots.
public struct CollaborationReducer: Sendable, Equatable {
    /// How sure a registry record is.
    public enum Proof: String, Sendable, Equatable, Codable {
        /// Same boot, own user, live server with the recorded Start Token.
        case verified
        /// A record of an older build that names a live pid, with or without a Start Token. No boot proof.
        case legacy
        /// The process could not be read. Neither alive nor gone.
        case unverified
        /// Gone, a zombie, a reused pid or another boot.
        case dead
    }

    /// One registry record with what the reader proved about it.
    public struct Record: Sendable, Equatable {
        public var presence: ActivityStore.Presence
        public var proof: Proof
        /// The validated parent: it runs as this user with the recorded Start Token. Nil when it is gone, belongs to
        /// somebody else or was not checked.
        public var parent: ProcessKey?
        /// The registration target the caller assigned. An ambiguous name stays nil.
        public var target: String?
        /// The registry file of a record of a build without peer ids. One such file is one row, also when two of
        /// them name one process: the file tells them apart, not the label inside.
        public var fileName: String?

        public init(presence: ActivityStore.Presence, proof: Proof, parent: ProcessKey? = nil, target: String? = nil,
                    fileName: String? = nil) {
            self.presence = presence; self.proof = proof; self.parent = parent; self.target = target; self.fileName = fileName
        }
    }

    public struct Input: Sendable, Equatable {
        /// `Alerts.bootID()` of this pass. Empty when it could not be read: then the pass proves nothing, and the
        /// state of a known boot stays as it is.
        public var bootID: String
        /// `Proc.nowNs()` of this pass.
        public var uptimeNS: UInt64
        /// Nil when the registry could not be read. A failed read alone never detaches a peer.
        public var records: [Record]?
        /// How much of the registry `records` covers. A peer that an incomplete pass did not see is not gone.
        public var coverage: ScanCoverage
        /// The rows whose process this pass proved to have ended (`ActivityStore.Scan.endedPeerIDs`). They detach at
        /// once, also when the pass covered a part of the registry only.
        public var endedPeerIDs: Set<UUID>
        public var registrations: [RegistrationHint]
        /// `LC_UUID` of the `cydeck` CLI that ships beside the reader, as `HealthSources.siblingCLIBuildID` reads it.
        /// A peer is such a CLI, so this is the one id that compares with `Presence.serverBuildID`. Never the id of
        /// the reader's own image: a menu app and its CLI are two executables with two ids, and that comparison
        /// would always say "different". Nil when it is not known: `buildMatch` then stays as the peer wrote it.
        public var siblingCLIBuildID: String?

        public init(bootID: String, uptimeNS: UInt64, records: [Record]?, coverage: ScanCoverage = ScanCoverage(),
                    endedPeerIDs: Set<UUID> = [], registrations: [RegistrationHint] = [], siblingCLIBuildID: String? = nil) {
            self.bootID = bootID; self.uptimeNS = uptimeNS; self.records = records; self.coverage = coverage
            self.endedPeerIDs = endedPeerIDs; self.registrations = registrations; self.siblingCLIBuildID = siblingCLIBuildID
        }

        /// The input for one registry read. A read that failed (`scan` nil) covers nothing.
        public init(bootID: String, uptimeNS: UInt64, scan: ActivityStore.Scan?, registrations: [RegistrationHint] = [],
                    siblingCLIBuildID: String? = nil) {
            self.init(bootID: bootID, uptimeNS: uptimeNS, records: scan?.records, coverage: scan?.coverage ?? ScanCoverage(complete: false),
                      endedPeerIDs: scan?.endedPeerIDs ?? [], registrations: registrations, siblingCLIBuildID: siblingCLIBuildID)
        }
    }

    public static let defaultPeerLimit = 16
    public static let defaultImpulseLimit = 32
    /// An answer that was written within this awake time makes a completed link `healthy`. A peer that a pass did
    /// not read keeps its server and its parent in its row for as long, each counted from the last pass that proved
    /// that process.
    public static let recentNS: UInt64 = 10_000_000_000
    /// Peers kept from earlier passes while no pass reads their record. With more of them, the ones whose record was
    /// read longest ago are given up: their rows and marks go, without a `peerDetached`, and the snapshot of that
    /// pass counts them in `omittedPeers`. Per pass, at most this many of them are checked again, each with one look
    /// at its server and, when that one matched and the row has a parent, one at its parent.
    public static let maxRetainedPeers = 128

    public var peerLimit: Int
    public var impulseLimit: Int
    /// False: the first pass only notes what exists and reports no impulse, so a panel that opens does not replay
    /// history.
    public var replaysFirstPass: Bool

    /// The last boot that was known. Nil before the first pass that knew one.
    private var bootID: String?
    private var seeded = false
    /// The newest exchange accepted per peer: later ones must have a higher sequence and no earlier time. Only for
    /// peers in `live`.
    private var seen: [UUID: Mark] = [:]
    /// The peers that can detach: read in the last pass, or kept from an earlier one.
    private var live: [UUID: Kept] = [:]
    /// Rows shown once after their peer left.
    private var leaving: [UUID: PeerLink] = [:]

    private struct Mark: Sendable, Equatable { var sequence: UInt64, uptimeNS: UInt64 }

    private struct Kept: Sendable, Equatable {
        /// The row as the last pass that read its record made it.
        var link: PeerLink
        /// When the peer wrote its last answer after the handshake, by the clock that `Input.uptimeNS` has.
        var replyUptimeNS: UInt64?
        /// The pass that last read the record.
        var readUptimeNS: UInt64
        /// The pass that last read the record or found the server matched. A look that proved nothing does not count.
        var serverProvenUptimeNS: UInt64
        /// The same for the parent, on its own: a server that runs says nothing about the process that started it.
        var parentProvenUptimeNS: UInt64
    }

    /// How many peers and marks the reducer holds (tests).
    var retained: (peers: Int, marks: Int) { (live.count, seen.count) }

    public init(peerLimit: Int = CollaborationReducer.defaultPeerLimit, impulseLimit: Int = CollaborationReducer.defaultImpulseLimit,
                replaysFirstPass: Bool = false) {
        self.peerLimit = max(0, peerLimit); self.impulseLimit = max(0, impulseLimit); self.replaysFirstPass = replaysFirstPass
    }

    /// A stable id for a record of a build without peer ids: the same process under the same registry file gives the
    /// same id in every pass and every reader. `key` is that file name (`Record.fileName`), so two such records of
    /// one process stay two rows here as they are two sessions in `ActivityStore.connectedAgents`. The id has UUID
    /// version 8, which no launch draws: it never equals a peer id.
    public static func legacyPeerID(pid: Int32, startToken: String?, key: String) -> UUID {
        let text = Array("\(pid)\u{0}\(startToken ?? "")\u{0}\(key)".utf8)
        // FNV-1a, twice with different starts: no dependence on the process, unlike `Hasher`.
        func hash(_ basis: UInt64) -> UInt64 { text.reduce(basis) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 } }
        var bytes = [UInt8](repeating: 0, count: 16)
        withUnsafeBytes(of: hash(0xCBF2_9CE4_8422_2325).bigEndian) { for (i, b) in $0.enumerated() { bytes[i] = b } }
        withUnsafeBytes(of: hash(0x6C62_272E_07BB_0142).bigEndian) { for (i, b) in $0.enumerated() { bytes[8 + i] = b } }
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The id of the row for `record`: the peer id of a peer record, `legacyPeerID` for a record without one.
    public static func peerID(of record: Record) -> UUID {
        let p = record.presence
        return p.peerID.flatMap(UUID.init(uuidString:)) ?? legacyPeerID(pid: p.pid, startToken: p.startToken, key: record.fileName ?? p.name)
    }

    /// A client-controlled label as a panel may show it: printable, at most 64 characters, never empty.
    public static func label(_ text: String?) -> String {
        let printable = String((text ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        let trimmed = String(printable.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        return trimmed.isEmpty ? "unknown" : trimmed
    }

    private static func recent(_ then: UInt64?, _ now: UInt64) -> Bool {
        then.map { $0 <= now && now - $0 <= recentNS } ?? false
    }

    /// The row of a peer that this pass did not read. `healthy` holds only while the last answer is recent, and the
    /// row names its server and its parent only while the proof of each is: an old proof is no proof of now.
    private static func unread(_ kept: Kept, now: UInt64) -> PeerLink {
        let server = recent(kept.serverProvenUptimeNS, now)
        let healthy = kept.link.evidence == .healthy && server && recent(kept.replyUptimeNS, now)
        return kept.link.with(phase: kept.link.phase, evidence: kept.link.evidence == .healthy && !healthy ? .unknown : kept.link.evidence,
                              serverProven: server, parentProven: recent(kept.parentProvenUptimeNS, now))
    }

    /// One pass. `revalidate` looks at the process with that pid and Start Token (`ProcessProbe.check`). It is asked
    /// for peers that an incomplete pass did not read, for at most `maxRetainedPeers` of them per pass. A server that
    /// is `dead` detaches its peer at once. One that `matched` renews the proof of the server, and only then the
    /// parent of the row is looked at on its own: `matched` renews its proof, `dead` takes it out of the row at once,
    /// `unknown` renews nothing. A server that is `unknown` renews no proof and detaches nobody: the peer keeps its
    /// mark, and its row loses the server and the parent `recentNS` after the last proof. Without `revalidate` both
    /// proofs age the same way. The reducer has no clock, no file and no process table of its own: the same inputs
    /// and the same answers in the same order give the same snapshots.
    public mutating func reduce(_ input: Input, revalidate: ((ProcessKey) -> ProcessCheck)? = nil) -> CollaborationSnapshot {
        // Without its boot a pass judges no record and no process: what is known of a boot stays, and only ages.
        let known = !input.bootID.isEmpty
        if known {
            if let old = bootID, old != input.bootID {
                // Two known boots that differ: sequences and pids of the other one mean nothing. Nothing of it detaches.
                seeded = false; seen = [:]; live = [:]; leaving = [:]
            }
            bootID = input.bootID
        }
        // A read that failed is a pass that read no record: unknown, not gone.
        let records = known ? input.records : nil
        let complete = records != nil && input.coverage.complete
        let now = input.uptimeNS

        var read: [UUID: Kept] = [:]
        var fresh: [CollaborationImpulse] = []
        // Peers that this pass proved to have ended. A scan names them apart, another caller may pass their rows.
        let ended = known ? input.endedPeerIDs.union((records ?? []).filter { $0.proof == .dead }.map(Self.peerID(of:))) : []
        for record in records ?? [] where record.proof != .dead {
            let p = record.presence
            // A record of another boot that a reader still let through proves nothing here.
            if let boot = p.bootID, !boot.isEmpty, boot != input.bootID { continue }
            let id = Self.peerID(of: record)
            guard read[id] == nil, !ended.contains(id) else { continue }
            let proven = record.proof == .verified || record.proof == .legacy
            let phase: LinkPhase = record.proof == .legacy ? .observedWithoutReady : p.phase ?? .checking
            var evidence = p.evidence ?? .unknown
            if evidence == .unknown || evidence == .healthy {
                // Healthy needs an answer that went out after the handshake was confirmed, a short while ago by the
                // clock both sides share. A handshake, a request that only arrived and an old answer prove less.
                evidence = record.proof == .verified && phase == .connected && Self.recent(p.lastReplyUptimeNS, now) ? .healthy : .unknown
            }
            var build = p.buildMatch ?? .unknown
            if build == .unknown, let mine = input.siblingCLIBuildID, let theirs = p.serverBuildID { build = mine == theirs ? .same : .different }
            let link = PeerLink(
                peerID: id, server: proven ? p.startToken.map { ProcessKey(pid: p.pid, startToken: $0) } : nil,
                parent: proven ? record.parent : nil, clientName: Self.label(p.client ?? p.name),
                clientVersion: p.clientVersion.map(Self.label), protocolVersion: Self.label(p.protocolVersion),
                managed: p.managed ?? false, phase: phase, evidence: evidence, pathMatch: p.pathMatch ?? .unknown, buildMatch: build,
                connectedAt: p.connectedAt, lastSeenAt: p.lastSeenAt ?? p.lastSeen, lastToolCallAt: p.lastToolCallAt,
                reverseReplyAt: p.reverseReplyAt, target: record.target, lastReplyAt: phase == .connected ? p.lastReplyAt : nil)
            read[id] = Kept(link: link, replyUptimeNS: p.lastReplyUptimeNS, readUptimeNS: now, serverProvenUptimeNS: now,
                            parentProvenUptimeNS: now)

            // In the order of the writer: an exchange counts once, when its sequence is above the last accepted one,
            // its time is not in the future and not before that one's. One that fails leaves the mark where it is,
            // so it hides nothing that is valid.
            var mark = seen[id] ?? Mark(sequence: 0, uptimeNS: 0)
            let candidates = (p.impulses ?? []).prefix(ImpulseBuffer.capacity)
                .filter { $0.peerID == id && $0.exchange != .peerDetached }
                .sorted { ($0.sequence, $0.uptimeNS) < ($1.sequence, $1.uptimeNS) }
            for impulse in candidates where impulse.sequence > mark.sequence && impulse.uptimeNS <= now
                && impulse.uptimeNS >= mark.uptimeNS {
                mark = Mark(sequence: impulse.sequence, uptimeNS: impulse.uptimeNS)
                fresh.append(impulse)
            }
            if mark.sequence > 0 { seen[id] = mark }
        }

        // A row that left in the last pass is gone now. A peer that was live and is absent from a pass that read the
        // whole registry detaches once, and so does one whose process is proven to have ended, whatever the pass
        // covered. Every other peer that a pass did not read is unknown, not gone: it stays with its mark, so
        // nothing of it is reported again when it shows again. It is kept at a cost that has a limit.
        leaving = [:]
        var kept: [UUID: Kept] = [:]
        var dropped = 0, checks = 0
        func detach(_ id: UUID, _ link: PeerLink) {
            let sequence = (seen[id]?.sequence ?? 0) &+ 1
            fresh.append(.init(peerID: id, sequence: sequence, uptimeNS: now, exchange: .peerDetached))
            leaving[id] = link.with(phase: .disconnected, evidence: .unknown, serverProven: false, parentProven: false)
            seen[id] = nil
        }
        // The ones whose record was read last come first: they are the ones worth a check and a place.
        let absent = live.filter { read[$0.key] == nil }.sorted {
            ($0.value.readUptimeNS, $0.key.uuidString) > ($1.value.readUptimeNS, $1.key.uuidString)
        }
        for (id, old) in absent {
            if complete || ended.contains(id) { detach(id, old.link); continue }
            guard kept.count < Self.maxRetainedPeers else {
                // Too many to keep. What became of this one is not known: no exchange says that it left.
                seen[id] = nil
                dropped += 1
                continue
            }
            var entry = old
            if known, let revalidate, let server = old.link.server, checks < Self.maxRetainedPeers {
                checks += 1
                switch revalidate(server) {
                case .dead:
                    detach(id, old.link)
                    continue
                case .matched:
                    entry.serverProvenUptimeNS = now
                    // The parent has a proof of its own. It is looked at only beside a server that matched.
                    if let parent = old.link.parent {
                        switch revalidate(parent) {
                        case .matched: entry.parentProvenUptimeNS = now
                        case .dead: entry.link = old.link.withoutParent()
                        case .unknown: break
                        }
                    }
                case .unknown:
                    // Neither alive nor gone: no proof is renewed, and nothing says that the peer left.
                    break
                }
            }
            kept[id] = entry
        }
        live = read.merging(kept) { first, _ in first }

        if records != nil, !seeded {
            seeded = true
            if !replaysFirstPass { fresh = [] }
        }

        // The rows that this pass read and the ones that just left, in the order of connection. Behind them the rows
        // that it did not read: they never take the place of a row that is proven now.
        func byConnection(_ a: PeerLink, _ b: PeerLink) -> Bool { (a.connectedAt, a.peerID.uuidString) < (b.connectedAt, b.peerID.uuidString) }
        let current = read.values.map(\.link)
        let stale = kept.values.map { Self.unread($0, now: now) }
        let shown = (current + Array(leaving.values)).sorted(by: byConnection) + stale.sorted(by: byConnection)
        let links = current + stale
        let active = links.count(where: \.isActive)
        // What matters most goes first, then what belongs to a row that is shown, then what is newest: a short list
        // drops the oldest ordinary traffic, and first that of rows nobody sees.
        let visible = Set(shown.prefix(peerLimit).map(\.peerID))
        let ordered = fresh.sorted { a, b in
            if a.exchange.priority != b.exchange.priority { return a.exchange.priority > b.exchange.priority }
            let (x, y) = (visible.contains(a.peerID), visible.contains(b.peerID))
            if x != y { return x }
            if a.uptimeNS != b.uptimeNS { return a.uptimeNS > b.uptimeNS }
            return (a.peerID.uuidString, a.sequence) < (b.peerID.uuidString, b.sequence)
        }
        var counts: [String: (all: Int, active: Int)] = [:]
        for link in links {
            guard let target = link.target else { continue }
            counts[target, default: (0, 0)].all += 1
            if link.isActive { counts[target]!.active += 1 }
        }
        var hints: [String: RegistrationHint.State] = [:]
        for hint in input.registrations where hints[hint.target] == nil { hints[hint.target] = hint.state }
        let targets = Set(counts.keys).union(hints.keys).sorted().map {
            TargetLinks(target: $0, registration: hints[$0] ?? .unknown, peerCount: counts[$0]?.all ?? 0, activePeerCount: counts[$0]?.active ?? 0)
        }
        return CollaborationSnapshot(bootID: bootID ?? input.bootID, peers: Array(shown.prefix(peerLimit)), activePeerCount: active,
                                     omittedPeers: max(0, shown.count - peerLimit) + dropped, impulses: Array(ordered.prefix(impulseLimit)),
                                     omittedImpulses: max(0, ordered.count - impulseLimit), targets: targets,
                                     registryAvailable: input.records != nil, scanComplete: complete)
    }
}
