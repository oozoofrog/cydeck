import Foundation
import Synchronization

/// Model Context Protocol server over stdio (newline-delimited JSON-RPC 2.0, no batches).
///
/// `run` only reads stdin. Tool calls run one at a time on `work`; each `wait_for` has a task of its own, so
/// `ping` and `notifications/cancelled` are answered while it waits. Every request can be cancelled: a
/// cancelled request gets no response. Every write to stdout goes through `output` in order, so messages
/// never interleave. Memory stays bounded: requests are admitted only up to fixed limits, input lines are
/// capped, and the reader stops reading while too much output is waiting to be written (a client that
/// doesn't read stdout gets backpressure, not an ever-growing queue).
public final class MCPServer: @unchecked Sendable {
    static let supportedVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
    /// Every tool response (the whole JSON-RPC line) stays within this many bytes.
    public static let maxResponseBytes = 4096
    /// Requests waiting for or running on the work lane, and pending `wait_for` calls, per session.
    static let maxQueuedCalls = 32
    static let maxPendingWaits = 8
    /// Longest accepted request id (string ids), in UTF-8 bytes.
    static let maxIDBytes = 256
    /// Longest accepted input line; longer messages are rejected unparsed.
    static let maxLineBytes = 1 << 20
    /// Output waiting to be written beyond which the reader pauses.
    static let maxPendingOutputBytes = 256 * 1024
    /// Returned by the stdin reader for a line over `maxLineBytes`.
    static let oversizedLine = "\u{0}cydeck-oversized-line"

    // From `sampler` to `waitDeadlines`: used only by jobs on `work`.
    private let history: HistoryStore
    private let activity: ActivityStore
    private let loadAlerts: LoadAlertStore
    private let tracks: TrackManager
    private let snapshotDelta = SnapshotDelta()
    private let sampler = SystemSampler()
    private let directory = ProcessDirectory()
    private let pid = ProcessInfo.processInfo.processIdentifier
    private let fixedName: String?
    private var agentName: String
    private var agentIdentity: (pid: Int32, token: String, name: String?)?
    private var clientName: String?
    /// The first `initialize` was answered. A second one is refused.
    private var initialized = false
    private var waitDeadlines: [Int: Date] = [:]
    private var memoryReviewWatcher: Task<Void, Never>?
    var memoryReviewPollInterval: TimeInterval = 15
    private var loadAlertSubscribed = false
    private var loadAlertTailMuted = false
    /// Active single-writer-leased evaluator (only runs when explicitly subscribed and lease is acquired).
    private var loadAlertWatcher: Task<Void, Never>?
    /// Read-only `load-alert-events.jsonl` tailer auto-started on `notifications/initialized` (zero process scans).
    private var loadAlertEventTailer: Task<Void, Never>?
    /// Poll cadence for active load-alert evaluator (overridable in tests).
    var loadAlertPollInterval: TimeInterval = 1.5
    /// Poll cadence for read-only `load-alert-events.jsonl` tailer (overridable in tests).
    var loadAlertTailInterval: TimeInterval = 1.5

    // Used only by the task that reads stdin (`dispatch`): the ticket of the handshake that stands, 0 when none
    // does. `session` gives out the tickets and keeps what belongs to each.
    private var sessionGen: UInt64 = 0

    private let work = TaskLane(priority: .userInitiated)
    private let ending: Ending
    private let requests: Requests
    private let output: Output
    private let health: HealthSources
    private let outputFailed: (@Sendable () -> Void)?
    /// Runs on the reader after a request was admitted, where a request once waited to be queued (tests).
    private let admitted: (@Sendable (String) async -> Void)?
    /// This launch's presence record.
    let session: PeerSession

    /// Set once when the session starts to end: by the write to stdout that fails, in the step that notes the
    /// failure, and at the start of `shutdown`. From then on nothing is admitted and the reader stops. An atomic,
    /// because the failure is noted inside the output actor and admission must close before anything else runs.
    private final class Ending: Sendable {
        private let flag = Atomic<Bool>(false)
        var begun: Bool { flag.load(ordering: .acquiring) }
        func begin() { flag.store(true, ordering: .releasing) }
    }

    /// The requests that have not been answered yet.
    private actor Requests {
        struct Ticket: Sendable { let key: String; let number: Int }
        enum Admission { case admitted(Ticket), duplicate, full, waitsFull, closed }

        private struct Entry {
            let number: Int
            let isWait: Bool
            /// The handshake ticket of an `initialize` that got one, else 0.
            let initTicket: UInt64
            /// Suppresses the response.
            var cancelled = false
            /// The job of an `initialize` has started: a cancellation no longer changes anything.
            var firm = false
            /// Ends a wait, or the subprocess a call runs (get_environment's toolchain probe).
            var stop: (@Sendable () -> Void)?
        }
        private var pending: [String: Entry] = [:]
        private var queuedCalls = 0
        // Keep a bounded reservation until the lane has consumed the wait's last job.
        // Cancellation frees the live slot immediately, but cannot grow the lane.
        private var waitJobs: [Int: Bool] = [:]

        func shouldRecord(_ ticket: Ticket) -> Bool { waitJobs[ticket.number] == true }
        /// Waits whose last job the lane has not consumed yet.
        var openWaits: Int { waitJobs.count }
        func retired(_ ticket: Ticket) { waitJobs[ticket.number] = nil }

        private var next = 0
        private var closing: Task<Void, Never>?
        /// The handshake ticket whose `notifications/initialized` job is queued, 0 when none is.
        private var readyReserved: UInt64 = 0
        private let ending: Ending

        init(_ ending: Ending) { self.ending = ending }

        /// The session is ending: nothing new starts.
        private var refusing: Bool { closing != nil || ending.begun }

        /// One `notifications/initialized` job at a time for the handshake with this ticket: a flood of them cannot
        /// grow the lane. `enqueue` runs here, in the step that reserves. The reservation belongs to the ticket: the
        /// job of a handshake that was cancelled holds none, so the next handshake reserves its own.
        func reserveReady(_ ticket: UInt64, _ enqueue: @Sendable () -> Void) -> Bool {
            guard ticket != 0, readyReserved != ticket, !refusing else { return false }
            readyReserved = ticket
            enqueue()
            return true
        }

        /// The job that `reserveReady(ticket)` queued has run. A job of an older ticket frees nothing.
        func releaseReady(_ ticket: UInt64) { if readyReserved == ticket { readyReserved = 0 } }

        /// Admits a request and queues its work in one step. `enqueue` adds the jobs of the request to the work lane
        /// and returns the body of a wait, which starts here too. The end of the session closes admission on this
        /// actor before it drains the lane, so every admitted request is on the lane ahead of that drain: no ticket
        /// exists without its job, and no job is queued after the drain.
        func admit(_ key: String, isWait: Bool, initTicket: UInt64 = 0,
                   enqueue: @Sendable (Ticket) -> (@Sendable () async -> Void)?) -> Admission {
            guard !refusing else { return .closed }
            guard pending[key] == nil else { return .duplicate }
            guard (isWait ? waitJobs.count : queuedCalls) < MCPServer.maxQueuedCalls else { return .full }
            if isWait && pending.values.filter(\.isWait).count >= MCPServer.maxPendingWaits { return .waitsFull }
            next += 1
            pending[key] = Entry(number: next, isWait: isWait, initTicket: initTicket)
            if isWait { waitJobs[next] = true } else { queuedCalls += 1 }
            let ticket = Ticket(key: key, number: next)
            if let body = enqueue(ticket) { _ = start(ticket, body) }
            return .admitted(ticket)
        }

        private func isPending(_ ticket: Ticket) -> Bool { pending[ticket.key]?.number == ticket.number }

        func isCancelled(_ ticket: Ticket) -> Bool { !isPending(ticket) || pending[ticket.key]!.cancelled }

        /// The job of an `initialize` starts. False when the request was cancelled before: then its handshake never
        /// happened. True: from here on a cancellation of it changes nothing, so a handshake that ran is always
        /// answered and the peer never holds a session it got no answer for. (MCP lets no client cancel
        /// `initialize`, and a receiver may ignore a cancellation of a request that can no longer be cancelled.)
        func commit(_ ticket: Ticket) -> Bool {
            guard isPending(ticket), !pending[ticket.key]!.cancelled else { return false }
            pending[ticket.key]!.firm = true
            return true
        }

        /// Ends the request. False when its response must not be sent.
        func finish(_ ticket: Ticket) -> Bool {
            guard isPending(ticket), let entry = pending.removeValue(forKey: ticket.key) else { return false }
            if !entry.isWait { queuedCalls -= 1 }
            return !entry.cancelled
        }

        /// Runs `body` in a task that a cancellation of the request also cancels. Starting and registering are one step, so
        /// a shutdown in between can't miss the task.
        func start<T: Sendable>(_ ticket: Ticket, _ body: @escaping @Sendable () async -> T) -> Task<T, Never> {
            // Keep the first instruction isolated here until registration or cancellation completes.
            let task = Task { await registered(body) }
            if refusing || isCancelled(ticket) { task.cancel() } else { pending[ticket.key]!.stop = { task.cancel() } }
            return task
        }

        private func registered<T: Sendable>(_ body: @Sendable () async -> T) async -> T {
            await body()
        }

        /// `notifications/cancelled`: the request's response is suppressed; a pending wait stops at once. Returns the
        /// handshake ticket of an `initialize` that this call cancelled before its job started, and frees the
        /// `notifications/initialized` reservation of that ticket in the same step. Nil for everything else.
        func cancel(_ key: String) -> UInt64? {
            guard let entry = pending[key], !entry.firm else { return nil }
            if entry.isWait { waitJobs[entry.number] = false; pending[key] = nil } else { pending[key]!.cancelled = true }
            entry.stop?()
            guard entry.initTicket != 0, !entry.cancelled else { return nil }
            if readyReserved == entry.initTicket { readyReserved = 0 }
            return entry.initTicket
        }

        /// Drops the waits that are actually waiting; a wait rejected for bad arguments is answered like any queued
        /// call. Queued calls still answer, but a slow toolchain probe doesn't hold up the exit.
        func stopForShutdown() {
            for (key, entry) in pending {
                guard let stop = entry.stop else { continue }
                if entry.isWait { waitJobs[entry.number] = false; pending[key] = nil }
                stop()
            }
        }

        /// Runs `body` for the first caller; every caller returns when it has ended.
        func close(_ body: @escaping @Sendable () async -> Void) async {
            let task = closing ?? Task { await body() }
            closing = task
            await task.value
        }
    }

