import Darwin
import Foundation

/// Small files that only this user reads and writes: a 0700 folder, a 0600 file, replaced by a rename in the same folder.
/// No lock: every file has one writer, and a reader sees the old or the new content, never a part.
enum PrivateFile {
    static let maxBytes = 64 * 1024

    /// Replaces the file at `url`. Returns 0, or the `errno` of the step that failed. `realDirectory` refuses a folder
    /// that is a symbolic link.
    @discardableResult
    static func replace(_ data: Data, at url: URL, realDirectory: Bool = false) -> Int32 {
        guard data.count <= maxBytes else { return EFBIG }
        let folder = url.deletingLastPathComponent().path
        var st = stat()
        if lstat(folder, &st) != 0 {
            guard errno == ENOENT else { return errno }
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code
                return code.map(Int32.init) ?? EIO
            }
            guard lstat(folder, &st) == 0 else { return errno }
        }
        if realDirectory {
            guard st.st_mode & S_IFMT == S_IFDIR else { return st.st_mode & S_IFMT == S_IFLNK ? ELOOP : ENOTDIR }
            guard st.st_uid == geteuid() else { return EACCES }
        }
        // The name is new each time, so two writers of one process never share it.
        let temporary = folder + "/." + url.lastPathComponent + ".\(getpid()).\(String(UInt32.random(in: .min ... .max), radix: 16)).tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return errno }
        var failure: Int32 = 0
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if count > 0 { offset += count } else if errno != EINTR { failure = errno; break }
            }
        }
        close(fd)
        if failure == 0, rename(temporary, url.path) != 0 { failure = errno }
        if failure != 0 { unlink(temporary) }
        return failure
    }

    /// Reads a regular file of this user, at most `maxBytes` long. A symbolic link is not followed. The error is the
    /// `errno` of the step that failed: `ELOOP` for a link, `EFTYPE` for another kind of file or another owner.
    static func read(_ url: URL, maxBytes: Int = maxBytes, ownedByUser: Bool = true) -> (data: Data?, error: Int32) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return (nil, errno) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return (nil, errno) }
        guard st.st_mode & S_IFMT == S_IFREG, !ownedByUser || st.st_uid == geteuid() else { return (nil, EFTYPE) }
        guard st.st_size <= off_t(maxBytes) else { return (nil, EFBIG) }
        var data = Data(count: Int(st.st_size))
        var failure: Int32 = 0
        let total = data.withUnsafeMutableBytes { raw -> Int in
            var offset = 0
            while offset < raw.count {
                let count = pread(fd, raw.baseAddress! + offset, raw.count - offset, off_t(offset))
                if count > 0 { offset += count } else if count == 0 { break } else if errno != EINTR { failure = errno; break }
            }
            return offset
        }
        guard failure == 0 else { return (nil, failure) }
        data.count = total
        return (data, 0)
    }
}

/// How a reader learns about processes. Tests replace it. The live one asks the kernel.
public struct ProcessProbe: Sendable {
    public var bootID: String
    public var uid: UInt32
    public var observe: @Sendable (Int32) -> Proc.Observation
    public var path: @Sendable (Int32) -> String?

    public init(bootID: String, uid: UInt32, observe: @escaping @Sendable (Int32) -> Proc.Observation,
                path: @escaping @Sendable (Int32) -> String? = { _ in nil }) {
        self.bootID = bootID; self.uid = uid; self.observe = observe; self.path = path
    }

    public static var live: ProcessProbe {
        ProcessProbe(bootID: Alerts.bootID(), uid: geteuid(), observe: { Proc.observe($0) }, path: { Proc.path($0) })
    }

    /// The process `pid` with the Start Token `token`, as far as it can be told now.
    func proof(pid: Int32, token: String?, bootID recorded: String?, legacy: Bool) -> CollaborationReducer.Proof {
        guard pid > 0 else { return .dead }
        if let recorded, !recorded.isEmpty, !bootID.isEmpty, recorded != bootID { return .dead }
        switch observe(pid) {
        case .gone, .zombie: return .dead
        case .denied: return .unverified
        case .running(let start, let owner):
            // A session of this user never runs as somebody else: the pid was used again.
            guard owner == uid else { return .dead }
            guard let token else { return legacy ? .legacy : .unverified }
            guard let start else { return .unverified }
            guard String(start) == token else { return .dead }
            if legacy { return .legacy }
            // Without a boot on both sides the match holds, but the boot is not proven.
            return recorded.map { !$0.isEmpty && $0 == bootID } == true ? .verified : .unverified
        }
    }
}

