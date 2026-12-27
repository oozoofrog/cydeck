import Darwin
import Foundation
import MachO

/// The build id of a Mach-O image: its `LC_UUID`. Two images with the same id are the same build.
enum MachOImage {
    /// Load commands read from a file, at most.
    static let maxCommandBytes = 256 * 1024
    private static let uuidCommand: UInt32 = 0x1b

    #if arch(arm64)
    private static let cpu: UInt32 = 0x0100_000C
    #else
    private static let cpu: UInt32 = 0x0100_0007
    #endif

    /// The id of the main executable of this process, from memory.
    static func runningBuildID() -> String? {
        guard let header = _dyld_get_image_header(0), header.pointee.magic == MH_MAGIC_64 else { return nil }
        var cursor = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<header.pointee.ncmds {
            let command = cursor.loadUnaligned(as: load_command.self)
            if command.cmd == uuidCommand { return UUID(uuid: cursor.loadUnaligned(as: uuid_command.self).uuid).uuidString }
            guard command.cmdsize >= 8 else { return nil }
            cursor = cursor.advanced(by: Int(command.cmdsize))
        }
        return nil
    }

    /// The id of the slice for this CPU in the file at `url`: a 64-bit image or a universal file. Nil when the file is
    /// something else or cannot be read. It reads the headers only.
    static func buildID(file url: URL) -> String? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
        func bytes(_ offset: UInt64, _ count: Int) -> [UInt8]? {
            guard count > 0, offset <= UInt64(Int64.max) else { return nil }
            var buffer = [UInt8](repeating: 0, count: count)
            var done = 0
            while done < count {
                let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + done, count - done, off_t(offset) + off_t(done)) }
                if n > 0 { done += n } else if n == 0 || errno != EINTR { return nil }
            }
            return buffer
        }
        func word(_ b: [UInt8], _ at: Int, big: Bool) -> UInt32 {
            let v = UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
            return big ? v.byteSwapped : v
        }
        guard let magic = bytes(0, 4) else { return nil }
        var start: UInt64 = 0
        let fat = word(magic, 0, big: true)
        if fat == 0xCAFE_BABE || fat == 0xCAFE_BABF {
            let wide = fat == 0xCAFE_BABF
            guard let head = bytes(0, 8) else { return nil }
            let count = Int(word(head, 4, big: true)), size = wide ? 32 : 20
            guard (1...32).contains(count), let table = bytes(8, count * size) else { return nil }
            guard let slice = (0..<count).first(where: { word(table, $0 * size, big: true) == cpu }) else { return nil }
            let at = slice * size + 8
            start = wide ? UInt64(word(table, at, big: true)) << 32 | UInt64(word(table, at + 4, big: true)) : UInt64(word(table, at, big: true))
        }
        guard let header = bytes(start, 32), word(header, 0, big: false) == MH_MAGIC_64 else { return nil }
        let size = Int(word(header, 20, big: false))
        guard size >= 8, size <= maxCommandBytes, let commands = bytes(start + 32, size) else { return nil }
        var at = 0
        for _ in 0..<word(header, 16, big: false) {
            guard at + 8 <= commands.count else { return nil }
            let length = Int(word(commands, at + 4, big: false))
            guard length >= 8, at + length <= commands.count else { return nil }
            if word(commands, at, big: false) == uuidCommand, length >= 24 {
                let u = Array(commands[(at + 8)..<(at + 24)])
                return UUID(uuid: (u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15])).uuidString
            }
            at += length
        }
        return nil
    }
}

/// The newest complete sample of `history.jsonl`, from its last bytes. It takes no lock, creates nothing and never reads
/// the whole file: when the tail holds no complete sample, there is none.
enum HistoryTail {
    static let window = 8192

    static func latest(_ url: URL) -> (point: HistoryPoint?, error: Int32) {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return (nil, errno) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return (nil, errno) }
        guard st.st_mode & S_IFMT == S_IFREG else { return (nil, EFTYPE) }
        let size = Int(st.st_size), count = min(size, window)
        guard count > 0 else { return (nil, 0) }
        var buffer = [UInt8](repeating: 0, count: count)
        var done = 0
        while done < count {
            let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + done, count - done, off_t(size - count + done)) }
            if n > 0 { done += n } else if n < 0 && errno == EINTR { continue } else if n < 0 { return (nil, errno) } else { break }
        }
        guard done > 0 else { return (nil, 0) }
        var lines = buffer[..<done].split(separator: 10, omittingEmptySubsequences: false)
        // The writer ends every sample with a newline: what follows the last one is a sample that is not complete.
        lines.removeLast()
        // The window starts inside a sample unless it starts with the file.
        if size > count, !lines.isEmpty { lines.removeFirst() }
        for line in lines.reversed() where !line.isEmpty {
            if let point = try? JSONLinesFile.decoder.decode(HistoryPoint.self, from: Data(line)) { return (point, 0) }
        }
        return (nil, 0)
    }
}