    /// Writes messages one at a time, in order. The first write that fails is the last: the other end is gone, so the
    /// messages still queued are dropped and `failed` runs once.
    private actor Output {
        private let write: @Sendable (Data) async -> Bool
        private let lane = TaskLane(priority: .userInitiated)
        private var pendingBytes = 0
        private(set) var warningsEnabled = true

        func setLogLevel(_ level: String) {
            warningsEnabled = !["error", "critical", "alert", "emergency"].contains(level)
        }

        func sendWarning<T: Encodable & Sendable>(_ event: T, logger: String) -> Bool {
            guard !Task.isCancelled, !hasFailed, warningsEnabled, pendingBytes < MCPServer.maxPendingOutputBytes,
                  let data = try? MCPServer.encoder.encode(event),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { return false }
            let message: [String: Any] = [
                "jsonrpc": "2.0", "method": "notifications/message",
                "params": ["level": "warning", "logger": logger, "data": obj] as [String: Any]
            ]
            send(MCPServer.line(message, toolCall: false))
            return true
        }

        private var reader: CheckedContinuation<Void, Never>?
        private(set) var hasFailed = false
        private var failed: (@Sendable () -> Void)?
        /// Runs between the end of a write and the note of it (tests).
        private let stamped: (@Sendable () async -> Void)?

        init(_ write: @escaping @Sendable (Data) async -> Bool, stamped: (@Sendable () async -> Void)? = nil) {
            self.write = write
            self.stamped = stamped
        }

        func onFailure(_ body: @escaping @Sendable () -> Void) { failed = body }

        /// `written` runs after the message went out, and not when it did not. It gets the moment the write ended,
        /// as `Proc.nowNs()` and as a date, taken right here: the call itself can get its turn much later.
        func send(_ data: Data, written: (@Sendable (_ completedUptimeNS: UInt64, _ at: Date) async -> Void)? = nil) {
            guard !hasFailed else { return }
            pendingBytes += data.count
            lane.add { [write, stamped] in
                let ok = await self.hasFailed ? false : await write(data)
                let completed = Proc.nowNs(), at = Date()
                await self.finished(data.count, ok: ok)
                guard ok, let written else { return }
                await stamped?()
                await written(completed, at)
            }
        }

        private func finished(_ count: Int, ok: Bool) {
            pendingBytes -= count
            if !ok, !hasFailed {
                hasFailed = true
                // Not awaited here: the handler ends the session, and the end waits for this lane.
                failed?()
                failed = nil
            }
            guard hasFailed || pendingBytes <= MCPServer.maxPendingOutputBytes else { return }
            reader?.resume()
            reader = nil
        }

        /// Backpressure: the reader waits while the client is not reading what was already written.
        func room() async {
            if !hasFailed, pendingBytes > MCPServer.maxPendingOutputBytes { await withCheckedContinuation { reader = $0 } }
        }

        func flush() async { await lane.run {} }
    }

    /// `write` receives one complete message (with its trailing newline) at a time, in order, and returns false when the
    /// other end is gone. That ends the session as a closed stdin does; `outputFailed` runs after that end. `launch` is
    /// what this process captured when it started, and `health` is where `get_health` reads.
    public convenience init(history: HistoryStore, activity: ActivityStore, tracks: TrackManager, name: String?,
                            launch: LaunchIdentity = .capture(), health: HealthSources = HealthSources(),
                            outputFailed: (@Sendable () -> Void)? = nil,
                            write: @escaping @Sendable (Data) async -> Bool = { await Descriptor.write($0, to: STDOUT_FILENO) }) {
        self.init(history: history, activity: activity, tracks: tracks, name: name, health: health, outputFailed: outputFailed,
                  session: PeerSession(store: activity, launch: launch), admitted: nil, write: write)
    }

    /// `session`, `admitted` and `stamped` are for tests: a presence record with its own writer, a stop after admission,
    /// and a stop between the write of an answer and the note of it.
    init(history: HistoryStore, activity: ActivityStore, tracks: TrackManager, name: String?, health: HealthSources,
         outputFailed: (@Sendable () -> Void)?, session: PeerSession, admitted: (@Sendable (String) async -> Void)?,
         stamped: (@Sendable () async -> Void)? = nil, write: @escaping @Sendable (Data) async -> Bool) {
        self.history = history
        self.activity = activity
        self.loadAlerts = LoadAlertStore(directory: activity.directory)
        self.tracks = tracks
        self.fixedName = name.map { Self.cleanName($0) }
        self.agentName = self.fixedName ?? "agent"
        self.health = health
        self.outputFailed = outputFailed
        self.admitted = admitted
        self.session = session
        let ending = Ending()
        self.ending = ending
        requests = Requests(ending)
        output = Output(write, stamped: stamped)
    }

    /// A `write` that cannot fail.
    public convenience init(history: HistoryStore, activity: ActivityStore, tracks: TrackManager, name: String?,
                            write: @escaping @Sendable (Data) async -> Void) {
        self.init(history: history, activity: activity, tracks: tracks, name: name, write: { await write($0); return true })
    }

    /// Where this server's tracks save their summaries.
    public var tracksHome: URL { tracks.home }