extension ActivityStore.Presence {
    /// A record of a build before peer files: no schema and no peer id.
    public var isLegacy: Bool { peerID == nil && (schema ?? 0) < ActivityStore.Presence.schemaVersion }

    public func proof(_ probe: ProcessProbe = .live) -> CollaborationReducer.Proof {
        probe.proof(pid: pid, token: startToken, bootID: bootID, legacy: isLegacy)
    }
}

extension ActivityStore {
    static let peerPrefix = "peer-"
    /// Files read from `agents` in one pass. More than this many are counted, not read.
    static let maxPresenceFiles = 512
    /// A temporary file of a writer that ended can go after this many seconds.
    static let abandonedAfter: TimeInterval = 60

    public struct Scan: Sendable, Equatable {
        public var records: [CollaborationReducer.Record] = []
        /// Files that are no usable record: damaged, a link, another owner, a wrong name.
        public var skipped = 0
        /// Files beyond `maxPresenceFiles`.
        public var omitted = 0
    }

    static func peerFileName(_ id: UUID) -> String { peerPrefix + id.uuidString + ".json" }

    /// The peer id of `peer-<UUID>.json`, nil for every other name.
    static func peerID(fileName: String) -> UUID? {
        guard fileName.hasPrefix(peerPrefix), fileName.hasSuffix(".json") else { return nil }
        let text = String(fileName.dropFirst(peerPrefix.count).dropLast(5))
        guard let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }

    func peerURL(_ id: UUID) -> URL { agentsURL.appendingPathComponent(Self.peerFileName(id)) }

    /// Writes the record of one launch to `agents/peer-<UUID>.json`. False when the record has no peer id or the
    /// registry cannot be written. The server works without it.
    @discardableResult
    public func writePeer(_ presence: Presence) -> Bool {
        guard let id = presence.peerID.flatMap(UUID.init(uuidString:)), presence.pid > 0,
              let data = try? JSONLinesFile.encoder.encode(presence) else { return false }
        return PrivateFile.replace(data, at: peerURL(id), realDirectory: true) == 0
    }

    /// Removes the record of one launch, and only that: the file must hold the same peer id.
    @discardableResult
    public func removePeer(_ id: UUID) -> Bool {
        let url = peerURL(id)
        guard let data = PrivateFile.read(url).data, let record = try? JSONLinesFile.decoder.decode(Presence.self, from: data),
              record.peerID.flatMap(UUID.init(uuidString:)) == id else { return false }
        return unlink(url.path) == 0
    }

    /// Every record of `agents`, old names and peer files, with what `probe` proves about each. A record of a process
    /// that ended is left out and, with `prune`, deleted. Nil when the folder exists and cannot be read: then nothing
    /// is known, and nobody may conclude that a peer left.
    public func scanPeers(prune: Bool, probe: ProcessProbe = .live) -> Scan? {
        guard let folder = opendir(agentsURL.path) else { return errno == ENOENT ? Scan() : nil }
        var names: [String] = [], temporaries: [String] = []
        var scan = Scan()
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name.hasPrefix(".") {
                if name.hasSuffix(".tmp"), temporaries.count < Self.maxPresenceFiles { temporaries.append(name) }
            } else if name.hasSuffix(".json") {
                if names.count < Self.maxPresenceFiles { names.append(name) } else { scan.omitted += 1 }
            }
        }
        closedir(folder)

