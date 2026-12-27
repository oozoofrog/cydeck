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
public struct ImpulseBuffer: Sendable, Equatable {
    public static let capacity = 8

    public let peerID: UUID
    public private(set) var slots: [CollaborationImpulse] = []
    public private(set) var sequence: UInt64 = 0
    /// Sequences up to this one were written. A later equal exchange starts a new count.
    private var written: UInt64 = 0

    public init(peerID: UUID) { self.peerID = peerID }

    public mutating func record(_ exchange: Exchange, uptimeNS: UInt64) {
        sequence &+= 1
        if let index = slots.firstIndex(where: { $0.exchange == exchange }) {
            let old = slots[index]
            let count = old.sequence > written ? (old.count == .max ? .max : old.count + 1) : 1
            slots[index] = .init(peerID: peerID, sequence: sequence, uptimeNS: uptimeNS, exchange: exchange, count: count)
            return
        }
        let impulse = CollaborationImpulse(peerID: peerID, sequence: sequence, uptimeNS: uptimeNS, exchange: exchange)
        guard slots.count >= Self.capacity else { return slots.append(impulse) }
        // Full: the oldest slot of the lowest priority goes, unless the new exchange ranks below all of them.
        let weakest = slots.indices.min { (slots[$0].exchange.priority, slots[$0].sequence) < (slots[$1].exchange.priority, slots[$1].sequence) }!
        if slots[weakest].exchange.priority <= exchange.priority { slots[weakest] = impulse }
    }

    /// The slots are on disk now.
    public mutating func markWritten() { written = sequence }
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

    public init(peerID: UUID, server: ProcessKey?, parent: ProcessKey?, clientName: String, clientVersion: String?,
                protocolVersion: String, managed: Bool, phase: LinkPhase, evidence: LinkEvidence, pathMatch: IdentityMatch,
                buildMatch: IdentityMatch, connectedAt: Date, lastSeenAt: Date, lastToolCallAt: Date?, reverseReplyAt: Date?,
                target: String? = nil) {
        self.peerID = peerID; self.server = server; self.parent = parent; self.clientName = clientName
        self.clientVersion = clientVersion; self.protocolVersion = protocolVersion; self.managed = managed; self.phase = phase
        self.evidence = evidence; self.pathMatch = pathMatch; self.buildMatch = buildMatch; self.connectedAt = connectedAt
        self.lastSeenAt = lastSeenAt; self.lastToolCallAt = lastToolCallAt; self.reverseReplyAt = reverseReplyAt; self.target = target
    }

    /// A proven server that completed the handshake.
    public var isActive: Bool { server != nil && phase == .connected }

    func with(phase: LinkPhase, evidence: LinkEvidence) -> PeerLink {
        PeerLink(peerID: peerID, server: server, parent: parent, clientName: clientName, clientVersion: clientVersion,
                 protocolVersion: protocolVersion, managed: managed, phase: phase, evidence: evidence, pathMatch: pathMatch,
                 buildMatch: buildMatch, connectedAt: connectedAt, lastSeenAt: lastSeenAt, lastToolCallAt: lastToolCallAt,
                 reverseReplyAt: reverseReplyAt, target: target)
    }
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
    /// Distinct proven peers with a completed handshake, counted before `peers` was cut.
    public let activePeerCount: Int
    public let omittedPeers: Int
    /// Exchanges not reported before, in the order of `Exchange.priority`, then time.
    public let impulses: [CollaborationImpulse]
    public let targets: [TargetLinks]
    /// False when the last registry read failed. The peers are then the last known ones.
    public let registryAvailable: Bool

    public init(bootID: String, peers: [PeerLink] = [], activePeerCount: Int = 0, omittedPeers: Int = 0,
                impulses: [CollaborationImpulse] = [], targets: [TargetLinks] = [], registryAvailable: Bool = true) {
        self.bootID = bootID; self.peers = peers; self.activePeerCount = activePeerCount; self.omittedPeers = omittedPeers
        self.impulses = impulses; self.targets = targets; self.registryAvailable = registryAvailable
    }

    private enum CodingKeys: String, CodingKey { case bootID, peers, activePeerCount, omittedPeers, impulses, targets, registryAvailable }

