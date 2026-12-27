import Darwin
import Foundation
import Synchronization
import Testing
@testable import CydeckCore

private typealias Presence = ActivityStore.Presence

/// A process table that a test wrote. A pid that is not in it is gone.
private func probe(boot: String = "boot", uid: UInt32 = geteuid(), _ table: [Int32: Proc.Observation] = [:]) -> ProcessProbe {
    ProcessProbe(bootID: boot, uid: uid, observe: { table[$0] ?? .gone })
}

private func running(_ start: UInt64) -> Proc.Observation { .running(start: start, uid: geteuid()) }

private func peer(_ id: UUID = UUID(), name: String = "client", pid: Int32 = 100, token: String? = "7", boot: String? = "boot",
                  connected: TimeInterval = 1000) -> Presence {
    let at = Date(timeIntervalSince1970: connected)
    var p = Presence(name: name, pid: pid, client: name, connectedAt: at, lastSeen: at, startToken: token)
    p.schema = Presence.schemaVersion
    p.peerID = id.uuidString
    p.bootID = boot
    p.phase = .connected
    p.evidence = .unknown
    return p
}

/// A record of this test process, which the live process table proves.
private func ownPeer(_ id: UUID = UUID(), name: String) throws -> Presence {
    let start = try #require(Proc.usage(getpid())?.start)
    return peer(id, name: name, pid: getpid(), token: String(start), boot: Alerts.bootID(), connected: Date().timeIntervalSince1970.rounded(.down))
}

private func names(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}

private func encoded(_ presence: Presence) throws -> Data { try JSONLinesFile.encoder.encode(presence) }

struct PeerFileTests {
    @Test func aPeerFileIsPrivateAndReplacedAsAWhole() throws {
        let home = TestTemp.dir(create: false), store = ActivityStore(directory: home)
        let id = UUID()
        var record = peer(id, name: "claude-code")
        record.phase = .checking
        #expect(store.writePeer(record))
        let file = store.agentsURL.appendingPathComponent("peer-\(id.uuidString).json")
        #expect(try filePermissions(store.agentsURL) == 0o700 && filePermissions(file) == 0o600)
        #expect(names(store.agentsURL) == [file.lastPathComponent], "no temporary file stays")
        record.phase = .connected
        record.impulses = [CollaborationImpulse(peerID: id, sequence: 1, uptimeNS: 5, exchange: .handshake)]
        #expect(store.writePeer(record))
        #expect(names(store.agentsURL) == [file.lastPathComponent])
        let read = try JSONLinesFile.decoder.decode(Presence.self, from: Data(contentsOf: file))
        #expect(read == record && read.phase == .connected && read.impulses == record.impulses && read.schema == 2)
        // No peer id, no file.
        #expect(!store.writePeer(Presence(name: "old", pid: 100, client: nil, connectedAt: Date(), lastSeen: Date())))
        #expect(names(store.agentsURL) == [file.lastPathComponent])
    }

    @Test func aRegistryBehindASymbolicLinkIsNotWritten() throws {
        let home = TestTemp.dir(), elsewhere = TestTemp.dir(), store = ActivityStore(directory: home)
        try FileManager.default.createSymbolicLink(at: store.agentsURL, withDestinationURL: elsewhere)
        #expect(!store.writePeer(peer(name: "claude-code")))
        store.updatePresence(Presence(name: "old", pid: getpid(), client: nil, connectedAt: Date(), lastSeen: Date()))
        #expect(names(elsewhere).isEmpty)
        #expect(PrivateFile.replace(Data("x".utf8), at: store.agentsURL.appendingPathComponent("a.json"), realDirectory: true) == ELOOP)
    }