    /// Serves until `readLine` returns nil (stdin closed).
    public func run(readLine: (() async -> String?)? = nil) async {
        let reader = StdinLineReader(maxLine: Self.maxLineBytes)
        let next = readLine ?? { await reader.next() }
        // Runs inside the output actor, in the step that notes the failure: admission is closed before the fault is
        // written or anything else happens. The end itself runs in a task of its own, never on the output lane.
        await output.onFailure { [weak self, ending] in
            ending.begin()
            Task { await self?.endAfterOutputFailure() }
        }
        while !ending.begun {
            await output.room()
            // A failed output ends the wait for room: then no further line is read.
            guard !ending.begun, let line = await next(), !ending.begun else { break }
            if line == Self.oversizedLine {
                await send(errorResponse(id: NSNull(), code: -32600, message: "Invalid Request: message longer than \(Self.maxLineBytes) bytes"))
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                await send(errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
                continue
            }
            if object is [Any] {
                await send(errorResponse(id: NSNull(), code: -32600, message: "Invalid Request: JSON-RPC batches are not supported; send one message per line"))
            } else if let request = object as? [String: Any] {
                await dispatch(request)
            } else {
                await send(errorResponse(id: NSNull(), code: -32600, message: "Invalid Request: a message must be a JSON object"))
            }
        }
        await shutdown()
    }

    /// Ends the session: admits nothing more, drops pending waits without answering, lets queued calls finish, saves
    /// and stops tracks (reaping their captures), removes this launch's presence record. Safe to call more than once
    /// and from a signal handler; every call returns when the session has ended.
    /// Waits that still have a job to run on the work lane, their cleanup included (tests).
    var openWaits: Int { get async { await requests.openWaits } }

    public func shutdown() async {
        ending.begin()
        await requests.close { [self] in
            await requests.stopForShutdown()
            await work.run {}
            await tracks.stopAll(reason: "session_ended")
            await tracks.durations.drain()
            await work.run { [self] in
                waitDeadlines.removeAll()
                memoryReviewWatcher?.cancel()
                await memoryReviewWatcher?.value
                memoryReviewWatcher = nil
                loadAlertSubscribed = false
                loadAlertWatcher?.cancel()
                await loadAlertWatcher?.value
                loadAlertWatcher = nil
                loadAlertEventTailer?.cancel()
                await loadAlertEventTailer?.value
                loadAlertEventTailer = nil
            }
            // From here on no job writes the record: the cleanup of a wait that ends later finds the session closed.
            await session.close()
            await output.flush()
        }
    }

    /// The client no longer reads stdout. Admission closed when the failure was noted, so the write of the fault holds
    /// up no new work. Runs outside the output lane, which the end of the session waits for.
    private func endAfterOutputFailure() async {
        await session.fault(.outputFailed)
        await shutdown()
        outputFailed?()
    }

    // MARK: Dispatch

    /// JSON-RPC ids: a string (at most `maxIDBytes`) or an integer. MCP forbids null; booleans and
    /// fractions are not integers. Every id check (requests, responses, cancellations) uses this.
    static func validID(_ id: Any) -> Bool {
        if let n = id as? NSNumber {
            return CFGetTypeID(n) != CFBooleanGetTypeID() && !CFNumberIsFloatType(n)
        }
        if let s = id as? String { return s.utf8.count <= maxIDBytes }
        return false
    }

    /// Type-exact key for a valid id: the string "1" and the integer 1 are different requests.
    static func requestKey(_ id: Any?) -> String? {
        guard let id, validID(id) else { return nil }
        if let n = id as? NSNumber { return "n:\(n.stringValue)" }
        return "s:\(id as! String)"
    }

    /// What an accepted request is, for the presence record. Nil for `initialize` and for methods this server lacks.
    static func exchangeKind(method: String, params: [String: Any]) -> ExchangeKind? {
        switch method {
        case "ping": .ping
        case "tools/list", "resources/list", "prompts/list": .discovery
        case "tools/call": params["name"] as? String == "get_health" ? .health : .tool
        default: nil
        }
    }

    private func dispatch(_ request: [String: Any]) async {
        let arrived = Date()
        let rawID = request["id"]
        let echoID: Any = rawID.flatMap { Self.validID($0) ? $0 : nil } ?? NSNull()
        func invalid(_ why: String) async { await send(errorResponse(id: echoID, code: -32600, message: "Invalid Request: \(why)")) }

        guard request["jsonrpc"] as? String == "2.0" else { return await invalid("jsonrpc must be \"2.0\"") }
        let hasResult = request["result"] != nil, hasError = request["error"] != nil
        guard let methodValue = request["method"] else {
            // A response (to a request we never sent): exactly one of result/error and a valid id; ignored.
            guard hasResult || hasError else { return await invalid("method is required") }
            guard hasResult != hasError else { return await invalid("a response has either result or error, not both") }
            guard let id = rawID, Self.validID(id) || (hasError && id is NSNull) else {
                return await invalid("id must be a string (at most \(Self.maxIDBytes) bytes) or an integer")
            }
            return
        }
        guard !hasResult && !hasError else { return await invalid("a request or notification can't carry result or error") }
        guard let method = methodValue as? String else { return await invalid("method must be a string") }
        if let params = request["params"], !(params is [String: Any]) {
            return await invalid("params must be an object")
        }
        let params = request["params"] as? [String: Any] ?? [:]

        guard let id = rawID else {
            // Notification: never answered. A cancellation names a request by a valid id of the same type.
            if method == "notifications/cancelled", let key = Self.requestKey(params["requestId"]),
               let retired = await requests.cancel(key) {
                // An `initialize` that had not started was cancelled: its handshake never happened. What was kept
                // for it goes now, not when its job gets its turn, so an `initialize` that follows at once starts
                // clean. The job that is still queued finds its request cancelled and does nothing.
                await session.retire(retired)
                if sessionGen == retired { sessionGen = 0 }
            }
            // Before any `initialize` it means nothing. After one it runs behind that job, also when both lines came
            // together, and only one such job is queued at a time for one handshake.
            if method == "notifications/initialized", sessionGen != 0, await session.noteReady(sessionGen) {
                let generation = sessionGen
                _ = await requests.reserveReady(generation) { [self] in
                    work.add { [self] in
                        if await session.ready(at: arrived, generation: generation) {
                            startMemoryReviewWatcher()
                            startLoadAlertEventTailer()
                        }
                        await requests.releaseReady(generation)
                    }
                }
            }
            return
        }
        guard let key = Self.requestKey(id) else {
            return await invalid("id must be a string (at most \(Self.maxIDBytes) bytes) or an integer")
        }

        if method == "ping" {
            // Answered here, before the queues: one actor call notes it, and no file is read or written on this path.
            // Before `initialize` has run, the session keeps the note for the record to come.
            await session.observe(.inboundRequest(.ping), at: arrived, generation: sessionGen)
            await send(result(id: id, [:]), kind: .ping, generation: sessionGen)
            return
        }
        // Every request counts against the limits before its arguments are looked at.
        let isWait = method == "tools/call" && params["name"] as? String == "wait_for"
        let isInitialize = method == "initialize"
        let kind = Self.exchangeKind(method: method, params: params)
        // The handshake gets its ticket before the admission: the job can run as soon as it is admitted. While a
        // handshake stands there is no ticket (0): a second `initialize` is refused when it gets its turn.
        let initTicket: UInt64 = isInitialize ? await session.admitInitialize() : 0
        let generation = isInitialize ? initTicket : sessionGen
        let admission = await requests.admit(key, isWait: isWait, initTicket: initTicket) { [self] ticket in
            if isWait { return enqueueWait(id: id, ticket: ticket, params: params, arrived: arrived, generation: generation) }
            work.add { [self] in
                // A handshake that was cancelled before this point never happened, and the reader retired it when
                // the cancellation came. One that starts here runs and is answered, whatever comes later.
                let cancelled = initTicket != 0 ? !(await requests.commit(ticket)) : await requests.isCancelled(ticket)
                let response: [String: Any]? = cancelled ? nil
                    : await handle(method: method, id: id, params: params, ticket: ticket, arrived: arrived, generation: generation)
                if await requests.finish(ticket), let response {
                    await send(response, toolCall: method == "tools/call", kind: kind, generation: generation)
                }
            }
            return nil
        }
        guard case .admitted = admission else {
            await session.retire(initTicket)
            switch admission {
            case .admitted, .closed: return
            case .duplicate:
                return await send(errorResponse(id: id, code: -32600, message: "Invalid Request: id \(id) is already in use by a pending request"))
            case .waitsFull:
                return await send(errorResponse(id: id, code: -32000,
                    message: "too many pending wait_for calls (\(Self.maxPendingWaits)); cancel one or wait for it to finish"))
            case .full:
                return await send(errorResponse(id: id, code: -32000,
                    message: "too many requests in progress (\(Self.maxQueuedCalls)); retry later"))
            }
        }
        await admitted?(method)
        if isInitialize { if initTicket != 0 { sessionGen = initTicket } }
        else { await session.observe(kind.map { .inboundRequest($0) }, at: arrived, generation: generation) }
    }

    private func handle(method: String, id: Any, params: [String: Any], ticket: Requests.Ticket, arrived: Date, generation: UInt64) async -> [String: Any] {
        // The lane keeps the order of the lines: a request that runs here before the client confirmed the handshake
        // came before that confirmation, or without one.
        if method != "initialize" { await session.servedWithoutReady() }
        switch method {
        case "initialize":
            guard !initialized else {
                return errorResponse(id: id, code: -32600, message: "Invalid Request: initialize was already answered in this session")
            }
            // It came while another `initialize` stood, and that one was cancelled before it ran: this one took no
            // part in a handshake, and nothing of the other one is left that it could take over.
            guard generation != 0 else {
                return errorResponse(id: id, code: -32600, message: "Invalid Request: another initialize was pending when this one arrived; send initialize again")
            }
            return result(id: id, await initialize(params, at: arrived, generation: generation))
        case "tools/list":
            return result(id: id, ["tools": Self.tools])
        case "tools/call":
            guard let name = params["name"] as? String else {
                return errorResponse(id: id, code: -32602, message: "Invalid params: name (string) is required")
            }
            guard Self.toolNames.contains(name) else {
                return errorResponse(id: id, code: -32602, message: "Unknown tool: \(String(name.prefix(64)))")
            }
            if let a = params["arguments"], !(a is [String: Any]) {
                return errorResponse(id: id, code: -32602, message: "Invalid params: arguments must be an object")
            }
            return await callTool(name: name, args: params["arguments"] as? [String: Any] ?? [:], id: id, ticket: ticket, arrived: arrived)
        case "resources/list":
            return result(id: id, ["resources": []])
        case "prompts/list":
            return result(id: id, ["prompts": []])
        case "logging/setLevel":
            if let level = params["level"] as? String { await output.setLogLevel(level) }
            return result(id: id, [:])
        default:
            return errorResponse(id: id, code: -32601, message: "Method not found: \(String(method.prefix(64)))")
        }
    }

    /// Client-supplied names end up in files and the app's UI: printable, at most 64 characters.
    static func cleanName(_ s: String) -> String {
        let printable = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        var out = String(printable.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        while out.utf8.count > 128 { out.removeLast() }
        return out
    }

    static func parentIdentity(parent: () -> Int32 = getppid,
                               start: (Int32) -> UInt64? = { Proc.usage($0)?.start },
                               readName: (Int32) -> String? = Proc.name) -> (pid: Int32, token: String, name: String?)? {
        let pid = parent()
        guard pid > 1, let token = start(pid), token > 0 else { return nil }
        let name = readName(pid)
        guard parent() == pid, start(pid) == token else { return nil }
        return (pid, String(token), name)
    }

    private func initialize(_ params: [String: Any], at arrived: Date, generation: UInt64) async -> [String: Any] {
        let requested = params["protocolVersion"] as? String ?? ""
        let version = Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[2]
        var clientVersion: String?
        if let info = params["clientInfo"] as? [String: Any] {
            if let name = info["name"] as? String {
                let cleaned = Self.cleanName(name)
                clientName = cleaned.isEmpty ? nil : cleaned
            }
            if let text = info["version"] as? String {
                let cleaned = String(Self.cleanName(text).prefix(32))
                clientVersion = cleaned.isEmpty ? nil : cleaned
            }
        }
        // `roots` counts when it is an object, an empty one too. Other capabilities are not looked at.
        let roots = (params["capabilities"] as? [String: Any])?["roots"] as? [String: Any]
        let listChanged = (roots?["listChanged"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        agentIdentity = Self.parentIdentity()
        agentName = activity.uniqueAgentName(fixedName ?? clientName ?? "agent", pid: pid)
        initialized = true
        await session.begin(.init(name: agentName, client: clientName, clientVersion: clientVersion,
                                  requestedProtocol: String(Self.cleanName(requested).prefix(32)), protocolVersion: version,
                                  supportsRoots: roots != nil, rootsListChanged: listChanged, parent: agentIdentity,
                                  pathMatch: HealthCheck.pathMatch(session.launch, app: health.installedApp), at: arrived),
                            generation: generation)
        return [
            "protocolVersion": version,
            "capabilities": ["tools": ["listChanged": false], "logging": [String: Any]()],
            "serverInfo": ["name": "cydeck", "version": CydeckVersion.current],
            "instructions": Self.instructions,
        ]
    }


    /// Codex shows its model only the first line, up to 194 characters (SDD 0011).
    static let instructions = """
    Before a build, tests or heavy job, or on a slow Mac: diagnose_system (purpose heavy_work says how many parallel jobs fit now). Current user only.
    S: get_system_stats
    T: get_top_processes
    F: find_processes
    W: track_processes
    Wait: wait_for
    Env: get_environment
    Past: get_stats_history
    Agt: get_agent_sessions
    Tree: get_process_tree
    Sim: get_simulator_usage
    Disk: get_developer_storage
    Orp: get_orphan_processes
    Dev: get_external_devices
    Alerts: get_alerts
    LoadAlerts: configure_load_alerts
    Health: get_health
    History needs the menu app. A wait lasts at most 55 seconds. Keep a startToken to guard against PID reuse. Structured content fits 4096 bytes. Omission counts mark trimmed lists.
    """

    // MARK: Tools

    private static let portProperty: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 65535]

    private static let selectorProperties: [String: [String: Any]] = [
        "pid": ["type": "integer", "minimum": 1, "description": "Process id."],
        "startToken": ["type": "string", "description": "From find_processes or get_top_processes; with pid, guards against pid reuse."],
        "name": ["type": "string", "minLength": 1, "maxLength": 64, "description": "Executable file name, case-insensitive."],
        "path": ["type": "string", "description": "Absolute executable path."],
        "match": ["type": "string", "enum": ["exact", "glob"], "default": "exact", "description": "How name/path are compared."],
        "argsContain": ["type": "string", "minLength": 1, "maxLength": 128,
                        "description": "With name or path: only processes with an argument (after argv[0]) containing this text, case-sensitive, e.g. --daemon. Processes whose arguments can't be read don't match (counted in argsUnreadable)."],
    ]

    private static let originIdentity: [String: Any] = [
        "type": "object", "required": ["pid", "startToken"], "additionalProperties": false,
        "properties": ["pid": ["type": "integer", "minimum": 1], "startToken": ["type": "string"]]
    ]

    private static let compactSelectorProperties: [String: Any] = selectorProperties.mapValues { field in
        var property = field
        property.removeValue(forKey: "description")
        return property
    }

    static let tools: [[String: Any]] = [
        [
            "name": "get_system_stats",
            "title": "System stats",
            "description": "Read current CPU, GPU, pressure, swap, disk, network, battery and thermal measurements over 0.5 s and the five CPU leaders. For a slowdown verdict use diagnose_system.",
            "inputSchema": ["type": "object", "properties": ["since": ["type": "string", "description": "Return changes since this snapshot cursor."]]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "get_top_processes",
            "title": "Top processes",
            "description": "Rank processes by CPU (percent of one core), memory footprint, GPU %, disk I/O, network traffic or power watts — natively in-process without external tools. For one PID, name, path or listening port use find_processes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "sort": ["type": "string", "enum": ["cpu", "memory", "gpu", "disk", "network", "power"], "default": "cpu"],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 50, "default": 10],
                ],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "get_stats_history",
            "title": "Stats history",
            "description": "Read aggregates and evenly spaced points from the menu app's two-second history. maxPoints 0 returns window aggregates only.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "minutes": ["type": "integer", "minimum": 1, "maximum": 60, "default": 10],
                    "maxPoints": ["type": "integer", "minimum": 0, "maximum": 60, "default": 10],
                ],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "diagnose_system",
            "title": "Diagnose system",
            "description": "Explain load across all 6 axes (CPU, GPU, memory, disk I/O & free, network, power/thermal) with per-axis process culprits, natively without external tools. With purpose heavy_work, also says how many parallel jobs fit and who uses cores and memory.",
            "inputSchema": [
                "type": "object",
                "properties": ["purpose": ["type": "string", "enum": ["slowdown", "heavy_work"], "default": "slowdown"]],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "find_processes",
            "title": "Find processes",
            "description": "Find by one PID, name, path or listening TCP port. A missing listener does not mean a free port. probeFree can briefly prevent another bind. Results identify instances and unreadable fields.",
            "inputSchema": [
                "type": "object",
                "properties": selectorProperties.merging(["port": portProperty, "probeFree": ["type": "boolean", "default": false], "limit": ["type": "integer", "minimum": 1, "maximum": 15, "default": 8],
                                                          "includeBaseline": ["type": "boolean", "default": false, "description": "Add past run durations of each row's job."]]) { a, _ in a },
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "track_processes",
            "title": "Track processes",
            "description": "Monitor summed CPU (percent of one core) and footprint, plus the largest lifetime peak of one member. A restart follows all prior exits. An overlapping instance is additional. Include children for forks per minute and per executable. Up to four tracks can run per session. Start returns a trackId. Read status later, including after session exit. Stop applies only in the owning session.",
            "inputSchema": [
                "type": "object",
                "properties": compactSelectorProperties.merging([
                    "since": ["type": "string", "description": "Status changes since this track cursor."],
                    "action": ["type": "string", "enum": ["start", "status", "stop", "list"]],
                    "trackId": ["type": "string", "description": "For status and stop."],
                    "includeChildren": ["type": "boolean", "default": false],
                    "durationSeconds": ["type": "integer", "minimum": 10, "maximum": 7200, "default": 300],
                    "intervalSeconds": ["type": "number", "minimum": 1, "maximum": 60, "default": 2],
                    "spikeCpuPercent": ["type": "number", "minimum": 10, "maximum": 10000, "default": 150,
                                        "description": "A member at or above this CPU (percent of one core) records a spike with its busiest threads."],
                    "sampleOnSpike": ["type": "boolean", "default": false,
                                      "description": "Also run /usr/bin/sample for 1 s on a spike (at most once per 5 minutes); returns the file path and top frames."],
                ]) { a, _ in a },
                "required": ["action"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false],
        ],
        [
            "name": "wait_for",
            "title": "Wait for",
            "description": "Wait for a condition including load_alert (triggers when a process crosses a configured or ad-hoc load threshold). cpu_idle needs 2.5 s; load_alert needs 2 s; normal pressure needs 1.5 s. On CPU timeout see the three busiest culprits.",
            "inputSchema": [
                "type": "object",
                "properties": compactSelectorProperties.merging([
                    "condition": ["type": "string", "enum": ["cpu_idle", "process_exit", "memory_pressure_normal", "port_listening", "process_started", "disk_free_above", "load_alert"]],
                    "newInstancesOnly": ["type": "boolean", "default": false],
                    "aboveGiB": ["type": "number", "exclusiveMinimum": 0],
                    "volumePath": ["type": "string", "default": "/"],
                    "port": portProperty,
                    "belowPercent": ["type": "number", "minimum": 0, "maximum": 10000, "default": 20],
                    "metric": ["type": "string", "enum": ["cpu", "memory", "disk", "gpu", "network", "power"]],
                    "threshold": ["type": "number", "exclusiveMinimum": 0],
                    "trackId": ["type": "string", "description": "cpu_idle for the members of a running track."],
                    "timeoutSeconds": ["type": "number", "minimum": 1, "maximum": 55, "default": 20],
                ]) { a, _ in a },
                "required": ["condition"],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "get_environment",
            "title": "Environment",
            "description": "Read macOS, chip, RAM and core count. Include the selected developer directory and cached toolchain versions when requested.",
            "inputSchema": [
                "type": "object",
                "properties": ["includeToolchain": ["type": "boolean", "default": true]],
            ],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ],
        [
            "name": "get_process_tree", "title": "Process tree",
            "description": "Show process trees, agent subtree CPU, memory footprint or disk I/O, shared hosts and unattributed work.",
            "inputSchema": ["type": "object", "properties": [
                "sort": ["type": "string", "enum": ["cpu", "mem", "disk"], "default": "cpu"],
                "limit": ["type": "integer", "minimum": 1, "maximum": 15, "default": 5],
                "format": ["type": "string", "enum": ["text", "json"], "default": "json"]]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_simulator_usage", "title": "Simulator usage",
            "description": "Sum CPU (percent of one core) and footprint per booted simulator device, keyed by its launchd_sim root. No UDID or owner.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "outputSchema": ["type": "object", "required": ["observedAt", "bootedCount", "devices", "truncated"], "properties": [
                "devices": ["type": "array", "items": ["type": "object", "properties": ["memoryBytes": ["type": "integer",
                    "description": "Sum of footprints; shared memory can be counted more than once."]]]]]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_developer_storage", "title": "Developer storage",
            "description": "Free space per volume, sizes of developer caches the app measured (DerivedData, simulators, package caches), and the disk drain rate.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_agent_sessions",
            "description": "List live sessions, recent calls and CPU leaders by nearest agent. Subagents share their parent agent.",
            "inputSchema": ["type": "object", "properties": [
                "origin": ["type": "boolean", "default": false, "description": "Include launch chains. Select one metric and at most one session or ancestor."],
                "sort": ["type": "string", "enum": ["cpu", "memory", "disk"]],
                "session": originIdentity, "ancestor": originIdentity,
                "calls": ["type": "integer", "minimum": 0, "maximum": 20, "default": 5],
                "attribute": ["type": "boolean", "default": true],
                "limit": ["type": "integer", "minimum": 1, "maximum": 15, "default": 10]
            ]],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_orphan_processes", "title": "Orphan processes",
            "description": "List live processes that ended agent sessions left behind, from lineage the menu app records. An empty list covers only the time since coverageSince. Never signals a process.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_external_devices", "title": "External devices",
            "description": "List connected external devices grouped into six hardware slots (dock, optics, audio, storage, link, uplink) via non-root IOKit, display, volume, and CoreAudio probes. An iPhone or iPad on a cable has its battery percent and state; unknown means that it gave no answer (locked or not trusted). fillFraction is used space or battery level, and is absent where nothing is measured.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_alerts", "title": "Resource reviews",
            "description": "List open resource reviews from the Cydeck app (simulators, leftovers, pressure, process footprints) plus recent load-threshold alert events. Report them to the user. Never stop, release or signal anything because of this list.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
        [
            "name": "configure_load_alerts", "title": "Configure load alerts",
            "description": "Read or configure per-axis load alert rules (cpu %, memory MiB, disk MiB/s, gpu %, network MiB/s, power W), pull fired alert events, or subscribe to real-time MCP notifications/message pushes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["get", "set", "remove", "events", "subscribe", "unsubscribe"], "default": "get"],
                    "metric": ["type": "string", "enum": ["cpu", "memory", "disk", "gpu", "network", "power"]],
                    "threshold": ["type": "number", "exclusiveMinimum": 0],
                    "enabled": ["type": "boolean", "default": true],
                    "subscribe": ["type": "boolean"],
                    "since": ["type": "string"],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 20, "default": 10],
                ],
            ],
            // `remove` without a metric deletes every rule.
            "annotations": ["readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false]
        ],
        [
            "name": "get_health", "title": "Health",
            "description": "Read the state of this MCP link, the running and installed Cydeck versions, the menu app, history freshness and resource review counts. Recorded state only: no sample is taken.",
            "inputSchema": ["type": "object", "properties": [String: Any](), "additionalProperties": false],
            "annotations": ["readOnlyHint": true, "openWorldHint": false]
        ],
    ]

    static let toolNames = Set(tools.compactMap { $0["name"] as? String })

    private func callTool(name: String, args: [String: Any], id: Any, ticket: Requests.Ticket, arrived: Date) async -> [String: Any] {
        // The time the request came, not the time it got its turn: a call never looks newer than the peer's last message.
        await session.toolCall(at: arrived)
        do {
            switch name {
            case "get_health":
                guard args.isEmpty else { throw ToolError("get_health takes no arguments") }
                // Not written to `activity.jsonl`, unlike every other tool: the log is appended under `flock`, and a
                // health check must answer while a lock is stuck. This path takes no lock and changes no file.
                let link = await session.link
                let report = HealthCheck.collect(
                    link: .init(phase: link.phase, protocol: link.protocolVersion, managed: link.managed, registry: link.registry.rawValue),
                    launch: session.launch, home: activity.directory, history: history.directory, sources: health)
                await session.matched(path: IdentityMatch(report.server.pathMatch), build: IdentityMatch(report.server.buildMatch))
                return try healthResponse(report, id: id)
            case "get_process_tree":
                guard Set(args.keys).isSubset(of: ["sort", "format", "limit"]),
                      args.values.allSatisfy({ !($0 is NSNull) }),
                      args["limit"] == nil || args["limit"] is NSNumber else { throw ToolError("Invalid tree options") }
                let sort = try Args.optionalString(args, "sort") ?? "cpu"
                let format = try Args.optionalString(args, "format") ?? "json"
                guard let metric = OriginMetric.treeSort(sort), ["text", "json"].contains(format) else { throw ToolError("Invalid tree sort or format") }
                let limit = try Args.int(args, "limit", default: 5, in: 1...15)
                record(name)
                var report = ProcessTreeReport(await ProcessTree.measure(store: activity), metric: metric, limit: limit)
                repeat {
                    let body: [String: Any]
                    if format == "text" {
                        let fields: [String: Any] = ["text": report.text(), "truncated": report.truncated,
                            "agentsOmitted": report.agentsOmitted, "unattributedOmitted": report.unattributedOmitted, "hostsOmitted": report.hostsOmitted]
                        body = toolResult(text: "Process tree.", data: try JSONSerialization.data(withJSONObject: fields))
                    } else { body = try toolResult(text: "Process tree.", json: report) }
                    if fits(body, id: id) { return result(id: id, body) }
                } while report.trim()
                throw ToolError("Process tree exceeds response budget")
            case "get_simulator_usage":
                guard args.isEmpty else { throw ToolError("get_simulator_usage takes no arguments") }
                record(name)
                return try simulatorResponse(await SimulatorUsage.measure(store: activity), id: id)
            case "get_developer_storage":
                guard args.isEmpty else { throw ToolError("get_developer_storage takes no arguments") }
                record(name)
                return try storageResponse(await DeveloperStorage.collect(home: history.directory), id: id)
            case "get_orphan_processes":
                guard args.isEmpty else { throw ToolError("get_orphan_processes takes no arguments") }
                record(name)
                return try orphanResponse(OrphanReport.collect(home: activity.directory, presences: activity.connectedAgents()), id: id)
            case "get_external_devices":
                guard args.isEmpty else { throw ToolError("get_external_devices takes no arguments") }
                record(name)
                // An iPhone or iPad gets up to 3 s to answer: a cancellation ends that.
                return try externalDevicesResponse(await requests.start(ticket) { await ExternalDeviceProbe.collect() }.value, id: id)
            case "get_alerts":
                guard args.isEmpty else { throw ToolError("get_alerts takes no arguments") }
                record(name)
                var report = AlertReport.read(home: activity.directory)
                let activeRules = loadAlerts.loadRules().filter(\.enabled)
                if !activeRules.isEmpty { report.activeLoadRules = activeRules.count }
                let recentLoadEvents = loadAlerts.readEvents(limit: 5)
                if !recentLoadEvents.isEmpty { report.loadAlerts = recentLoadEvents }
                return try alertsResponse(report, id: id)
            case "configure_load_alerts":
                return try configureLoadAlertsTool(args, id: id)
            case "get_agent_sessions":
                for key in ["calls", "limit"] where args[key] != nil && !(args[key] is NSNumber) {
                    throw ToolError("\(key) requires an integer")
                }
                if args["attribute"] is NSNull { throw ToolError("attribute requires a boolean") }
                let calls = try Args.int(args, "calls", default: 5, in: 0...20)
                let attribute = try Args.bool(args, "attribute", default: true)
                let limit = try Args.int(args, "limit", default: 10, in: 1...15)
                let (origin, metric, filter) = try Args.originOptions(args, attribute: attribute)
                record(name)
                return try sessionsResponse(await AgentSessions.collect(store: activity, caller: agentName, calls: calls, attribute: attribute, limit: limit,
                                                                        origin: origin, sort: metric, filter: filter,
                                                                        callerPeer: session.launch.peerID.uuidString), id: id)

            case "get_system_stats":
                record(name)
                var snapshot = await sampler.measure(interval: 0.5, includeProcesses: true)
                snapshot.topProcesses = sampler.topProcesses(sortedBy: .cpu, limit: 5, from: snapshot.topProcesses ?? [])
                return try snapshotResponse(snapshot, since: Args.optionalString(args, "since"), id: id)

            case "get_top_processes":
                let sort = try ProcessSort(rawValue: Args.string(args, "sort") ?? "cpu")
                    .orThrow("sort must be cpu, memory, gpu, disk, network or power")
                let limit = try Args.int(args, "limit", default: 10, in: 1...50)
                record(name, "\(sort.rawValue) \(limit)")
                let snapshot = await sampler.measure(interval: 1.0, includeProcesses: true,
                                                     includeGPU: sort == .gpu, includeNetwork: sort == .network)
                let top = sampler.topProcesses(sortedBy: sort, limit: limit, from: snapshot.topProcesses ?? [])
                return try topResponse(top, sort: sort,
                                       networkSource: sort == .network ? sampler.lastNetworkSource : nil, id: id)

            case "get_stats_history":
                let minutes = try Args.int(args, "minutes", default: 10, in: 1...60)
                let maxPoints = try Args.int(args, "maxPoints", default: 10, in: 0...60)
                record(name, "\(minutes)m")
                let points = history.points(since: Date().addingTimeInterval(-Double(minutes) * 60))
                let recording = history.isRecording()
                var summary = HistorySummary.make(from: points, maxPoints: maxPoints)
                let requested = min(maxPoints, points.count)
                var count = requested
                while true {
                    if var sampled = summary {
                        sampled.points = HistorySummary.downsample(points, to: count)
                        sampled.pointsOmitted = requested > count ? requested - count : nil
                        summary = sampled
                    }
                    let history = HistoryResult(minutes: minutes, recording: recording, summary: summary)
                    let body = try toolResult(text: history.text, json: history)
                    if fits(body, id: id) || count == 0 { return result(id: id, body) }
                    // Keep the default ten trend points and the full-window ranges.
                    if count <= 10, var trend = summary {
                        for i in trend.points.indices {
                            trend.points[i].receivedBytesPerSecond = nil
                            trend.points[i].sentBytesPerSecond = nil
                            trend.points[i].diskAvailableBytes = nil
                        }
                        let compact = HistoryResult(minutes: minutes, recording: recording, summary: trend)
                        let reduced = try toolResult(text: "Network and disk in summary only.", json: compact)
                        if fits(reduced, id: id) { return result(id: id, reduced) }
                    }
                    count -= 1
                }

            case "diagnose_system":
                let purpose = Args.string(args, "purpose") ?? "slowdown"
                guard ["slowdown", "heavy_work"].contains(purpose) else { throw ToolError("purpose must be slowdown or heavy_work") }
                record(name, purpose)
                let d = await Diagnosis.run(purpose: purpose, sampler: sampler, history: history, activity: activity)
                return try diagnosisResponse(d, id: id)

            case "find_processes":
                let r = try await Args.find(args, directory: directory, durations: tracks.durations)
                record(name, "by " + r.selector + (args["argsContain"] is String ? " with args filter" : ""))
                return try findResponse(r, id: id)

            case "track_processes":
                return try await trackTool(args, id: id)

            case "get_environment":
                let toolchain = try Args.bool(args, "includeToolchain", default: true)
                record(name)
                // The toolchain probe runs xcrun (up to 15 s): a cancellation stops it.
                let env = await requests.start(ticket) { await EnvironmentProbe.collect(includeToolchain: toolchain) }.value
                return result(id: id, try leanResult(env.summaryLine, env))

            default:
                return errorResponse(id: id, code: -32602, message: "Unknown tool: \(String(name.prefix(64)))")
            }
        } catch {
            return result(id: id, errorToolResult("\(error)"))
        }
    }

    func snapshotResponse(_ snapshot: Snapshot, since: String?, id: Any) throws -> [String: Any] {
        var snapshot = snapshot
        snapshot.topProcesses = snapshot.topProcesses?.map { row in
            var row = row
            row.name = TrackReport.clip(row.name, 24)
            return row
        }
        let raw = try snapshot.structuredData(using: Self.encoder)
        let fields = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        func body(_ object: [String: Any]) -> [String: Any] {
            var data = Data()
            JSONWriter.write(object, into: &data)
            let unchanged = object["unchanged"] as? [String]
            let summary = unchanged.map { "Unchanged: " + $0.joined(separator: ", ") } ?? snapshot.summary
            return toolResult(text: summary, data: data)
        }
        let projected = try snapshotDelta.response(fields, since: since,
                                                    now: ProcessInfo.processInfo.systemUptime) { fits(body($0), id: id) }
        return result(id: id, body(projected))
    }

    func diagnosisResponse(_ diagnosis: Diagnosis, id: Any) throws -> [String: Any] {
        var report = diagnosis
        while true {
            let body = try leanResult(report.summaryLine, report)
            if fits(body, id: id) || !report.trimCauses() { return result(id: id, body) }
        }
    }

    func topResponse(_ top: [ProcessUsage], sort: ProcessSort, networkSource: String? = nil, id: Any) throws -> [String: Any] {
        var list = ProcessList(sort: sort.rawValue, networkSource: networkSource, processes: top.map { row in
            var row = row
            row.encodedSort = sort
            row.name = TrackReport.clip(row.name, 48)
            return row
        })
        while true {
            let summary = ProcessTable.text(list.processes, sort: sort)
            let body = try toolResult(text: summary, json: list)
            if fits(body, id: id) || list.processes.isEmpty { return result(id: id, body) }
            list.processes.removeLast()
            list.processesOmitted = top.count - list.processes.count
        }
    }

    func simulatorResponse(_ usage: SimulatorUsage, id: Any) throws -> [String: Any] {
        var report = usage
        repeat {
            var body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
            // Preserve device rows before duplicating their JSON in the text block.
            body["content"] = [["type": "text", "text": report.summaryLine]]
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        throw ToolError("Simulator usage exceeds response budget")
    }

    func sessionsResponse(_ sessions: AgentSessions, id: Any) throws -> [String: Any] {
        var report = sessions
        let line = "Agent sessions and recent calls."
        try report.fit { try fits(toolResult(text: line, json: $0), id: id) }
        return result(id: id, try toolResult(text: line, json: report))
    }

    func orphanResponse(_ orphans: OrphanReport, id: Any) throws -> [String: Any] {
        var report = orphans
        repeat {
            let body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        throw ToolError("Orphan report exceeds response budget")
    }

    func alertsResponse(_ alerts: AlertReport, id: Any) throws -> [String: Any] {
        var report = alerts
        repeat {
            let body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        throw ToolError("Resource reviews exceed response budget")
    }

    private func configureLoadAlertsTool(_ args: [String: Any], id: Any) throws -> [String: Any] {
        let action = try Args.optionalString(args, "action") ?? "get"
        guard ["get", "set", "remove", "events", "subscribe", "unsubscribe"].contains(action) else {
            throw ToolError("action must be get, set, remove, events, subscribe or unsubscribe")
        }
        // A misspelled or empty metric must not remove every rule.
        if let unknown = Set(args.keys).subtracting(["action", "metric", "threshold", "enabled", "subscribe", "since", "limit"]).sorted().first {
            throw ToolError("unknown argument \(unknown)")
        }
        // "Remove what is disabled" or "only one" must not remove every rule either. With a metric the other arguments do
        // nothing, and a client may fill in their defaults.
        if action == "remove", !(args["metric"] is String), Set(args.keys) != ["action"] {
            throw ToolError("name the metric to remove, or send only action=remove to remove every rule")
        }
        let metric: LoadAlertMetric?
        if let raw = try Args.optionalString(args, "metric") {
            guard let m = LoadAlertMetric(rawValue: raw) else {
                throw ToolError("metric must be cpu, memory, disk, gpu, network or power")
            }
            metric = m
        } else {
            metric = nil
        }
        record("configure_load_alerts", metric.map { "\(action) \($0.rawValue)" } ?? action)

        var rules: [LoadAlertRule]
        var events: [LoadAlertEvent]?
        var cursor: String?
        var note: String?
        var resumed: String?

        switch action {
        case "get":
            rules = try loadAlerts.readRules()
            let recent = loadAlerts.readEvents(metric: metric, limit: 5)
            if !recent.isEmpty {
                events = recent
                cursor = recent.last?.id
            }
        case "set":
            guard let metric else { throw ToolError("metric is required for set") }
            let threshold: Double?
            if args["threshold"] != nil && !(args["threshold"] is NSNull) {
                threshold = try Args.double(args, "threshold", default: metric.defaultThreshold, in: metric.range)
            } else {
                threshold = nil
            }
            let enabled = try Args.bool(args, "enabled", default: true)
            // Before the rule is stored: a refused request changes nothing.
            _ = try Args.bool(args, "subscribe", default: false)
            rules = try loadAlerts.upsertRule(metric: metric, threshold: threshold, enabled: enabled, updatedBy: agentName)
            if args["subscribe"] != nil && !(args["subscribe"] is NSNull) {
                if try Args.bool(args, "subscribe", default: false) {
                    startLoadAlertWatcher()
                } else {
                    stopLoadAlertWatcher()
                }
            } else if enabled && loadAlertTailMuted {
                note = "Rule saved; this session is unsubscribed and gets no events. Call action=subscribe (or subscribe=true) to receive them."
            } else if enabled && !loadAlertSubscribed {
                startLoadAlertEventTailer()
                note = "Rule saved; events from CydeckMenu or an active evaluator push automatically over notifications/message. Call action=subscribe (or subscribe=true) if this session should also run the evaluator."
            }
        case "remove":
            rules = try loadAlerts.removeRule(metric: metric)
            if rules.filter(\.enabled).isEmpty && loadAlertSubscribed {
                note = "Subscription stays active and will fire once a rule is enabled."
            }
        case "events":
            rules = loadAlerts.loadRules()
            let since = try Args.optionalString(args, "since")
            let limit = try Args.int(args, "limit", default: 10, in: 1...20)
            let read = loadAlerts.readEvents(since: since, metric: metric, limit: limit)
            events = read
            cursor = read.last?.id ?? since
            resumed = since
        case "subscribe":
            rules = loadAlerts.loadRules()
            startLoadAlertWatcher()
            if rules.filter(\.enabled).isEmpty {
                note = "Subscribed to notifications/message; enable a rule with action=set to receive load alerts."
            }
        case "unsubscribe":
            rules = loadAlerts.loadRules()
            stopLoadAlertWatcher()
        default:
            throw ToolError("invalid action")
        }

        var report = LoadAlertReport(action: action, rules: rules, subscribed: loadAlertSubscribed,
                                     events: events, cursor: cursor, note: note, since: resumed)
        repeat {
            let body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        throw ToolError("Load alert report exceeds response budget")
    }

    /// Only the menu app scans. Connected agents read its validated reviews, including an episode already in progress.
    private func startMemoryReviewWatcher() {
        guard memoryReviewWatcher == nil else { return }
        let home = activity.directory
        let poll = max(0.05, memoryReviewPollInterval)
        memoryReviewWatcher = Task.detached(priority: .utility) { [output] in
            var sent: [String: Date] = [:]
            while !Task.isCancelled {
                let report = AlertReport.read(home: home)
                if report.state != "unavailable" {
                    let open = report.items.filter { $0.kind == .processMemory && $0.needsReview }
                    var next: [String: Date] = [:]
                    for item in open {
                        guard let opened = item.openedAt else { continue }
                        if sent[item.id] != opened {
                            guard await output.sendWarning(AlertReport.Alert(item), logger: "cydeck.resource_alerts") else { continue }
                        }
                        next[item.id] = opened
                    }
                    sent = next
                }
                try? await Task.sleep(for: .seconds(poll), clock: .suspending)
            }
        }
    }

    /// Read-only tailer of `load-alert-events.jsonl` (ADR 0020): zero `SystemSampler` or process-table scans.
    /// Auto-started on `notifications/initialized` so every connected MCP session receives crossings written by
    /// CydeckMenu or the single leased evaluator without `N×` background scans.
    private func startLoadAlertEventTailer() {
        guard !loadAlertTailMuted, loadAlertEventTailer == nil else { return }
        let store = loadAlerts
        let output = self.output
        let poll = max(0.05, loadAlertTailInterval)
        loadAlertEventTailer = Task.detached(priority: .utility) {
            // The signature first: an event that comes after the read then always shows as a change.
            var lastSig = store.eventsFileSignature()
            var lastEventID = store.readEvents(limit: 1).last?.id
            var delivered = Set<String>()
            while !Task.isCancelled {
                let sig = store.eventsFileSignature()
                if sig != lastSig {
                    let incoming = store.readEvents(since: lastEventID, limit: LoadAlertStore.maxStoredEvents)
                    var isHeld = false
                    for event in incoming where !delivered.contains(event.id) {
                        guard await output.sendWarning(event, logger: "cydeck.load_alerts") else {
                            isHeld = await output.warningsEnabled
                            break
                        }
                        delivered.insert(event.id)
                        lastEventID = event.id
                    }
                    // A full output keeps the rest for the next look. A client that turned warnings off does not get them later.
                    if !isHeld {
                        lastSig = sig
                        lastEventID = incoming.last?.id ?? lastEventID
                    }
                    if delivered.count > 256 { delivered = Set(delivered.suffix(128)) }
                }
                try? await Task.sleep(for: .seconds(poll), tolerance: .milliseconds(25), clock: .suspending)
            }
        }
    }

    /// Starts active rule evaluation gated by the non-blocking single-writer POSIX `flock` lease (ADR 0020),
    /// while `loadAlertEventTailer` delivers persisted events over `notifications/message`.
    private func startLoadAlertWatcher() {
        loadAlertSubscribed = true
        loadAlertTailMuted = false
        startLoadAlertEventTailer()
        guard loadAlertWatcher == nil else { return }
        let store = loadAlerts
        let activity = self.activity
        let poll = max(0.2, loadAlertPollInterval)
        loadAlertWatcher = Task.detached(priority: .utility) {
            var lease: LoadAlertEvaluatorLease?
            defer { lease?.release() }
            let sampler = SystemSampler(slowMetricsInterval: .greatestFiniteMagnitude, includeImportantDiskUsage: false)
            let monitor = LoadAlertMonitor()
            var primed = false
            while !Task.isCancelled {
                let rules = store.loadRules().filter(\.enabled)
                if !rules.isEmpty {
                    if lease == nil { lease = store.tryAcquireEvaluatorLease() }
                    if lease != nil {
                        let needsGPU = rules.contains { $0.metric == .gpu }
                        let needsNet = rules.contains { $0.metric == .network }
                        let snapshot = sampler.sample(includeProcesses: true, includeGPU: needsGPU, includeNetwork: needsNet)
                        if primed {
                            let fired = monitor.evaluate(
                                processes: snapshot.topProcesses ?? [],
                                rules: rules,
                                table: Proc.currentUserTable(),
                                sessions: activity.connectedAgents(),
                                at: snapshot.timestamp
                            )
                            if !fired.isEmpty { store.appendEvents(fired) }
                        } else {
                            _ = monitor.evaluate(processes: snapshot.topProcesses ?? [], rules: rules, at: snapshot.timestamp)
                            primed = true
                        }
                    } else {
                        // Another Cydeck process holds the single-writer evaluator lease; stay passive (zero scans).
                        primed = false
                        monitor.reset()
                    }
                } else {
                    lease?.release()
                    lease = nil
                    primed = false
                    monitor.reset()
                }
                try? await Task.sleep(for: .seconds(poll), tolerance: .milliseconds(50), clock: .suspending)
            }
        }
    }

    private func stopLoadAlertWatcher() {
        loadAlertSubscribed = false
        loadAlertTailMuted = true
        loadAlertWatcher?.cancel()
        loadAlertWatcher = nil
        loadAlertEventTailer?.cancel()
        loadAlertEventTailer = nil
    }

    func healthResponse(_ health: HealthReport, id: Any) throws -> [String: Any] {
        var report = health
        repeat {
            let body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        throw ToolError("Health exceeds response budget")
    }

    func externalDevicesResponse(_ devices: ExternalDeviceReport, id: Any) throws -> [String: Any] {
        var report = devices
        let summary = "External devices: \(report.linkedCount)/\(report.slots.count) implant slots linked (\(report.totalDeviceCount) devices)."
        repeat {
            let body = try toolResult(text: summary, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        let body = try toolResult(text: summary, json: report)
        return result(id: id, body)
    }

    func storageResponse(_ storage: DeveloperStorage, id: Any) throws -> [String: Any] {
        var report = storage
        repeat {
            let body = try toolResult(text: report.summaryLine, json: report)
            if fits(body, id: id) { return result(id: id, body) }
        } while report.trim()
        report.clipPaths()
        let body = try toolResult(text: report.summaryLine, json: report)
        if fits(body, id: id) { return result(id: id, body) }
        throw ToolError("Developer storage exceeds response budget")
    }

    func findResponse(_ found: FindResult, id: Any) throws -> [String: Any] {
        var r = found
        // Long paths can push the rows past the budget: drop the smallest rows until it fits.
        while r.processes.count > 1, (try fittedSize(id: id, r.summaryLine, r)) > Self.maxResponseBytes {
            r.processes.removeLast()
            r.processesOmitted = (r.processesOmitted ?? 0) + 1
            r.truncated = true
            r.indexBaselines()
        }
        if r.processes.count == 1, try fittedSize(id: id, r.summaryLine, r) > Self.maxResponseBytes {
            r.processes[0].path = r.processes[0].path.map { TrackReport.clip($0, 80, keepTail: true) }
            r.processes[0].name = r.processes[0].name.map { TrackReport.clip($0, 48) }
        }
        return result(id: id, try leanResult(r.summaryLine, r))
    }

    private func trackTool(_ args: [String: Any], id: Any) async throws -> [String: Any] {
        guard args["port"] == nil else { throw ToolError("track_processes does not accept port") }
        let name = "track_processes"
        guard let action = Args.string(args, "action") else { throw ToolError("action is required: start, status, stop or list") }
        if args["since"] != nil && action != "status" { throw ToolError("since requires track status") }
        switch action {
        case "start":
            let selector = try Args.selector(args)
            let options = try TrackOptions(
                selector: selector,
                includeChildren: try Args.bool(args, "includeChildren", default: false),
                durationSeconds: try Args.int(args, "durationSeconds", default: 300, in: TrackOptions.durationRange),
                intervalSeconds: try Args.double(args, "intervalSeconds", default: 2, in: TrackOptions.intervalRange),
                spikeCpuPercent: try Args.double(args, "spikeCpuPercent", default: 150, in: TrackOptions.spikeRange),
                sampleOnSpike: try Args.bool(args, "sampleOnSpike", default: false))
            record(name, "start by \(selector.kind)" + Self.argsNote(selector))
            return try trackResponse(try await tracks.start(options), id: id)
        case "status", "stop":
            guard let trackID = Args.string(args, "trackId") else { throw ToolError("trackId is required for \(action)") }
            record(name, action)
            if action == "stop" { return try trackResponse(try await tracks.stop(trackID), id: id) }
            guard let r = await tracks.status(trackID) else { throw TrackError.notFound(trackID) }
            func body(_ fields: [String: Any]) throws -> [String: Any] {
                let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
                let summary = (fields["unchanged"] as? [String]).map { "Unchanged: " + $0.joined(separator: ", ") } ?? r.summaryLine
                return toolResult(text: summary, data: data)
            }
            let fields = try TrackDelta.response(report: r, home: tracks.home, since: Args.optionalString(args, "since")) { [self] fields in
                try Self.encodeLine(result(id: id, body(fields))).count
            }
            return result(id: id, try body(fields))
        case "list":
            record(name, "list")
            let rows = await tracks.list()
            let line = rows.isEmpty ? "No tracks." : "\(rows.count) track(s): " + rows.prefix(4).map { "\($0.trackId) \($0.state)" }.joined(separator: ", ")
            return result(id: id, try leanResult(line, TrackList(tracks: rows)))
        default:
            throw ToolError("action must be start, status, stop or list")
        }
    }

    /// The whole JSON-RPC line for a track report, trimmed to `maxResponseBytes`.
    private func trackResponse(_ report: TrackReport, id: Any) throws -> [String: Any] {
        let fitted = report.fitting(maxBytes: Self.maxResponseBytes) { [self] r in
            (try? fittedSize(id: id, r.summaryLine, r)) ?? Int.max
        }
        return result(id: id, try leanResult(fitted.summaryLine, fitted))
    }

    /// Size in bytes of the final line (`leanResult` wrapped in a response, plus the newline).
    private func fittedSize<T: Encodable>(id: Any, _ line: String, _ value: T) throws -> Int {
        var data = Data()
        JSONWriter.write(result(id: id, try leanResult(line, value)), into: &data)
        return data.count + 1
    }

    // MARK: wait_for

    /// Queues the jobs of one admitted `wait_for` and returns the body of the wait itself, nil when the arguments are
    /// wrong. It runs inside the admission, so it only adds to the lane and waits for nothing.
    private func enqueueWait(id: Any, ticket: Requests.Ticket, params: [String: Any], arrived: Date,
                             generation: UInt64) -> (@Sendable () async -> Void)? {
        // A cancelled wait gets no response.
        @Sendable func finish(_ response: [String: Any]) async {
            if await requests.finish(ticket) { await send(response, toolCall: true, kind: .tool, generation: generation) }
        }
        if let a = params["arguments"], !(a is [String: Any]) {
            work.add { [self] in
                await finish(errorResponse(id: id, code: -32602, message: "Invalid params: arguments must be an object"))
                await requests.retired(ticket)
            }
            return nil
        }
        let args = params["arguments"] as? [String: Any] ?? [:]
        let condition: WaitCondition
        let timeout: Double
        do {
            condition = try Args.waitCondition(args)
            timeout = try Args.waitTimeout(args, condition: condition)
        } catch {
            let message = "\(error)"
            work.add { [self] in
                await session.servedWithoutReady()
                await finish(result(id: id, errorToolResult(message)))
                await requests.retired(ticket)
            }
            return nil
        }
        work.add { [self] in
            guard await requests.shouldRecord(ticket) else { return }
            // Presence files truncate dates to whole seconds. Round up to keep the rank
            // until the wait ends and its cleanup removes the deadline.
            waitDeadlines[ticket.number] = arrived.addingTimeInterval(timeout + 1)
            await session.waits(until: waitDeadlines.values.max(), seenAt: arrived)
            var note = ""
            if case .cpuIdle(.selector(let selector), _) = condition { note = Self.argsNote(selector) }
            record("wait_for", condition.name + note)
        }
        return { [self] in
            defer {
                work.add { [self] in
                    if waitDeadlines.removeValue(forKey: ticket.number) != nil { await session.waits(until: waitDeadlines.values.max(), seenAt: nil) }
                    await requests.retired(ticket)
                }
            }
            guard !Task.isCancelled else { return }
            let waiter = Waiter(condition: condition, timeout: timeout, tracks: tracks, durations: tracks.durations,
                                loadAlerts: loadAlerts, activity: activity)
            guard var r = try? await waiter.run() else { return }
            while let count = r.processes?.count, count > 0,
                  (try? fittedSize(id: id, r.summaryLine, r)) ?? Int.max > Self.maxResponseBytes {
                r.processes?.removeLast()
                r.processesOmitted = (r.processesOmitted ?? 0) + 1
            }
            await finish(result(id: id, (try? leanResult(r.summaryLine, r)) ?? errorToolResult("could not encode the result")))
        }
    }

    // MARK: Helpers

    /// The activity log says only that an argument filter was used, never what it was.
    static func argsNote(_ selector: ProcessSelector) -> String { selector.argsContain != nil ? " with args filter" : "" }

    private func record(_ tool: String, _ detail: String? = nil) {
        activity.record(.init(agent: agentName, tool: tool, detail: detail, peer: initialized ? session.launch.peerID.uuidString : nil,
                              askedNS: Proc.nowNs()))
    }

    private struct ProcessList: Encodable {
        var sort: String
        var networkSource: String?
        var processes: [ProcessUsage]
        var processesOmitted: Int?
    }
    private struct TrackList: Encodable { var tracks: [TrackListRow] }

    private func toolResult<T: Encodable>(text: String, json: T) throws -> [String: Any] {
        try toolResult(text: text, data: Self.encoder.encode(json))
    }

    private func fits(_ body: [String: Any], id: Any) -> Bool {
        guard let data = (body["structuredContent"] as? RawJSON)?.data else { return false }
        guard data.count <= Self.maxResponseBytes else { return false }
        if Self.encodeLine(result(id: id, body)).count <= Self.maxResponseBytes { return true }
        let short = toolResult(text: "Result details follow.", data: data)
        return Self.encodeLine(result(id: id, short)).count <= Self.maxResponseBytes
    }

    private func toolResult(text: String, data: Data) -> [String: Any] {
        let summary: String
        if text.utf8.count <= 512 { summary = text }
        else {
            var bytes = 0
            summary = String(text.unicodeScalars.prefix { scalar in
                bytes += scalar.utf8.count
                return bytes <= 509
            }) + "…"
        }
        return ["content": [["type": "text", "text": summary + "\n\n" + String(decoding: data, as: UTF8.self)]],
                "isError": false, "structuredContent": RawJSON(data: data)]
    }

    func leanResult<T: Encodable>(_ line: String, _ json: T) throws -> [String: Any] {
        try toolResult(text: line, json: json)
    }

    private func errorToolResult(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    private func result(id: Any, _ value: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": value]
    }

    private func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    /// Queues one message. Error messages, and every `tools/call` response, are cut to fit
    /// `maxResponseBytes` as a whole line. `kind`: the answer to an accepted request, noted in the presence record
    /// once it was written.
    private func send(_ object: [String: Any], toolCall: Bool = false, kind: ExchangeKind? = nil, generation: UInt64 = 0) async {
        guard let kind else { return await output.send(Self.line(object, toolCall: toolCall)) }
        // A health answer that went out completes the check from both sides.
        let answered = kind == .health && (object["result"] as? [String: Any])?["isError"] as? Bool == false
        let exchange: Exchange = answered ? .mutualHealthCheck : .outboundTelemetry(kind)
        // Noted only when the write worked, and for the handshake that stood when the request came: an answer that
        // waited in the output while a later handshake began says nothing about that one. The note carries the moment
        // the write ended, which the session compares with the moment the client confirmed the handshake.
        await output.send(Self.line(object, toolCall: toolCall)) { [session] completed, at in
            await session.observe(exchange, at: at, generation: generation, completed: completed)
        }
    }

    static func encodeLine(_ object: Any) -> Data {
        var data = Data()
        JSONWriter.write(object, into: &data)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The serialized line. Error text (a JSON-RPC error's message, or a tool error's text, which can
    /// echo long client input) is clipped so the whole line fits `maxResponseBytes`. Successful results
    /// are sized by the tools themselves.
    static func line(_ object: [String: Any], toolCall: Bool) -> Data {
        let data = encodeLine(object)
        guard data.count > maxResponseBytes else { return data }
        if toolCall, let body = object["result"] as? [String: Any],
           let payload = body["structuredContent"] as? RawJSON {
            return ResponseBudget.fit(object, payload: payload.data, line: data)
        }
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
            return clipped(message) { m in
                var e = error; e["message"] = m
                var o = object; o["error"] = e
                return o
            }
        }
        guard toolCall, let result = object["result"] as? [String: Any], result["isError"] as? Bool == true,
              let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String else { return data }
        return clipped(text) { m in
            var o = object
            o["result"] = ["content": [["type": "text", "text": m]], "isError": true] as [String: Any]
            return o
        }
    }

    private static func clipped(_ message: String, _ build: (String) -> [String: Any]) -> Data {
        var keep = message.count
        var data = encodeLine(build(message))
        while data.count > maxResponseBytes, keep > 0 {
            keep = max(0, min(keep - 1, keep * 3 / 4))
            data = encodeLine(build(String(message.prefix(keep)) + "…"))
        }
        return data
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
}

public struct ToolError: Error, CustomStringConvertible {
    public let description: String
    init(_ d: String) { description = d }
}

extension Optional {
    func orThrow(_ message: String) throws -> Wrapped {
        guard let self else { throw ToolError(message) }
        return self
    }
}

/// Typed access to tool arguments. Wrong types are errors, not silently defaulted.
package enum Args {
    static func string(_ args: [String: Any], _ key: String) -> String? {
        args[key] as? String
    }

    static func int(_ value: Any?) -> Int? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let d = n.doubleValue
            guard d.isFinite, d.rounded() == d, abs(d) < 1e12 else { return nil }
            return Int(d)
        }
        if let s = value as? String { return Int(s) }
        return nil
    }

    static func int(_ args: [String: Any], _ key: String, default value: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let raw = args[key], !(raw is NSNull) else { return value }
        guard let n = int(raw), range.contains(n) else { throw ToolError("\(key) must be an integer from \(range.lowerBound) to \(range.upperBound)") }
        return n
    }

    static func double(_ args: [String: Any], _ key: String, default value: Double, in range: ClosedRange<Double>) throws -> Double {
        guard let raw = args[key], !(raw is NSNull) else { return value }
        var d: Double?
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { d = n.doubleValue } else if let s = raw as? String { d = Double(s) }
        guard let d, d.isFinite, range.contains(d) else { throw ToolError("\(key) must be a number from \(range.lowerBound) to \(range.upperBound)") }
        return d
    }

    static func bool(_ args: [String: Any], _ key: String, default value: Bool) throws -> Bool {
        guard let raw = args[key], !(raw is NSNull) else { return value }
        if let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        throw ToolError("\(key) must be true or false")
    }

    static func optionalString(_ args: [String: Any], _ key: String) throws -> String? {
        guard let raw = args[key], !(raw is NSNull) else { return nil }
        guard let s = raw as? String else { throw ToolError("\(key) must be a string") }
        return s
    }

    static func originOptions(_ args: [String: Any], attribute: Bool) throws -> (Bool, OriginMetric, OriginFilter) {
        guard !(args["origin"] is NSNull) else { throw ToolError("origin requires a boolean") }
        let enabled = try bool(args, "origin", default: false)
        let keys = ["sort", "session", "ancestor"]
        guard enabled ? attribute : keys.allSatisfy({ args[$0] == nil }) else {
            throw ToolError("Origin options require origin and attribution")
        }
        guard args["session"] == nil || args["ancestor"] == nil else { throw ToolError("Select one session or ancestor") }
        guard !(args["sort"] is NSNull), let metric = OriginMetric(rawValue: try optionalString(args, "sort") ?? "cpu") else {
            throw ToolError("sort must be cpu, memory or disk")
        }
        func identity(_ field: String) throws -> Proc.Key? {
            guard let raw = args[field] else { return nil }
            guard let pair = raw as? [String: Any], Set(pair.keys) == ["pid", "startToken"],
                  let n = pair["pid"] as? NSNumber, let value = int(n), let pid = Int32(exactly: value), pid > 0,
                  let token = pair["startToken"] as? String, let start = UInt64(token), String(start) == token, start > 0 else {
                throw ToolError("Origin selectors require pid and startToken")
            }
            return Proc.Key(pid: pid, start: start)
        }
        return try (enabled, metric, OriginFilter(session: identity("session"), ancestor: identity("ancestor")))
    }

    static func selector(_ args: [String: Any]) throws -> ProcessSelector {
        var pid: Int?
        if let raw = args["pid"], !(raw is NSNull) {
            guard let p = int(raw) else { throw ToolError("pid must be an integer") }
            pid = p
        }
        return try ProcessSelector.parse(pid: pid, startToken: optionalString(args, "startToken"),
                                         name: optionalString(args, "name"), path: optionalString(args, "path"),
                                         match: optionalString(args, "match"), argsContain: optionalString(args, "argsContain"))
    }

    package static func find(_ args: [String: Any], directory: ProcessDirectory = ProcessDirectory(),
                             durations: DurationStore? = nil) async throws -> FindResult {
        let limit = try int(args, "limit", default: 8, in: 1...ProcessFinder.maxLimit)
        let includeBaseline = try bool(args, "includeBaseline", default: false)
        var result: FindResult
        if args["port"] != nil {
            let port = try port(args)
            result = PortLookup.find(port, probeFree: try bool(args, "probeFree", default: false), limit: limit)
        } else {
            guard args["probeFree"] == nil else { throw ToolError("probeFree requires port") }
            result = ProcessFinder.find(try selector(args), limit: limit, directory: directory)
        }
        if includeBaseline { await result.attachBaselines(durations ?? .current) }
        return result
    }

    static func port(_ args: [String: Any]) throws -> UInt16 {
        guard ["pid", "name", "path"].allSatisfy({ args[$0] == nil }) else {
            throw ToolError("give exactly one of pid, name, path and port")
        }
        guard args["argsContain"] == nil, args["startToken"] == nil,
              args["match"] == nil || args["match"] as? String == "exact" else {
            throw ToolError("port does not accept argsContain, startToken or glob matching")
        }
        guard let number = args["port"] as? NSNumber, let value = int(number),
              let port = UInt16(exactly: value), port > 0 else { throw ToolError("port must be an integer from 1 to 65535") }
        return port
    }

    package static func waitTimeout(_ args: [String: Any], condition: WaitCondition) throws -> Double {
        let timeout = try double(args, "timeoutSeconds", default: 20, in: -Double.greatestFiniteMagnitude...55)
        guard timeout >= condition.minimumTimeout else {
            throw ToolError("\(condition.name) requires at least \(condition.minimumTimeout) seconds")
        }
        return timeout
    }

    package static func waitCondition(_ args: [String: Any]) throws -> WaitCondition {
        guard let condition = string(args, "condition") else {
            throw ToolError("condition is required: cpu_idle, process_exit, memory_pressure_normal, process_started, disk_free_above, port_listening or load_alert")
        }
        let allowed: [String: Set<String>] = [
            "cpu_idle": ["pid", "startToken", "name", "path", "argsContain", "trackId"],
            "process_exit": ["pid", "startToken"], "memory_pressure_normal": [],
            "process_started": ["name", "path", "argsContain"], "disk_free_above": ["aboveGiB"],
            "port_listening": ["port"], "load_alert": ["metric", "threshold"]
        ]
        guard let keys = allowed[condition] else { throw ToolError("unknown wait condition") }
        let defaults: Set<String> = ["condition", "timeoutSeconds", "belowPercent", "match", "newInstancesOnly", "volumePath"]
        if let unused = args.keys.sorted().first(where: { !keys.contains($0) && !defaults.contains($0) }) {
            throw ToolError("\(unused) does not apply to \(condition)")
        }
        if args["startToken"] != nil && (args["pid"] == nil || args["pid"] is NSNull) {
            throw ToolError("startToken requires pid")
        }
        if condition == "disk_free_above" {
            guard args["aboveGiB"] is NSNumber else { throw ToolError("aboveGiB requires a number") }
            let raw = try double(args, "aboveGiB", default: 0, in: 0...Double(UInt64.max) / 1073741824)
            let bytes = (raw * 1073741824).rounded(.up)
            guard raw > 0, bytes < Double(UInt64.max) else { throw ToolError("aboveGiB must specify a positive representable disk size") }
            let path = try optionalString(args, "volumePath") ?? "/"
            guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw ToolError("volumePath must be absolute") }
            return .diskFree(path: path, bytes: UInt64(bytes))
        }
        if condition == "process_started" {
            return .processStarted(try selector(args), newOnly: try bool(args, "newInstancesOnly", default: false))
        }
        if condition == "port_listening" {
            guard args["trackId"] == nil, args["probeFree"] == nil else { throw ToolError("port_listening accepts neither trackId nor probeFree") }
            return .portListening(try port(args))
        }
        guard args["port"] == nil else { throw ToolError("port requires port_listening") }
        if args["argsContain"] != nil, !(args["argsContain"] is NSNull),
           condition != "cpu_idle" || !["name", "path"].contains(where: { args[$0] != nil && !(args[$0] is NSNull) }) {
            throw ToolError("argsContain goes with a name or path selector of cpu_idle")
        }
        switch condition {
        case "cpu_idle":
            let below = try double(args, "belowPercent", default: 20, in: 0...10_000)
            let hasSelector = ["pid", "name", "path"].contains { args[$0] != nil && !(args[$0] is NSNull) }
            if let track = try optionalString(args, "trackId") {
                if hasSelector { throw ToolError("give trackId or a pid/name/path selector, not both") }
                return .cpuIdle(.track(track), belowPercent: below)
            }
            if hasSelector { return .cpuIdle(.selector(try selector(args)), belowPercent: below) }
            return .cpuIdle(.system, belowPercent: below)
        case "process_exit":
            guard let raw = args["pid"], let pid = int(raw), pid > 0, pid <= Int(Int32.max) else {
                throw ToolError("process_exit needs pid")
            }
            let token = try optionalString(args, "startToken")
            if let token, UInt64(token) == nil { throw ToolError("startToken must be the string returned by find_processes") }
            return .processExit(pid: Int32(pid), startToken: token)
        case "memory_pressure_normal":
            return .memoryPressureNormal
        case "load_alert":
            let metric: LoadAlertMetric?
            if let raw = try optionalString(args, "metric") {
                guard let m = LoadAlertMetric(rawValue: raw) else {
                    throw ToolError("metric must be cpu, memory, disk, gpu, network or power")
                }
                metric = m
            } else {
                metric = nil
            }
            let threshold: Double?
            if args["threshold"] != nil && !(args["threshold"] is NSNull) {
                guard let metric else { throw ToolError("threshold requires metric") }
                threshold = try double(args, "threshold", default: metric.defaultThreshold, in: metric.range)
            } else {
                threshold = nil
            }
            return .loadAlert(metric: metric, threshold: threshold)
        default:
            throw ToolError("unknown wait condition")
        }
    }
}

public enum ProcessTable {
    public static func text(_ processes: [ProcessUsage]) -> String {
        text(processes, sort: .cpu)
    }

    public static func text(_ processes: [ProcessUsage], sort: ProcessSort) -> String {
        func pad(_ s: String, _ width: Int) -> String { String(repeating: " ", count: max(0, width - s.count)) + s }
        switch sort {
        case .cpu, .memory:
            var lines = ["\(pad("PID", 7))  \(pad("CPU", 6))  \(pad("MEMORY", 9))  NAME"]
            for p in processes {
                lines.append("\(pad(String(p.pid), 7))  \(pad(String(format: "%.1f%%", p.cpuPercent), 6))  \(pad(Format.bytes(p.memoryBytes), 9))  \(p.name)")
            }
            return lines.joined(separator: "\n")
        case .gpu:
            var lines = ["\(pad("PID", 7))  \(pad("GPU", 6))  \(pad("CPU", 6))  NAME"]
            for p in processes {
                lines.append("\(pad(String(p.pid), 7))  \(pad(String(format: "%.1f%%", p.gpuPercent ?? 0), 6))  \(pad(String(format: "%.1f%%", p.cpuPercent), 6))  \(p.name)")
            }
            return lines.joined(separator: "\n")
        case .disk:
            var lines = ["\(pad("PID", 7))  \(pad("READ", 10))  \(pad("WRITE", 10))  NAME"]
            for p in processes {
                lines.append("\(pad(String(p.pid), 7))  \(pad(Format.rate(p.readBytesPerSecond ?? 0), 10))  \(pad(Format.rate(p.writeBytesPerSecond ?? 0), 10))  \(p.name)")
            }
            return lines.joined(separator: "\n")
        case .network:
            let hasRates = processes.contains { $0.networkRxBytesPerSecond != nil || $0.networkTxBytesPerSecond != nil }
            if hasRates {
                var lines = ["\(pad("PID", 7))  \(pad("RX", 10))  \(pad("TX", 10))  NAME"]
                for p in processes {
                    lines.append("\(pad(String(p.pid), 7))  \(pad(Format.rate(p.networkRxBytesPerSecond ?? 0), 10))  \(pad(Format.rate(p.networkTxBytesPerSecond ?? 0), 10))  \(p.name)")
                }
                return lines.joined(separator: "\n")
            }
            var lines = ["\(pad("PID", 7))  \(pad("SOCKS", 6))  \(pad("CPU", 6))  NAME"]
            for p in processes {
                lines.append("\(pad(String(p.pid), 7))  \(pad(String(p.networkSockets ?? 0), 6))  \(pad(String(format: "%.1f%%", p.cpuPercent), 6))  \(p.name)")
            }
            return lines.joined(separator: "\n")
        case .power:
            var lines = ["\(pad("PID", 7))  \(pad("POWER", 7))  \(pad("WKUPS/S", 8))  NAME"]
            for p in processes {
                let w = String(format: "%.2fW", p.energyWatts ?? 0)
                let wk = String(format: "%.0f", p.wakeupsPerSecond ?? 0)
                lines.append("\(pad(String(p.pid), 7))  \(pad(w, 7))  \(pad(wk, 8))  \(p.name)")
            }
            return lines.joined(separator: "\n")
        }
    }
}

/// Already-encoded JSON (from JSONEncoder) embedded as-is in a response.
struct RawJSON { let data: Data }

public enum CydeckVersion { public static let current = "1.26.0" }

/// Serializes JSON-RPC messages. Unlike JSONSerialization it writes doubles in shortest form
/// (34.7, not 34.700000000000003) and can embed `RawJSON`, which keeps responses small.
enum JSONWriter {
    static func write(_ value: Any, into out: inout Data) {
        switch value {
        case let raw as RawJSON:
            out.append(raw.data)
        case let s as String:
            writeString(s, into: &out)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                out.append(contentsOf: Array((n.boolValue ? "true" : "false").utf8))
            } else if CFNumberIsFloatType(n) {
                let d = n.doubleValue
                if !d.isFinite { out.append(contentsOf: Array("null".utf8)) }
                else if d == d.rounded(), abs(d) < 1e15 { out.append(contentsOf: Array(String(Int64(d)).utf8)) }
                else { out.append(contentsOf: Array(String(d).utf8)) }
            } else {
                out.append(contentsOf: Array(n.stringValue.utf8))
            }
        case let dict as [String: Any]:
            out.append(UInt8(ascii: "{"))
            var first = true
            for key in dict.keys.sorted() {
                if !first { out.append(UInt8(ascii: ",")) }
                first = false
                writeString(key, into: &out)
                out.append(UInt8(ascii: ":"))
                write(dict[key]!, into: &out)
            }
            out.append(UInt8(ascii: "}"))
        case let array as [Any]:
            out.append(UInt8(ascii: "["))
            for (i, item) in array.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                write(item, into: &out)
            }
            out.append(UInt8(ascii: "]"))
        default:
            out.append(contentsOf: Array("null".utf8))
        }
    }

    static func writeString(_ s: String, into out: inout Data) {
        out.append(UInt8(ascii: "\""))
        for u in s.unicodeScalars {
            switch u {
            case "\"": out.append(contentsOf: [0x5C, 0x22])
            case "\\": out.append(contentsOf: [0x5C, 0x5C])
            case "\n": out.append(contentsOf: [0x5C, 0x6E])
            case "\r": out.append(contentsOf: [0x5C, 0x72])
            case "\t": out.append(contentsOf: [0x5C, 0x74])
            default:
                if u.value < 0x20 {
                    out.append(contentsOf: Array(String(format: "\\u%04x", u.value).utf8))
                } else {
                    out.append(contentsOf: Array(String(u).utf8))
                }
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

/// Reads newline-delimited lines from stdin with a length cap: a longer line is skipped to its newline
/// and reported as `MCPServer.oversizedLine`, so one huge message can't grow memory without bound.
final class StdinLineReader {
    private let fd: Int32
    private let maxLine: Int
    private var buffer: [UInt8] = []
    private var start = 0
    private var eof = false
    private var discarding = false

    init(fd: Int32 = 0, maxLine: Int) { self.fd = fd; self.maxLine = maxLine }

    func next() async -> String? {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if let nl = buffer[start...].firstIndex(of: 0x0A) {
                let line = buffer[start..<nl]
                start = nl + 1
                if start > 64 * 1024 && start * 2 > buffer.count { buffer.removeFirst(start); start = 0 }
                if discarding { discarding = false; return MCPServer.oversizedLine }
                return line.count > maxLine ? MCPServer.oversizedLine : String(decoding: line, as: UTF8.self)
            }
            if buffer.count - start > maxLine {
                // No newline within the limit: drop what we have and skip to the next newline.
                discarding = true
                buffer.removeAll(keepingCapacity: true)
                start = 0
            }
            if eof {
                defer { buffer.removeAll(); start = 0; discarding = false }
                if discarding { return MCPServer.oversizedLine }
                return buffer.count > start ? String(decoding: buffer[start...], as: UTF8.self) : nil
            }
            guard await Descriptor.readable(fd) else { eof = true; continue }
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 { buffer.append(contentsOf: chunk[0..<n]) }
            else if n == 0 || errno != EINTR { eof = true }
        }
    }
}
