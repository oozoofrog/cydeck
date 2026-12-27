import Darwin
import Foundation

/// Who the running menu app is: `menu-instance.json` in the Cydeck data directory, outside `agents`. The app writes it
/// once when it starts and removes it when it quits. Nothing writes it on a timer. A reader believes it only while the
/// named process lives with the same Start Token and the same executable.
///
///     MenuInstance.current(collectorRole: "history")?.write()   // at launch
///     MenuInstance.remove()                                     // at quit
public struct MenuInstance: Codable, Sendable, Equatable {
    public static let schemaVersion = 1
    public static let fileName = "menu-instance.json"

    public var schema = MenuInstance.schemaVersion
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

    public init(bootID: String, pid: Int32, startToken: String, version: String, buildID: String? = nil, bundleID: String? = nil,
                executablePath: String, collectorRole: String? = nil) {
        self.bootID = bootID; self.pid = pid; self.startToken = startToken; self.version = version; self.buildID = buildID
        self.bundleID = bundleID; self.executablePath = executablePath; self.collectorRole = collectorRole
    }

    public enum State: String, Sendable, Equatable, Codable {
        /// The record names a live process of this boot with the recorded executable, and nothing contradicts it.
        case verified
        /// Evidence disagrees: another executable under that pid, or a second live instance.
        case ambiguous
        /// The recorded process is proven to have ended and no other instance shows.
        case stopped
        /// No record, or one that cannot be checked. An app of an older build writes none, and another data directory
        /// hides it: this is never "stopped".
        case unknown
    }

    public struct Status: Sendable, Equatable {
        public var state: State
        /// The record, only for `verified`.
        public var instance: MenuInstance?
        /// The record exists and the system refused to read it.
        public var denied = false

        public init(state: State, instance: MenuInstance? = nil, denied: Bool = false) {
            self.state = state; self.instance = instance; self.denied = denied
        }
    }

    public static func fileURL(home: URL = CydeckPaths.home) -> URL { home.appendingPathComponent(fileName) }

    /// The record of this process, nil when its own identity cannot be read.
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

    /// Replaces the record. False when the data directory cannot be written.
    @discardableResult
    public func write(home: URL = CydeckPaths.home) -> Bool {
        guard pid > 0, let data = try? JSONLinesFile.encoder.encode(self) else { return false }
        return PrivateFile.replace(data, at: Self.fileURL(home: home)) == 0
    }

    private static func load(home: URL) -> (record: MenuInstance?, error: Int32) {
        let (data, error) = PrivateFile.read(fileURL(home: home))
        guard let data else { return (nil, error) }
        guard let record = try? JSONLinesFile.decoder.decode(MenuInstance.self, from: data), record.schema == schemaVersion,
              record.pid > 0 else { return (nil, EFTYPE) }
        return (record, 0)
    }

    /// Removes the record when it is the one of the process `pid` with `startToken` (this process when omitted). The
    /// record of another instance stays.
    @discardableResult
    public static func remove(home: URL = CydeckPaths.home, pid: Int32 = getpid(), startToken: String? = nil) -> Bool {
        guard let token = startToken ?? Proc.usage(pid).map({ String($0.start) }), let record = load(home: home).record,
              record.pid == pid, record.startToken == token else { return false }
        return unlink(fileURL(home: home).path) == 0
    }

    /// Removes a record whose process is proven to have ended. A record that cannot be checked stays.
    @discardableResult
    public static func prune(home: URL = CydeckPaths.home, probe: ProcessProbe = .live) -> Bool {
        guard let record = load(home: home).record, record.proof(probe) == .dead,
              let again = load(home: home).record, again == record else { return false }
        return unlink(fileURL(home: home).path) == 0
    }

    func proof(_ probe: ProcessProbe) -> CollaborationReducer.Proof {
        probe.proof(pid: pid, token: startToken, bootID: bootID, legacy: false)
    }

    /// What the record proves now. `alertWriter` is the live writer of `alerts.json`, when there is one: it is a menu
    /// app too, so it confirms the record or shows a second instance. This reads only, and removes nothing.
    public static func status(home: URL = CydeckPaths.home, probe: ProcessProbe = .live, alertWriter: LineageIdentity? = nil) -> Status {
        let (record, error) = load(home: home)
        guard let record else {
            // Without a record nothing says which app runs, even when the alert writer shows that one does.
            return Status(state: .unknown, denied: error == EACCES || error == EPERM)
        }
        let other = alertWriter.map { $0.pid != record.pid || $0.startToken != record.startToken } ?? false
        switch record.proof(probe) {
        case .dead:
            return Status(state: other ? .ambiguous : .stopped)
        case .unverified, .legacy:
            return Status(state: .unknown)
        case .verified:
            guard let path = probe.path(record.pid) else { return Status(state: .unknown) }
            guard (ProcessSelector.realPath(path) ?? path) == record.executablePath, !other else { return Status(state: .ambiguous) }
            return Status(state: .verified, instance: record)
        }
    }
}
