import CydeckCore
import Foundation

/// The instrument an agent's tool call asks about.
enum AgentRequestTarget: Hashable, Sendable {
    case metric(MetricID)
    /// The `PROC` tab.
    case processes
    /// The strain gauge.
    case overview
    /// The `SYS` tab, which carries the alert badge.
    case alerts
    /// The `AGT` tab.
    case agents
    /// The model badge in the header.
    case hardware
    /// The `IMPLANTS` mode button.
    case implants

    /// Nil for a tool that has no instrument yet. A test goes through every tool that the server lists.
    static func targets(tool: String, detail: String?) -> [Self]? {
        let detail = detail ?? ""
        switch tool {
        case "get_system_stats", "diagnose_system": return MetricID.allCases.map(Self.metric)
        case "get_top_processes":
            let metric: MetricID
            if detail.hasPrefix("memory") { metric = .memory }
            else if detail.hasPrefix("gpu") { metric = .gpu }
            else if detail.hasPrefix("disk") { metric = .disk }
            else if detail.hasPrefix("network") { metric = .network }
            else if detail.hasPrefix("power") { metric = .battery }
            else { metric = .cpu }
            return [.processes, .metric(metric)]
        case "find_processes", "track_processes", "get_process_tree", "get_simulator_usage", "get_orphan_processes":
            return [.processes]
        case "wait_for":
            // A detail can end with " with args filter".
            if detail.hasPrefix("cpu_idle") { return [.metric(.cpu)] }
            if detail.hasPrefix("memory_pressure_normal") { return [.metric(.memory)] }
            if detail.hasPrefix("disk_free_above") { return [.metric(.disk)] }
            if detail.hasPrefix("port_listening") { return [.metric(.network)] }
            if detail.hasPrefix("load_alert") { return [.alerts] }
            return [.processes]
        case "get_developer_storage": return [.metric(.disk)]
        case "get_stats_history": return [.overview]
        case "get_alerts", "configure_load_alerts": return [.alerts]
        case "get_environment": return [.hardware]
        case "get_external_devices": return [.implants]
        // `get_health` is not in the call log. The health trace on the link glyph of the same tab shows it.
        case "get_agent_sessions", "get_health": return [.agents]
        default: return nil
        }
    }
}

/// One request on the GPU clock: the signal arrives, the instrument is scanned, the answer goes back.
struct AgentRequest: Equatable, Sendable {
    static let scan = 0.35
    /// The way back to the `AGT` tab, with the tail of the signal.
    static let back = 0.35
    /// Alt takes the signal from the `AGT` tab in `hop` seconds, holds it for `hold` and gives it to the instrument in
    /// `give`. The answer goes the same way back.
    static let hop = 0.22, hold = 0.16, give = 0.18

    var call: ActivityStore.Call
    var targets: [AgentRequestTarget]
    var start: Double
    /// When the answer leaves. Nil while the agent still waits for it.
    var answer: Double?
    /// A `wait_for` that was seen waiting.
    var held = false
    /// Alt carries it. Without her the signal goes straight to the instrument.
    var carried = false

    var arrival: Double { Self.arrival(carried) }
    var reply: Double { (carried ? Self.give + Self.hold : 0) + Self.back }
    var end: Double { answer.map { $0 + reply } ?? .infinity }

    static func arrival(_ carried: Bool) -> Double { carried ? hop + hold + give : 0.25 }
}

struct AgentRequests: Equatable, Sendable {
    /// Newest first.
    var active: [AgentRequest] = []
    /// The last call of the past minute for each instrument.
    var traces: [AgentRequestTarget: ActivityStore.Call] = [:]
}

/// Joins the logged calls with the replies of the same peer. The log has the tool but not the reply. The impulses have
/// the reply but not the tool.
struct AgentRequestTracker: Equatable, Sendable {
    static let replayAge: TimeInterval = 4
    static let traceAge: TimeInterval = 60
    /// A call whose reply never shows (an older build, a lost record) stops here.
    static let openAge = 20.0

    private(set) var requests = AgentRequests()
    /// Nil until the first look, which replays nothing.
    private var calls: [ActivityStore.Call]?

    mutating func dropActive() { requests.active.removeAll() }

