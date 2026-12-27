import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// Semantic health tier of an MCP collaboration link or aggregate, independent of config registration.
enum CollaborationLinkHealth: String, Sendable, Equatable, Hashable, CaseIterable {
    case idle
    case checking
    case connected
    case healthy
    case unverified
    case stale
    case degradedFault

    /// Precedence when aggregating multiple peers onto one rail or target row.
    var severity: Int {
        switch self {
        case .degradedFault: 6
        case .stale: 5
        case .unverified: 4
        case .checking: 3
        case .healthy: 2
        case .connected: 1
        case .idle: 0
        }
    }

    var localizedLabel: String {
        switch self {
        case .idle: L10n.text("agent.idle")
        case .checking: L10n.text("collab.checking")
        case .connected: L10n.text("collab.connected")
        case .healthy: L10n.text("collab.healthy")
        case .unverified: L10n.text("collab.unverified")
        case .stale: L10n.text("collab.stale")
        case .degradedFault: L10n.text("collab.degraded")
        }
    }
}

extension CollaborationFault {
    var localizedLabel: String {
        switch self {
        case .outputFailed: L10n.text("collab.fault.outputFailed")
        case .registryUnavailable: L10n.text("collab.fault.registryUnavailable")
        case .clientCheckFailed: L10n.text("collab.fault.clientCheckFailed")
        case .protocolMismatch: L10n.text("collab.fault.protocolMismatch")
        }
    }
}

/// Menu-only projection of a single live or just-detached MCP peer.
struct CollaborationPeerSummary: Sendable, Equatable, Hashable {
    let peerID: UUID
    let clientName: String
    let clientVersion: String?
    let target: AgentTarget?
    let phase: LinkPhase
    let evidence: LinkEvidence
    let verified: Bool
    let parentVerified: Bool
    let pathMatch: IdentityMatch
    let buildMatch: IdentityMatch
    let managed: Bool

    var isUnknownClient: Bool { target == nil && phase != .disconnected }
    var hasBuildMismatch: Bool { buildMatch == .different }
    var hasPathMismatch: Bool { pathMatch == .different }
    var hasDrift: Bool { hasBuildMismatch || hasPathMismatch }

    var fault: CollaborationFault? {
        if case .degraded(let fault) = evidence { return fault }
        return nil
    }

    var health: CollaborationLinkHealth {
        if case .degraded = evidence { return .degradedFault }
        if evidence == .stale { return .stale }
        switch phase {
        case .disconnected:
            return .idle
        case .checking:
            return .checking
        case .observedWithoutReady:
            return .unverified
        case .connected:
            guard verified else { return .unverified }
            return evidence == .healthy ? .healthy : .connected
        }
    }