        var peers: [CollaborationReducer.Record] = [], legacy: [CollaborationReducer.Record] = []
        for name in names.sorted() {
            let url = agentsURL.appendingPathComponent(name)
            let reserved = name.hasPrefix(Self.peerPrefix)
            let id = Self.peerID(fileName: name)
            guard !reserved || id != nil, let record = Self.record(at: url, peer: id) else { scan.skipped += 1; continue }
            let proof = record.proof(probe)
            if proof == .dead {
                if prune { Self.prune(url, expecting: record, peer: id, probe: probe) }
                continue
            }
            var parent: ProcessKey?
            if let pid = record.agentPid, let token = record.agentStartToken,
               case .running(let start?, _) = probe.observe(pid), String(start) == token {
                parent = ProcessKey(pid: pid, startToken: token)
            }
            let row = CollaborationReducer.Record(presence: record, proof: proof, parent: parent)
            if id == nil { legacy.append(row) } else { peers.append(row) }
        }
        // One process that wrote both kinds of record under one name is one session: the peer file wins.
        struct Key: Hashable { var pid: Int32, token: String?, name: String }
        let shadowed = Set(peers.map { Key(pid: $0.presence.pid, token: $0.presence.startToken, name: $0.presence.name) })
        scan.records = (peers + legacy.filter { !shadowed.contains(Key(pid: $0.presence.pid, token: $0.presence.startToken, name: $0.presence.name)) })
            .sorted { ($0.presence.connectedAt, $0.presence.name, $0.presence.peerID ?? "") < ($1.presence.connectedAt, $1.presence.name, $1.presence.peerID ?? "") }
        if prune { pruneTemporaries(temporaries, probe: probe) }
        return scan
    }

    /// A usable record: a regular file of this user with a positive pid, and for a peer file the same id inside.
    private static func record(at url: URL, peer: UUID?) -> Presence? {
        guard let data = PrivateFile.read(url).data, let record = try? JSONLinesFile.decoder.decode(Presence.self, from: data),
              record.pid > 0 else { return nil }
        if let peer { guard record.peerID.flatMap(UUID.init(uuidString:)) == peer else { return nil } }
        return record
    }

    /// Deletes a record only when the file still names the same process and that process is still proven to have ended.
    private static func prune(_ url: URL, expecting: Presence, peer: UUID?, probe: ProcessProbe) {
        guard let now = record(at: url, peer: peer), now.pid == expecting.pid, now.startToken == expecting.startToken,
              now.bootID == expecting.bootID, now.peerID == expecting.peerID, now.proof(probe) == .dead else { return }
        unlink(url.path)
    }

    /// `.<file>.<pid>.<random>.tmp` of a writer that ended before its rename.
    private func pruneTemporaries(_ names: [String], probe: ProcessProbe) {
        for name in names {
            let parts = name.split(separator: ".")
            guard parts.count >= 4, let pid = Int32(parts[parts.count - 3]), pid > 0, probe.observe(pid) == .gone else { continue }
            let path = agentsURL.appendingPathComponent(name).path
            var st = stat()
            guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == geteuid(),
                  Date().timeIntervalSince1970 - TimeInterval(st.st_mtimespec.tv_sec) > Self.abandonedAfter else { continue }
            unlink(path)
        }
    }
}

/// What a server captured when it started.
public struct LaunchIdentity: Sendable, Equatable {
    public var peerID: UUID
    public var bootID: String
    public var pid: Int32
    public var startToken: String?
    /// The compiled version.
    public var version: String
    /// `LC_UUID` of the running image, where it could be read.
    public var buildID: String?
    /// The resolved path of the executable, with the device and inode it had at launch.
    public var executablePath: String?
    public var device: UInt64?
    public var inode: UInt64?
    /// `CYDECK_MANAGED=1`: the launcher says that Cydeck wrote its entry.
    public var managed: Bool

    public init(peerID: UUID = UUID(), bootID: String, pid: Int32, startToken: String?, version: String = CydeckVersion.current,
                buildID: String? = nil, executablePath: String? = nil, device: UInt64? = nil, inode: UInt64? = nil, managed: Bool = false) {
        self.peerID = peerID; self.bootID = bootID; self.pid = pid; self.startToken = startToken; self.version = version
        self.buildID = buildID; self.executablePath = executablePath; self.device = device; self.inode = inode; self.managed = managed
    }

    /// The identity of this process, read now. Call it once at the start.
    public static func capture(environment: [String: String] = ProcessInfo.processInfo.environment) -> LaunchIdentity {
        let pid = getpid()
        var launch = LaunchIdentity(bootID: Alerts.bootID(), pid: pid, startToken: Proc.usage(pid).map { String($0.start) },
                                    buildID: MachOImage.runningBuildID(), managed: environment["CYDECK_MANAGED"] == "1")
        if let path = Proc.path(pid) ?? Bundle.main.executablePath {
            launch.executablePath = ProcessSelector.realPath(path) ?? path
            var st = stat()
            if stat(path, &st) == 0 { launch.device = UInt64(truncatingIfNeeded: st.st_dev); launch.inode = UInt64(st.st_ino) }
        }
        return launch
    }
}