    @Test func aRecordBehindASymbolicLinkIsNeitherReadNorRemovedNorFollowed() throws {
        let home = TestTemp.dir(), elsewhere = TestTemp.dir(), store = ActivityStore(directory: home)
        let id = UUID(), record = peer(id, name: "claude-code")
        let outside = elsewhere.appendingPathComponent("outside.json")
        try encoded(record).write(to: outside)
        try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true)
        let file = store.agentsURL.appendingPathComponent("peer-\(id.uuidString).json")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)

        #expect(PrivateFile.read(file).error == ELOOP && PrivateFile.read(file).data == nil)
        let scan = try #require(store.scanPeers(prune: true, probe: probe([100: running(7)])))
        #expect(scan.records.isEmpty && scan.skipped == 1)
        #expect(!store.removePeer(id))
        #expect(names(store.agentsURL) == [file.lastPathComponent], "a link is skipped, not pruned")

        // A write replaces the link itself. What it pointed to stays as it was.
        var next = record
        next.phase = .checking
        let before = try Data(contentsOf: outside)
        #expect(store.writePeer(next))
        var st = stat()
        #expect(lstat(file.path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG)
        #expect(try Data(contentsOf: outside) == before)
        #expect(store.scanPeers(prune: false, probe: probe([100: running(7)]))?.records.map(\.presence.phase) == [.checking])
    }

    @Test func damagedAndMisnamedFilesAreSkippedAndKept() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true)
        let a = UUID(), b = UUID(), lower = UUID()
        let valid = try encoded(peer(a, name: "claude-code"))
        var zero = peer(name: "zero")
        zero.pid = 0
        let files: [String: Data] = [
            "peer-\(UUID().uuidString).json": Data("{\"name\":".utf8),
            "peer-nonsense.json": valid,
            "peer-\(lower.uuidString.lowercased()).json": try encoded(peer(lower, name: "lower")),
            "peer-\(b.uuidString).json": valid,
            "broken.json": Data("not json".utf8),
            "peer-\(UUID().uuidString).json.bak.json": valid,
            "zero.json": try encoded(zero),
        ]
        for (name, data) in files { try data.write(to: store.agentsURL.appendingPathComponent(name)) }
        try Data("ignored".utf8).write(to: store.agentsURL.appendingPathComponent("notes.txt"))
        let scan = try #require(store.scanPeers(prune: true, probe: probe([100: running(7)])))
        #expect(scan.records.isEmpty && scan.skipped == files.count)
        #expect(names(store.agentsURL) == (files.keys + ["notes.txt"]).sorted(), "what cannot be read is never deleted")
        // The file of one launch goes only with the id of that launch inside.
        #expect(!store.removePeer(b) && names(store.agentsURL).contains("peer-\(b.uuidString).json"))
    }

    @Test func removingAPeerTakesOnlyItsOwnFile() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let a = UUID(), b = UUID()
        #expect(store.writePeer(peer(a, name: "same")) && store.writePeer(peer(b, name: "same", pid: 101)))
        #expect(store.removePeer(a))
        #expect(!store.removePeer(a), "it is gone already")
        #expect(names(store.agentsURL) == ["peer-\(b.uuidString).json"])
        #expect(!store.removePeer(UUID()))
    }

    @Test func sessionsWithOneNameOrOneFileNameAreSeparatePeers() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let table = probe([100: running(7), 101: running(8), 102: running(9), 103: running(10)])
        #expect(store.writePeer(peer(name: "claude-code", pid: 100, token: "7", connected: 1)))
        #expect(store.writePeer(peer(name: "claude-code", pid: 101, token: "8", connected: 2)))
        // Both names are `a_b` as a file name of an older build.
        #expect(ActivityStore.sanitize("a/b") == ActivityStore.sanitize("a_b"))
        #expect(store.writePeer(peer(name: "a/b", pid: 102, token: "9", connected: 3)))
        #expect(store.writePeer(peer(name: "a_b", pid: 103, token: "10", connected: 4)))
        let scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(scan.records.map(\.presence.name) == ["claude-code", "claude-code", "a/b", "a_b"])
        #expect(scan.records.allSatisfy { $0.proof == .verified } && scan.skipped == 0)
        #expect(Set(scan.records.compactMap(\.presence.peerID)).count == 4)

        // The same with the live process table: two sessions of this process.
        let live = ActivityStore(directory: TestTemp.dir())
        let one = try ownPeer(name: "codex"), two = try ownPeer(name: "codex")
        #expect(live.writePeer(one) && live.writePeer(two))
        #expect(live.connectedAgents().map(\.name) == ["codex", "codex"])
        #expect(live.uniqueAgentName("codex", pid: getpid()) == "codex", "one process can hold one name twice")
        #expect(live.uniqueAgentName("codex", pid: getpid() + 1) == "codex-2")
    }

    @Test func onlyAProcessThatIsProvenToHaveEndedIsPruned() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let reused = UUID(), zombie = UUID(), otherBoot = UUID(), otherUser = UUID(), gone = UUID()
        let alive = UUID(), denied = UUID(), unreadable = UUID(), noBoot = UUID()
        let records = [
            peer(reused, name: "reused", pid: 100, token: "7"), peer(zombie, name: "zombie", pid: 101), peer(otherBoot, name: "boot", pid: 102, boot: "before"),
            peer(otherUser, name: "user", pid: 103), peer(gone, name: "gone", pid: 104),
            peer(alive, name: "alive", pid: 105, connected: 1), peer(denied, name: "denied", pid: 106, connected: 2),
            peer(unreadable, name: "unreadable", pid: 107, connected: 3), peer(noBoot, name: "no-boot", pid: 108, boot: nil, connected: 4),
        ]
        for record in records { #expect(store.writePeer(record)) }
        let table = probe([100: running(8), 101: .zombie, 102: running(7), 103: .running(start: 7, uid: geteuid() &+ 1),
                           105: running(7), 106: .denied, 107: .running(start: nil, uid: geteuid()), 108: running(7)])

        // A reader that may not change the folder leaves every file.
        let readOnly = try #require(store.scanPeers(prune: false, probe: table))
        #expect(readOnly.records.map(\.presence.name) == ["alive", "denied", "unreadable", "no-boot"])
        #expect(readOnly.records.map(\.proof) == [.verified, .unverified, .unverified, .unverified])
        #expect(names(store.agentsURL).count == records.count)

        let pruned = try #require(store.scanPeers(prune: true, probe: table))
        #expect(pruned.records == readOnly.records)
        #expect(Set(names(store.agentsURL)) == Set([alive, denied, unreadable, noBoot].map { "peer-\($0.uuidString).json" }),
                "a refused read is not an ended process")
        #expect(pruned.records[0].presence.proof(table) == .verified && records[0].proof(table) == .dead)
    }

    @Test func aRecordThatChangedSinceItWasReadIsNotPruned() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let id = UUID()
        #expect(store.writePeer(peer(id, name: "restarted", pid: 100, token: "7")))
        // The first look finds the process gone. Before the second one the launch wrote a record of a live process.
        let looks = Registry()
        let racing = ProcessProbe(bootID: "boot", uid: geteuid(), observe: { [store] pid in
            guard pid == 100 else { return running(9) }
            if looks.writes.wrappingAdd(1, ordering: .sequentiallyConsistent).newValue == 1 {
                store.writePeer(peer(id, name: "restarted", pid: 200, token: "9"))
            }
            return .gone
        })
        let scan = try #require(store.scanPeers(prune: true, probe: racing))
        #expect(scan.records.isEmpty)
        #expect(names(store.agentsURL) == ["peer-\(id.uuidString).json"], "the file names another process now")
        #expect(store.scanPeers(prune: false, probe: racing)?.records.map(\.presence.pid) == [200])
    }

    @Test func aRealZombieIsNotAlive() async throws {
        var pid: pid_t = 0
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { for argument in arguments { free(argument) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]
        try #require(posix_spawn(&pid, "/bin/sleep", nil, nil, arguments, environment) == 0 && pid > 0)
        let child = pid
        var reaped = false
        defer {
            // Only while the pid is still this child's.
            if !reaped {
                _ = kill(child, SIGKILL)
                var status: Int32 = 0
                _ = waitpid(child, &status, 0)
            }
        }
        guard case .running(let start?, let uid) = Proc.observe(child) else {
            Issue.record("a child that runs: \(Proc.observe(child))")
            return
        }
        #expect(uid == geteuid())
        let store = ActivityStore(directory: TestTemp.dir())
        let id = UUID()
        #expect(store.writePeer(peer(id, name: "ended", pid: child, token: String(start), boot: Alerts.bootID())))
        #expect(store.connectedAgents(pruneStale: false).map(\.name) == ["ended"])

        _ = kill(child, SIGKILL)
        // Nobody reaped it yet: the pid still answers a signal check.
        try #require(await eventually(10) { Proc.observe(child) == .zombie }, "\(Proc.observe(child))")
        #expect(kill(child, 0) == 0 && ActivityStore.isAlive(child))
        #expect(store.connectedAgents(pruneStale: false).isEmpty)
        #expect(names(store.agentsURL) == ["peer-\(id.uuidString).json"], "a reader that only reads leaves the record")
        #expect(store.connectedAgents().isEmpty)
        #expect(names(store.agentsURL).isEmpty, "a kill without a clean end leaves a record that the next reader removes")

        var status: Int32 = 0
        reaped = waitpid(child, &status, 0) == child
        #expect(reaped && Proc.observe(child) == .gone)
        #expect(Proc.observe(0) == .gone && Proc.observe(-5) == .gone)
        // launchd runs as another user. It is neither gone nor ours.
        let system = Proc.observe(1)
        #expect(system != .gone && system != .zombie)
        #expect(ProcessProbe.live.proof(pid: 1, token: "1", bootID: Alerts.bootID(), legacy: false) != .verified)
    }

    @Test func aPeerFileShadowsTheOldRecordOfTheSameSession() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let at = Date(timeIntervalSince1970: 500)
        store.updatePresence(Presence(name: "codex", pid: 100, client: "codex", connectedAt: at, lastSeen: at, startToken: "7"))
        store.updatePresence(Presence(name: "other", pid: 100, client: nil, connectedAt: at.addingTimeInterval(1), lastSeen: at, startToken: "7"))
        store.updatePresence(Presence(name: "no-token", pid: 100, client: nil, connectedAt: at.addingTimeInterval(2), lastSeen: at))
        let id = UUID()
        #expect(store.writePeer(peer(id, name: "codex", pid: 100, token: "7", connected: 600)))
        let scan = try #require(store.scanPeers(prune: true, probe: probe([100: running(7)])))
        #expect(scan.records.map(\.presence.name) == ["other", "no-token", "codex"])
        #expect(scan.records.map(\.proof) == [.legacy, .legacy, .verified])
        #expect(scan.records.last?.presence.peerID == id.uuidString, "the new record wins")
        #expect(names(store.agentsURL).count == 4, "the reader removes neither")
        #expect(scan.records[0].presence.isLegacy && !scan.records[2].presence.isLegacy)
        // The old record with another Start Token is a reused pid.
        store.updatePresence(Presence(name: "reused", pid: 100, client: nil, connectedAt: at, lastSeen: at, startToken: "6"))
        #expect(store.scanPeers(prune: true, probe: probe([100: running(7)]))?.records.count == 3)
        #expect(!names(store.agentsURL).contains("reused.json"))
    }

    @Test func aParentCountsOnlyWhileItLivesWithItsStartToken() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        var kept = peer(name: "kept", pid: 100, connected: 1), reused = peer(name: "reused", pid: 101, connected: 2), ended = peer(name: "ended", pid: 102, connected: 3)
        (kept.agentPid, kept.agentStartToken) = (50, "5")
        (reused.agentPid, reused.agentStartToken) = (51, "5")
        (ended.agentPid, ended.agentStartToken) = (52, "5")
        for record in [kept, reused, ended] { #expect(store.writePeer(record)) }
        let scan = try #require(store.scanPeers(prune: false, probe: probe([100: running(7), 101: running(7), 102: running(7), 50: running(5), 51: running(6)])))
        #expect(scan.records.map(\.parent) == [ProcessKey(pid: 50, startToken: "5"), nil, nil])
    }

    @Test func aReadThatFailsIsNotAnEmptyRegistry() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        #expect(store.scanPeers(prune: true) == ActivityStore.Scan(), "no folder yet: nobody connected")
        #expect(!FileManager.default.fileExists(atPath: store.agentsURL.path), "a read creates nothing")

        try Data("a file".utf8).write(to: store.agentsURL)
        #expect(store.scanPeers(prune: true) == nil)
        #expect(store.connectedAgents().isEmpty)
        try FileManager.default.removeItem(at: store.agentsURL)

        let own = try ownPeer(name: "codex")
        #expect(store.writePeer(own))
        #expect(store.connectedAgents().count == 1)
        guard geteuid() != 0 else { return }
        #expect(chmod(store.agentsURL.path, 0) == 0)
        defer { _ = chmod(store.agentsURL.path, 0o700) }
        #expect(store.scanPeers(prune: true) == nil, "a folder that cannot be read says nothing about the peers")
    }

    @Test func aTemporaryFileGoesAfterItsWriterEnded() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true)
        let old = Date().addingTimeInterval(-2 * ActivityStore.abandonedAfter)
        let abandoned = ".peer-a.json.4242.ab12.tmp", recent = ".peer-b.json.4242.cd34.tmp", busy = ".peer-c.json.4243.ef56.tmp", foreign = ".DS_Store"
        for name in [abandoned, recent, busy, foreign] {
            let url = store.agentsURL.appendingPathComponent(name)
            try Data("{".utf8).write(to: url)
            if name != recent { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }
        }
        let table = probe([4243: running(1)])
        #expect(store.scanPeers(prune: false, probe: table) == ActivityStore.Scan())
        #expect(names(store.agentsURL).count == 4)
        #expect(store.scanPeers(prune: true, probe: table) == ActivityStore.Scan())
        #expect(names(store.agentsURL) == [foreign, recent, busy].sorted())
    }

    @Test func filesBeyondTheLimitAreCountedNotRead() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true)
        let data = try encoded(Presence(name: "old", pid: 100, client: nil, connectedAt: Date(timeIntervalSince1970: 1), lastSeen: Date(timeIntervalSince1970: 1)))
        for i in 0..<(ActivityStore.maxPresenceFiles + 9) { try data.write(to: store.agentsURL.appendingPathComponent("old-\(i).json")) }
        let scan = try #require(store.scanPeers(prune: false, probe: probe([100: running(7)])))
        #expect(scan.omitted == 9 && scan.records.count == ActivityStore.maxPresenceFiles)
    }

    @Test func aNameWithTheReservedPrefixGetsAnotherFile() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        store.updatePresence(Presence(name: "peer-review", pid: getpid(), client: nil, connectedAt: Date(), lastSeen: Date()))
        #expect(names(store.agentsURL) == ["_peer-review.json"])
        #expect(try filePermissions(store.agentsURL.appendingPathComponent("_peer-review.json")) == 0o600)
        #expect(store.connectedAgents().map(\.name) == ["peer-review"])
        store.removePresence(name: "peer-review", pid: getpid() + 1)
        #expect(names(store.agentsURL).count == 1)
        store.removePresence(name: "peer-review", pid: getpid())
        #expect(names(store.agentsURL).isEmpty)
        #expect(ActivityStore.peerID(fileName: "peer-review.json") == nil)
        let id = UUID()
        #expect(ActivityStore.peerID(fileName: ActivityStore.peerFileName(id)) == id)
        #expect(ActivityStore.peerID(fileName: "peer-\(id.uuidString.lowercased()).json") == nil)
    }

    @Test func oldRecordsDecodeAsBeforeAndNewFieldsAreLenient() throws {
        let decoder = JSONLinesFile.decoder
        let old = try decoder.decode(Presence.self, from: Data(#"{"name":"claude-code","pid":41,"connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z","startToken":"99"}"#.utf8))
        #expect(old.isLegacy && old.peerID == nil && old.phase == nil && old.impulses == nil && old.startToken == "99")
        #expect(throws: DecodingError.self) { try decoder.decode(Presence.self, from: Data(#"{"name":"x","connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z"}"#.utf8)) }

        let id = UUID()
        let impulses = (1...12).map { #"{"peerID":"\#(id.uuidString)","sequence":\#($0),"uptimeNS":5,"exchange":"\#($0 == 2 ? "inbound:telepathy" : "inbound:ping")","count":1}"# }
        let later = #"{"name":"x","pid":41,"connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z","schema":3,"peerID":"\#(id.uuidString)","#
            + #""bootID":"boot","phase":"entangled","evidence":7,"pathMatch":"sideways","managed":"yes","lastSeenAt":"soon","futureField":{"a":1},"#
            + #""impulses":[\#(impulses.joined(separator: ","))]}"#
        let read = try decoder.decode(Presence.self, from: Data(later.utf8))
        #expect(!read.isLegacy && read.schema == 3 && read.peerID == id.uuidString && read.bootID == "boot")
        #expect(read.phase == nil && read.evidence == nil && read.managed == nil && read.lastSeenAt == nil)
        #expect(read.pathMatch == .unknown, "a tag of a later version")
        #expect(read.impulses?.count == ImpulseBuffer.capacity && read.impulses?.contains { $0.sequence == 2 } == false)

        // What changes with every exchange is not part of the comparison.
        var a = peer(id, name: "same"), b = a
        b.lastSeenAt = Date(); b.readyAt = Date(); b.initializeAt = Date(); b.lastToolCallAt = Date(); b.reverseReplyAt = Date()
        b.impulses = [CollaborationImpulse(peerID: id, sequence: 1, uptimeNS: 1, exchange: .handshake)]
        #expect(a == b && a.hashValue == b.hashValue)
        b.phase = .observedWithoutReady
        #expect(a != b)
        a.phase = .observedWithoutReady
        a.evidence = .degraded(.outputFailed)
        #expect(a != b)
        let round = try decoder.decode(Presence.self, from: encoded(a))
        #expect(round == a && round.evidence == .degraded(.outputFailed))
    }

    @Test func aLaunchIsThisProcess() throws {
        let launch = LaunchIdentity.capture(environment: ["CYDECK_MANAGED": "1"])
        #expect(launch.pid == getpid() && launch.managed && launch.bootID == Alerts.bootID() && !launch.bootID.isEmpty)
        #expect(launch.startToken == Proc.usage(getpid()).map { String($0.start) } && launch.startToken != nil)
        #expect(launch.version == CydeckVersion.current)
        let path = try #require(launch.executablePath)
        var st = stat()
        #expect(stat(path, &st) == 0 && launch.inode == UInt64(st.st_ino) && launch.device == UInt64(truncatingIfNeeded: st.st_dev))
        #expect(launch.buildID.flatMap(UUID.init(uuidString:)) != nil, "the build id of the image in memory")
        let other = LaunchIdentity.capture(environment: ["CYDECK_MANAGED": "true"])
        #expect(!other.managed && other.peerID != launch.peerID, "every launch has its own id")
    }
}

// MARK: - The record of one session

/// Stands in for the sleep before a planned write: it holds every caller until the test opens it.
private actor PauseGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var deadlines: [UInt64] = []

    func wait(until deadline: UInt64) async {
        deadlines.append(deadline)
        await withCheckedContinuation { waiters.append($0) }
    }

    var waiting: Int { waiters.count }

    func open() {
        let all = waiters
        waiters = []
        for waiter in all { waiter.resume() }
    }
}

/// What a session wrote and removed.
private final class Registry: Sendable {
    let writes = Atomic<Int>(0)
    let removals = Atomic<Int>(0)
    let refuses = Atomic<Bool>(false)
    let log = Inbox<Presence>()

    var written: Int { writes.load(ordering: .sequentiallyConsistent) }
    var removed: Int { removals.load(ordering: .sequentiallyConsistent) }
}

private let launch = LaunchIdentity(bootID: "boot", pid: 100, startToken: "7", version: "9.9.9", buildID: "BUILD", managed: true)

private func makeSession(_ registry: Registry, _ gate: PauseGate, uptime: UInt64 = 5_000) -> PeerSession {
    PeerSession(store: ActivityStore(directory: TestTemp.dir(create: false)), launch: launch, connectedAt: Date(timeIntervalSince1970: 1000),
                interval: 1_000, uptime: { uptime }, pause: { await gate.wait(until: $0) },
                write: { [registry] record in
                    registry.writes.wrappingAdd(1, ordering: .sequentiallyConsistent)
                    registry.log.add(record)
                    return !registry.refuses.load(ordering: .sequentiallyConsistent)
                },
                remove: { [registry] in registry.removals.wrappingAdd(1, ordering: .sequentiallyConsistent) })
}

private func handshake(requested: String = "2025-06-18", negotiated: String = "2025-06-18") -> PeerSession.Handshake {
    .init(name: "agent", client: "client", clientVersion: "1.0", requestedProtocol: requested, protocolVersion: negotiated, supportsRoots: true,
          rootsListChanged: false, parent: (pid: 50, token: "5", name: "launcher"), pathMatch: .different, at: Date(timeIntervalSince1970: 2000))
}

struct PeerSessionTests {
    @Test func theHandshakeIsWrittenAtOnce() async throws {
        let registry = Registry(), gate = PauseGate()
        let session = makeSession(registry, gate)
        #expect(await session.current == nil && registry.written == 0, "nothing exists before initialize")
        #expect(await session.begin(handshake()))
        #expect(registry.written == 1)
        let first = try #require(await session.current)
        #expect(first.phase == .checking && first.evidence == .unknown && first.readyAt == nil)
        #expect(first.peerID == launch.peerID.uuidString && first.bootID == "boot" && first.pid == 100 && first.startToken == "7")
        #expect(first.schema == 2 && first.serverVersion == "9.9.9" && first.serverBuildID == "BUILD" && first.managed == true)
        #expect(first.client == "client" && first.clientVersion == "1.0" && first.protocolVersion == "2025-06-18" && first.supportsRoots == true)
        #expect(first.agentPid == 50 && first.agentStartToken == "5" && first.agentName == "launcher")
        #expect(first.pathMatch == .different && first.buildMatch == .unknown && first.reverseReplyAt == nil)
        #expect(first.initializeAt == Date(timeIntervalSince1970: 2000) && first.lastSeen == Date(timeIntervalSince1970: 2000))

        #expect(await !session.begin(handshake(requested: "2024-11-05", negotiated: "2024-11-05")), "a second initialize changes nothing")
        #expect(await session.current == first && registry.written == 1)

        #expect(await session.ready(at: Date(timeIntervalSince1970: 2001)))
        #expect(registry.written == 2)
        #expect(await !session.ready(at: Date(timeIntervalSince1970: 2005)), "a second confirmation changes nothing")
        let ready = try #require(await session.current)
        #expect(ready.phase == .connected && ready.readyAt == Date(timeIntervalSince1970: 2001) && registry.written == 2)
        #expect(ready.impulses?.map(\.exchange) == [.handshake] && ready.impulses?.first?.count == 1)
        #expect(await session.link == PeerSession.Link(phase: .connected, protocolVersion: "2025-06-18", managed: true, registry: .written))
        #expect(await gate.deadlines.isEmpty, "the handshake waits for no timer")
        #expect(await registry.log.all().map(\.phase) == [.checking, .connected])
    }

    @Test func aBurstIsOneLaterWriteAndAQuietPeerIsNone() async throws {
        let registry = Registry(), gate = PauseGate()
        let session = makeSession(registry, gate)
        await session.begin(handshake())
        await session.ready(at: Date(timeIntervalSince1970: 2001))
        try await Task.sleep(for: .milliseconds(50))
        #expect(registry.written == 2)
        #expect(await gate.deadlines.isEmpty, "a quiet peer plans no write")

        let seen = Date(timeIntervalSince1970: 3000)
        for _ in 0..<200 {
            await session.observe(.inboundRequest(.tool), at: seen)
            await session.toolCall(at: seen)
            await session.observe(.outboundTelemetry(.tool), at: seen)
        }
        await session.observe(nil, at: seen.addingTimeInterval(1))
        #expect(registry.written == 2, "no exchange writes by itself")
        try #require(await eventually(10) { await gate.waiting == 1 })
        #expect(await gate.deadlines == [6_000], "one planned write, one interval after the last one")

        await gate.open()
        try #require(await eventually(10) { registry.written == 3 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(registry.written == 3)
        #expect(await gate.deadlines.count == 1, "nothing follows the trailing write")
        #expect(await gate.waiting == 0)

        // The next exchange plans the next write.
        await session.observe(.inboundRequest(.ping), at: seen)
        try #require(await eventually(10) { await gate.waiting == 1 })
        await gate.open()
        try #require(await eventually(10) { registry.written == 4 })

        let writes = await registry.log.all()
        let burst = try #require(writes[2].impulses)
        #expect(burst.first { $0.exchange == .inboundRequest(.tool) }?.count == 200)
        #expect(burst.first { $0.exchange == .outboundTelemetry(.tool) }?.count == 200)
        #expect(burst.count == 3, "the handshake and one slot per direction")
        #expect(writes[2].lastSeenAt == seen.addingTimeInterval(1) && writes[2].lastToolCallAt == seen && writes[2].lastSeen == seen)
        #expect(writes[3].impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 1)
        #expect(writes[3].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence == writes[2].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence,
                "an exchange that was written keeps its sequence, so a reader counts it once")
    }

    @Test func aWaitDeadlineAndAFaultAreWrittenAtOnce() async throws {
        let registry = Registry(), gate = PauseGate()
        let session = makeSession(registry, gate)
        await session.begin(handshake(requested: "1999-01-01"))
        #expect(await session.current?.evidence == .degraded(.protocolMismatch))
        #expect(await session.current?.requestedProtocol == "1999-01-01")
        let deadline = Date(timeIntervalSince1970: 4000)
        await session.waits(until: deadline, seenAt: Date(timeIntervalSince1970: 3949))
        #expect(registry.written == 2)
        #expect(await session.current?.waitUntil == deadline)
        #expect(await session.current?.phase == .observedWithoutReady, "a wait without a confirmed handshake")
        await session.ready(at: Date())
        #expect(await session.current?.evidence == .unknown, "the client accepted the other version")
        #expect(await session.current?.phase == .connected && registry.written == 3)
        await session.fault(.outputFailed)
        await session.fault(.outputFailed)
        #expect(registry.written == 4)
        #expect(await session.current?.evidence == .degraded(.outputFailed))
        await session.waits(until: nil, seenAt: nil)
        #expect(registry.written == 5)
        #expect(await session.current?.waitUntil == Date(timeIntervalSince1970: 0))
        #expect(await gate.deadlines.isEmpty)
        let writes = await registry.log.all()
        #expect(writes[0].impulses?.map(\.exchange) == [.degradedFault(.protocolMismatch)])
        #expect(writes[3].impulses?.contains { $0.exchange == .degradedFault(.outputFailed) } == true)
    }

    @Test func aPingBeforeTheConfirmationMarksAnOlderClient() async throws {
        let registry = Registry(), gate = PauseGate()
        let session = makeSession(registry, gate)
        await session.observe(.inboundRequest(.ping), at: Date(), withoutReady: true)
        await session.toolCall(at: Date())
        await session.servedWithoutReady()
        #expect(await session.current == nil && registry.written == 0, "nothing before initialize")
        await session.begin(handshake())
        await session.observe(.inboundRequest(.ping), at: Date(timeIntervalSince1970: 2500), withoutReady: true)
        #expect(await session.current?.phase == .observedWithoutReady)
        #expect(await session.current?.lastSeenAt == Date(timeIntervalSince1970: 2500))
        #expect(await session.current?.lastSeen == Date(timeIntervalSince1970: 2000), "the old field follows tool calls only")
        try #require(await eventually(10) { await gate.waiting == 1 })
        #expect(await gate.deadlines == [5_000], "a change of phase does not wait for the interval")
        await session.matched(path: .same, build: .different)
        await session.matched(path: .same, build: .different)
        let matched = await session.current
        #expect(matched?.pathMatch == .same && matched?.buildMatch == .different)
    }

    @Test func nothingIsWrittenAfterTheEnd() async throws {
        let registry = Registry(), gate = PauseGate()
        let session = makeSession(registry, gate)
        await session.begin(handshake())
        await session.ready(at: Date())
        for _ in 0..<3 { await session.observe(.inboundRequest(.tool), at: Date()) }
        try #require(await eventually(10) { await gate.waiting == 1 })
        await session.close()
        #expect(registry.removed == 1 && registry.written == 2)
        await gate.open()
        await session.observe(.inboundRequest(.tool), at: Date())
        await session.toolCall(at: Date())
        await session.waits(until: nil, seenAt: nil)
        await session.waits(until: Date(), seenAt: Date())
        await session.fault(.outputFailed)
        await session.matched(path: .same, build: .same)
        #expect(await !session.ready(at: Date()))
        #expect(await !session.begin(handshake()))
        await session.close()
        try await Task.sleep(for: .milliseconds(100))
        #expect(registry.written == 2 && registry.removed == 1, "the planned write was dropped and no later call writes")
        #expect(await gate.deadlines.count == 1)
    }

    @Test func aRegistryThatCannotBeWrittenIsAFaultAndNoRetryLoop() async throws {
        let registry = Registry(), gate = PauseGate()
        registry.refuses.store(true, ordering: .sequentiallyConsistent)
        let session = makeSession(registry, gate)
        #expect(await session.begin(handshake()), "the server works without its record")
        #expect(registry.written == 1)
        #expect(await session.link.registry == .unavailable)
        #expect(await session.current?.evidence == .degraded(.registryUnavailable))
        try await Task.sleep(for: .milliseconds(100))
        #expect(registry.written == 1)
        #expect(await gate.deadlines.isEmpty, "no timer retries a registry that failed")

        registry.refuses.store(false, ordering: .sequentiallyConsistent)
        await session.ready(at: Date())
        #expect(registry.written == 2)
        #expect(await session.link.registry == .written)
        #expect(await session.current?.evidence == .unknown)
        try #require(await eventually(10) { await gate.waiting == 1 })
        await gate.open()
        try #require(await eventually(10) { registry.written == 3 })
        let writes = await registry.log.all()
        #expect(writes[1].evidence == .degraded(.registryUnavailable), "the first write that works carries the fault")
        #expect(writes[1].impulses?.contains { $0.exchange == .degradedFault(.registryUnavailable) } == true)
        #expect(writes[2].evidence == .unknown && writes[2].phase == .connected)
    }

    @Test func aLateCleanupNeverBringsBackAClosedPeer() async throws {
        let store = ActivityStore(directory: TestTemp.dir())
        let own = LaunchIdentity.capture()
        let session = PeerSession(store: store, launch: own)
        await session.begin(handshake())
        let file = "peer-\(own.peerID.uuidString).json"
        #expect(names(store.agentsURL) == [file])
        #expect(store.connectedAgents().map(\.peerID) == [own.peerID.uuidString])
        #expect(try filePermissions(store.agentsURL.appendingPathComponent(file)) == 0o600)
        await session.waits(until: Date().addingTimeInterval(50), seenAt: Date())
        await session.close()
        #expect(names(store.agentsURL).isEmpty)
        // The cleanup of a wait that ends after the session.
        await session.waits(until: nil, seenAt: nil)
        await session.toolCall(at: Date())
        await session.observe(.outboundTelemetry(.tool), at: Date())
        try await Task.sleep(for: .milliseconds(1200))
        #expect(names(store.agentsURL).isEmpty)
    }
}
