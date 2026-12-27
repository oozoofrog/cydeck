import Darwin
import Foundation

/// Who the running menu app is: one file per launch, `menu/instance-<UUID>.json` in the Cydeck data directory, outside
/// `agents`. The app writes its file once when it starts and removes it when it quits. Nothing writes it on a timer.
/// Each launch owns the file with its own UUID, so two apps that run at once never replace or remove each other's
/// record. A reader believes a record only while the named process lives with the same Start Token and the same
/// executable.
///
///     let me = MenuInstance.current(collectorRole: "history")   // at launch; keep it
///     me?.write()
///     me?.remove()                                              // at quit
public struct MenuInstance: Codable, Sendable, Equatable {
    public static let schemaVersion = 1
    public static let folderName = "menu"
    static let filePrefix = "instance-"
    /// Records read in one pass, and names looked at. A folder with more is not judged as a whole.
    static let maxInstanceFiles = 64
    static let maxDirectoryEntries = 1024

    public var schema = MenuInstance.schemaVersion
    /// The UUID of this launch, as `UUID.uuidString` writes it. The file name holds the same one.
    public var instanceID: String
    public var bootID: String
    public var pid: Int32
    public var startToken: String
    public var version: String
    public var buildID: String?
    public var bundleID: String?
    /// The resolved path of the app's executable.
    public var executablePath: String
    /// What this instance does for the collector, e.g. "history" for the one that records. Nil when it is not known.
    public var collectorRole: String?

    public init(instanceID: UUID = UUID(), bootID: String, pid: Int32, startToken: String, version: String, buildID: String? = nil,
                bundleID: String? = nil, executablePath: String, collectorRole: String? = nil) {
        self.instanceID = instanceID.uuidString; self.bootID = bootID; self.pid = pid; self.startToken = startToken
        self.version = version; self.buildID = buildID; self.bundleID = bundleID; self.executablePath = executablePath
        self.collectorRole = collectorRole
    }

    public enum State: String, Sendable, Equatable, Codable {
        /// One record names a live process of this boot with the recorded executable, and nothing contradicts it.
        case verified
        /// Evidence disagrees: another executable under a recorded pid, or more than one live instance with nothing
        /// that tells which one works.
        case ambiguous
        /// Every recorded process is proven to have ended and no other instance shows.
        case stopped
        /// No record, or one that cannot be checked. An app of an older build writes none, and another data directory
        /// hides it: this is never "stopped".
        case unknown
    }

    public struct Status: Sendable, Equatable {
        public var state: State
        /// The record, only for `verified`.
        public var instance: MenuInstance?
        /// A record or the folder exists and the system refused to read it.
        public var denied = false

        public init(state: State, instance: MenuInstance? = nil, denied: Bool = false) {
            self.state = state; self.instance = instance; self.denied = denied
        }
    }

    public static func directoryURL(home: URL = CydeckPaths.home) -> URL { home.appendingPathComponent(folderName, isDirectory: true) }

    static func fileName(_ id: UUID) -> String { filePrefix + id.uuidString + ".json" }

    /// The instance id of `instance-<UUID>.json`, nil for every other name.
    static func instanceID(fileName: String) -> UUID? {
        guard fileName.hasPrefix(filePrefix), fileName.hasSuffix(".json") else { return nil }
        let text = String(fileName.dropFirst(filePrefix.count).dropLast(5))
        guard let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }

    /// Where this record is written, nil when its id is no UUID.
    public func fileURL(home: URL = CydeckPaths.home) -> URL? {
        UUID(uuidString: instanceID).map { Self.directoryURL(home: home).appendingPathComponent(Self.fileName($0)) }
    }

    /// The record of this process with a new instance id, nil when its own identity cannot be read. Call it once and
    /// keep the value: `remove` needs the same id.
    public static func current(collectorRole: String? = nil, bundle: Bundle = .main) -> MenuInstance? {
        let pid = getpid()
        guard let start = Proc.usage(pid)?.start, let path = Proc.path(pid) ?? bundle.executablePath else { return nil }
        let boot = Alerts.bootID()
        guard !boot.isEmpty else { return nil }
        return MenuInstance(bootID: boot, pid: pid, startToken: String(start),
                            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? CydeckVersion.current,
                            buildID: MachOImage.runningBuildID(), bundleID: bundle.bundleIdentifier,
                            executablePath: ProcessSelector.realPath(path) ?? path, collectorRole: collectorRole.map { String($0.prefix(32)) })
    }

    /// Writes the record of this launch to its own file. False when the folder cannot be written or is not private.
    @discardableResult
    public func write(home: URL = CydeckPaths.home) -> Bool {
        guard pid > 0, let id = UUID(uuidString: instanceID), id.uuidString == instanceID,
              let data = try? JSONLinesFile.encoder.encode(self),
              let folder = PrivateDirectory.open(Self.directoryURL(home: home), create: true, repair: true).directory else { return false }
        return folder.replace(data, name: Self.fileName(id), temporaryStem: "menu-" + instanceID + ".json") == 0
    }

    private enum Loaded {
        case record(MenuInstance)
        case invalid
        /// The file is there and could not be read. The value is the `errno`.
        case unreadable(Int32)
        case gone
    }

    /// A usable record: a regular file of this user with the schema of this build, a positive pid and the id of its
    /// file name inside.
    private static func load(_ folder: PrivateDirectory, _ name: String, id: UUID) -> Loaded {
        let (data, error) = folder.read(name)
        guard let data else {
            switch error {
            case ENOENT: return .gone
            case ELOOP, EFTYPE, EFBIG, EINVAL: return .invalid
            default: return .unreadable(error)
            }
        }
        guard let record = try? JSONLinesFile.decoder.decode(MenuInstance.self, from: data), record.schema == schemaVersion,
              record.pid > 0, UUID(uuidString: record.instanceID) == id else { return .invalid }
        return .record(record)
    }