    mutating func ingest(_ screen: ScreenSnapshot, now: Date, uptimeNS: UInt64, gpuNow: Double, animated: Bool,
                         carried: Bool = false) {
        let first = calls == nil
        let fresh = Self.newCalls(screen.recentCalls, since: calls ?? [])
        calls = screen.recentCalls

        for call in screen.recentCalls.reversed() {
            for target in AgentRequestTarget.targets(tool: call.tool, detail: call.detail) ?? []
            where requests.traces[target].map({ $0.date <= call.date }) ?? true {
                requests.traces[target] = call
            }
        }
        requests.traces = requests.traces.filter { now.timeIntervalSince($0.value.date) <= Self.traceAge }

        guard animated else { return dropActive() }
        for call in fresh.reversed() {
            guard let targets = AgentRequestTarget.targets(tool: call.tool, detail: call.detail) else { continue }
            let held = Self.waits(call, in: screen, at: now)
            if first {
                // A wait that began before the panel opened is shown at its scan step.
                guard held else { continue }
                var open = AgentRequest(call: call, targets: targets, start: gpuNow, held: true, carried: carried)
                open.start -= open.arrival + AgentRequest.scan
                requests.active.insert(open, at: 0)
                continue
            }
            guard held || now.timeIntervalSince(call.date) <= Self.replayAge else { continue }
            var next = AgentRequest(call: call, targets: targets, start: gpuNow, held: held, carried: carried)
            // A wait stays until its own end. `AgentRequestMarks` joins it with the calls that come meanwhile.
            if let same = requests.active.firstIndex(where: { $0.targets == targets && !$0.held }) {
                // A burst for one instrument is one scene, not one arrival for each call.
                // Whoever has the signal keeps it, or the scan would move.
                let last = requests.active[same]
                if gpuNow < last.answer ?? .infinity { (next.start, next.carried) = (last.start, last.carried) }
                requests.active.remove(at: same)
            }
            requests.active.insert(next, at: 0)
        }
        for index in requests.active.indices where requests.active[index].answer == nil {
            // A wait that began without Alt goes over to her. The scan stays where it was.
            if carried, requests.active[index].held, !requests.active[index].carried {
                let scan = requests.active[index].start + requests.active[index].arrival
                requests.active[index].carried = true
                requests.active[index].start = scan - requests.active[index].arrival
            }
            let request = requests.active[index]
            if Self.waits(request.call, in: screen, at: now) {
                requests.active[index].held = true
            } else if request.held || Self.answered(request.call, in: screen, now: now, uptimeNS: uptimeNS) {
                requests.active[index].answer = max(gpuNow, request.start + request.arrival + AgentRequest.scan)
            }
        }
        requests.active.removeAll {
            $0.end <= gpuNow || $0.answer == nil && !$0.held && gpuNow - $0.start > Self.openAge
        }
    }

    /// The calls in front of the part that both lists share. The log rounds a date down to one second, so equal records
    /// are different calls and a set would lose them.
    static func newCalls(_ next: [ActivityStore.Call], since old: [ActivityStore.Call]) -> [ActivityStore.Call] {
        let count = (0...next.count).first { next.dropFirst($0).elementsEqual(old.prefix(next.count - $0)) }
        return Array(next.prefix(count ?? next.count))
    }

    private static func waits(_ call: ActivityStore.Call, in screen: ScreenSnapshot, at now: Date) -> Bool {
        guard call.tool == "wait_for", let peer = call.peer else { return false }
        return screen.agents.contains { $0.peerID == peer && $0.waitUntil.map { $0 > now } ?? false }
    }

    private static func answered(_ call: ActivityStore.Call, in screen: ScreenSnapshot, now: Date, uptimeNS: UInt64) -> Bool {
        // An older build names no peer, and a session that ended sends nothing more.
        guard let peer = call.peer.flatMap(UUID.init(uuidString:)),
              screen.collaboration.peers.contains(where: { $0.peerID == peer }) else { return true }
        // An older build logs only the date, which is cut to one second.
        let age = UInt64(max(0, now.timeIntervalSince(call.date)) * 1e9)
        let asked = call.askedNS ?? uptimeNS - min(uptimeNS, age)
        return screen.collaboration.impulses.contains {
            $0.peerID == peer && $0.exchange == .outboundTelemetry(.tool) && $0.uptimeNS >= asked
        }
    }
}