/// Where a health check reads. Tests replace every part.
public struct HealthSources: Sendable {
    /// The installed app to compare with.
    public var installedApp: URL
    public var probe: @Sendable () -> ProcessProbe
    public var now: @Sendable () -> Date
    public var awake: @Sendable () -> UInt64
    /// The build id of an executable file.
    public var buildID: @Sendable (URL) -> String?

    public static let defaultInstalledApp = URL(fileURLWithPath: "/Applications/Cydeck.app", isDirectory: true)

    public init(installedApp: URL = HealthSources.defaultInstalledApp, probe: @escaping @Sendable () -> ProcessProbe = { .live },
                now: @escaping @Sendable () -> Date = { Date() }, awake: @escaping @Sendable () -> UInt64 = { Proc.nowNs() },
                buildID: @escaping @Sendable (URL) -> String? = { HealthSources.imageBuildID($0) }) {
        self.installedApp = installedApp; self.probe = probe; self.now = now; self.awake = awake; self.buildID = buildID
    }

    /// `LC_UUID` of the slice for this CPU in a Mach-O file, nil when it has none or cannot be read.
    public static func imageBuildID(_ file: URL) -> String? { MachOImage.buildID(file: file) }

    /// The CLI inside an app bundle.
    static func cli(in app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/cydeck") }
}

/// What `get_health` answers: this link, the running and the installed build, the menu app, the collector and the
/// resource reviews. Facts only: no path, no process list, no other peer and no advice. A value that is not known is
/// `null` (never left out), so a reader can tell "unknown" from "no".
public struct HealthReport: Encodable, Sendable, Equatable {
    public enum InstalledState: String, Encodable, Sendable { case readable, missing, relocated, denied, ambiguous }
    public enum CollectorState: String, Encodable, Sendable { case fresh, stale, unknown }
    public enum PermissionState: String, Encodable, Sendable { case unknown, denied, ok }
    public enum AlertsState: String, Encodable, Sendable { case off, fresh, stale, unavailable }

    public struct Link: Encodable, Sendable, Equatable {
        public var phase: LinkPhase
        public var `protocol`: String?
        public var managed: Bool
        /// No build asks the client anything yet.
        public var reverseProbe = "not_requested"
        /// "written", "unavailable" or "pending": whether this session's presence record is on disk.
        public var registry: String

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(phase, forKey: .phase); try c.encode(`protocol`, forKey: .protocol); try c.encode(managed, forKey: .managed)
            try c.encode(reverseProbe, forKey: .reverseProbe); try c.encode(registry, forKey: .registry)
        }
        private enum Keys: String, CodingKey { case phase, `protocol`, managed, reverseProbe, registry }
    }