/// The presence record of one stdio server: the latest values in memory, written when they matter and at most once a
/// second otherwise. Nothing is written while the peer is quiet, and nothing after `close`.
actor PeerSession {
    struct Handshake: Sendable {
        var name: String
        var client: String?
        var clientVersion: String?
        var requestedProtocol: String
        var protocolVersion: String
        var supportsRoots: Bool
        var rootsListChanged: Bool
        var parent: (pid: Int32, token: String, name: String?)?
        var pathMatch: IdentityMatch
        var at: Date
    }

    enum Registry: String, Sendable { case pending, written, unavailable }

    struct Link: Sendable, Equatable {
        var phase: LinkPhase = .checking
        var protocolVersion: String?
        var managed: Bool
        var registry: Registry
    }

    /// Ordinary traffic is written at most this often.
    static let flushIntervalNS: UInt64 = 1_000_000_000

    nonisolated let launch: LaunchIdentity
    private let connectedAt: Date
    private let write: @Sendable (ActivityStore.Presence) -> Bool
    private let remove: @Sendable () -> Void
    private let uptime: @Sendable () -> UInt64
    /// Suspends until the uptime it gets.
    private let pause: @Sendable (UInt64) async -> Void
    private let interval: UInt64
    /// The file writes, one at a time and in the order of their snapshots.
    private let io = TaskLane(priority: .utility)

    private var record: ActivityStore.Presence?
    private var buffer: ImpulseBuffer
    private var closed = false
    private var registry = Registry.pending
    private var lastFlush: UInt64?
    private var pending: Task<Void, Never>?
    private var schedule = 0

    init(store: ActivityStore, launch: LaunchIdentity, connectedAt: Date = Date(), interval: UInt64 = PeerSession.flushIntervalNS,
         uptime: @escaping @Sendable () -> UInt64 = { Proc.nowNs() },
         pause: @escaping @Sendable (UInt64) async -> Void = { try? await sleep(untilNs: $0) },
         write: (@Sendable (ActivityStore.Presence) -> Bool)? = nil, remove: (@Sendable () -> Void)? = nil) {
        self.launch = launch; self.connectedAt = connectedAt; self.interval = interval; self.uptime = uptime; self.pause = pause
        self.write = write ?? { store.writePeer($0) }
        self.remove = remove ?? { [id = launch.peerID] in store.removePeer(id) }
        buffer = ImpulseBuffer(peerID: launch.peerID)
    }

    var link: Link {
        Link(phase: record?.phase ?? .checking, protocolVersion: record?.protocolVersion, managed: launch.managed, registry: registry)
    }

    /// The record as the next write would hold it (tests).
    var current: ActivityStore.Presence? {
        guard var p = record else { return nil }
        p.impulses = buffer.slots
        return p
    }

    /// The first `initialize`: the record exists from here on and is written before this returns. False for a second
    /// one, which changes nothing.
    @discardableResult
    func begin(_ handshake: Handshake) async -> Bool {
        guard record == nil, !closed else { return false }
        var p = ActivityStore.Presence(name: handshake.name, pid: launch.pid, client: handshake.client, connectedAt: connectedAt,
                                       lastSeen: max(connectedAt, handshake.at), startToken: launch.startToken)
        p.waitUntil = Date(timeIntervalSince1970: 0)
        p.agentPid = handshake.parent?.pid
        p.agentStartToken = handshake.parent?.token
        p.agentName = handshake.parent?.name
        p.schema = ActivityStore.Presence.schemaVersion
        p.peerID = launch.peerID.uuidString
        p.bootID = launch.bootID
        p.clientVersion = handshake.clientVersion
        p.protocolVersion = handshake.protocolVersion
        p.requestedProtocol = handshake.requestedProtocol
        p.supportsRoots = handshake.supportsRoots
        p.rootsListChanged = handshake.rootsListChanged
        p.managed = launch.managed
        p.serverVersion = launch.version
        p.serverBuildID = launch.buildID
        p.phase = .checking
        p.evidence = .unknown
        p.initializeAt = handshake.at
        p.lastSeenAt = handshake.at
        p.pathMatch = handshake.pathMatch
        p.buildMatch = .unknown
        // The client asked for a version this build does not speak and got another one. It may still accept it.
        if !handshake.requestedProtocol.isEmpty, handshake.requestedProtocol != handshake.protocolVersion {
            p.evidence = .degraded(.protocolMismatch)
            buffer.record(.degradedFault(.protocolMismatch), uptimeNS: uptime())
        }
        record = p
        await flushNow()
        return true
    }

    /// `notifications/initialized`: the handshake is complete. A second one changes nothing.
    @discardableResult
    func ready(at date: Date) async -> Bool {
        guard var p = record, !closed, p.phase != .connected else { return false }
        p.phase = .connected
        p.readyAt = date
        p.lastSeenAt = max(p.lastSeenAt ?? date, date)
        if p.evidence == .degraded(.protocolMismatch) { p.evidence = .unknown }
        record = p
        buffer.record(.handshake, uptimeNS: uptime())
        await flushNow()
        return true
    }

    /// One accepted message or one written answer. It reads no file and writes none: the write, if any, runs later and
    /// at most once a second. `withoutReady`: the peer sent this before any `notifications/initialized`.
    func observe(_ exchange: Exchange?, at date: Date, withoutReady: Bool = false) {
        guard var p = record, !closed else { return }
        var urgent = false
        let inbound: Bool
        switch exchange {
        case .none, .some(.inboundRequest): inbound = true
        default: inbound = false
        }
        if inbound {
            p.lastSeenAt = max(p.lastSeenAt ?? date, date)
            if withoutReady, p.phase == .checking { p.phase = .observedWithoutReady; urgent = true }
        }
        record = p
        if let exchange { buffer.record(exchange, uptimeNS: uptime()) }
        plan(urgent: urgent)
    }

    /// A request ran without a handshake that the client confirmed: an older client that still works.
    func servedWithoutReady() {
        guard var p = record, !closed, p.phase == .checking else { return }
        p.phase = .observedWithoutReady
        record = p
        plan(urgent: true)
    }

    func toolCall(at date: Date) {
        guard var p = record, !closed else { return }
        p.lastSeen = max(p.lastSeen, date)
        p.lastToolCallAt = max(p.lastToolCallAt ?? date, date)
        if p.phase == .checking { p.phase = .observedWithoutReady }
        record = p
        plan(urgent: false)
    }

    /// The latest deadline of the waits that still run, nil when none does. A reader ranks sessions by it, so it is
    /// written at once. `seenAt`: a wait that just arrived.
    func waits(until deadline: Date?, seenAt: Date?) async {
        guard var p = record, !closed else { return }
        if let seenAt {
            p.lastSeen = max(p.lastSeen, seenAt)
            p.lastToolCallAt = max(p.lastToolCallAt ?? seenAt, seenAt)
            if p.phase == .checking { p.phase = .observedWithoutReady }
        }
        p.waitUntil = deadline ?? Date(timeIntervalSince1970: 0)
        record = p
        await flushNow()
    }

    /// What a health check found about the installed app.
    func matched(path: IdentityMatch, build: IdentityMatch) {
        guard var p = record, !closed, p.pathMatch != path || p.buildMatch != build else { return }
        p.pathMatch = path
        p.buildMatch = build
        record = p
        plan(urgent: false)
    }

    func fault(_ fault: CollaborationFault) async {
        guard var p = record, !closed, p.evidence != .degraded(fault) else { return }
        p.evidence = .degraded(fault)
        record = p
        buffer.record(.degradedFault(fault), uptimeNS: uptime())
        await flushNow()
    }

    /// Ends the session: no later call writes, the planned write is dropped, and the record of this launch is removed
    /// after the writes that already started.
    func close() async {
        guard !closed else { return }
        closed = true
        schedule += 1
        pending?.cancel()
        pending = nil
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            io.add { [remove] in remove(); done.resume() }
        }
    }

    private func plan(urgent: Bool) {
        guard !closed else { return }
        if pending != nil {
            guard urgent else { return }
            pending?.cancel()
        }
        let now = uptime()
        let due = urgent ? now : max(now, lastFlush.map { $0 &+ interval } ?? now)
        schedule += 1
        pending = Task { [pause, schedule] in
            await pause(due)
            await self.flushPlanned(schedule)
        }
    }

    private func flushPlanned(_ planned: Int) async {
        guard planned == schedule, !closed else { return }
        pending = nil
        await flushNow()
    }

    private func flushNow() async {
        guard !closed, var latest = record else { return }
        latest.impulses = buffer.slots
        let snapshot = latest
        buffer.markWritten()
        lastFlush = uptime()
        // Queued here, without a suspension after the snapshot, so the files follow the order of the snapshots.
        let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            io.add { [write] in done.resume(returning: write(snapshot)) }
        }
        let next: Registry = ok ? .written : .unavailable
        guard next != registry else { return }
        let recovered = registry == .unavailable
        registry = next
        guard !closed, var p = record else { return }
        if ok {
            guard recovered else { return }
            if p.evidence == .degraded(.registryUnavailable) { p.evidence = .unknown }
            record = p
            plan(urgent: false)
        } else {
            // The next write that works carries the fault. Nothing retries on a timer.
            p.evidence = .degraded(.registryUnavailable)
            record = p
            buffer.record(.degradedFault(.registryUnavailable), uptimeNS: uptime())
        }
    }
}