    /// Reads a snapshot of another version: a peer, impulse or target it cannot decode is left out and counted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bootID = (try? c.decode(String.self, forKey: .bootID)) ?? ""
        let rows = (try? c.decode([Tolerant<PeerLink>].self, forKey: .peers)) ?? []
        peers = rows.compactMap(\.value)
        activePeerCount = (try? c.decode(Int.self, forKey: .activePeerCount)) ?? peers.count(where: \.isActive)
        omittedPeers = ((try? c.decode(Int.self, forKey: .omittedPeers)) ?? 0) + rows.count - peers.count
        impulses = ((try? c.decode([Tolerant<CollaborationImpulse>].self, forKey: .impulses)) ?? []).compactMap(\.value)
        targets = ((try? c.decode([Tolerant<TargetLinks>].self, forKey: .targets)) ?? []).compactMap(\.value)
        registryAvailable = (try? c.decode(Bool.self, forKey: .registryAvailable)) ?? true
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
    }

    public var layout: Layout {
        Layout(bootID: bootID, peers: peers.map {
            .init(peerID: $0.peerID, verified: $0.server != nil, clientName: $0.clientName, clientVersion: $0.clientVersion,
                  protocolVersion: $0.protocolVersion, managed: $0.managed, phase: $0.phase, evidence: $0.evidence,
                  pathMatch: $0.pathMatch, buildMatch: $0.buildMatch, target: $0.target)
        }, activePeerCount: activePeerCount, omittedPeers: omittedPeers, targets: targets, registryAvailable: registryAvailable)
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
        /// The validated parent, nil when it is gone or was not checked.
        public var parent: ProcessKey?
        /// The registration target the caller assigned. An ambiguous name stays nil.
        public var target: String?

        public init(presence: ActivityStore.Presence, proof: Proof, parent: ProcessKey? = nil, target: String? = nil) {
            self.presence = presence; self.proof = proof; self.parent = parent; self.target = target
        }
    }

    public struct Input: Sendable, Equatable {
        public var bootID: String
        /// `Proc.nowNs()` of this pass.
        public var uptimeNS: UInt64
        /// Nil when the registry could not be read. A failed read never detaches a peer.
        public var records: [Record]?
        public var registrations: [RegistrationHint]
        /// The build of the reader, to compare with a peer that does not know the installed build.
        public var referenceBuildID: String?

        public init(bootID: String, uptimeNS: UInt64, records: [Record]?, registrations: [RegistrationHint] = [],
                    referenceBuildID: String? = nil) {
            self.bootID = bootID; self.uptimeNS = uptimeNS; self.records = records; self.registrations = registrations
            self.referenceBuildID = referenceBuildID
        }
    }

    public static let defaultPeerLimit = 16
    public static let defaultImpulseLimit = 32
    /// Traffic within this awake time makes a completed link `healthy`.
    public static let recentNS: UInt64 = 10_000_000_000

    public var peerLimit: Int
    public var impulseLimit: Int
    /// False: the first pass only notes what exists and reports no impulse, so a panel that opens does not replay
    /// history.
    public var replaysFirstPass: Bool

    private var bootID: String?
    private var seeded = false
    /// The highest sequence reported per peer.
    private var seen: [UUID: UInt64] = [:]
    /// The links of the last pass that can detach, by peer.
    private var live: [UUID: PeerLink] = [:]
    /// Rows shown once after their peer left.
    private var leaving: [UUID: PeerLink] = [:]
    private var last: CollaborationSnapshot?

    public init(peerLimit: Int = CollaborationReducer.defaultPeerLimit, impulseLimit: Int = CollaborationReducer.defaultImpulseLimit,
                replaysFirstPass: Bool = false) {
        self.peerLimit = max(0, peerLimit); self.impulseLimit = max(0, impulseLimit); self.replaysFirstPass = replaysFirstPass
    }

    /// A stable id for a record of a build without peer ids: the same process gives the same id.
    public static func legacyPeerID(pid: Int32, startToken: String?) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = 0x43; bytes[1] = 0x59; bytes[2] = 0x44; bytes[3] = 0x4B
        withUnsafeBytes(of: UInt32(bitPattern: pid).bigEndian) { for (i, b) in $0.enumerated() { bytes[4 + i] = b } }
        withUnsafeBytes(of: (startToken.flatMap(UInt64.init) ?? 0).bigEndian) { for (i, b) in $0.enumerated() { bytes[8 + i] = b } }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// A client-controlled label as a panel may show it: printable, at most 64 characters, never empty.
    public static func label(_ text: String?) -> String {
        let printable = String((text ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        let trimmed = String(printable.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        return trimmed.isEmpty ? "unknown" : trimmed
    }

    public mutating func reduce(_ input: Input) -> CollaborationSnapshot {
        if bootID != input.bootID {
            // Sequences and pids of another boot mean nothing. Nothing of it detaches.
            bootID = input.bootID
            seeded = false; seen = [:]; live = [:]; leaving = [:]; last = nil
        }
        guard let records = input.records else {
            // Unknown, not gone: keep the last facts, report no exchange, detach nobody.
            let kept = last ?? CollaborationSnapshot(bootID: input.bootID)
            let snapshot = CollaborationSnapshot(bootID: kept.bootID, peers: kept.peers, activePeerCount: kept.activePeerCount,
                                                 omittedPeers: kept.omittedPeers, impulses: [], targets: kept.targets,
                                                 registryAvailable: false)
            last = snapshot
            return snapshot
        }

        var links: [UUID: PeerLink] = [:]
        var fresh: [CollaborationImpulse] = []
        var terminal: [UUID: UInt64] = [:]
        for record in records where record.proof != .dead {
            let p = record.presence
            // A record of another boot that a reader still let through proves nothing here.
            if let boot = p.bootID, !boot.isEmpty, boot != input.bootID { continue }
            let id = p.peerID.flatMap(UUID.init(uuidString:)) ?? Self.legacyPeerID(pid: p.pid, startToken: p.startToken)
            guard links[id] == nil else { continue }
            let proven = record.proof == .verified || record.proof == .legacy
            let impulses = (p.impulses ?? []).prefix(ImpulseBuffer.capacity).filter { $0.peerID == id && $0.exchange != .peerDetached }
            let newest = impulses.map(\.uptimeNS).filter { $0 <= input.uptimeNS }.max()
            let phase: LinkPhase = record.proof == .legacy ? .observedWithoutReady : p.phase ?? .checking
            var evidence = p.evidence ?? .unknown
            if evidence == .unknown || evidence == .healthy {
                let recent = newest.map { input.uptimeNS - $0 <= Self.recentNS } ?? false
                evidence = record.proof == .verified && phase == .connected && recent ? .healthy : .unknown
            }
            var build = p.buildMatch ?? .unknown
            if build == .unknown, let mine = input.referenceBuildID, let theirs = p.serverBuildID { build = mine == theirs ? .same : .different }
            links[id] = PeerLink(
                peerID: id, server: proven ? p.startToken.map { ProcessKey(pid: p.pid, startToken: $0) } : nil,
                parent: proven ? record.parent : nil, clientName: Self.label(p.client ?? p.name),
                clientVersion: p.clientVersion.map(Self.label), protocolVersion: Self.label(p.protocolVersion),
                managed: p.managed ?? false, phase: phase, evidence: evidence, pathMatch: p.pathMatch ?? .unknown, buildMatch: build,
                connectedAt: p.connectedAt, lastSeenAt: p.lastSeenAt ?? p.lastSeen, lastToolCallAt: p.lastToolCallAt,
                reverseReplyAt: p.reverseReplyAt, target: record.target)
            let mark = seen[id] ?? 0
            for impulse in impulses where impulse.sequence > mark && impulse.uptimeNS <= input.uptimeNS { fresh.append(impulse) }
            terminal[id] = max(mark, impulses.map(\.sequence).max() ?? 0)
        }
        for (id, sequence) in terminal { seen[id] = sequence }

        // A row that left in the last pass is gone now. A peer that was live and is absent from a read that worked
        // detaches once.
        leaving = [:]
        for (id, link) in live where links[id] == nil {
            let sequence = (seen[id] ?? 0) &+ 1
            fresh.append(.init(peerID: id, sequence: sequence, uptimeNS: input.uptimeNS, exchange: .peerDetached))
            leaving[id] = link.with(phase: .disconnected, evidence: .unknown)
            seen[id] = nil
        }
        live = links

        if !seeded {
            seeded = true
            if !replaysFirstPass { fresh = [] }
        }

        let shown = (Array(links.values) + Array(leaving.values)).sorted {
            ($0.connectedAt, $0.peerID.uuidString) < ($1.connectedAt, $1.peerID.uuidString)
        }
        let active = links.values.count(where: \.isActive)
        let ordered = fresh.sorted { a, b in
            if a.exchange.priority != b.exchange.priority { return a.exchange.priority > b.exchange.priority }
            return (a.uptimeNS, a.peerID.uuidString, a.sequence) < (b.uptimeNS, b.peerID.uuidString, b.sequence)
        }
        var counts: [String: (all: Int, active: Int)] = [:]
        for link in links.values {
            guard let target = link.target else { continue }
            counts[target, default: (0, 0)].all += 1
            if link.isActive { counts[target]!.active += 1 }
        }
        var hints: [String: RegistrationHint.State] = [:]
        for hint in input.registrations where hints[hint.target] == nil { hints[hint.target] = hint.state }
        let targets = Set(counts.keys).union(hints.keys).sorted().map {
            TargetLinks(target: $0, registration: hints[$0] ?? .unknown, peerCount: counts[$0]?.all ?? 0, activePeerCount: counts[$0]?.active ?? 0)
        }
        let snapshot = CollaborationSnapshot(bootID: input.bootID, peers: Array(shown.prefix(peerLimit)), activePeerCount: active,
                                             omittedPeers: max(0, shown.count - peerLimit), impulses: Array(ordered.prefix(impulseLimit)),
                                             targets: targets, registryAvailable: true)
        last = snapshot
        return snapshot
    }
}