    public struct Server: Encodable, Sendable, Equatable {
        public var version: String
        /// The running CLI is the one inside the installed app.
        public var pathMatch: Bool?
        /// The running image and the installed image are the same build. Null without two build ids.
        public var buildMatch: Bool?
        /// The file at the launch path is no longer the one this server started from.
        public var replaced: Bool?

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(version, forKey: .version); try c.encode(pathMatch, forKey: .pathMatch); try c.encode(buildMatch, forKey: .buildMatch)
            try c.encodeIfPresent(replaced, forKey: .replaced)
        }
        private enum Keys: String, CodingKey { case version, pathMatch, buildMatch, replaced }
    }

    public struct Installed: Encodable, Sendable, Equatable {
        public var state: InstalledState
        public var version: String?

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(state, forKey: .state); try c.encode(version, forKey: .version)
        }
        private enum Keys: String, CodingKey { case state, version }
    }

    public struct Menu: Encodable, Sendable, Equatable {
        public var state: MenuInstance.State
        public var pid: Int32?
        public var version: String?

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(state, forKey: .state); try c.encode(pid, forKey: .pid); try c.encode(version, forKey: .version)
        }
        private enum Keys: String, CodingKey { case state, pid, version }
    }

    public struct Collector: Encodable, Sendable, Equatable {
        public var state: CollectorState
        public var ageSeconds: Int?
        /// Readings the newest sample lacks. A reading can be absent because the hardware is: this is no denial.
        public var unavailable: [String]
        public var unavailableOmitted: Int?

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(state, forKey: .state); try c.encode(ageSeconds, forKey: .ageSeconds); try c.encode(unavailable, forKey: .unavailable)
            try c.encodeIfPresent(unavailableOmitted, forKey: .unavailableOmitted)
        }
        private enum Keys: String, CodingKey { case state, ageSeconds, unavailable, unavailableOmitted }
    }

    public struct Permissions: Encodable, Sendable, Equatable {
        public var state: PermissionState
    }

    public struct Alerts: Encodable, Sendable, Equatable {
        public var state: AlertsState
        public var open: Int?
        public var needsReview: Int?
        /// The last check was not complete: the counts are the least there is.
        public var lowerBound: Bool?

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(state, forKey: .state); try c.encode(open, forKey: .open); try c.encode(needsReview, forKey: .needsReview)
            try c.encodeIfPresent(lowerBound, forKey: .lowerBound)
        }
        private enum Keys: String, CodingKey { case state, open, needsReview, lowerBound }
    }

    public var schema = 1
    public var link: Link
    public var server: Server
    public var installed: Installed
    public var menu: Menu
    public var collector: Collector
    public var permissions: Permissions
    public var alerts: Alerts

    /// Drops the list of missing readings, the only part that is not needed. False when it is gone already.
    mutating func trim() -> Bool {
        guard !collector.unavailable.isEmpty else { return false }
        collector.unavailableOmitted = collector.unavailable.count
        collector.unavailable = []
        return true
    }

    public var summaryLine: String {
        func known(_ value: Bool?) -> String { value.map { $0 ? "yes" : "no" } ?? "unknown" }
        let age = collector.ageSeconds.map { ", \($0) s" } ?? ""
        let counts = alerts.open.map { ", \($0) open" } ?? ""
        return "Link \(link.phase.rawValue), protocol \(link.protocol ?? "unknown"), registry \(link.registry). "
            + "CLI \(server.version), installed \(installed.version ?? "unknown") (\(installed.state.rawValue)), "
            + "path match \(known(server.pathMatch)), build match \(known(server.buildMatch)). "
            + "Menu \(menu.state.rawValue). Collector \(collector.state.rawValue)\(age). "
            + "Permissions \(permissions.state.rawValue). Reviews \(alerts.state.rawValue)\(counts)."
    }
}

public enum HealthCheck {
    /// What the installed app is, read now.
    struct Installation: Equatable {
        var state: HealthReport.InstalledState
        var version: String?
        /// The CLI of the installed app, nil when no app was found.
        var cli: URL?
    }

    /// `CFBundleShortVersionString` of the app at `app`, when it is Cydeck.
    private static func bundle(_ app: URL) -> (state: HealthReport.InstalledState, version: String?) {
        let (data, error) = PrivateFile.read(app.appendingPathComponent("Contents/Info.plist"), maxBytes: 256 * 1024, ownedByUser: false)
        guard let data else {
            if error == ENOENT || error == ENOTDIR { return (.missing, nil) }
            return (error == EACCES || error == EPERM ? .denied : .ambiguous, nil)
        }
        guard let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == CydeckPaths.appBundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String, !version.isEmpty else { return (.ambiguous, nil) }
        return (.readable, String(MCPServer.cleanName(version).prefix(32)))
    }

    static func installation(_ app: URL, launch: LaunchIdentity) -> Installation {
        let found = bundle(app)
        guard found.state == .missing else { return Installation(state: found.state, version: found.version, cli: found.state == .readable ? HealthSources.cli(in: app) : nil) }
        // Not where it is expected: the running CLI may sit inside a Cydeck app somewhere else.
        guard let path = launch.executablePath else { return Installation(state: .missing) }
        let own = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard own.pathExtension == "app", own.standardizedFileURL.path != app.standardizedFileURL.path else { return Installation(state: .missing) }
        let other = bundle(own)
        return other.state == .readable ? Installation(state: .relocated, version: other.version, cli: HealthSources.cli(in: own)) : Installation(state: .missing)
    }

    /// Whether the running CLI is the one of the reference app, judged by path alone. It opens no file.
    static func pathMatch(_ launch: LaunchIdentity, app: URL) -> IdentityMatch {
        guard let path = launch.executablePath else { return .unknown }
        let cli = HealthSources.cli(in: app).path
        return IdentityMatch(path == (ProcessSelector.realPath(cli) ?? cli))
    }

