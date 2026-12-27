import Foundation

public struct AgentSessions: Encodable {
    public struct Session: Encodable {
        public var name: String
        public var serverStartToken: String?
        public var serverPid: Int32
        public var client: String?
        public var connectedAt: Date
        public var lastSeen: Date
        public var agentPid: Int32?
        public var agentStartToken: String?
        public var agentName: String?
        /// The session's peer id, absent for a record of an older build. It finds the caller among sessions with one
        /// name, and it is not a coding key: the answer stays as it was.
        var peerID: String?

        private enum CodingKeys: CodingKey {
            case name, serverStartToken, serverPid, client, connectedAt, lastSeen, agentPid, agentStartToken, agentName
        }
    }

    public struct Busy: Encodable, Sendable {
        public var chain: [OriginSnapshot.Node]?
        public var agentName: String?
        public var omittedNodes: Int?
        public var readBytes: UInt64?
        public var writtenBytes: UInt64?
        public var diskBytesPerSecond: Double?
        public var pid: Int32
        public var startToken: String
        public var name: String
        public var cpuPercent: Double
        public var memoryBytes: UInt64
        public var agentPid: Int32?
        public var unattributed: String?
    }

    public var observedAt: Date
    public var caller: String?
    public var sessions: [Session]
    public var recentCalls: [ActivityStore.Call]
    public var busy: [Busy]?
    public var truncated = false
    public var recentCallsOmitted: Int?
    public var busyOmitted: Int?
    public var sessionsOmitted: Int?
    public var omittedRows: Int?
    public var diskUnavailable: String?
    /// Names of the sessions without a peer id (records of an older build) with a `wait_for` call that can still run.
    /// It only ranks sessions, so it is not a coding key. A session with a peer id is never ranked by its name: see
    /// `waitingPeers`.
    var waiting: Set<String> = []
    /// Peer ids of the sessions with a live wait deadline. Two sessions can share a name, and only the one that waits
    /// keeps its place in a list that is cut. Not a coding key.
    var waitingPeers: Set<String> = []
    /// The peer id of the calling session, when it has a record. Not a coding key.
    var callerPeer: String?
    private enum CodingKeys: CodingKey {
        case observedAt, caller, sessions, recentCalls, busy, truncated, recentCallsOmitted, busyOmitted, sessionsOmitted, omittedRows, diskUnavailable
    }
    private var originMode: Bool { busy?.contains { $0.chain != nil } == true || omittedRows != nil }

    public static func collect(store: ActivityStore, caller: String? = nil, calls: Int = 5,
                               attribute: Bool = true, limit: Int = 10, origin: Bool = false,
                               sort: OriginMetric = .cpu, filter: OriginFilter = .init(), callerPeer: String? = nil) async -> AgentSessions {
        let sampler = SystemSampler()
        let snapshot = attribute ? await sampler.measure(interval: 1, includeProcesses: true) : nil
        let records = store.connectedRecords(pruneStale: true)
        let presences = records.map(\.presence)
        let sessions = records.map { record in
            let p = record.presence
            // The parent as the reader proved it now: one that ended, whose pid was used again or that belongs to
            // somebody else is not named, whatever the record claims.
            return Session(name: p.name, serverStartToken: origin && p.startToken.flatMap(UInt64.init).map { Proc.isAlive(.init(pid: p.pid, start: $0)) } == true ? p.startToken : nil, serverPid: p.pid, client: p.client, connectedAt: p.connectedAt,
                           lastSeen: p.lastSeen, agentPid: record.parent?.pid, agentStartToken: record.parent?.startToken,
                           agentName: record.parent == nil ? nil : p.agentName, peerID: p.peerID)
        }
        let log = store.recentCalls(limit: ActivityStore.logCapacity)
        let recent = log.reversed()
            .sorted { $0.date > $1.date }.prefix(calls)
            .map { ActivityStore.Call(date: $0.date, agent: $0.agent, tool: $0.tool) }
        var report = AgentSessions(observedAt: Date(), caller: caller, sessions: sessions, recentCalls: recent)
        report.callerPeer = callerPeer.flatMap { id in sessions.contains { $0.peerID == id } ? id : nil }
        // A session with a peer id waits while its own deadline lies ahead. Only a record without one falls back to
        // its name: to its own deadline when it has one, and to the log when it is older than deadlines. That log
        // counts only the calls of sessions without a peer id: a wait of a session with one says nothing about a
        // session of an older build that has its name.
        let logged = Set(log.filter { $0.tool == "wait_for" && $0.peer == nil && report.observedAt.timeIntervalSince($0.date) < 56 }.map(\.agent))
        for presence in presences {
            if let id = presence.peerID {
                if let deadline = presence.waitUntil, deadline > report.observedAt { report.waitingPeers.insert(id) }
            } else if presence.waitUntil.map({ $0 > report.observedAt }) ?? logged.contains(presence.name) {
                report.waiting.insert(presence.name)
            }
        }
        if let snapshot {
            let origins = OriginSnapshot(processes: snapshot.topProcesses ?? [], entries: Proc.currentUserTable() ?? [], sessions: presences)
            report.busy = origins.ranking(sort, limit: limit, filter: filter, details: origin)
            if origin && sort == .disk && !origins.diskAvailable { report.diskUnavailable = "no_counter_pair" }
            report.observedAt = snapshot.timestamp
        }
        return report
    }

