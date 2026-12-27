import Darwin
import Foundation

/// Small files that only this user reads and writes: a 0700 folder, a 0600 file, replaced by a rename in the same folder.
/// No lock: every file has one writer, and a reader sees the old or the new content, never a part.
enum PrivateFile {
    static let maxBytes = 64 * 1024

    /// Replaces the file at `url` through its folder as `PrivateDirectory` opens it. Returns 0, or the `errno` of the
    /// step that failed.
    @discardableResult
    static func replace(_ data: Data, at url: URL) -> Int32 {
        let (folder, error) = PrivateDirectory.open(url.deletingLastPathComponent(), create: true, repair: true)
        guard let folder else { return error }
        return folder.replace(data, name: url.lastPathComponent)
    }

    /// Reads a regular file of this user, at most `maxBytes` long. A symbolic link is not followed. The error is the
    /// `errno` of the step that failed: `ELOOP` for a link, `EFTYPE` for another kind of file or another owner.
    static func read(_ url: URL, maxBytes: Int = maxBytes, ownedByUser: Bool = true) -> (data: Data?, error: Int32) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return (nil, errno) }
        defer { close(fd) }
        return read(descriptor: fd, maxBytes: maxBytes, ownedByUser: ownedByUser)
    }

    static func read(descriptor fd: Int32, maxBytes: Int, ownedByUser: Bool) -> (data: Data?, error: Int32) {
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

/// A private folder, held open. Every read, write, rename and removal names its file relative to this one descriptor,
/// so nothing resolves the path of the folder a second time: what was checked is what is used.
///
/// The folder must be a real directory (never a symbolic link) of this user with no access for anybody else. A reader
/// only checks that. A writer (`repair`) takes the access of others away first, and `create` makes a missing folder.
/// A name inside is one path component: a symbolic link there is refused, for a read and for a write alike.
final class PrivateDirectory {
    private let fd: Int32

    private init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    /// The error is the `errno` of the step that failed: `ELOOP` for a link, `ENOTDIR` for a file, `EFTYPE` for a
    /// folder of another user or one that others can use.
    static func open(_ url: URL, create: Bool = false, repair: Bool = false) -> (directory: PrivateDirectory?, error: Int32) {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = Darwin.open(url.path, flags)
        if fd < 0, errno == ENOENT, create {
            do {
                try FileManager.default.createDirectory(atPath: url.path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code
                return (nil, code.map(Int32.init) ?? EIO)
            }
            fd = Darwin.open(url.path, flags)
        }
        guard fd >= 0 else {
            let code = errno
            // With O_DIRECTORY the system refuses a symbolic link as "not a directory". It is named for what it is.
            var link = stat()
            if code == ENOTDIR, lstat(url.path, &link) == 0, link.st_mode & S_IFMT == S_IFLNK { return (nil, ELOOP) }
            return (nil, code)
        }
        var st = stat()
        func refuse(_ code: Int32) -> (directory: PrivateDirectory?, error: Int32) { close(fd); return (nil, code) }
        guard fstat(fd, &st) == 0 else { return refuse(errno) }
        guard st.st_mode & S_IFMT == S_IFDIR else { return refuse(ENOTDIR) }
        guard st.st_uid == geteuid() else { return refuse(EFTYPE) }
        if st.st_mode & 0o077 != 0 {
            // Some file systems ignore the change: read the mode again.
            guard repair, fchmod(fd, 0o700) == 0, fstat(fd, &st) == 0, st.st_mode & 0o077 == 0 else { return refuse(EFTYPE) }
        }
        return (PrivateDirectory(fd: fd), 0)
    }

    static func valid(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains { $0 == UInt8(ascii: "/") || $0 == 0 }
    }

    /// The names in the folder, at most `limit`. `complete` is false when the folder holds more, or when the read
    /// failed before its end: then a name that is missing here says nothing.
    func names(limit: Int) -> (names: [String], complete: Bool) {
        // The stream takes over its descriptor, and a copy made with `dup` would share the read position.
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { return ([], false) }
        guard let stream = fdopendir(copy) else { close(copy); return ([], false) }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else { return (names, errno == 0) }
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            guard names.count < limit else { return (names, false) }
            names.append(name)
        }
    }

    /// Reads a regular file of this user. `ELOOP` for a link, `EFTYPE` for another kind of file or another owner.
    func read(_ name: String, maxBytes: Int = PrivateFile.maxBytes) -> (data: Data?, error: Int32) {
        guard Self.valid(name) else { return (nil, EINVAL) }
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { return (nil, errno) }
        defer { close(file) }
        return PrivateFile.read(descriptor: file, maxBytes: maxBytes, ownedByUser: true)
    }

    /// What `name` is now, without following a link. Nil when there is nothing or it cannot be told.
    func status(_ name: String) -> stat? {
        var st = stat()
        guard Self.valid(name), fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return st
    }

    /// Replaces `name` with `data`: a new 0600 file, then a rename. What is there now must be a regular file of this
    /// user, or nothing. A symbolic link is refused with `ELOOP` and stays as it is. `temporaryStem` names the
    /// temporary file `.<stem>.<pid>.<hex>.tmp` (the stem is `name` when omitted).
    @discardableResult
    func replace(_ data: Data, name: String, temporaryStem: String? = nil) -> Int32 {
        guard Self.valid(name), Self.valid(temporaryStem ?? name) else { return EINVAL }
        guard data.count <= PrivateFile.maxBytes else { return EFBIG }
        var st = stat()
        if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 {
            guard st.st_mode & S_IFMT == S_IFREG else { return st.st_mode & S_IFMT == S_IFLNK ? ELOOP : EFTYPE }
            guard st.st_uid == geteuid() else { return EFTYPE }
        } else if errno != ENOENT {
            return errno
        }
        // The name is new each time, so two writers of one process never share it.
        let temporary = "." + (temporaryStem ?? name) + ".\(getpid()).\(String(UInt32.random(in: .min ... .max), radix: 16)).tmp"
        let file = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return errno }
        var failure: Int32 = 0
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(file, raw.baseAddress! + offset, raw.count - offset)
                if count > 0 { offset += count } else if errno != EINTR { failure = errno; break }
            }
        }
        close(file)
        if failure == 0, renameat(fd, temporary, fd, name) != 0 { failure = errno }
        if failure != 0 { unlinkat(fd, temporary, 0) }
        return failure
    }

    @discardableResult
    func remove(_ name: String) -> Bool { Self.valid(name) && unlinkat(fd, name, 0) == 0 }

    /// The pid in the name of a temporary file that `replace` made for `<prefix>-<UUID>.json`, nil for every other
    /// name: `.<prefix>-<UUID>.json.<pid>.<hex>.tmp`, with the UUID in capitals as `UUID.uuidString` writes it.
    static func temporaryWriter(_ name: String, prefix: String) -> Int32? {
        let head = "." + prefix + "-"
        guard name.hasPrefix(head), name.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        let rest = name.dropFirst(head.count)
        let id = String(rest.prefix(36))
        guard UUID(uuidString: id)?.uuidString == id else { return nil }
        let parts = rest.dropFirst(36).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0].isEmpty, parts[1] == "json", parts[4] == "tmp",
              (1...10).contains(parts[2].count), parts[2].allSatisfy(\.isNumber), let pid = Int32(parts[2]), pid > 0,
              (1...8).contains(parts[3].count), parts[3].allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return pid
    }

    /// Removes the temporary files among `names` that a writer left when it ended before its rename: only names of
    /// the form above, only regular files of this user, only after `age` seconds, and only when no process has the
    /// pid in the name any more.
    func removeAbandoned(_ names: [String], prefix: String, olderThan age: TimeInterval, probe: ProcessProbe) {
        for name in names {
            guard let pid = Self.temporaryWriter(name, prefix: prefix), probe.observe(pid) == .gone, let st = status(name),
                  st.st_mode & S_IFMT == S_IFREG, st.st_uid == geteuid(),
                  Date().timeIntervalSince1970 - TimeInterval(st.st_mtimespec.tv_sec) > age else { continue }
            remove(name)
        }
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

extension ProcessProbe {
    /// One look at the process with that pid and Start Token. `matched` only when the kernel shows a live process of
    /// this user with that Start Token. `dead` only when it is proven to have ended: it is gone, a zombie, or its pid
    /// belongs to another user or another process now. `unknown` when the look proved neither: the read was refused,
    /// or it gave no start time, or this probe does not know its boot. This is what `CollaborationReducer.reduce`
    /// asks for a peer whose record a pass did not read.
    public func check(_ process: ProcessKey) -> ProcessCheck {
        // The boot of the probe stands for the recorded one: the reducer keeps keys of the boot it knows only.
        switch proof(pid: process.pid, token: process.startToken, bootID: bootID, legacy: false) {
        case .verified: .matched
        case .dead: .dead
        case .unverified, .legacy: .unknown
        }
    }
}

extension ActivityStore.Presence {
    /// A record of a build before peer files: no schema and no peer id.
    public var isLegacy: Bool { peerID == nil && (schema ?? 0) < ActivityStore.Presence.schemaVersion }

    public func proof(_ probe: ProcessProbe = .live) -> CollaborationReducer.Proof {
        probe.proof(pid: pid, token: startToken, bootID: bootID, legacy: isLegacy)
    }

    /// The process that started the server, when it still runs as this user with the recorded Start Token. Nil for a
    /// parent that ended, a pid that was used again, a process of another user and one that cannot be read: the
    /// record then only claims a parent.
    public func parent(_ probe: ProcessProbe = .live) -> ProcessKey? {
        guard let pid = agentPid, pid > 0, let token = agentStartToken, case .running(let start?, let owner) = probe.observe(pid),
              owner == probe.uid, String(start) == token else { return nil }
        return ProcessKey(pid: pid, startToken: token)
    }
}

extension ActivityStore {
    static let peerPrefix = "peer-"
    /// Records read from `agents` in one pass. More than this many are counted, not read.
    static let maxPresenceFiles = 512
    /// Names looked at in `agents` in one pass, of every kind. A folder with more is not read to its end.
    static let maxDirectoryEntries = 4096
    /// A temporary file of a writer that ended can go after this many seconds.
    static let abandonedAfter: TimeInterval = 60

    public struct Scan: Sendable, Equatable {
        public var records: [CollaborationReducer.Record] = []
        /// Files that are no usable record: damaged, a link, another owner, a schema this build does not read, a peer
        /// record under another name than its own.
        public var skipped = 0
        public var coverage = ScanCoverage()
        /// The rows whose process this pass proved to have ended, by the id that `CollaborationReducer.peerID(of:)`
        /// gives them: the peer id of a peer file, the stable id of a record under an old name. Their records are
        /// not in `records`, whether the pass deleted the file or left it. A reducer detaches them at once, also
        /// when `complete` is false: this is proof of an end, not an absence.
        public var endedPeerIDs: Set<UUID> = []

        /// False when a record can be missing from `records` although its peer lives: nobody may conclude from this
        /// pass that a peer left.
        public var complete: Bool { coverage.complete }
        /// Records beyond `maxPresenceFiles`, counted and not read.
        public var omitted: Int { coverage.omitted }
        /// Records that exist and gave this reader no record: the system refused the read, or a peer file is damaged.
        public var unreadableCount: Int { coverage.unreadableCount }
    }

    static func peerFileName(_ id: UUID) -> String { peerPrefix + id.uuidString + ".json" }

    /// The peer id of `peer-<UUID>.json`, nil for every other name. Only this exact form is a peer file: another name
    /// that starts with `peer-` is the record of a session that an older build named so.
    static func peerID(fileName: String) -> UUID? {
        guard fileName.hasPrefix(peerPrefix), fileName.hasSuffix(".json") else { return nil }
        let text = String(fileName.dropFirst(peerPrefix.count).dropLast(5))
        guard let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }

    /// Writes the record of one launch to `agents/peer-<UUID>.json`. False when the record has no peer id or the
    /// registry cannot be written. The server works without it.
    @discardableResult
    public func writePeer(_ presence: Presence) -> Bool {
        guard let id = presence.peerID.flatMap(UUID.init(uuidString:)), presence.pid > 0,
              let data = try? JSONLinesFile.encoder.encode(presence),
              let folder = PrivateDirectory.open(agentsURL, create: true, repair: true).directory else { return false }
        return folder.replace(data, name: Self.peerFileName(id)) == 0
    }

    /// Removes the record of one launch, and only that: the file must hold the same peer id.
    @discardableResult
    public func removePeer(_ id: UUID) -> Bool {
        let name = Self.peerFileName(id)
        guard let folder = PrivateDirectory.open(agentsURL, repair: true).directory,
              case .record = Self.load(folder, name, peer: id) else { return false }
        return folder.remove(name)
    }

    /// Every record of `agents`, old names and peer files, with what `probe` proves about each. A record of a process
    /// that ended is left out. With `prune`, a peer file of such a process is deleted. A record under an old name is
    /// never deleted here: another session can take that name at any moment, and a deletion could hit its record.
    /// Nil when the folder exists and cannot be read or is not private: then nothing is known. When `complete` is
    /// false, part is known. In both cases nobody may conclude that a peer left.
    public func scanPeers(prune: Bool, probe: ProcessProbe = .live) -> Scan? { scanPeers(prune: prune, probe: probe, list: nil) }

    /// `list` replaces the read of the folder (tests).
    func scanPeers(prune: Bool, probe: ProcessProbe, list: ((PrivateDirectory) -> (names: [String], complete: Bool))?) -> Scan? {
        let (opened, error) = PrivateDirectory.open(agentsURL, repair: prune)
        guard let folder = opened else { return error == ENOENT ? Scan() : nil }
        let listing = list?(folder) ?? folder.names(limit: Self.maxDirectoryEntries)
        var scan = Scan()
        var candidates: [(name: String, id: UUID?)] = [], temporaries: [String] = []
        for name in listing.names {
            if name.hasPrefix(".") {
                if PrivateDirectory.temporaryWriter(name, prefix: "peer") != nil { temporaries.append(name) }
            } else if name.hasSuffix(".json") {
                candidates.append((name, Self.peerID(fileName: name)))
            }
        }
        // Peer files first, then by name: with too many files, every pass reads the same ones.
        candidates.sort { ($0.id == nil ? 1 : 0, $0.name) < ($1.id == nil ? 1 : 0, $1.name) }
        scan.coverage.omitted = max(0, candidates.count - Self.maxPresenceFiles)

        var peers: [CollaborationReducer.Record] = [], legacy: [CollaborationReducer.Record] = []
        for (name, id) in candidates.prefix(Self.maxPresenceFiles) {
            let record: Presence
            switch Self.load(folder, name, peer: id) {
            case .record(let found): record = found
            case .invalid:
                scan.skipped += 1
                // The file of a known peer that holds no record of it: the data is refused as before, but the peer
                // is not known to have left. The pass is incomplete, so nobody detaches for this.
                if id != nil { scan.coverage.unreadableCount += 1 }
                continue
            case .unreadable: scan.coverage.unreadableCount += 1; continue
            case .gone: continue
            }
            let proof = record.proof(probe)
            if proof == .dead {
                scan.endedPeerIDs.insert(id ?? CollaborationReducer.legacyPeerID(pid: record.pid, startToken: record.startToken, key: name))
                if prune, let id { Self.prune(folder, name, expecting: record, peer: id, probe: probe) }
                continue
            }
            let row = CollaborationReducer.Record(presence: record, proof: proof, parent: record.parent(probe), fileName: id == nil ? name : nil)
            if id == nil { legacy.append(row) } else { peers.append(row) }
        }
        scan.coverage.complete = listing.complete && scan.coverage.omitted == 0 && scan.coverage.unreadableCount == 0
        // A process with a proven peer file is that one session. The one record under an old name with the same pid
        // and Start Token is that session from before it had a peer file, whatever it is called: it is not a second
        // session. Several old records of one process are several sessions of an older host. Which of them the peer
        // file continues is not known, and a name decides nothing, so none of them is hidden. Nothing less than the
        // proof hides a record: not a peer file that could not be checked, and not one without a Start Token.
        // "The one record" needs the whole registry: a pass that read a part of it cannot tell one old record from
        // one of several, so it hides none. Every reader of this scan then sees the same rows.
        if scan.coverage.complete {
            struct Process: Hashable { var pid: Int32, token: String }
            func process(_ row: CollaborationReducer.Record) -> Process? {
                row.presence.startToken.map { Process(pid: row.presence.pid, token: $0) }
            }
            let proven = Set(peers.filter { $0.proof == .verified }.compactMap(process))
            let aliases = Dictionary(grouping: legacy.compactMap(process)) { $0 }.mapValues(\.count)
            legacy.removeAll { row in process(row).map { proven.contains($0) && aliases[$0] == 1 } ?? false }
        }
        scan.records = (peers + legacy).sorted {
            ($0.presence.connectedAt, $0.presence.name, $0.presence.peerID ?? "", $0.fileName ?? "")
                < ($1.presence.connectedAt, $1.presence.name, $1.presence.peerID ?? "", $1.fileName ?? "")
        }
        if prune { folder.removeAbandoned(temporaries, prefix: "peer", olderThan: Self.abandonedAfter, probe: probe) }
        return scan
    }

    private enum Loaded {
        case record(Presence)
        /// No usable record. Under an old name it is nobody's. Under the name of a peer file it is that peer's file
        /// without its record: damaged, replaced by something else, or of another schema.
        case invalid
        /// The file is there and the system did not let this reader read it.
        case unreadable
        /// It went away after the folder was read.
        case gone
    }

    /// A usable record: a regular file of this user with a positive pid. A peer file must hold the schema of this build
    /// and its own id. A file with another name must hold a record of a build before peer files: a peer record that
    /// somebody put under such a name proves nothing and names nothing that may be deleted.
    private static func load(_ folder: PrivateDirectory, _ name: String, peer: UUID?) -> Loaded {
        let (data, error) = folder.read(name)
        guard let data else {
            switch error {
            case ENOENT: return .gone
            case ELOOP, EFTYPE, EFBIG, EINVAL: return .invalid
            default: return .unreadable
            }
        }
        guard let record = try? JSONLinesFile.decoder.decode(Presence.self, from: data), record.pid > 0 else { return .invalid }
        if let peer {
            guard record.schema == Presence.schemaVersion, record.peerID.flatMap(UUID.init(uuidString:)) == peer else { return .invalid }
        } else {
            guard record.isLegacy else { return .invalid }
        }
        return .record(record)
    }

    /// Deletes a peer file only when it still names the same process and that process is still proven to have ended.
    /// The name holds the UUID of one launch, so no other process ever writes it.
    private static func prune(_ folder: PrivateDirectory, _ name: String, expecting: Presence, peer: UUID, probe: ProcessProbe) {
        guard case .record(let now) = load(folder, name, peer: peer), now.pid == expecting.pid, now.startToken == expecting.startToken,
              now.bootID == expecting.bootID, now.peerID == expecting.peerID, now.proof(probe) == .dead else { return }
        folder.remove(name)
    }

    /// The file name of a record that is written by name. A name that would read as a peer file gets another one.
    static func presenceFileName(_ name: String) -> String {
        let file = sanitize(name) + ".json"
        return peerID(fileName: file) == nil ? file : "_" + file
    }

    /// Writes a record by name, as builds before peer files did. A server writes `writePeer` instead.
    public func updatePresence(_ presence: Presence) {
        guard let data = try? JSONLinesFile.encoder.encode(presence),
              let folder = PrivateDirectory.open(agentsURL, create: true, repair: true).directory else { return }
        folder.replace(data, name: Self.presenceFileName(presence.name))
    }

    public func removePresence(name: String, pid: Int32) {
        let file = Self.presenceFileName(name)
        guard let folder = PrivateDirectory.open(agentsURL, repair: true).directory, let data = folder.read(file).data,
              let record = try? JSONLinesFile.decoder.decode(Presence.self, from: data), record.pid == pid else { return }
        folder.remove(file)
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
///
/// At most one write is with the disk at a time. What changes meanwhile stays in memory as the one latest state, so a
/// disk that stalls costs one write and no queue. Exchange counts restart only when the write that carried them worked.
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

    /// What is in work for the record now (tests).
    struct Load: Sendable, Equatable {
        /// A write is with the disk.
        var writing: Bool
        /// The record changed after the last write started.
        var dirty: Bool
        /// A later write is planned.
        var planned: Bool
        /// Callers that wait for a write to end.
        var waiting: Int
    }

    /// Ordinary traffic is written at most this often.
    static let flushIntervalNS: UInt64 = 1_000_000_000
    /// Exchanges kept between the admission of `initialize` and `begin`. Their times are kept beyond that.
    static let maxPending = 16

    nonisolated let launch: LaunchIdentity
    private let connectedAt: Date
    private let write: @Sendable (ActivityStore.Presence) async -> Bool
    private let remove: @Sendable () async -> Void
    private let uptime: @Sendable () -> UInt64
    /// Suspends until the uptime it gets.
    private let pause: @Sendable (UInt64) async -> Void
    private let interval: UInt64
    /// The one write that runs, and the removal after it.
    private let io = TaskLane(priority: .utility)

    private var record: ActivityStore.Presence?
    private var buffer: ImpulseBuffer
    private var closed = false
    private var registry = Registry.pending

    // The handshake as the reader of stdin admitted it. The reader calls in the order of the lines.
    /// Counts the `initialize` requests that got a ticket. A ticket names one of them and is never given twice.
    private var lastTicket: UInt64 = 0
    /// The ticket of the handshake that stands: admitted and not retired. 0: none. Everything below belongs to it,
    /// and goes with it when it is retired.
    private var ticket: UInt64 = 0
    /// When the reader saw `notifications/initialized` for `ticket`, by `uptime`. An answer counts as written after
    /// the confirmation when its write ended at or after this. Nil: not confirmed.
    private var readyUptimeNS: UInt64?
    /// The latest answer that was written after the confirmation and before `ready` ran.
    private var earlyReply: (at: Date, uptimeNS: UInt64)?
    private var pending: [(exchange: Exchange, uptimeNS: UInt64)] = []
    private var pendingSeenAt: Date?
    private var pendingWithoutReady = false

    private var writing = false
    private var dirty = false
    private var urgent = false
    /// Counts the changes. `settled` is the count that the last ended write carried.
    private var revision: UInt64 = 0
    private var settled: UInt64 = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var timer: Task<Void, Never>?
    private var schedule = 0
    private var lastWrite: UInt64?

    init(store: ActivityStore, launch: LaunchIdentity, connectedAt: Date = Date(), interval: UInt64 = PeerSession.flushIntervalNS,
         uptime: @escaping @Sendable () -> UInt64 = { Proc.nowNs() },
         pause: @escaping @Sendable (UInt64) async -> Void = { try? await sleep(untilNs: $0) },
         write: (@Sendable (ActivityStore.Presence) async -> Bool)? = nil, remove: (@Sendable () async -> Void)? = nil) {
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

    var load: Load { Load(writing: writing, dirty: dirty, planned: timer != nil, waiting: waiters.count) }

    // MARK: Handshake

    /// The reader admitted an `initialize` while no handshake stood. What the peer sends from here on belongs to the
    /// record that `begin` makes, and is kept until then. Returns the ticket that names this handshake: its
    /// confirmation, its buffered traffic and every observation carry it, and one with another ticket is dropped.
    /// Returns 0 while a handshake stands, begun or not: a second `initialize` is no handshake and gets no ticket.
    func admitInitialize() -> UInt64 {
        guard !closed, ticket == 0 else { return 0 }
        lastTicket &+= 1
        ticket = lastTicket
        forgetProvisional()
        return ticket
    }

    /// The `initialize` with this ticket ended before `begin`: it was cancelled or not admitted after all. Its
    /// handshake never happened: the confirmation and the traffic that were kept for it are gone at once, and the
    /// next `initialize` gets a ticket of its own. A handshake that began is not retired.
    func retire(_ ticket: UInt64) {
        guard ticket != 0, ticket == self.ticket, record == nil else { return }
        self.ticket = 0
        forgetProvisional()
    }

    /// The reader saw `notifications/initialized`. False when no handshake with this ticket stands: then it means
    /// nothing. The first one for a ticket sets the time from which an answer counts as one after the confirmation.
    func noteReady(_ ticket: UInt64) -> Bool {
        guard !closed, ticket != 0, ticket == self.ticket else { return false }
        if readyUptimeNS == nil { readyUptimeNS = uptime() }
        return true
    }

    private func forgetProvisional() {
        readyUptimeNS = nil
        earlyReply = nil
        pending = []
        pendingSeenAt = nil
        pendingWithoutReady = false
    }

    /// The first `initialize` that runs: the record exists from here on and a write of it has ended before this
    /// returns. False for a second one and for one whose ticket was retired, which change nothing.
    @discardableResult
    func begin(_ handshake: Handshake, generation: UInt64) async -> Bool {
        guard record == nil, !closed, generation != 0, generation == ticket else { return false }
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
        // What came between the admission and now, with the times it came at and in that order.
        if let seen = pendingSeenAt { p.lastSeenAt = max(handshake.at, seen) }
        if pendingWithoutReady { p.phase = .observedWithoutReady }
        for item in pending { buffer.record(item.exchange, uptimeNS: item.uptimeNS) }
        pending = []
        pendingSeenAt = nil
        pendingWithoutReady = false
        // The client asked for a version this build does not speak and got another one. It may still accept it.
        if !handshake.requestedProtocol.isEmpty, handshake.requestedProtocol != handshake.protocolVersion {
            p.evidence = .degraded(.protocolMismatch)
            buffer.record(.degradedFault(.protocolMismatch), uptimeNS: uptime())
        }
        record = p
        await force()
        return true
    }

    /// `notifications/initialized`: the handshake is complete. A second one changes nothing. An answer whose write
    /// ended after the reader saw the confirmation and before this ran is the first answer of the completed link.
    @discardableResult
    func ready(at date: Date, generation: UInt64) async -> Bool {
        guard generation != 0, generation == ticket, var p = record, !closed, p.phase != .connected else { return false }
        p.phase = .connected
        p.readyAt = date
        p.lastSeenAt = max(p.lastSeenAt ?? date, date)
        if p.evidence == .degraded(.protocolMismatch) { p.evidence = .unknown }
        // A direct caller that skipped `noteReady` confirms here.
        if readyUptimeNS == nil { readyUptimeNS = uptime() }
        if let reply = earlyReply {
            p.lastReplyAt = max(p.lastReplyAt ?? reply.at, reply.at)
            p.lastReplyUptimeNS = max(p.lastReplyUptimeNS ?? reply.uptimeNS, reply.uptimeNS)
            earlyReply = nil
        }
        record = p
        buffer.record(.handshake, uptimeNS: uptime())
        await force()
        return true
    }

    // MARK: Traffic

    /// One accepted message (`exchange` nil or an inbound request) or one answer that was written. `generation` is the
    /// ticket of the handshake that stood when the message came. `completed`: when the write of an answer ended, by
    /// `uptime`, taken by the writer right after the write and not when this call got its turn (nil: now). It reads
    /// no file and writes none: the write, if any, runs later and at most once a second. A ping before any
    /// `notifications/initialized` marks a peer that works without one.
    ///
    /// An answer is one of the completed link only when its write ended at or after the moment the reader saw the
    /// confirmation. The phase at the time of this call decides nothing: a call can be late, and `ready` can be.
    func observe(_ exchange: Exchange?, at date: Date, generation: UInt64, completed: UInt64? = nil) {
        guard !closed, generation != 0, generation == ticket else { return }
        let inbound: Bool, answer: Bool
        switch exchange {
        case .none, .some(.inboundRequest): (inbound, answer) = (true, false)
        case .some(.outboundTelemetry), .some(.mutualHealthCheck): (inbound, answer) = (false, true)
        default: (inbound, answer) = (false, false)
        }
        let withoutReady = exchange == .inboundRequest(.ping) && readyUptimeNS == nil
        let ended = completed ?? uptime()
        let afterReady = answer && readyUptimeNS.map { ended >= $0 } == true
        guard var p = record else {
            // `initialize` is admitted and has not run: keep it for `begin`.
            if inbound {
                pendingSeenAt = max(pendingSeenAt ?? date, date)
                if withoutReady { pendingWithoutReady = true }
            }
            if afterReady, ended >= earlyReply?.uptimeNS ?? 0 { earlyReply = (date, ended) }
            if let exchange, pending.count < Self.maxPending { pending.append((exchange, uptime())) }
            return
        }
        var now = false
        if inbound {
            p.lastSeenAt = max(p.lastSeenAt ?? date, date)
            if withoutReady, p.phase == .checking { p.phase = .observedWithoutReady; now = true }
        } else if afterReady {
            if p.phase == .connected {
                // An answer went out after the client confirmed the handshake: the link carried traffic both ways.
                p.lastReplyAt = max(p.lastReplyAt ?? date, date)
                p.lastReplyUptimeNS = max(p.lastReplyUptimeNS ?? ended, ended)
            } else if ended >= earlyReply?.uptimeNS ?? 0 {
                // Written after the confirmation, noted before `ready` ran: `ready` takes it.
                earlyReply = (date, ended)
            }
        }
        record = p
        if let exchange { buffer.record(exchange, uptimeNS: uptime()) }
        touch(urgent: now)
    }

    /// A request ran without a handshake that the client confirmed: an older client that still works.
    func servedWithoutReady() {
        guard var p = record, !closed, p.phase == .checking else { return }
        p.phase = .observedWithoutReady
        record = p
        touch(urgent: true)
    }

    /// A tool call that arrived at `date`.
    func toolCall(at date: Date) {
        guard var p = record, !closed else { return }
        p.lastSeen = max(p.lastSeen, date)
        p.lastSeenAt = max(p.lastSeenAt ?? date, date)
        p.lastToolCallAt = max(p.lastToolCallAt ?? date, date)
        if p.phase == .checking { p.phase = .observedWithoutReady }
        record = p
        touch(urgent: false)
    }

    /// The latest deadline of the waits that still run, nil when none does. A reader ranks sessions by it, so it is
    /// written at once. `seenAt`: a wait that just arrived.
    func waits(until deadline: Date?, seenAt: Date?) async {
        guard var p = record, !closed else { return }
        if let seenAt {
            p.lastSeen = max(p.lastSeen, seenAt)
            p.lastSeenAt = max(p.lastSeenAt ?? seenAt, seenAt)
            p.lastToolCallAt = max(p.lastToolCallAt ?? seenAt, seenAt)
            if p.phase == .checking { p.phase = .observedWithoutReady }
        }
        p.waitUntil = deadline ?? Date(timeIntervalSince1970: 0)
        record = p
        await force()
    }

    /// What a health check found about the installed app.
    func matched(path: IdentityMatch, build: IdentityMatch) {
        guard var p = record, !closed, p.pathMatch != path || p.buildMatch != build else { return }
        p.pathMatch = path
        p.buildMatch = build
        record = p
        touch(urgent: false)
    }

    func fault(_ fault: CollaborationFault) async {
        guard var p = record, !closed, p.evidence != .degraded(fault) else { return }
        p.evidence = .degraded(fault)
        record = p
        buffer.record(.degradedFault(fault), uptimeNS: uptime())
        await force()
    }

    /// Ends the session: no later call writes, the planned write is dropped, and the record of this launch is removed
    /// after the one write that may still be with the disk.
    func close() async {
        guard !closed else { return }
        closed = true
        schedule += 1
        timer?.cancel()
        timer = nil
        resumeWaiters()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            io.add { [remove] in await remove(); done.resume() }
        }
    }

    // MARK: Writes

    /// Notes a change. `urgent`: it is written as soon as no other write runs, otherwise within the interval.
    private func touch(urgent now: Bool) {
        guard !closed, record != nil else { return }
        dirty = true
        revision &+= 1
        if now { urgent = true }
        // While a write runs nothing else starts: `wrote` goes on from the latest state.
        guard !writing else { return }
        if urgent { start() } else if timer == nil { plan() }
    }

    /// A change that a reader must see now: returns when a write that carried it has ended, well or not.
    private func force() async {
        touch(urgent: true)
        let mine = revision
        while settled < mine, !closed {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private func resumeWaiters() {
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }

    private func plan() {
        let now = uptime()
        let due = max(now, lastWrite.map { $0 &+ interval } ?? now)
        schedule += 1
        timer = Task { [pause, schedule] in
            await pause(due)
            fire(schedule)
        }
    }

    private func fire(_ planned: Int) {
        guard planned == schedule, !closed else { return }
        timer = nil
        start()
    }

    /// Starts the one write, with the state of this moment. It takes the place of a planned write: that one would
    /// write the same state again right after.
    private func start() {
        guard !writing, dirty, !closed, var snapshot = record else { return }
        let sent = buffer.snapshot()
        snapshot.impulses = sent.impulses
        dirty = false
        urgent = false
        writing = true
        schedule += 1
        timer?.cancel()
        timer = nil
        lastWrite = uptime()
        let revision = revision
        io.add { [write, snapshot] in
            let ok = await write(snapshot)
            await self.wrote(ok, sent: sent, revision: revision)
        }
    }

    private func wrote(_ ok: Bool, sent: ImpulseBuffer.Snapshot, revision: UInt64) {
        writing = false
        settled = max(settled, revision)
        if ok {
            // Only now do the counts that this write carried start again, and only by what it carried.
            buffer.acknowledge(sent)
        } else {
            // Nothing reached the disk: the state and its counts stay for the next write.
            dirty = true
        }
        let next: Registry = ok ? .written : .unavailable
        if next != registry {
            let recovered = registry == .unavailable
            registry = next
            if !closed, var p = record {
                if !ok {
                    // The next write that works carries the fault. Nothing retries on a timer.
                    p.evidence = .degraded(.registryUnavailable)
                    record = p
                    buffer.record(.degradedFault(.registryUnavailable), uptimeNS: uptime())
                } else if recovered, p.evidence == .degraded(.registryUnavailable) {
                    p.evidence = .unknown
                    record = p
                    dirty = true
                    self.revision &+= 1
                }
            }
        }
        resumeWaiters()
        guard !closed, dirty else { return }
        if urgent { start() } else if ok, timer == nil { plan() }
    }
}