    /// The live writer of `alerts.json` in this boot, when there is one.
    static func alertWriter(home: URL, probe: ProcessProbe) -> LineageIdentity? {
        guard let state = try? AlertFile.load(home: home), !probe.bootID.isEmpty, state.boot == probe.bootID,
              case .running(let start?, _) = probe.observe(state.writer.pid), String(start) == state.writer.startToken else { return nil }
        return state.writer
    }

    static func denied(_ error: Int32) -> Bool { error == EACCES || error == EPERM }

    /// Reads everything once. It takes no sample, runs nothing, takes no lock and changes no file.
    public static func collect(link: HealthReport.Link, launch: LaunchIdentity, home: URL, history: URL? = nil,
                               sources: HealthSources = HealthSources()) -> HealthReport {
        let probe = sources.probe(), now = sources.now()
        var refused = false

        let installed = installation(sources.installedApp, launch: launch)
        var server = HealthReport.Server(version: launch.version)
        switch installed.state {
        case .readable: server.pathMatch = pathMatch(launch, app: sources.installedApp).bool
        case .relocated: server.pathMatch = false
        case .missing, .denied, .ambiguous: server.pathMatch = nil
        }
        if let cli = installed.cli, installed.state == .readable {
            if let mine = launch.buildID, let theirs = sources.buildID(cli) { server.buildMatch = mine == theirs }
            // The same path with another file behind it: the app was replaced after this server started.
            var st = stat()
            if server.pathMatch == true, let device = launch.device, let inode = launch.inode, stat(cli.path, &st) == 0,
               UInt64(truncatingIfNeeded: st.st_dev) != device || UInt64(st.st_ino) != inode { server.replaced = true }
        }

        let status = MenuInstance.status(home: home, probe: probe, alertWriter: alertWriter(home: home, probe: probe))
        refused = refused || status.denied
        // The record is a file of this user, not a trusted value: its version is cut like a client's.
        let menu = HealthReport.Menu(state: status.state, pid: status.instance?.pid,
                                     version: status.instance.map { String(MCPServer.cleanName($0.version).prefix(32)) })

        let tail = HistoryTail.latest((history ?? home).appendingPathComponent("history.jsonl"))
        refused = refused || denied(tail.error)
        var collector = HealthReport.Collector(state: .unknown, ageSeconds: nil, unavailable: [])
        if let point = tail.point {
            let age = now.timeIntervalSince(point.t)
            // A sample from the future means a changed clock: its age is not known.
            if age >= 0 {
                collector.state = age < HistoryStore.staleAfter ? .fresh : .stale
                collector.ageSeconds = Int(min(age, 1e9))
            }
            let missing: [(String, Bool)] = [("cpu", point.cpuPercent == nil), ("gpu", point.gpuPercent == nil),
                                             ("memory", point.memoryUsedPercent == nil), ("memoryPressure", point.memoryPressure == "unknown"),
                                             ("network", point.receivedBytesPerSecond == nil), ("disk", point.diskAvailableBytes == nil)]
            collector.unavailable = missing.filter(\.1).map(\.0)
        }

        if access(Alerts.fileURL(home: home).path, R_OK) != 0, denied(errno) { refused = true }
        let reviews = AlertReport.read(home: home, boot: probe.bootID, awake: sources.awake()) { pid in
            if case .running(let start?, _) = probe.observe(pid) { return String(start) }
            return nil
        }
        var alerts = HealthReport.Alerts(state: .unavailable)
        switch reviews.reason {
        case .off: alerts.state = .off
        case .oldData: alerts.state = .stale
        case .appNotRunning, .unreadable: alerts.state = .unavailable
        case .checkFailed, nil:
            alerts.state = .fresh
            alerts.open = reviews.matched
            alerts.needsReview = reviews.reviewCount
            if reviews.reason == .checkFailed { alerts.lowerBound = true }
        }

        // "ok" needs a read that worked. Files that are not there prove nothing.
        let permissions: HealthReport.PermissionState = refused || installed.state == .denied ? .denied : tail.error == 0 && tail.point != nil ? .ok : .unknown
        return HealthReport(link: link, server: server, installed: .init(state: installed.state, version: installed.version), menu: menu,
                            collector: collector, permissions: .init(state: permissions), alerts: alerts)
    }
}