    static func origin(of pid: Int32, parents: [Int32: Int32], agents: Set<Int32>) -> (agent: Int32?, reason: String?) {
        walk(from: pid) { next in parents[next].map { ($0, agents.contains(next)) } }
    }

    static func walk(from pid: Int32, step: (Int32) -> (parent: Int32, agent: Bool)?) -> (agent: Int32?, reason: String?) {
        var next = pid
        var seen: Set<Int32> = []
        for _ in 0...64 {
            if next == 1 { return (nil, "no_agent_ancestor") }
            guard seen.insert(next).inserted else { break }
            guard let node = step(next) else { return (nil, "ancestry_unreadable") }
            if node.agent { return (next, nil) }
            next = node.parent
        }
        return (nil, "walk_limit")
    }

    /// The order in which sessions keep their place in a list that is too long: the caller, the owners of the
    /// busy processes, the sessions that wait, then the latest Cydeck call.
    private var sessionsByPriority: [Session] {
        var owners: [Int32: Int] = [:]
        for (rank, row) in (busy ?? []).enumerated() { if let agent = row.agentPid, owners[agent] == nil { owners[agent] = rank } }
        func rank(_ s: Session) -> Int {
            // By id where the caller has one: two sessions can share a name.
            let isCaller = callerPeer.map { s.peerID == $0 } ?? (s.name == caller)
            let waits = s.peerID.map { waitingPeers.contains($0) } ?? waiting.contains(s.name)
            return isCaller ? -1 : s.agentPid.flatMap { owners[$0] } ?? (waits ? .max - 1 : .max)
        }
        return sessions.enumerated().sorted { a, b in
            let (x, y) = (rank(a.element), rank(b.element))
            if x != y { return x < y }
            if a.element.lastSeen != b.element.lastSeen { return a.element.lastSeen > b.element.lastSeen }
            return a.offset < b.offset
        }.map(\.element)
    }

    private mutating func shorten(to width: Int) {
        func short(_ text: String) -> String { text.count > width ? text.prefix(width) + "…" : text }
        caller = caller.map(short)
        for i in sessions.indices {
            sessions[i].name = short(sessions[i].name)
            sessions[i].client = sessions[i].client.map(short)
            sessions[i].agentName = sessions[i].agentName.map(short)
        }
        for i in (busy ?? []).indices {
            busy![i].name = short(busy![i].name)
            busy![i].agentName = busy![i].agentName.map(short)
            for j in (busy![i].chain ?? []).indices { busy![i].chain![j].name = short(busy![i].chain![j].name) }
        }
    }

    private mutating func removeLastBusyRow() {
        if originMode { omittedRows = (omittedRows ?? 0) + 1 }
        busy?.removeLast()
        busyOmitted = (busyOmitted ?? 0) + 1
    }

    package mutating func fit(measure: (AgentSessions) throws -> Bool) rethrows {
        let ranked = sessionsByPriority
        var width = 64
        while try !measure(self) {
            truncated = true
            if !recentCalls.isEmpty {
                recentCalls.removeLast()
                recentCallsOmitted = (recentCallsOmitted ?? 0) + 1
            } else if let i = busy?.lastIndex(where: { ($0.chain?.count ?? 0) > 1 }) {
                let omitted = busy?[i].omittedNodes ?? 0
                busy?[i].chain?.removeLast()
                busy?[i].omittedNodes = omitted + 1
            } else if let rows = busy?.count, rows > 1 {
                removeLastBusyRow()
            } else if sessions.count > 1 {
                // Keep the top process and the calling session together under the wire limit.
                sessions = Array(ranked.prefix(sessions.count - 1))
                sessionsOmitted = (sessionsOmitted ?? 0) + 1
            } else if width > 0 {
                // One process and one session are left: only their names can still be too long.
                shorten(to: width)
                width /= 2
            } else if busy?.isEmpty == false {
                removeLastBusyRow()
            } else if !sessions.isEmpty {
                sessions.removeLast()
                sessionsOmitted = (sessionsOmitted ?? 0) + 1
            } else { break }
        }
    }
}