    /// Removes the file of this launch, and only that: it must still hold this id, this pid and this Start Token. The
    /// record of another instance has another name and is never touched.
    @discardableResult
    public func remove(home: URL = CydeckPaths.home) -> Bool {
        guard let id = UUID(uuidString: instanceID), id.uuidString == instanceID,
              let folder = PrivateDirectory.open(Self.directoryURL(home: home), repair: true).directory,
              case .record(let record) = Self.load(folder, Self.fileName(id), id: id), record.pid == pid,
              record.startToken == startToken else { return false }
        return folder.remove(Self.fileName(id))
    }

    /// Removes the records whose process is proven to have ended, and the temporary files of writers that ended.
    /// A record that cannot be checked stays, and so does every file that is no instance file. Returns how many
    /// records went. A file name holds the UUID of one launch, so a live instance never has the name of an ended one.
    @discardableResult
    public static func prune(home: URL = CydeckPaths.home, probe: ProcessProbe = .live) -> Int {
        guard let folder = PrivateDirectory.open(directoryURL(home: home), repair: true).directory else { return 0 }
        let listing = folder.names(limit: maxDirectoryEntries)
        var removed = 0
        for name in listing.names {
            guard let id = instanceID(fileName: name), case .record(let record) = load(folder, name, id: id),
                  record.proof(probe) == .dead, case .record(let again) = load(folder, name, id: id), again == record,
                  again.proof(probe) == .dead else { continue }
            if folder.remove(name) { removed += 1 }
        }
        folder.removeAbandoned(listing.names, prefix: "menu", olderThan: ActivityStore.abandonedAfter, probe: probe)
        return removed
    }

    func proof(_ probe: ProcessProbe) -> CollaborationReducer.Proof {
        probe.proof(pid: pid, token: startToken, bootID: bootID, legacy: false)
    }

    /// What the records prove now. It reads every instance file and removes nothing.
    ///
    /// - One live instance with its recorded executable: `verified`. When another record could not be checked, that
    ///   one can be a live instance too: then `verified` only for the live writer of `alerts.json`, else `ambiguous`.
    /// - Two or more live instances: `verified` for the one that is the live writer of `alerts.json`, when exactly one
    ///   is, and `ambiguous` otherwise.
    /// - No live instance and a record of a process that ended: `stopped`.
    /// - No record, or only records that cannot be checked: `unknown`.
    ///
    /// `alertWriter` is the live writer of `alerts.json`, validated by the caller (pid, user and Start Token). It is
    /// a menu app too: when no record names it, a second app runs that wrote none, and the answer is `ambiguous`.
    public static func status(home: URL = CydeckPaths.home, probe: ProcessProbe = .live, alertWriter: LineageIdentity? = nil) -> Status {
        let (opened, error) = PrivateDirectory.open(directoryURL(home: home))
        guard let folder = opened else { return Status(state: .unknown, denied: error == EACCES || error == EPERM) }
        let listing = folder.names(limit: maxDirectoryEntries)
        let files = listing.names.compactMap { name in instanceID(fileName: name).map { (name: name, id: $0) } }.sorted { $0.name < $1.name }
        var verified: [MenuInstance] = []
        var contradicted = 0, unchecked = 0, ended = 0
        var denied = false, writerRecorded = false
        if !listing.complete || files.count > maxInstanceFiles { unchecked += 1 }
        func isWriter(_ record: MenuInstance) -> Bool {
            alertWriter.map { $0.pid == record.pid && $0.startToken == record.startToken } ?? false
        }
        for file in files.prefix(maxInstanceFiles) {
            switch load(folder, file.name, id: file.id) {
            case .gone, .invalid:
                continue
            case .unreadable(let code):
                unchecked += 1
                if code == EACCES || code == EPERM { denied = true }
            case .record(let record):
                switch record.proof(probe) {
                case .dead:
                    ended += 1
                case .unverified, .legacy:
                    unchecked += 1
                    if isWriter(record) { writerRecorded = true }
                case .verified:
                    if isWriter(record) { writerRecorded = true }
                    guard let path = probe.path(record.pid) else { unchecked += 1; continue }
                    if (ProcessSelector.realPath(path) ?? path) == record.executablePath { verified.append(record) } else { contradicted += 1 }
                }
            }
        }
        // A live writer of the alert file that no record names: an app that wrote no record runs too.
        let stranger = alertWriter != nil && !writerRecorded
        if verified.count + contradicted >= 2 {
            let writers = verified.filter(isWriter)
            guard writers.count == 1 else { return Status(state: .ambiguous, denied: denied) }
            return Status(state: .verified, instance: writers[0], denied: denied)
        }
        if contradicted == 1 { return Status(state: .ambiguous, denied: denied) }
        if let only = verified.first {
            // A record that could not be checked can be a second live instance: it is never hidden behind this one.
            let alone = unchecked == 0 || isWriter(only)
            return stranger || !alone ? Status(state: .ambiguous, denied: denied) : Status(state: .verified, instance: only, denied: denied)
        }
        if unchecked > 0 { return Status(state: .unknown, denied: denied) }
        if ended > 0 { return Status(state: stranger ? .ambiguous : .stopped, denied: denied) }
        return Status(state: .unknown, denied: denied)
    }
}