    func reasonText() -> String? {
        if let fault { return fault.localizedLabel }
        if phase == .disconnected { return L10n.text("collab.detached") }
        var parts: [String] = []
        switch health {
        case .degradedFault: parts.append(L10n.text("collab.degraded"))
        case .stale: parts.append(L10n.text("collab.stale"))
        case .unverified: parts.append(L10n.text("collab.unverified"))
        case .checking: parts.append(L10n.text("collab.checking"))
        case .healthy: parts.append(L10n.text("collab.healthy"))
        case .connected: parts.append(L10n.text("collab.connected"))
        case .idle: break
        }
        if hasDrift { parts.append(L10n.text("collab.drift")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Menu-only aggregate for one known `AgentTarget`.
struct CollaborationTargetSummary: Sendable, Equatable, Hashable {
    let target: AgentTarget
    let peerCount: Int
    let activePeerCount: Int
    let unprovenCount: Int
    let health: CollaborationLinkHealth
    let hasDrift: Bool
    let fault: CollaborationFault?

    func badgeText() -> String? {
        guard peerCount > 0 || health != .idle || hasDrift || fault != nil else { return nil }
        var parts: [String] = []
        if let fault {
            parts.append(fault.localizedLabel)
        } else if health != .idle {
            parts.append(health.localizedLabel)
        }
        if hasDrift { parts.append(L10n.text("collab.drift")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Menu-only summary for one unknown MCP client group.
struct CollaborationUnknownClient: Sendable, Equatable, Hashable {
    let name: String
    let count: Int
    let health: CollaborationLinkHealth
    let hasDrift: Bool
    let unproven: Bool
    let fault: CollaborationFault?

    func detailLabel() -> String {
        var parts = [L10n.text("client.sessions", count)]
        if let fault {
            parts.append(fault.localizedLabel)
        } else if health != .idle && health != .connected {
            parts.append(health.localizedLabel)
        } else if unproven {
            parts.append(L10n.text("collab.unverified"))
        }
        if hasDrift { parts.append(L10n.text("collab.drift")) }
        return parts.joined(separator: " · ")
    }
}

/// Persistent collaboration facts projected for both themes and their static variants.
struct CollaborationLinkSummary: Sendable, Equatable, Hashable {
    let activePeerCount: Int
    let totalPeerCount: Int
    let omittedPeers: Int
    let registryAvailable: Bool
    let scanComplete: Bool
    let overallHealth: CollaborationLinkHealth
    let hasBuildMismatch: Bool
    let hasPathMismatch: Bool
    let unprovenCount: Int
    let fault: CollaborationFault?
    let peers: [CollaborationPeerSummary]
    let targetSummaries: [AgentTarget: CollaborationTargetSummary]
    let unknownClients: [CollaborationUnknownClient]

    var hasDrift: Bool { hasBuildMismatch || hasPathMismatch }
    /// Count of verified ready (`connected` with proven server) peers. Never falls back to checking/unverified counts.
    var activeCount: Int { activePeerCount }
    var countBadgeText: String? {
        guard activePeerCount > 0 else { return nil }
        return activePeerCount > 99 ? "99+" : "\(activePeerCount)"
    }
    var showsRailIndicator: Bool {
        overallHealth != .idle || hasDrift || !scanComplete || !registryAvailable || omittedPeers > 0
    }

    static let empty = CollaborationLinkSummary(
        activePeerCount: 0, totalPeerCount: 0, omittedPeers: 0, registryAvailable: true, scanComplete: true,
        overallHealth: .idle, hasBuildMismatch: false, hasPathMismatch: false, unprovenCount: 0, fault: nil,
        peers: [], targetSummaries: [:], unknownClients: []
    )

    init(activePeerCount: Int, totalPeerCount: Int, omittedPeers: Int, registryAvailable: Bool, scanComplete: Bool,
         overallHealth: CollaborationLinkHealth, hasBuildMismatch: Bool, hasPathMismatch: Bool, unprovenCount: Int,
         fault: CollaborationFault?, peers: [CollaborationPeerSummary],
         targetSummaries: [AgentTarget: CollaborationTargetSummary], unknownClients: [CollaborationUnknownClient]) {
        self.activePeerCount = activePeerCount
        self.totalPeerCount = totalPeerCount
        self.omittedPeers = omittedPeers
        self.registryAvailable = registryAvailable
        self.scanComplete = scanComplete
        self.overallHealth = overallHealth
        self.hasBuildMismatch = hasBuildMismatch
        self.hasPathMismatch = hasPathMismatch
        self.unprovenCount = unprovenCount
        self.fault = fault
        self.peers = peers
        self.targetSummaries = targetSummaries
        self.unknownClients = unknownClients
    }

    init(snapshot: CollaborationSnapshot, legacyAgents: [ActivityStore.Presence] = []) {
        let usesCollaboration = !snapshot.bootID.isEmpty || !snapshot.peers.isEmpty
            || snapshot.activePeerCount > 0 || snapshot.omittedPeers > 0
            || !snapshot.registryAvailable || !snapshot.scanComplete

        guard usesCollaboration else {
            // Compatibility projection when a fixture populates only legacy `screen.agents`.
            guard !legacyAgents.isEmpty else {
                self = .empty
                return
            }
            var targetCounts: [AgentTarget: Int] = [:]
            var unknownCounts: [String: Int] = [:]
            for presence in legacyAgents {
                if let target = AppModel.target(of: presence) {
                    targetCounts[target, default: 0] += 1
                } else {
                    let name = CollaborationReducer.label(presence.client ?? presence.name)
                    unknownCounts[name, default: 0] += 1
                }
            }
            let targetSummaries = Dictionary(uniqueKeysWithValues: targetCounts.map { target, count in
                (target, CollaborationTargetSummary(target: target, peerCount: count, activePeerCount: count,
                                                    unprovenCount: 0, health: .connected, hasDrift: false, fault: nil))
            })
            let unknowns = unknownCounts
                .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                .map { CollaborationUnknownClient(name: $0.key, count: $0.value, health: .connected,
                                                  hasDrift: false, unproven: false, fault: nil) }
            self.init(activePeerCount: legacyAgents.count, totalPeerCount: legacyAgents.count, omittedPeers: 0,
                      registryAvailable: true, scanComplete: true, overallHealth: .connected, hasBuildMismatch: false,
                      hasPathMismatch: false, unprovenCount: 0, fault: nil, peers: [],
                      targetSummaries: targetSummaries, unknownClients: unknowns)
            return
        }

        let summaries: [CollaborationPeerSummary] = snapshot.peers.map { peer in
            let resolvedTarget = peer.target.flatMap(AgentTarget.init(rawValue:))
                ?? AppModel.target(client: peer.clientName)
            return CollaborationPeerSummary(
                peerID: peer.peerID,
                clientName: peer.clientName,
                clientVersion: peer.clientVersion,
                target: resolvedTarget,
                phase: peer.phase,
                evidence: peer.evidence,
                verified: peer.server != nil,
                parentVerified: peer.parent != nil,
                pathMatch: peer.pathMatch,
                buildMatch: peer.buildMatch,
                managed: peer.managed
            )
        }
        let livePeers = summaries.filter { $0.phase != .disconnected }
        let unprovenCount = livePeers.count(where: { !$0.verified || !$0.parentVerified || $0.phase == .observedWithoutReady })
        let hasBuildMismatch = livePeers.contains(where: \.hasBuildMismatch)
        let hasPathMismatch = livePeers.contains(where: \.hasPathMismatch)
        let firstFault: CollaborationFault? = livePeers.compactMap(\.fault).first
            ?? (snapshot.registryAvailable ? nil : .registryUnavailable)

        let worstPeerHealth = livePeers.map(\.health).max(by: { $0.severity < $1.severity }) ?? .idle
        let overall: CollaborationLinkHealth
        if !snapshot.registryAvailable || worstPeerHealth == .degradedFault {
            overall = .degradedFault
        } else if worstPeerHealth == .stale {
            overall = .stale
        } else if worstPeerHealth == .unverified || (!snapshot.scanComplete && livePeers.isEmpty) {
            overall = .unverified
        } else if !snapshot.scanComplete || snapshot.omittedPeers > 0 {
            overall = worstPeerHealth == .checking ? .checking : .unverified
        } else if worstPeerHealth == .checking {
            overall = .checking
        } else if livePeers.contains(where: { $0.health == .healthy }) {
            overall = .healthy
        } else if snapshot.activePeerCount > 0 || !livePeers.isEmpty {
            overall = .connected
        } else {
            overall = .idle
        }

        var targetMap: [AgentTarget: [CollaborationPeerSummary]] = [:]
        var unknownMap: [String: [CollaborationPeerSummary]] = [:]
        for peer in livePeers {
            if let target = peer.target {
                targetMap[target, default: []].append(peer)
            } else {
                unknownMap[peer.clientName, default: []].append(peer)
            }
        }
        // Authoritative pre-truncation per-target totals from `snapshot.targets` (covers > 16 peers and targets with
        // no visible row in the 16-row display cap).
        var snapshotTargets: [AgentTarget: TargetLinks] = [:]
        for entry in snapshot.targets {
            if let target = AgentTarget(rawValue: entry.target) {
                snapshotTargets[target] = entry
            }
        }
        var targetSummaries: [AgentTarget: CollaborationTargetSummary] = [:]
        for target in Set(targetMap.keys).union(snapshotTargets.keys) {
            let rows = targetMap[target] ?? []
            let coreTotals = snapshotTargets[target]
            let peerCount = max(coreTotals?.peerCount ?? 0, rows.count)
            let active = max(coreTotals?.activePeerCount ?? 0, rows.count(where: { $0.verified && $0.phase == .connected }))
            guard peerCount > 0 || active > 0 || !rows.isEmpty else { continue }
            let unproven = rows.count(where: { !$0.verified || $0.phase == .observedWithoutReady })
            let health: CollaborationLinkHealth = if !rows.isEmpty {
                rows.map(\.health).max(by: { $0.severity < $1.severity }) ?? .idle
            } else if active > 0 {
                .connected
            } else if peerCount > 0 {
                .unverified
            } else {
                .idle
            }
            let drift = rows.contains(where: \.hasDrift)
            let fault = rows.compactMap(\.fault).first
            targetSummaries[target] = CollaborationTargetSummary(
                target: target, peerCount: peerCount, activePeerCount: active, unprovenCount: unproven,
                health: health, hasDrift: drift, fault: fault
            )
        }
        let unknowns: [CollaborationUnknownClient] = unknownMap
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            .map { name, rows in
                let health = rows.map(\.health).max(by: { $0.severity < $1.severity }) ?? .connected
                let drift = rows.contains(where: \.hasDrift)
                let unproven = rows.contains(where: { !$0.verified || $0.phase == .observedWithoutReady })
                let fault = rows.compactMap(\.fault).first
                return CollaborationUnknownClient(name: name, count: rows.count, health: health,
                                                  hasDrift: drift, unproven: unproven, fault: fault)
            }

        self.init(
            activePeerCount: snapshot.activePeerCount,
            totalPeerCount: livePeers.count,
            omittedPeers: snapshot.omittedPeers,
            registryAvailable: snapshot.registryAvailable,
            scanComplete: snapshot.scanComplete,
            overallHealth: overall,
            hasBuildMismatch: hasBuildMismatch,
            hasPathMismatch: hasPathMismatch,
            unprovenCount: unprovenCount,
            fault: firstFault,
            peers: summaries,
            targetSummaries: targetSummaries,
            unknownClients: unknowns
        )
    }

    /// Concise localized badges for partial scan, overflow, registry denial, or binary drift.
    func detailBadges() -> [String] {
        var badges: [String] = []
        if !registryAvailable {
            badges.append(L10n.text("collab.registryUnavailable"))
        } else if let fault {
            badges.append(fault.localizedLabel)
        }
        if !scanComplete && registryAvailable {
            badges.append(L10n.text("collab.partialScan"))
        }
        if omittedPeers > 0 {
            badges.append(L10n.text("collab.omitted", omittedPeers))
        }
        if hasDrift {
            badges.append(L10n.text("collab.drift"))
        }
        return badges
    }

    /// Primary localized summary line (verified active count + state/fault) without secondary badges so narrow headers never truncate.
    /// Never labels checking or unverified peers as active sessions when `activePeerCount == 0`.
    func primaryHeaderLine() -> String {
        let base = activePeerCount == 0 ? L10n.text("agent.idle") : L10n.text("agent.active", activePeerCount)
        if !registryAvailable {
            return base + " · " + L10n.text("collab.registryUnavailable")
        }
        if let fault {
            return base + " · " + fault.localizedLabel
        }
        if overallHealth != .idle {
            return base + " · " + overallHealth.localizedLabel
        }
        return base
    }

    /// Secondary badges (partial scan, overflow, CLI drift) shown on a dedicated sub-line or bottom strip.
    func secondaryBadges() -> [String] {
        var badges: [String] = []
        if !scanComplete && registryAvailable {
            badges.append(L10n.text("collab.partialScan"))
        }
        if omittedPeers > 0 {
            badges.append(L10n.text("collab.omitted", omittedPeers))
        }
        if hasDrift {
            badges.append(L10n.text("collab.drift"))
        }
        return badges
    }

    /// Full localized summary line for Accessibility and single-line contexts.
    func headerLine() -> String {
        let primary = primaryHeaderLine()
        let extra = secondaryBadges()
        return extra.isEmpty ? primary : primary + " · " + extra.joined(separator: " · ")
    }

    /// Localized VoiceOver summary exposed on focus (never announced live per MCP call).
    func railAccessibilitySummary() -> String? {
        guard showsRailIndicator || activePeerCount > 0 else { return nil }
        var parts: [String] = []
        if overallHealth != .idle {
            parts.append(L10n.text("collab.railSummary", overallHealth.localizedLabel))
        }
        for badge in detailBadges() {
            parts.append(badge)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Static summary of the most recent observed MCP exchange (for Low Power / Reduce Motion / Increase Contrast).
struct CollaborationExchangeSummary: Sendable, Equatable, Hashable {
    let peerID: UUID
    let target: AgentTarget?
    let exchange: Exchange
    let count: UInt16

    var directionGlyph: String {
        switch exchange {
        case .inboundRequest: "←"
        case .outboundTelemetry: "→"
        case .mutualHealthCheck: "⇄"
        case .handshake: "✓"
        case .peerDetached: "×"
        case .degradedFault: "!"
        }
    }

    func shortLabel() -> String {
        let countText = "\(max(1, count))"
        switch exchange {
        case .inboundRequest: return directionGlyph + " " + L10n.text("collab.exchange.in", countText)
        case .outboundTelemetry: return directionGlyph + " " + L10n.text("collab.exchange.out", countText)
        case .mutualHealthCheck: return directionGlyph + " " + L10n.text("collab.exchange.health", countText)
        case .handshake: return directionGlyph + " " + L10n.text("collab.exchange.handshake")
        case .peerDetached: return directionGlyph + " " + L10n.text("collab.exchange.detached")
        case .degradedFault: return directionGlyph + " " + L10n.text("collab.exchange.fault")
        }
    }
}

/// One bounded 600 ms GPU-clock impulse cue.
struct CollaborationCue: Sendable, Equatable, Hashable {
    static let defaultDuration: Float = 0.6
    static let defaultDurationSeconds: Double = 0.6

    let peerID: UUID
    let target: AgentTarget?
    let exchange: Exchange
    let count: UInt16
    let startTime: Double
    let duration: Float
    /// Non-nil only in deterministic offscreen snapshot previews so static 2x PNGs capture mid-window decay.
    let pinnedWeight: Float?

    init(peerID: UUID, target: AgentTarget?, exchange: Exchange, count: UInt16 = 1,
         startTime: Double, duration: Float = CollaborationCue.defaultDuration, pinnedWeight: Float? = nil) {
        self.peerID = peerID
        self.target = target
        self.exchange = exchange
        self.count = count
        self.startTime = startTime
        self.duration = duration
        self.pinnedWeight = pinnedWeight
    }

    /// `max(0, 1 - elapsed / 0.6)` linear decay weight for elapsed seconds at or after receipt.
    static func weight(elapsed: Double, duration: Double = defaultDurationSeconds) -> Float {
        guard duration > 0, elapsed >= 0, elapsed < duration else { return 0 }
        return Float(max(0, min(1, 1 - elapsed / duration)))
    }

    func isActive(at gpuNow: Double) -> Bool {
        if let pinnedWeight { return pinnedWeight > 0 }
        return gpuNow >= startTime && gpuNow < startTime + Double(duration)
    }
}

/// Coalesced cues for one panel render: at most 1 rail cue + 1 cue per visible target/peer row.
struct CollaborationCueBatch: Sendable, Equatable, Hashable {
    var railCue: CollaborationCue?
    var rowCues: [AgentTarget: CollaborationCue]
    var peerCues: [UUID: CollaborationCue]
    var lastExchange: CollaborationExchangeSummary?

    static let empty = CollaborationCueBatch(railCue: nil, rowCues: [:], peerCues: [:], lastExchange: nil)

    var hasActiveCues: Bool { railCue != nil || !rowCues.isEmpty || !peerCues.isEmpty }
    var hasPinnedCues: Bool {
        railCue?.pinnedWeight != nil
            || rowCues.values.contains { $0.pinnedWeight != nil }
            || peerCues.values.contains { $0.pinnedWeight != nil }
    }

    mutating func dropActiveCues() {
        railCue = nil
        rowCues = [:]
        peerCues = [:]
    }
}

/// Host-owned exposed-only tracker that seeds high-water marks on attach and derives one 600 ms GPU-clock window
/// per unseen impulse observed within 4 s of source `uptimeNS`. Never replays history, never invents mutual health
/// checks, bounds retained marks, and clears summaries cleanly across boot changes.
struct CollaborationCueTracker: Sendable, Equatable {
    static let maxImpulseAgeNS: UInt64 = 4_000_000_000
    static let windowDuration: Double = 0.6
    static let maxHighWaterMarks = 256

    private(set) var bootID: String = ""
    private(set) var seeded: Bool = false
    private(set) var highWater: [UUID: UInt64] = [:]
    private var activeCues: [UUID: CollaborationCue] = [:]
    private(set) var lastExchange: CollaborationExchangeSummary?

    init() {}

    mutating func dropActiveCues() {
        activeCues.removeAll()
    }

    struct IngestResult: Sendable, Equatable {
        var batch: CollaborationCueBatch
        /// True ONLY when a genuinely new animated cue was created (never on repeated snapshots or passive expiry).
        var acceptedNewCue: Bool
        /// True when a new boot invalidated prior cues and summaries so the host clears active GPU motion layers.
        var bootChanged: Bool
    }

    /// Processes a snapshot. Preserves Core's explicit `Exchange` values without promoting mixed traffic.
    @discardableResult
    mutating func ingest(_ snapshot: CollaborationSnapshot, nowUptimeNS: UInt64, gpuNow: Double,
                         animated: Bool) -> IngestResult {
        guard !snapshot.bootID.isEmpty else {
            return IngestResult(batch: .empty, acceptedNewCue: false, bootChanged: false)
        }
        let targetByPeer: [UUID: AgentTarget] = Dictionary(uniqueKeysWithValues: snapshot.peers.compactMap { peer in
            let target = peer.target.flatMap(AgentTarget.init(rawValue:)) ?? AppModel.target(client: peer.clientName)
            return target.map { (peer.peerID, $0) }
        })

        // Reboot or first attach: seed high-water marks WITHOUT replaying historical impulses.
        if !seeded || snapshot.bootID != bootID {
            let wasBootChange = seeded && snapshot.bootID != bootID
            bootID = snapshot.bootID
            seeded = true
            highWater.removeAll()
            activeCues.removeAll()
            lastExchange = nil
            for impulse in snapshot.impulses {
                let prev = highWater[impulse.peerID] ?? 0
                if impulse.sequence > prev { highWater[impulse.peerID] = impulse.sequence }
            }
            boundHighWater(livePeers: Set(snapshot.peers.map(\.peerID)),
                           impulsePeers: Set(snapshot.impulses.map(\.peerID)))
            if let top = Self.selectBest(snapshot.impulses) {
                lastExchange = CollaborationExchangeSummary(peerID: top.peerID, target: targetByPeer[top.peerID],
                                                            exchange: top.exchange, count: top.count)
            }
            return IngestResult(batch: batch(at: gpuNow, peers: snapshot.peers),
                                acceptedNewCue: false, bootChanged: wasBootChange)
        }

        // Drop expired cues from local map before evaluating incoming impulses.
        activeCues = activeCues.filter { $0.value.isActive(at: gpuNow) }

        var acceptedNew = false
        var freshByPeer: [UUID: [CollaborationImpulse]] = [:]
        // Collect strictly unseen, non-future impulses in sequence order.
        let ordered = snapshot.impulses.sorted { ($0.sequence, $0.uptimeNS) < ($1.sequence, $1.uptimeNS) }
        for impulse in ordered {
            guard impulse.uptimeNS <= nowUptimeNS else { continue }
            let mark = highWater[impulse.peerID] ?? 0
            guard impulse.sequence > mark else { continue }
            highWater[impulse.peerID] = impulse.sequence
            freshByPeer[impulse.peerID, default: []].append(impulse)
        }

        // Evict marks of absent peers ONLY when the scan is complete, authoritative, AND untruncated (`omittedPeers == 0`),
        // and NEVER evict any peer still referenced by `snapshot.impulses` (prevents 17th-peer replay inside the 4 s window).
        let livePeerIDs = Set(snapshot.peers.map(\.peerID))
        let impulsePeerIDs = Set(snapshot.impulses.map(\.peerID))
        let protectedIDs = livePeerIDs.union(impulsePeerIDs)
        if snapshot.scanComplete && snapshot.registryAvailable && snapshot.omittedPeers == 0 {
            highWater = highWater.filter { protectedIDs.contains($0.key) }
        }
        boundHighWater(livePeers: livePeerIDs, impulsePeers: impulsePeerIDs)

        // Update static last-exchange summary from the highest-priority newly seen impulse (same selection rule as animated).
        let allFresh = freshByPeer.values.flatMap { $0 }
        if let bestFresh = Self.selectBest(allFresh) {
            lastExchange = CollaborationExchangeSummary(peerID: bestFresh.peerID, target: targetByPeer[bestFresh.peerID],
                                                        exchange: bestFresh.exchange, count: bestFresh.count)
        }

        guard animated else {
            activeCues.removeAll()
            return IngestResult(batch: batch(at: gpuNow, peers: snapshot.peers), acceptedNewCue: false, bootChanged: false)
        }

        for (peerID, impulses) in freshByPeer {
            // Skip expired (> 4 s) impulses.
            let timely = impulses.filter { nowUptimeNS - $0.uptimeNS <= Self.maxImpulseAgeNS }
            guard let chosen = Self.selectBest(timely) else { continue }
            let target = targetByPeer[peerID]
            if let existing = activeCues[peerID], existing.isActive(at: gpuNow) {
                // Upgrade priority within the window without endlessly extending equal/lower traffic.
                if chosen.exchange.priority > existing.exchange.priority {
                    activeCues[peerID] = CollaborationCue(peerID: peerID, target: target, exchange: chosen.exchange,
                                                          count: chosen.count, startTime: gpuNow,
                                                          duration: Float(Self.windowDuration))
                    acceptedNew = true
                }
            } else {
                activeCues[peerID] = CollaborationCue(peerID: peerID, target: target, exchange: chosen.exchange,
                                                      count: chosen.count, startTime: gpuNow,
                                                      duration: Float(Self.windowDuration))
                acceptedNew = true
            }
        }

        return IngestResult(batch: batch(at: gpuNow, peers: snapshot.peers), acceptedNewCue: acceptedNew, bootChanged: false)
    }

    func batch(at gpuNow: Double, peers: [PeerLink]) -> CollaborationCueBatch {
        let visibleIDs = Set(peers.map(\.peerID))
        let live = activeCues.values.filter { $0.isActive(at: gpuNow) }
        func rank(_ a: CollaborationCue, _ b: CollaborationCue) -> Bool {
            if a.exchange.priority != b.exchange.priority { return a.exchange.priority > b.exchange.priority }
            let va = visibleIDs.contains(a.peerID), vb = visibleIDs.contains(b.peerID)
            if va != vb { return va }
            if a.startTime != b.startTime { return a.startTime > b.startTime }
            return a.peerID.uuidString < b.peerID.uuidString
        }
        let sorted = live.sorted(by: rank)
        let railCue = sorted.first
        var rowCues: [AgentTarget: CollaborationCue] = [:]
        var peerCues: [UUID: CollaborationCue] = [:]
        for cue in sorted {
            if peerCues[cue.peerID] == nil { peerCues[cue.peerID] = cue }
            if let target = cue.target, rowCues[target] == nil { rowCues[target] = cue }
        }
        return CollaborationCueBatch(railCue: railCue, rowCues: rowCues, peerCues: peerCues, lastExchange: lastExchange)
    }

    /// Enforces `maxHighWaterMarks` cleanly across both initial seed and steady-state ticks:
    /// drops absent stale IDs first, then non-live impulse IDs, preserving visible `livePeers` last.
    private mutating func boundHighWater(livePeers: Set<UUID>, impulsePeers: Set<UUID>) {
        guard highWater.count > Self.maxHighWaterMarks else { return }
        let protected = livePeers.union(impulsePeers)
        for key in highWater.keys.filter({ !protected.contains($0) }).sorted(by: { $0.uuidString < $1.uuidString }) {
            guard highWater.count > Self.maxHighWaterMarks else { return }
            highWater.removeValue(forKey: key)
        }
        for key in highWater.keys.filter({ !livePeers.contains($0) }).sorted(by: { (highWater[$0] ?? 0, $0.uuidString) < (highWater[$1] ?? 0, $1.uuidString) }) {
            guard highWater.count > Self.maxHighWaterMarks else { return }
            highWater.removeValue(forKey: key)
        }
        if highWater.count > Self.maxHighWaterMarks {
            let overflow = highWater.count - Self.maxHighWaterMarks
            for key in highWater.keys.sorted(by: { (highWater[$0] ?? 0, $0.uuidString) < (highWater[$1] ?? 0, $1.uuidString) }).prefix(overflow) {
                highWater.removeValue(forKey: key)
            }
        }
    }

    /// Selects the single highest-priority Core impulse without ever fabricating or promoting `.mutualHealthCheck`.
    private static func selectBest(_ impulses: [CollaborationImpulse]) -> CollaborationImpulse? {
        impulses.max { a, b in
            if a.exchange.priority != b.exchange.priority { return a.exchange.priority < b.exchange.priority }
            if a.uptimeNS != b.uptimeNS { return a.uptimeNS < b.uptimeNS }
            return a.sequence < b.sequence
        }
    }
}

// MARK: - Zero-Layout GPU Motion Layer Addressing

/// Fixed-size GPU opacity channels driven by `SwiftalHostView.playSpatialTransition` with zero root rebuilds or layouts.
enum CollaborationMotionChannel: String, CaseIterable, Sendable, Hashable {
    case inbound = "in"
    case outbound = "out"
    case fault = "fault"

    /// Maps each Core `Exchange` to the exact GPU channels that pulse over the 600 ms linear opacity window.
    static func channels(for exchange: Exchange) -> [Self] {
        switch exchange {
        case .inboundRequest: [.inbound]
        case .outboundTelemetry, .handshake: [.outbound]
        case .mutualHealthCheck: [.inbound, .outbound]
        case .peerDetached, .degradedFault: [.fault]
        }
    }
}

/// Named host slots that mount zero-fragment resting `Surface3D` impulse layers when animated.
enum CollaborationMotionSlot: Sendable, Hashable {
    case rail
    case chamber
    case tape
    case row(AgentTarget)

    var key: String {
        switch self {
        case .rail: "rail"
        case .chamber: "chamber"
        case .tape: "tape"
        case .row(let target): "row." + target.rawValue
        }
    }

    func layerID(_ channel: CollaborationMotionChannel) -> String {
        "collab.\(key).\(channel.rawValue)"
    }

    static var allSlots: [Self] {
        [.rail, .chamber, .tape] + AgentTarget.allCases.map(Self.row)
    }

    static var allLayerIDs: [String] {
        allSlots.flatMap { slot in CollaborationMotionChannel.allCases.map { slot.layerID($0) } }
    }

    /// Exact collaboration `Surface3D` slots mounted by the active scene so emitted transitions maintain 1:1 parity
    /// (including omitting DEM `HistoryKeyRail` before the first sample arrives) and regular CYDECK stays strictly
    /// within Swiftal's 51-entry (`4080 <= 4096` byte) inline spatial table limit.
    static func mountedSlots(appearance: PanelAppearance, demChamberOpen: Bool, hasSample: Bool = true) -> [Self] {
        switch appearance {
        case .cydeck:
            return [.rail]
        case .dem:
            var slots: [Self] = hasSample ? [.rail] : []
            if demChamberOpen {
                slots.append(contentsOf: [.chamber, .tape])
                slots.append(contentsOf: AgentTarget.allCases.map(Self.row))
            }
            return slots
        }
    }

    static func mountedLayerIDs(appearance: PanelAppearance, demChamberOpen: Bool, hasSample: Bool = true) -> [String] {
        mountedSlots(appearance: appearance, demChamberOpen: demChamberOpen, hasSample: hasSample)
            .flatMap { slot in CollaborationMotionChannel.allCases.map { slot.layerID($0) } }
    }

    /// Builds exact linear `1 -> 0` GPU opacity `SpatialTransition`s strictly for the slots mounted in the active scene
    /// (`weight = max(0, 1 - elapsed / 0.6)`), guaranteeing 1:1 mounted layer parity.
    static func transitions(for batch: CollaborationCueBatch, appearance: PanelAppearance,
                            demChamberOpen: Bool, hasSample: Bool = true) -> [SpatialTransition] {
        var result: [SpatialTransition] = []
        let mounted = Set(mountedSlots(appearance: appearance, demChamberOpen: demChamberOpen, hasSample: hasSample))
        guard !mounted.isEmpty else { return [] }
        func append(_ cue: CollaborationCue, slots: [Self]) {
            let timeline = GPUTimeline(startTime: cue.startTime, duration: cue.duration, curve: .linear)
            let from = Transform3D(opacity: 1, interactive: false)
            let to = Transform3D(opacity: 0, interactive: false)
            for slot in slots where mounted.contains(slot) {
                for channel in CollaborationMotionChannel.channels(for: cue.exchange) {
                    result.append(SpatialTransition(id: slot.layerID(channel), from: from, to: to, timeline: timeline))
                }
            }
        }
        if let rail = batch.railCue {
            append(rail, slots: [.rail, .chamber, .tape])
        }
        for (target, cue) in batch.rowCues {
            append(cue, slots: [.row(target)])
        }
        return result
    }
}

// MARK: - Exhaustive Theme Contract

/// Render-time environment options for collaboration drawing closures.
struct CollaborationDrawContext: Sendable, Equatable {
    var contrast: Bool = false
    var lowPower: Bool = false
    var reduceMotion: Bool = false
    var selected: Bool = false
    var focused: Bool = false
    var still: Bool = false
}

/// Concrete persistent or static drawing descriptor produced by `CollaborationTheme`.
struct CollaborationStatusDrawing: Sendable {
    let appearance: PanelAppearance
    let isStatic: Bool
    let summary: CollaborationLinkSummary
    let lastExchange: CollaborationExchangeSummary?
    let railAccessibilitySummary: String?
    let drawRail: @Sendable (inout PrimitiveEmitter, Rect2D, CollaborationDrawContext) -> Void
    let drawRow: @Sendable (inout PrimitiveEmitter, Rect2D, AgentTarget, CollaborationDrawContext) -> Void
    let drawChamberBadge: @Sendable (inout PrimitiveEmitter, Rect2D, CollaborationDrawContext) -> Void
}

/// Concrete animated exchange drawing descriptor produced by `CollaborationTheme.exchange(_:)`.
struct CollaborationMotionDrawing: Sendable {
    let appearance: PanelAppearance
    let batch: CollaborationCueBatch
    let drawRailImpulse: @Sendable (inout PrimitiveEmitter, Rect2D, CollaborationDrawContext) -> Void
    let drawRowImpulse: @Sendable (inout PrimitiveEmitter, Rect2D, AgentTarget, CollaborationDrawContext) -> Void
    let drawChamberImpulse: @Sendable (inout PrimitiveEmitter, Rect2D, CollaborationDrawContext) -> Void
    /// Channel-specific artwork for zero-layout `Surface3D` GPU opacity layers (`collab.<slot>.<channel>`).
    let drawChannel: @Sendable (inout PrimitiveEmitter, Rect2D, CollaborationMotionSlot, CollaborationMotionChannel) -> Void

    /// Returns the static pinned opacity (`0...1`) for deterministic snapshot rendering, or `0` for live GPU layers.
    func pinnedOpacity(slot: CollaborationMotionSlot, channel: CollaborationMotionChannel) -> Float {
        let cue: CollaborationCue? = switch slot {
        case .rail, .chamber, .tape: batch.railCue
        case .row(let target): batch.rowCues[target]
        }
        guard let cue, let weight = cue.pinnedWeight,
              CollaborationMotionChannel.channels(for: cue.exchange).contains(channel) else { return 0 }
        return max(0, min(1, weight))
    }

    /// Mounts the three zero-fragment-at-rest `Surface3D` impulse layers for a host slot inside the active `Viewport3D`.
    func overlayLayers(slot: CollaborationMotionSlot, size: Size2D, frame: Rect2D) -> AnySwiftalView {
        let draw = drawChannel
        return AnySwiftalView(ZStack(alignment: .topLeading) {
            CollaborationMotionChannel.allCases.map { channel in
                let opacity = pinnedOpacity(slot: slot, channel: channel)
                return Surface3D(id: slot.layerID(channel),
                                 transform: Transform3D(opacity: opacity, interactive: false)) {
                    Canvas(size: size) { f, out in
                        let local = Rect2D(x: f.x + frame.x, y: f.y + frame.y, width: frame.width, height: frame.height)
                        draw(&out, local, slot, channel)
                    }
                    .frame(width: size.width, height: size.height)
                }
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading))
    }
}

/// Exhaustive per-theme collaboration contract. No default implementations, no empty fallback, no optional slot.
protocol CollaborationTheme: Sendable {
    func persistent(_ value: CollaborationLinkSummary) -> CollaborationStatusDrawing
    func exchange(_ value: CollaborationCueBatch) -> CollaborationMotionDrawing
    func still(_ value: CollaborationLinkSummary, last: CollaborationExchangeSummary?) -> CollaborationStatusDrawing
}

extension PanelAppearance {
    /// Exhaustive theme resolution with no `default:` clause. Adding a new appearance requires a concrete renderer.
    var collaboration: any CollaborationTheme {
        switch self {
        case .cydeck: CydeckCollaboration()
        case .dem: DEMCollaboration()
        }
    }
}

/// Resolved collaboration presentation passed through the shared panel composition path for both regular and flat branches.
struct CollaborationPresentation: Sendable {
    let appearance: PanelAppearance
    let summary: CollaborationLinkSummary
    let status: CollaborationStatusDrawing
    let motion: CollaborationMotionDrawing?
    let isStatic: Bool

    /// Static routing rule: Low Power, Reduce Motion, Increase Contrast, or `.stasis` load ALWAYS routes to `still(_:last:)`
    /// with zero motion stream, zero shadows, and zero glowRadius > 0 (including during DEM's runaway exception).
    static func usesStatic(_ options: DisplayOptions) -> Bool {
        options.lowPower || options.reduceMotion || options.increaseContrast || options.load == .stasis
    }

    init(appearance: PanelAppearance, summary: CollaborationLinkSummary, cues: CollaborationCueBatch,
         options: DisplayOptions, pinnedPhase: Double? = nil) {
        let theme = appearance.collaboration
        let hasPinnedCue = cues.railCue?.pinnedWeight != nil || cues.rowCues.values.contains { $0.pinnedWeight != nil }
        let staticMode = Self.usesStatic(options) || (pinnedPhase != nil && !hasPinnedCue)
        self.appearance = appearance
        self.summary = summary
        self.isStatic = staticMode
        if staticMode {
            self.status = theme.still(summary, last: cues.lastExchange)
            self.motion = nil
        } else {
            self.status = theme.persistent(summary)
            self.motion = theme.exchange(cues)
        }
    }
}

// MARK: - CYDECK Collaboration Expression

/// Cyberpunk schematic & local phosphor trace collaboration renderer. Never triggers global CRT, strain, or warnings.
struct CydeckCollaboration: CollaborationTheme {
    func persistent(_ value: CollaborationLinkSummary) -> CollaborationStatusDrawing {
        let railA11y = value.railAccessibilitySummary()
        return CollaborationStatusDrawing(
            appearance: .cydeck, isStatic: false, summary: value, lastExchange: nil,
            railAccessibilitySummary: railA11y,
            drawRail: { out, frame, ctx in
                Self.drawLinkGlyph(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                   selected: ctx.selected, contrast: ctx.contrast, still: false)
            },
            drawRow: { out, frame, target, ctx in
                guard let info = value.targetSummaries[target], info.peerCount > 0 || info.hasDrift || info.fault != nil else { return }
                Self.drawLinkGlyph(&out, in: frame, health: info.health, hasDrift: info.hasDrift,
                                   selected: false, contrast: ctx.contrast, still: false)
            },
            drawChamberBadge: { out, frame, ctx in
                Self.drawLinkGlyph(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                   selected: false, contrast: ctx.contrast, still: false)
            }
        )
    }

    func exchange(_ value: CollaborationCueBatch) -> CollaborationMotionDrawing {
        CollaborationMotionDrawing(
            appearance: .cydeck, batch: value,
            drawRailImpulse: { out, frame, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.railCue else { return }
                Self.drawPhosphorTrace(&out, in: frame, cue: cue)
            },
            drawRowImpulse: { out, frame, target, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.rowCues[target] else { return }
                Self.drawPhosphorTrace(&out, in: frame, cue: cue)
            },
            drawChamberImpulse: { out, frame, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.railCue else { return }
                Self.drawPhosphorTrace(&out, in: frame, cue: cue)
            },
            drawChannel: { out, frame, _, channel in
                Self.drawPhosphorChannel(&out, in: frame, channel: channel)
            }
        )
    }

    func still(_ value: CollaborationLinkSummary, last: CollaborationExchangeSummary?) -> CollaborationStatusDrawing {
        let railA11y = value.railAccessibilitySummary()
        return CollaborationStatusDrawing(
            appearance: .cydeck, isStatic: true, summary: value, lastExchange: last,
            railAccessibilitySummary: railA11y,
            drawRail: { out, frame, ctx in
                Self.drawLinkGlyph(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                   selected: ctx.selected, contrast: ctx.contrast, still: true)
            },
            drawRow: { out, frame, target, ctx in
                guard let info = value.targetSummaries[target], info.peerCount > 0 || info.hasDrift || info.fault != nil else { return }
                Self.drawLinkGlyph(&out, in: frame, health: info.health, hasDrift: info.hasDrift,
                                   selected: false, contrast: ctx.contrast, still: true)
            },
            drawChamberBadge: { out, frame, ctx in
                if let last {
                    let glyphBox = Rect2D(x: frame.x, y: frame.y, width: frame.width, height: max(8, frame.height - 3.2))
                    Self.drawLinkGlyph(&out, in: glyphBox, health: value.overallHealth, hasDrift: value.hasDrift,
                                       selected: false, contrast: ctx.contrast, still: true)
                    Self.drawStaticExchangeMark(&out, in: Rect2D(x: frame.x, y: frame.maxY - 2.0, width: frame.width, height: 2.0),
                                                exchange: last.exchange, contrast: ctx.contrast)
                } else {
                    Self.drawLinkGlyph(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                       selected: false, contrast: ctx.contrast, still: true)
                }
            }
        )
    }

    /// Outlined geometric dual-link glyph: solid = healthy/connected, hollow segment = checking,
    /// split offset = unverified/stale, broken fracture = degradedFault, corner chevron = drift.
    /// Zero glowRadius > 0, zero shadow.
    static func drawLinkGlyph(_ out: inout PrimitiveEmitter, in frame: Rect2D, health: CollaborationLinkHealth,
                              hasDrift: Bool, selected: Bool, contrast: Bool, still: Bool) {
        let stroke: Float = contrast ? 1.5 : 1.2
        let midY = frame.midY
        let left = Rect2D(x: frame.x + 1.0, y: midY - 3.0, width: min(5.2, frame.width * 0.44), height: 6.0)
        let right = Rect2D(x: frame.maxX - 1.0 - left.width, y: midY - 3.0, width: left.width, height: 6.0)

        let ink: ColorRGBA = if selected {
            Ink.ground.rgba
        } else if contrast {
            switch health {
            case .degradedFault: Ink.danger.rgba
            case .stale, .unverified, .checking: Ink.yellow.rgba
            case .healthy: Ink.green.rgba
            case .connected: Ink.cyan.rgba
            case .idle: Ink.text.rgba
            }
        } else {
            switch health {
            case .degradedFault: Ink.danger.rgba
            case .stale, .unverified, .checking: Ink.amber.rgba
            case .healthy: Ink.green.rgba
            case .connected: Ink.cyan.rgba
            case .idle: Ink.muted.rgba
            }
        }

        switch health {
        case .idle:
            // Quiet outlined link silhouette (no solid bridge).
            out.roundedRect(left, fill: .clear, cornerRadius: 2.0, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(right, fill: .clear, cornerRadius: 2.0, border: ink, borderWidth: stroke, glow: 0)

        case .healthy, .connected:
            // Solid closed outlined link with active center bridge bar.
            out.roundedRect(left, fill: .clear, cornerRadius: 2.0, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(right, fill: .clear, cornerRadius: 2.0, border: ink, borderWidth: stroke, glow: 0)
            let barH = stroke + 0.3
            out.roundedRect(Rect2D(x: left.midX, y: midY - barH * 0.5, width: max(2, right.midX - left.midX), height: barH),
                            fill: ink, cornerRadius: barH * 0.5, glow: 0)
            if health == .healthy {
                out.circle(.disk(Point2D(x: frame.midX, y: midY), 1.4), fill: ink)
            }

        case .checking:
            // Hollow segmented link: left ring + hollow segmented right terminal + open center probe.
            out.roundedRect(left, fill: .clear, cornerRadius: 2.0, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(Rect2D(x: right.x, y: right.y, width: right.width, height: stroke), fill: ink, cornerRadius: 0.4, glow: 0)
            out.roundedRect(Rect2D(x: right.x, y: right.maxY - stroke, width: right.width, height: stroke), fill: ink, cornerRadius: 0.4, glow: 0)
            out.roundedRect(Rect2D(x: right.maxX - stroke, y: right.y + 1.4, width: stroke, height: max(1.2, right.height - 2.8)),
                            fill: ink, cornerRadius: 0.4, glow: 0)
            out.circle(.disk(Point2D(x: frame.midX, y: midY), 1.0), fill: ink)

        case .unverified, .stale:
            // Offset split link: upper-left & lower-right misaligned halves with open center gap.
            let upper = Rect2D(x: left.x, y: left.y - 1.0, width: left.width, height: left.height)
            let lower = Rect2D(x: right.x, y: right.y + 1.0, width: right.width, height: right.height)
            out.roundedRect(upper, fill: .clear, cornerRadius: 1.8, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(lower, fill: .clear, cornerRadius: 1.8, border: ink, borderWidth: stroke, glow: 0)

        case .degradedFault:
            // Broken link with crisp central fracture bar (avoid lineSegment so Low Power focus line-counting stays exact).
            out.roundedRect(left, fill: .clear, cornerRadius: 1.8, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(right, fill: .clear, cornerRadius: 1.8, border: ink, borderWidth: stroke, glow: 0)
            out.roundedRect(Rect2D(x: frame.midX - 0.85, y: frame.y + 0.8, width: 1.7, height: max(3, frame.height - 1.6)),
                            fill: ink, cornerRadius: 0.5, glow: 0)
            out.circle(.disk(Point2D(x: frame.midX, y: frame.y + 1.4), 1.0), fill: ink)
            out.circle(.disk(Point2D(x: frame.midX, y: frame.maxY - 1.4), 1.0), fill: ink)
        }

        if hasDrift {
            // Independent CLI/installed mismatch chevron in upper-right corner.
            let driftInk = selected ? Ink.ground.rgba : (contrast ? Ink.yellow.rgba : Ink.amber.rgba)
            let tx = frame.maxX - 0.4, ty = frame.y + 0.3
            out.roundedRect(Rect2D(x: tx - 3.4, y: ty, width: 3.4, height: 1.3), fill: driftInk, cornerRadius: 0.3, glow: 0)
            out.roundedRect(Rect2D(x: tx - 1.3, y: ty, width: 1.3, height: 3.4), fill: driftInk, cornerRadius: 0.3, glow: 0)
        }
    }

    /// Channel artwork for zero-layout GPU spatial opacity layers (strictly local to rail/row terminal).
    static func drawPhosphorChannel(_ out: inout PrimitiveEmitter, in frame: Rect2D,
                                    channel: CollaborationMotionChannel) {
        let traceY = frame.maxY - 2.4
        let span = max(8, frame.width - 8)
        let leftX = frame.x + 4
        let midX = leftX + span * 0.5
        let rightX = leftX + span
        switch channel {
        case .inbound:
            out.roundedRect(Rect2D(x: leftX, y: traceY, width: span * 0.46, height: 2.0),
                            fill: Ink.cyan.rgba, cornerRadius: 1.0, glow: 0)
        case .outbound:
            out.roundedRect(Rect2D(x: midX + 2, y: traceY, width: span * 0.46, height: 2.0),
                            fill: Ink.green.rgba, cornerRadius: 1.0, glow: 0)
        case .fault:
            out.roundedRect(Rect2D(x: leftX, y: traceY, width: span * 0.36, height: 2.2),
                            fill: Ink.danger.rgba, cornerRadius: 1.0, glow: 0)
            out.roundedRect(Rect2D(x: rightX - span * 0.36, y: traceY, width: span * 0.36, height: 2.2),
                            fill: Ink.danger.rgba, cornerRadius: 1.0, glow: 0)
        }
    }

    /// Local 600 ms GPU-clock phosphor trace strictly scoped to the rail segment or agent row terminal.
    private static func drawPhosphorTrace(_ out: inout PrimitiveEmitter, in frame: Rect2D, cue: CollaborationCue) {
        let traceY = frame.maxY - 1.8
        let span = max(8, frame.width - 8)
        let leftX = frame.x + 4
        let midX = leftX + span * 0.5
        let rightX = leftX + span
        let pulse = GPUEffectDescriptor(kind: .pulse, speed: Float(1.0 / Double(max(0.1, cue.duration))),
                                        startTime: cue.startTime, duration: cue.duration)

        func emitSegment(_ rect: Rect2D, color: ColorRGBA) {
            if let weight = cue.pinnedWeight {
                out.roundedRect(rect, fill: color.opacity(max(0.15, weight)), cornerRadius: 1.0, glow: 0)
            } else {
                out.effect(pulse, in: rect, color: color, cornerRadius: 1.0)
            }
        }

        switch cue.exchange {
        case .inboundRequest:
            // Cyan phosphor trace entering the left terminal.
            emitSegment(Rect2D(x: leftX, y: traceY - 1.0, width: span * 0.55, height: 2.2), color: Ink.cyan.rgba)

        case .outboundTelemetry:
            // Green return trace exiting the right terminal.
            emitSegment(Rect2D(x: midX - span * 0.05, y: traceY - 1.0, width: span * 0.55, height: 2.2), color: Ink.green.rgba)

        case .mutualHealthCheck:
            // Paired cyan inbound + green return strokes.
            emitSegment(Rect2D(x: leftX, y: traceY - 1.4, width: span * 0.46, height: 2.0), color: Ink.cyan.rgba)
            emitSegment(Rect2D(x: midX + 2, y: traceY - 1.4, width: span * 0.46, height: 2.0), color: Ink.green.rgba)

        case .handshake:
            // Unified lock trace across the terminal.
            emitSegment(Rect2D(x: leftX, y: traceY - 1.0, width: span, height: 2.2), color: Ink.green.rgba)

        case .peerDetached:
            // Distinct broken amber path with center separation.
            emitSegment(Rect2D(x: leftX, y: traceY - 1.0, width: span * 0.34, height: 2.0), color: Ink.amber.rgba)
            emitSegment(Rect2D(x: rightX - span * 0.34, y: traceY - 1.0, width: span * 0.34, height: 2.0), color: Ink.amber.rgba)

        case .degradedFault:
            // Distinct broken crimson path with fracture notch.
            emitSegment(Rect2D(x: leftX, y: traceY - 1.0, width: span * 0.36, height: 2.2), color: Ink.danger.rgba)
            emitSegment(Rect2D(x: rightX - span * 0.36, y: traceY - 1.0, width: span * 0.36, height: 2.2), color: Ink.danger.rgba)
        }
    }

    private static func drawStaticExchangeMark(_ out: inout PrimitiveEmitter, in frame: Rect2D,
                                               exchange: Exchange, contrast: Bool) {
        let y = frame.maxY - 1.4
        let leftX = frame.x + 1.0, rightX = frame.maxX - 1.0, midX = frame.midX
        switch exchange {
        case .inboundRequest:
            out.roundedRect(Rect2D(x: leftX, y: y, width: max(2, midX - leftX), height: 1.4), fill: Ink.cyan.rgba, cornerRadius: 0.4, glow: 0)
        case .outboundTelemetry:
            out.roundedRect(Rect2D(x: midX, y: y, width: max(2, rightX - midX), height: 1.4), fill: Ink.green.rgba, cornerRadius: 0.4, glow: 0)
        case .mutualHealthCheck:
            out.roundedRect(Rect2D(x: leftX, y: y, width: max(2, midX - 1.0 - leftX), height: 1.4), fill: Ink.cyan.rgba, cornerRadius: 0.4, glow: 0)
            out.roundedRect(Rect2D(x: midX + 1.0, y: y, width: max(2, rightX - (midX + 1.0)), height: 1.4), fill: Ink.green.rgba, cornerRadius: 0.4, glow: 0)
        case .handshake:
            out.roundedRect(Rect2D(x: leftX, y: y, width: max(2, rightX - leftX), height: 1.4), fill: Ink.green.rgba, cornerRadius: 0.4, glow: 0)
        case .peerDetached, .degradedFault:
            let ink = contrast ? Ink.yellow.rgba : Ink.danger.rgba
            out.roundedRect(Rect2D(x: leftX, y: y, width: max(2, midX - 2.0 - leftX), height: 1.4), fill: ink, cornerRadius: 0.4, glow: 0)
            out.roundedRect(Rect2D(x: midX + 2.0, y: y, width: max(2, rightX - (midX + 2.0)), height: 1.4), fill: ink, cornerRadius: 0.4, glow: 0)
        }
    }
}

// MARK: - DEM Collaboration Expression

/// Deus Ex Machina horological collaboration renderer: brass pawls, inspection shutters, split vernier indices,
/// micro-ratchet tooth advances, teleprinter brass stamp pips, and notched fault flags.
/// Zero generic LEDs, zero neon, zero sound, zero false CPU load, zero shadows/glow in static/Low Power/IC.
struct DEMCollaboration: CollaborationTheme {
    /// Two open sole-plate apron flanks directly above the `AGENT` key (`x in [78, 146]`, `y in [7.25, 20.75]`),
    /// strictly clear of mullions (`76.5`, `147.5`), central bay pass-through collar (`101.5...122.5`),
    /// `AGENT` engraving, left shutter, and right `4.1 × 3.4` registration semaphore.
    static let railLeftFlank = Rect2D(x: 80.5, y: 1.0, width: 19.0, height: 4.8)
    static let railRightFlank = Rect2D(x: 124.5, y: 1.0, width: 19.0, height: 4.8)

    func persistent(_ value: CollaborationLinkSummary) -> CollaborationStatusDrawing {
        let railA11y = value.railAccessibilitySummary()
        return CollaborationStatusDrawing(
            appearance: .dem, isStatic: false, summary: value, lastExchange: nil,
            railAccessibilitySummary: railA11y,
            drawRail: { out, _, ctx in
                Self.drawRailDetent(&out, summary: value, last: nil, contrast: ctx.contrast, still: false)
            },
            drawRow: { out, frame, target, ctx in
                guard let info = value.targetSummaries[target], info.peerCount > 0 || info.hasDrift || info.fault != nil else { return }
                Self.drawLinkHardware(&out, in: frame, health: info.health, hasDrift: info.hasDrift,
                                      peerCount: info.activePeerCount, contrast: ctx.contrast)
            },
            drawChamberBadge: { out, frame, ctx in
                Self.drawLinkHardware(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                      peerCount: value.activePeerCount, contrast: ctx.contrast)
            }
        )
    }

    func exchange(_ value: CollaborationCueBatch) -> CollaborationMotionDrawing {
        CollaborationMotionDrawing(
            appearance: .dem, batch: value,
            drawRailImpulse: { out, frame, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.railCue else { return }
                let targetBox = Rect2D(x: frame.x + Self.railRightFlank.x, y: frame.y + Self.railRightFlank.y,
                                       width: Self.railRightFlank.width, height: Self.railRightFlank.height)
                Self.drawHorologicalImpulse(&out, in: targetBox, cue: cue)
            },
            drawRowImpulse: { out, frame, target, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.rowCues[target] else { return }
                Self.drawHorologicalImpulse(&out, in: frame, cue: cue)
            },
            drawChamberImpulse: { out, frame, ctx in
                guard !ctx.still, !ctx.lowPower, !ctx.reduceMotion, !ctx.contrast, let cue = value.railCue else { return }
                Self.drawHorologicalImpulse(&out, in: frame, cue: cue)
            },
            drawChannel: { out, frame, _, channel in
                // `overlayLayers` already translates `frame` by the placed Canvas origin (`f.origin + slotFrame.origin`).
                Self.drawHorologicalChannel(&out, in: frame, channel: channel)
            }
        )
    }

    func still(_ value: CollaborationLinkSummary, last: CollaborationExchangeSummary?) -> CollaborationStatusDrawing {
        let railA11y = value.railAccessibilitySummary()
        return CollaborationStatusDrawing(
            appearance: .dem, isStatic: true, summary: value, lastExchange: last,
            railAccessibilitySummary: railA11y,
            drawRail: { out, _, ctx in
                Self.drawRailDetent(&out, summary: value, last: last, contrast: ctx.contrast, still: true)
            },
            drawRow: { out, frame, target, ctx in
                guard let info = value.targetSummaries[target], info.peerCount > 0 || info.hasDrift || info.fault != nil else { return }
                Self.drawLinkHardware(&out, in: frame, health: info.health, hasDrift: info.hasDrift,
                                      peerCount: info.activePeerCount, contrast: ctx.contrast)
            },
            drawChamberBadge: { out, frame, ctx in
                if let last {
                    // Non-overlapping side-by-side split: left link detent hardware + right static exchange escapement well.
                    let leftW = max(12, frame.width * 0.60)
                    let leftBox = Rect2D(x: frame.x, y: frame.y, width: leftW, height: frame.height)
                    let rightBox = Rect2D(x: leftBox.maxX + 1.5, y: frame.y, width: max(6, frame.maxX - leftBox.maxX - 1.5), height: frame.height)
                    Self.drawLinkHardware(&out, in: leftBox, health: value.overallHealth, hasDrift: value.hasDrift,
                                          peerCount: value.activePeerCount, contrast: ctx.contrast)
                    out.chamferRect(rightBox.expanded(0.3), cut: 0.7, fill: F.rivetShadow)
                    out.chamferRect(rightBox, cut: 0.6, fill: F.rivetShadow,
                                    border: ctx.contrast ? F.ivory : F.brassDark, borderWidth: 0.55)
                    Self.drawStaticExchangeDetent(&out, in: rightBox.expanded(-1.0),
                                                  exchange: last.exchange, contrast: ctx.contrast)
                } else {
                    Self.drawLinkHardware(&out, in: frame, health: value.overallHealth, hasDrift: value.hasDrift,
                                          peerCount: value.activePeerCount, contrast: ctx.contrast)
                }
            }
        )
    }

    /// Passive closed-rail MCP link hardware mounted on the two open sole-plate flanks above `AGENT`.
    static func drawRailDetent(_ out: inout PrimitiveEmitter, summary: CollaborationLinkSummary,
                               last: CollaborationExchangeSummary?, contrast: Bool, still: Bool) {
        // Left flank: persistent horological link detent (pawl / raised shutter / split index / notched fault flag).
        drawLinkHardware(&out, in: railLeftFlank, health: summary.overallHealth, hasDrift: false,
                         peerCount: summary.activePeerCount, contrast: contrast)

        // Right flank: drift vernier collar and/or static last-exchange escapement marks (or quiet ratchet housing).
        let right = railRightFlank
        let rim = contrast ? F.ivory : (summary.hasDrift ? F.amberWarm : F.brassDark)
        out.chamferRect(right.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(right, cut: 0.75, fill: F.rivetShadow, border: rim, borderWidth: 0.55)

        if summary.hasDrift {
            // Offset copper-amber vernier collar signaling CLI/installed build or path drift.
            let upper = Rect2D(x: right.x + 1.6, y: right.y + 0.85, width: 6.2, height: 1.35)
            let lower = Rect2D(x: right.x + 5.2, y: right.maxY - 2.2, width: 6.2, height: 1.35)
            out.roundedRect(upper, fill: contrast ? F.ivory : F.amber, cornerRadius: 0.3)
            out.roundedRect(lower, fill: contrast ? F.amber : F.copper, cornerRadius: 0.3)
            out.line(from: Point2D(x: right.maxX - 3.6, y: right.y + 0.8),
                     to: Point2D(x: right.maxX - 3.6, y: right.maxY - 0.8),
                     color: contrast ? F.ivory : F.brassBright, width: 0.85, glow: 0)
        } else if still, let last {
            drawStaticExchangeDetent(&out, in: right.expanded(-0.9), exchange: last.exchange, contrast: contrast)
        } else {
            // Machined ratchet teeth at rest inside the escapement housing.
            let toothInk = contrast ? F.ivory.opacity(0.6) : F.brassDark.opacity(0.85)
            for idx in 0..<4 {
                let tx = right.x + 2.8 + Float(idx) * 4.0
                out.line(from: Point2D(x: tx, y: right.y + 1.1), to: Point2D(x: tx + 1.2, y: right.maxY - 1.1),
                         color: toothInk, width: 0.75, glow: 0)
            }
        }
    }

    /// Core horological hardware geometry shared by the rail crown, chamber plaque gauge, and target rows.
    /// Zero glowRadius > 0 and zero shadow primitives so static, Low Power, and Increase Contrast stay spotless.
    static func drawLinkHardware(_ out: inout PrimitiveEmitter, in box: Rect2D, health: CollaborationLinkHealth,
                                 hasDrift: Bool, peerCount: Int, contrast: Bool) {
        let rim = contrast ? F.ivory : (health == .degradedFault ? F.rustBright : health == .healthy ? F.verdigrisBright : F.brass)
        out.chamferRect(box.expanded(0.35), cut: 0.9, fill: F.rivetShadow)
        out.chamferRect(box, cut: 0.75, fill: F.rivetShadow, border: rim, borderWidth: 0.6)
        let inner = box.expanded(-0.9)

        switch health {
        case .idle:
            // Flush unengaged oxidized-brass pawl resting flat in its dark trough.
            let bar = Rect2D(x: inner.x + 0.6, y: inner.midY - 0.75, width: max(4, inner.width - 1.2), height: 1.5)
            out.roundedRect(bar, fill: contrast ? F.parchment : F.mix(F.brassDark, F.castIron, 0.4), cornerRadius: 0.35)
            out.circle(.disk(Point2D(x: inner.x + 1.4, y: inner.midY), 0.75), fill: contrast ? F.ivory : F.brassDark)

        case .checking:
            // Raised inspection shutter lifted upward at an angle, exposing an amber calibration scale beneath.
            let scale = Rect2D(x: inner.x + 0.5, y: inner.midY, width: max(4, inner.width - 1.0), height: max(1.2, inner.height * 0.46))
            out.roundedRect(scale, fill: contrast ? F.amber : F.amberWarm, cornerRadius: 0.3)
            // Raised angled brass shutter lid.
            out.line(from: Point2D(x: inner.x + 0.6, y: inner.maxY - 0.4),
                     to: Point2D(x: inner.maxX - 0.8, y: inner.y + 0.35),
                     color: F.rivetShadow, width: 1.9, glow: 0)
            out.line(from: Point2D(x: inner.x + 0.6, y: inner.maxY - 0.4),
                     to: Point2D(x: inner.maxX - 0.8, y: inner.y + 0.35),
                     color: contrast ? F.ivory : F.brassBright, width: 1.05, glow: 0)
            out.circle(.disk(Point2D(x: inner.x + 0.9, y: inner.maxY - 0.5), 0.75), fill: contrast ? F.ivory : F.brass)

        case .connected, .healthy:
            // Seated brass pawl locked into the rack + up to 4 micro peer-pin sockets.
            let pawlColor = contrast ? F.ivory : (health == .healthy ? F.verdigrisBright : F.brassBright)
            let pawlW = min(inner.width * 0.38, 6.4)
            let pawl = Rect2D(x: inner.x + 0.4, y: inner.y + 0.35, width: pawlW, height: max(1.6, inner.height - 0.7))
            out.chamferRect(pawl, cut: 0.5, fill: pawlColor)
            out.circle(.disk(Point2D(x: pawl.x + 1.3, y: pawl.midY), 0.55), fill: F.rivetShadow)
            // Peer detent pin slots to the right of the seated pawl.
            let pinsStart = pawl.maxX + 1.2
            let pinsRoom = max(4, inner.maxX - pinsStart - 0.4)
            let slots = min(4, max(2, Int((pinsRoom / 2.4).rounded(.down))))
            let step = pinsRoom / Float(slots)
            let litPins = min(slots, max(1, peerCount))
            for i in 0..<slots {
                let px = pinsStart + Float(i) * step + 0.3
                let pinW = max(1.1, step - 0.9)
                let engaged = i < litPins
                let fill = engaged
                    ? (contrast ? (health == .healthy ? F.verdigrisBright : F.ivory) : (health == .healthy ? F.verdigrisBright : F.brass))
                    : (contrast ? F.sootCharcoal : F.mix(F.castIron, F.brassDark, 0.3))
                out.roundedRect(Rect2D(x: px, y: inner.y + (engaged ? 0.35 : 0.95),
                                       width: pinW, height: max(1.0, inner.height - (engaged ? 0.7 : 1.4))),
                                fill: fill, cornerRadius: 0.25)
            }

        case .unverified, .stale:
            // Split index: twin offset vernier blades separated by a sharp vertical dark gap.
            let bladeW = max(3.0, (inner.width - 2.4) * 0.46)
            let upper = Rect2D(x: inner.x + 0.4, y: inner.y + 0.25, width: bladeW, height: max(1.3, inner.height * 0.52))
            let lower = Rect2D(x: inner.maxX - 0.4 - bladeW, y: inner.maxY - max(1.3, inner.height * 0.52) - 0.25,
                               width: bladeW, height: max(1.3, inner.height * 0.52))
            out.roundedRect(upper, fill: contrast ? F.ivory : F.amber, cornerRadius: 0.3)
            out.roundedRect(lower, fill: contrast ? F.amber : F.parchment, cornerRadius: 0.3)
            // Center vertical alignment gap scribe.
            out.line(from: Point2D(x: inner.midX, y: inner.y + 0.2), to: Point2D(x: inner.midX, y: inner.maxY - 0.2),
                     color: F.rivetShadow, width: 0.9, glow: 0)

        case .degradedFault:
            // Notched brass-and-rust fault flag (horizontal saw-tooth blade, distinct from key's 4.1 × 3.4 semaphore).
            let mastX = inner.x + 1.4
            out.line(from: Point2D(x: mastX, y: inner.maxY - 0.2), to: Point2D(x: mastX, y: inner.y + 0.2),
                     color: contrast ? F.ivory : F.brassBright, width: 1.0, glow: 0)
            let blade = Rect2D(x: mastX + 0.8, y: inner.y + 0.25, width: max(4, inner.width - 3.2), height: max(1.8, inner.height - 0.5))
            out.chamferRect(blade, cut: 0.6, fill: F.rustBright, border: contrast ? F.ivory : F.brassBright, borderWidth: 0.4)
            // Twin machined V-notches cutting across the fault flag.
            let n1 = blade.x + blade.width * 0.38, n2 = blade.x + blade.width * 0.70
            out.line(from: Point2D(x: n1, y: blade.y + 0.3), to: Point2D(x: n1, y: blade.maxY - 0.3),
                     color: F.rivetShadow, width: 0.85, glow: 0)
            out.line(from: Point2D(x: n2, y: blade.y + 0.3), to: Point2D(x: n2, y: blade.maxY - 0.3),
                     color: F.rivetShadow, width: 0.85, glow: 0)
        }

        if hasDrift {
            // Compact copper-amber vernier notch on the right cheek of the gauge.
            let notch = Rect2D(x: box.maxX - 2.6, y: box.y + 0.6, width: 2.0, height: max(1.6, box.height - 1.2))
            out.roundedRect(notch, fill: contrast ? F.ivory : F.amber, cornerRadius: 0.25)
        }
    }

    /// Channel artwork for zero-layout GPU spatial opacity layers on DEM rail/chamber/tape/row slots.
    static func drawHorologicalChannel(_ out: inout PrimitiveEmitter, in box: Rect2D,
                                       channel: CollaborationMotionChannel) {
        let inner = box.expanded(-0.8)
        let half = max(2.5, (inner.width - 2.0) * 0.48)
        let h = max(1.6, inner.height - 0.7)
        let y = inner.y + 0.35
        switch channel {
        case .inbound:
            out.roundedRect(Rect2D(x: inner.x + 0.4, y: y, width: half, height: h),
                            fill: F.brassBright, cornerRadius: 0.4, glow: 0)
        case .outbound:
            out.roundedRect(Rect2D(x: inner.maxX - 0.4 - half, y: y, width: half, height: h),
                            fill: F.verdigrisBright, cornerRadius: 0.4, glow: 0)
        case .fault:
            out.roundedRect(Rect2D(x: inner.x + 0.4, y: y, width: max(4, inner.width - 0.8), height: h),
                            fill: F.rustBright, cornerRadius: 0.4, glow: 0)
            out.line(from: Point2D(x: inner.midX, y: y), to: Point2D(x: inner.midX, y: y + h),
                     color: F.rivetShadow, width: 0.85, glow: 0)
        }
    }

    /// Subtle 600 ms GPU-clock horological impulse (ratchet tooth advance, escapement stamp pip, paired stroke,
    /// notched brass flag, pawl release). Warm brass / verdigris / rust only — ZERO neon, LEDs, or glowRadius > 0.
    static func drawHorologicalImpulse(_ out: inout PrimitiveEmitter, in box: Rect2D, cue: CollaborationCue) {
        let inner = box.expanded(-0.8)
        let pulse = GPUEffectDescriptor(kind: .pulse, speed: Float(1.0 / Double(max(0.1, cue.duration))),
                                        startTime: cue.startTime, duration: cue.duration)

        func stamp(_ rect: Rect2D, color: ColorRGBA) {
            if let weight = cue.pinnedWeight {
                out.roundedRect(rect, fill: color.opacity(max(0.25, weight)), cornerRadius: 0.4, glow: 0)
            } else {
                out.effect(pulse, in: rect, color: color, cornerRadius: 0.4)
            }
        }

        switch cue.exchange {
        case .inboundRequest:
            // Worm-driven micro-ratchet tooth advance on left half.
            let tooth = Rect2D(x: inner.x + 0.5, y: inner.y + 0.35, width: max(3.0, inner.width * 0.46), height: max(1.6, inner.height - 0.7))
            stamp(tooth, color: F.brassBright)

        case .outboundTelemetry:
            // Escapement release / brass stamp pip on right half.
            let pipW = max(3.0, inner.width * 0.46)
            let pip = Rect2D(x: inner.maxX - 0.5 - pipW, y: inner.y + 0.35, width: pipW, height: max(1.6, inner.height - 0.7))
            stamp(pip, color: F.verdigrisBright)

        case .mutualHealthCheck:
            // Paired horological stroke: brass inbound tooth + verdigris outbound stamp engaging together.
            let half = max(2.5, (inner.width - 2.0) * 0.48)
            stamp(Rect2D(x: inner.x + 0.4, y: inner.y + 0.35, width: half, height: max(1.6, inner.height - 0.7)),
                  color: F.brassBright)
            stamp(Rect2D(x: inner.maxX - 0.4 - half, y: inner.y + 0.35, width: half, height: max(1.6, inner.height - 0.7)),
                  color: F.verdigrisBright)

        case .handshake:
            // Full pawl-seat engagement stroke across the detent well.
            stamp(Rect2D(x: inner.x + 0.4, y: inner.y + 0.35, width: max(4, inner.width - 0.8), height: max(1.6, inner.height - 0.7)),
                  color: F.verdigrisBright)

        case .peerDetached:
            // Pawl release step-down in patinated copper.
            let w = max(2.4, inner.width * 0.35)
            stamp(Rect2D(x: inner.x + 0.5, y: inner.midY - 0.6, width: w, height: 1.4), color: F.copper)
            stamp(Rect2D(x: inner.maxX - 0.5 - w, y: inner.midY - 0.6, width: w, height: 1.4), color: F.copper)

        case .degradedFault:
            // Notched brass-and-rust fault flag trip.
            stamp(Rect2D(x: inner.x + 0.4, y: inner.y + 0.3, width: max(4, inner.width - 0.8), height: max(1.6, inner.height - 0.6)),
                  color: F.rustBright)
        }
    }

    /// Frozen high-contrast horological mark conveying the last exchange in static / Low Power / IC / Reduce Motion.
    static func drawStaticExchangeDetent(_ out: inout PrimitiveEmitter, in box: Rect2D,
                                         exchange: Exchange, contrast: Bool) {
        let half = max(2.2, (box.width - 1.6) * 0.48)
        let h = max(1.3, box.height - 0.4)
        let y = box.y + (box.height - h) / 2
        switch exchange {
        case .inboundRequest:
            out.roundedRect(Rect2D(x: box.x + 0.3, y: y, width: half, height: h),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.3)
        case .outboundTelemetry:
            out.roundedRect(Rect2D(x: box.maxX - 0.3 - half, y: y, width: half, height: h),
                            fill: contrast ? F.verdigrisBright : F.verdigris, cornerRadius: 0.3)
        case .mutualHealthCheck:
            out.roundedRect(Rect2D(x: box.x + 0.3, y: y, width: half, height: h),
                            fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.3)
            out.roundedRect(Rect2D(x: box.maxX - 0.3 - half, y: y, width: half, height: h),
                            fill: contrast ? F.verdigrisBright : F.verdigrisBright, cornerRadius: 0.3)
        case .handshake:
            out.roundedRect(Rect2D(x: box.x + 0.3, y: y, width: max(3, box.width - 0.6), height: h),
                            fill: contrast ? F.verdigrisBright : F.verdigrisBright, cornerRadius: 0.3)
        case .peerDetached:
            let w = max(2.0, box.width * 0.32)
            out.roundedRect(Rect2D(x: box.x + 0.3, y: y, width: w, height: h),
                            fill: contrast ? F.ivory : F.copper, cornerRadius: 0.3)
            out.roundedRect(Rect2D(x: box.maxX - 0.3 - w, y: y, width: w, height: h),
                            fill: contrast ? F.ivory : F.copper, cornerRadius: 0.3)
        case .degradedFault:
            out.roundedRect(Rect2D(x: box.x + 0.3, y: y, width: max(3, box.width - 0.6), height: h),
                            fill: F.rustBright, cornerRadius: 0.3)
            out.line(from: Point2D(x: box.midX, y: y), to: Point2D(x: box.midX, y: y + h),
                     color: F.rivetShadow, width: 0.85, glow: 0)
        }
    }
}
