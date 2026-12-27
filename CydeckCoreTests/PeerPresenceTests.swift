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

/// A record as a build before peer files wrote it.
private func old(_ name: String, pid: Int32 = 100, token: String? = "7", connected: TimeInterval = 500) -> Presence {
    let at = Date(timeIntervalSince1970: connected)
    return Presence(name: name, pid: pid, client: nil, connectedAt: at, lastSeen: at, startToken: token)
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

/// The registry folder as a writer makes it: for this user only.
@discardableResult
private func makeAgents(_ store: ActivityStore) throws -> URL {
    try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return store.agentsURL
}

private func isLink(_ url: URL) -> Bool {
    var st = stat()
    return lstat(url.path, &st) == 0 && st.st_mode & S_IFMT == S_IFLNK
}

/// Counts calls from any task.
private final class Counter: Sendable {
    private let count = Atomic<Int>(0)
    var value: Int { count.load(ordering: .sequentiallyConsistent) }
    @discardableResult func add() -> Int { count.wrappingAdd(1, ordering: .sequentiallyConsistent).newValue }
}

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

    /// Scan, write, remove and prune all go through the same folder check: none of them reaches what a link points to.
    @Test func aRegistryBehindASymbolicLinkIsNeitherReadNorWrittenNorPruned() throws {
        let home = TestTemp.dir(), elsewhere = TestTemp.dir(), store = ActivityStore(directory: home)
        #expect(chmod(elsewhere.path, 0o700) == 0)
        // What a reader that followed the link would list, remove and prune.
        let ended = UUID(), live = UUID()
        try encoded(peer(ended, name: "ended", pid: 104)).write(to: elsewhere.appendingPathComponent(ActivityStore.peerFileName(ended)))
        try encoded(peer(live, name: "live", pid: 100)).write(to: elsewhere.appendingPathComponent(ActivityStore.peerFileName(live)))
        try encoded(old("old", pid: 100)).write(to: elsewhere.appendingPathComponent("old.json"))
        let abandoned = elsewhere.appendingPathComponent(".peer-\(UUID().uuidString).json.4242.ab12.tmp")
        try Data("{".utf8).write(to: abandoned)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * ActivityStore.abandonedAfter)], ofItemAtPath: abandoned.path)
        let before = names(elsewhere)
        try FileManager.default.createSymbolicLink(at: store.agentsURL, withDestinationURL: elsewhere)
        let table = probe([100: running(7)])

        #expect(PrivateDirectory.open(store.agentsURL).error == ELOOP)
        #expect(PrivateDirectory.open(store.agentsURL, create: true, repair: true).error == ELOOP)
        #expect(store.scanPeers(prune: false, probe: table) == nil, "a linked folder says nothing")
        #expect(store.scanPeers(prune: true, probe: table) == nil)
        #expect(store.connectedAgents().isEmpty && store.connectedAgents(pruneStale: false).isEmpty)
        #expect(!store.writePeer(peer(name: "claude-code")))
        store.updatePresence(Presence(name: "new", pid: getpid(), client: nil, connectedAt: Date(), lastSeen: Date()))
        #expect(!store.removePeer(live) && !store.removePeer(ended))
        store.removePresence(name: "old", pid: 100)
        #expect(PrivateFile.replace(Data("x".utf8), at: store.agentsURL.appendingPathComponent("a.json")) == ELOOP)
        #expect(names(elsewhere) == before, "nothing behind the link was written, removed or pruned")
        #expect(isLink(store.agentsURL))
    }

    /// A link in the place of a record is refused by every operation, and stays what it is.
    @Test func aRecordBehindASymbolicLinkIsRefusedByEveryOperation() throws {
        let home = TestTemp.dir(), elsewhere = TestTemp.dir(), store = ActivityStore(directory: home)
        let id = UUID(), record = peer(id, name: "claude-code")
        let outside = elsewhere.appendingPathComponent("outside.json"), outsideOld = elsewhere.appendingPathComponent("old.json")
        try encoded(record).write(to: outside)
        try encoded(old("linked", pid: 100)).write(to: outsideOld)
        try makeAgents(store)
        let file = store.agentsURL.appendingPathComponent("peer-\(id.uuidString).json")
        let oldFile = store.agentsURL.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: oldFile, withDestinationURL: outsideOld)
        let before = try Data(contentsOf: outside), beforeOld = try Data(contentsOf: outsideOld)
        let folder = try #require(PrivateDirectory.open(store.agentsURL).directory)

        #expect(PrivateFile.read(file).error == ELOOP && PrivateFile.read(file).data == nil)
        #expect(folder.read(file.lastPathComponent).error == ELOOP && folder.read(file.lastPathComponent).data == nil)
        let scan = try #require(store.scanPeers(prune: true, probe: probe([100: running(7)])))
        #expect(scan.records.isEmpty && scan.skipped == 2 && scan.endedPeerIDs.isEmpty, "a link is no record")
        // The link under the name of a peer file stands where the record of that peer would be: that peer is not
        // known to have left. The link under an old name is nobody's.
        #expect(scan.unreadableCount == 1 && !scan.complete)
        #expect(!store.removePeer(id))
        store.removePresence(name: "linked", pid: 100)

        // A write refuses the link. It neither follows it nor puts a file in its place.
        var next = record
        next.phase = .checking
        let nextData = try encoded(next)
        #expect(!store.writePeer(next))
        #expect(folder.replace(nextData, name: file.lastPathComponent) == ELOOP)
        store.updatePresence(old("linked", pid: 100, connected: 900))
        #expect(isLink(file) && isLink(oldFile))
        #expect(try Data(contentsOf: outside) == before)
        #expect(try Data(contentsOf: outsideOld) == beforeOld)
        #expect(names(store.agentsURL) == [oldFile.lastPathComponent, file.lastPathComponent].sorted(), "no temporary file stays either")

        // A name is one path component: nothing reaches out of the folder.
        #expect(folder.read("../outside.json").error == EINVAL && folder.replace(Data("x".utf8), name: "a/b") == EINVAL)
        #expect(!folder.remove("..") && !PrivateDirectory.valid(".") && !PrivateDirectory.valid("") && PrivateDirectory.valid("a.json"))
    }

    /// A writer makes the folder private. A reader changes nothing and believes only a private folder.
    @Test func aFolderThatOthersCanUseIsMadePrivateByAWriterAndRefusedByAReader() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try FileManager.default.createDirectory(at: store.agentsURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let id = UUID()
        try encoded(peer(id, name: "claude-code")).write(to: store.agentsURL.appendingPathComponent(ActivityStore.peerFileName(id)))
        let table = probe([100: running(7)])
        #expect(PrivateDirectory.open(store.agentsURL).error == EFTYPE)
        #expect(store.scanPeers(prune: false, probe: table) == nil)
        #expect(store.connectedAgents(pruneStale: false).isEmpty)
        #expect(try filePermissions(store.agentsURL) == 0o755, "a reader changes nothing")

        #expect(store.scanPeers(prune: true, probe: table)?.records.count == 1)
        #expect(try filePermissions(store.agentsURL) == 0o700)
        #expect(store.scanPeers(prune: false, probe: table)?.records.count == 1)

        #expect(chmod(store.agentsURL.path, 0o777) == 0)
        #expect(store.writePeer(peer(name: "codex", pid: 100)))
        #expect(try filePermissions(store.agentsURL) == 0o700)
        // A file in the place of the folder is no registry.
        let plain = ActivityStore(directory: TestTemp.dir())
        try Data("a file".utf8).write(to: plain.agentsURL)
        #expect(PrivateDirectory.open(plain.agentsURL).error == ENOTDIR && !plain.writePeer(peer(name: "x")))
    }

    @Test func damagedAndMisnamedFilesAreSkippedAndKept() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try makeAgents(store)
        let a = UUID(), b = UUID(), lower = UUID(), later = UUID(), bare = UUID()
        let valid = try encoded(peer(a, name: "claude-code"))
        var zero = peer(name: "zero")
        zero.pid = 0
        var future = peer(later, name: "later")
        future.schema = 3
        var noSchema = peer(bare, name: "bare")
        noSchema.schema = nil
        let files: [String: Data] = [
            "peer-\(UUID().uuidString).json": Data("{\"name\":".utf8),
            // A peer record under a name that is not its own, also one that an older build could have written.
            "peer-nonsense.json": valid,
            "claude-code.json": valid,
            "peer-\(lower.uuidString.lowercased()).json": try encoded(peer(lower, name: "lower")),
            "peer-\(b.uuidString).json": valid,
            "peer-\(later.uuidString).json": try encoded(future),
            "peer-\(bare.uuidString).json": try encoded(noSchema),
            "broken.json": Data("not json".utf8),
            "peer-\(UUID().uuidString).json.bak.json": valid,
            "zero.json": try encoded(zero),
        ]
        for (name, data) in files { try data.write(to: store.agentsURL.appendingPathComponent(name)) }
        try Data("ignored".utf8).write(to: store.agentsURL.appendingPathComponent("notes.txt"))
        // No process of these records runs: a reader that believed one of them would prune it.
        let scan = try #require(store.scanPeers(prune: true, probe: probe()))
        #expect(scan.records.isEmpty && scan.skipped == files.count && scan.endedPeerIDs.isEmpty)
        // Four of them have the name of a peer file and hold no record of that peer: damaged, the record of another
        // peer, a later schema, no schema. Their peers are not known to have left, so the pass is not complete.
        #expect(scan.unreadableCount == 4 && !scan.complete && scan.omitted == 0)
        #expect(names(store.agentsURL) == (files.keys + ["notes.txt"]).sorted(), "what is no record of its name is never deleted")
        #expect(store.scanPeers(prune: true, probe: probe([100: running(7)]))?.records.isEmpty == true, "and never listed")
        // The file of one launch goes only with the id of that launch inside.
        #expect(!store.removePeer(b) && names(store.agentsURL).contains("peer-\(b.uuidString).json"))
        #expect(!store.removePeer(later) && !store.removePeer(bare))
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
        #expect(scan.records.allSatisfy { $0.proof == .verified && $0.fileName == nil } && scan.skipped == 0 && scan.complete)
        #expect(Set(scan.records.compactMap(\.presence.peerID)).count == 4)

        // The same with the live process table: two sessions of this process.
        let live = ActivityStore(directory: TestTemp.dir())
        let one = try ownPeer(name: "codex"), two = try ownPeer(name: "codex")
        #expect(live.writePeer(one) && live.writePeer(two))
        #expect(live.connectedAgents().map(\.name) == ["codex", "codex"])
        #expect(live.uniqueAgentName("codex", pid: getpid()) == "codex", "one process can hold one name twice")
        #expect(live.uniqueAgentName("codex", pid: getpid() + 1) == "codex-2")
    }

    @Test func onlyAPeerFileOfAProcessThatIsProvenToHaveEndedIsPruned() throws {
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
        // Records under old names of processes that ended in each of these ways.
        let ghosts = ["ghost", "ghost-reused", "ghost-zombie"]
        store.updatePresence(old("ghost", pid: 104))
        store.updatePresence(old("ghost-reused", pid: 100, token: "6"))
        store.updatePresence(old("ghost-zombie", pid: 101))
        let table = probe([100: running(8), 101: .zombie, 102: running(7), 103: .running(start: 7, uid: geteuid() &+ 1),
                           105: running(7), 106: .denied, 107: .running(start: nil, uid: geteuid()), 108: running(7)])

        // A reader that may not change the folder leaves every file.
        let readOnly = try #require(store.scanPeers(prune: false, probe: table))
        #expect(readOnly.records.map(\.presence.name) == ["alive", "denied", "unreadable", "no-boot"])
        #expect(readOnly.records.map(\.proof) == [.verified, .unverified, .unverified, .unverified])
        #expect(names(store.agentsURL).count == records.count + ghosts.count)

        let pruned = try #require(store.scanPeers(prune: true, probe: table))
        #expect(pruned.records == readOnly.records)
        #expect(Set(names(store.agentsURL)) == Set([alive, denied, unreadable, noBoot].map { "peer-\($0.uuidString).json" } + ghosts.map { $0 + ".json" }),
                "a refused read is not an ended process, and a name that another session can take is never deleted")
        #expect(pruned.records[0].presence.proof(table) == .verified && records[0].proof(table) == .dead)
        #expect(store.connectedAgents(pruneStale: true).isEmpty, "the live table knows none of these pids as theirs")
    }

    @Test func aRecordThatChangedSinceItWasReadIsNotPruned() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let id = UUID()
        #expect(store.writePeer(peer(id, name: "restarted", pid: 100, token: "7")))
        // The first look finds the process gone. Before the second one the launch wrote a record of a live process.
        let looks = Counter()
        let racing = ProcessProbe(bootID: "boot", uid: geteuid(), observe: { [store] pid in
            guard pid == 100 else { return running(9) }
            if looks.add() == 1 { store.writePeer(peer(id, name: "restarted", pid: 200, token: "9")) }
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
        // Nobody reaped it yet: the pid still answers a signal check, and the kernel reports the zombie status itself.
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

    /// `Proc.observe` with kernel answers that a test wrote: only an answer that proves an end says so.
    @Test func aKernelAnswerThatProvesNothingIsDenied() {
        /// `info` and `status` are the answers to the first and the second read of the process entry.
        func observe(info: [Int32], status: [Int32] = [SRUN, SRUN], usage: Int32 = 0, signal: Int32 = 0) -> Proc.Observation {
            var reads = info[...], states = status[...]
            return Proc.observe(42, info: { _, out in
                let code = reads.popFirst() ?? ESRCH
                out.pbi_status = UInt32(states.popFirst() ?? SRUN)
                out.pbi_uid = 501
                return code
            }, usage: { _, out in
                out.ri_proc_start_abstime = 77
                return usage
            }, signal: { _ in signal })
        }
        #expect(observe(info: [0]) == .running(start: 77, uid: 501))
        #expect(observe(info: [0], status: [SZOMB]) == .zombie, "the kernel named the status")
        #expect(observe(info: [ESRCH], signal: ESRCH) == .gone, "no entry and no pid")
        // No entry, but the pid takes a signal: an exit or a reuse in progress. Not a confirmed zombie.
        #expect(observe(info: [ESRCH], signal: 0) == .denied)
        #expect(observe(info: [ESRCH], signal: EPERM) == .denied)
        #expect(observe(info: [EPERM]) == .denied && observe(info: [EIO]) == .denied)
        // The Start Token was refused: never a running process without one.
        #expect(observe(info: [0], usage: EPERM) == .denied && observe(info: [0], usage: EINVAL) == .denied)
        // It ended between the two reads: the entry is read once more.
        #expect(observe(info: [0, ESRCH], usage: ESRCH, signal: ESRCH) == .gone)
        #expect(observe(info: [0, ESRCH], usage: ESRCH, signal: 0) == .denied)
        #expect(observe(info: [0, 0], usage: ESRCH) == .denied, "an entry that runs and has no usage is a change in progress")
        #expect(observe(info: [0, EPERM], usage: ESRCH) == .denied)
        #expect(observe(info: [0, 0], status: [SRUN, SZOMB], usage: ESRCH) == .zombie, "the second read named the status")

        // What a reader makes of it: a refusal keeps the record and proves no peer.
        func proof(_ observation: Proc.Observation, legacy: Bool, token: String? = "77") -> CollaborationReducer.Proof {
            ProcessProbe(bootID: "boot", uid: 501, observe: { _ in observation }).proof(pid: 42, token: token, bootID: legacy ? nil : "boot", legacy: legacy)
        }
        #expect(proof(.denied, legacy: false) == .unverified && proof(.denied, legacy: true) == .unverified)
        #expect(proof(.denied, legacy: true, token: nil) == .unverified, "a record without a Start Token is not proven by a refusal")
        #expect(proof(.zombie, legacy: false) == .dead && proof(.gone, legacy: true) == .dead)
        #expect(proof(.running(start: 77, uid: 501), legacy: false) == .verified && proof(.running(start: 77, uid: 502), legacy: false) == .dead)
    }

    /// Only a proven peer file stands in for an old record of its process. Two old records of one process stay two
    /// sessions, with the same ids in every reader.
    @Test func onlyAProvenPeerHidesAnOldRecordOfItsProcess() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        store.updatePresence(old("codex", connected: 500))
        store.updatePresence(old("other", connected: 501))
        store.updatePresence(old("no-token", token: nil, connected: 502))
        let table = probe([100: running(7)])

        // A peer record that proves nothing hides nothing: without a boot, without a Start Token.
        let unproven = UUID(), tokenless = UUID()
        #expect(store.writePeer(peer(unproven, name: "codex", boot: nil, connected: 600)))
        #expect(store.writePeer(peer(tokenless, name: "no-token", token: nil, connected: 601)))
        var scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(scan.records.map(\.presence.name) == ["codex", "other", "no-token", "codex", "no-token"])
        #expect(scan.records.map(\.proof) == [.legacy, .legacy, .legacy, .unverified, .unverified])
        #expect(scan.records.map(\.fileName) == ["codex.json", "other.json", "no-token.json", nil, nil])
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.fileName) == ["codex.json", "other.json", "no-token.json"],
                "a list of agents holds the sessions that are proven, and only those")

        // The two old records of one process are two rows for the reducer as well, each with its own stable id.
        var reducer = CollaborationReducer(replaysFirstPass: true)
        let rows = reducer.reduce(.init(bootID: "boot", uptimeNS: 1, scan: scan)).peers
        #expect(rows.count == 5 && Set(rows.map(\.peerID)).count == 5)
        let codex = CollaborationReducer.legacyPeerID(pid: 100, startToken: "7", key: "codex.json")
        let other = CollaborationReducer.legacyPeerID(pid: 100, startToken: "7", key: "other.json")
        #expect(codex != other && rows.map(\.peerID).contains(codex) && rows.map(\.peerID).contains(other))
        #expect(rows.filter { $0.server != nil }.count == 2, "the two old records with a Start Token name a server")

        // A proven peer of that process, and two old records with its pid and Start Token: two sessions of an older
        // host. Which one the peer file continues is not known, and a name decides nothing: none is hidden.
        let proven = UUID()
        #expect(store.writePeer(peer(proven, name: "renamed", connected: 700)))
        scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(scan.records.map(\.presence.name) == ["codex", "other", "no-token", "codex", "no-token", "renamed"])
        #expect(scan.records.map(\.proof) == [.legacy, .legacy, .legacy, .unverified, .unverified, .verified])
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.presence.name) == ["codex", "other", "no-token", "renamed"])
        #expect(names(store.agentsURL).count == 6, "the reader removes none of them")

        // One old record of that process is left: it is that one session from before it had a peer file, whatever
        // it is called. The record without a Start Token proves no process and stays.
        store.removePresence(name: "other", pid: 100)
        scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(scan.records.map(\.presence.name) == ["no-token", "codex", "no-token", "renamed"])
        #expect(scan.records.map(\.proof) == [.legacy, .unverified, .unverified, .verified])
        #expect(scan.records.last?.presence.peerID == proven.uuidString)
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.presence.name) == ["no-token", "renamed"],
                "the list of agents and the reducer read the same rows")
        var fresh = CollaborationReducer()
        #expect(fresh.reduce(.init(bootID: "boot", uptimeNS: 2, scan: scan)).peers.filter { $0.server != nil }.map(\.peerID) == [proven],
                "one process, one session")
        #expect(names(store.agentsURL).count == 5, "the reader removes none of them")

        // The old record with another Start Token is a reused pid: left out, and left on disk.
        store.updatePresence(old("reused", token: "6"))
        #expect(store.scanPeers(prune: true, probe: table)?.records.count == 4)
        #expect(names(store.agentsURL).contains("reused.json"))
    }

    @Test func anOldRecordNamedLikeAPeerIsReadAsAnOldRecord() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        // A build before peer files wrote the session "peer-review" to this very name.
        store.updatePresence(Presence(name: "peer-review", pid: getpid(), client: nil, connectedAt: Date(), lastSeen: Date()))
        #expect(names(store.agentsURL) == ["peer-review.json"])
        #expect(try filePermissions(store.agentsURL.appendingPathComponent("peer-review.json")) == 0o600)
        let scan = try #require(store.scanPeers(prune: true))
        #expect(scan.records.map(\.presence.name) == ["peer-review"] && scan.records.map(\.proof) == [.legacy] && scan.skipped == 0)
        #expect(scan.records.first?.fileName == "peer-review.json")
        #expect(store.connectedAgents().map(\.name) == ["peer-review"])
        store.removePresence(name: "peer-review", pid: getpid() + 1)
        #expect(names(store.agentsURL).count == 1)
        store.removePresence(name: "peer-review", pid: getpid())
        #expect(names(store.agentsURL).isEmpty)

        // Only the exact name of a peer file is kept for peers. A session that is called so gets another name.
        let id = UUID()
        #expect(ActivityStore.peerID(fileName: "peer-review.json") == nil)
        #expect(ActivityStore.peerID(fileName: ActivityStore.peerFileName(id)) == id)
        #expect(ActivityStore.peerID(fileName: "peer-\(id.uuidString.lowercased()).json") == nil)
        #expect(ActivityStore.presenceFileName("peer-review") == "peer-review.json")
        #expect(ActivityStore.presenceFileName("peer-\(id.uuidString)") == "_peer-\(id.uuidString).json")
        store.updatePresence(Presence(name: "peer-\(id.uuidString)", pid: getpid(), client: nil, connectedAt: Date(), lastSeen: Date()))
        #expect(names(store.agentsURL) == ["_peer-\(id.uuidString).json"])
        #expect(store.connectedAgents().map(\.name) == ["peer-\(id.uuidString)"])
    }

    @Test func aParentCountsOnlyWhileItLivesAsThisUserWithItsStartToken() async throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        var kept = peer(name: "kept", pid: 100, connected: 1), reused = peer(name: "reused", pid: 101, connected: 2)
        var ended = peer(name: "ended", pid: 102, connected: 3), foreign = peer(name: "foreign", pid: 103, connected: 4)
        var refused = peer(name: "refused", pid: 104, connected: 5), bare = peer(name: "bare", pid: 105, connected: 6)
        (kept.agentPid, kept.agentStartToken) = (50, "5")
        (reused.agentPid, reused.agentStartToken) = (51, "5")
        (ended.agentPid, ended.agentStartToken) = (52, "5")
        (foreign.agentPid, foreign.agentStartToken) = (53, "5")
        (refused.agentPid, refused.agentStartToken) = (54, "5")
        bare.agentPid = 50
        for record in [kept, reused, ended, foreign, refused, bare] { #expect(store.writePeer(record)) }
        let table = probe([100: running(7), 101: running(7), 102: running(7), 103: running(7), 104: running(7), 105: running(7),
                           50: running(5), 51: running(6), 53: .running(start: 5, uid: geteuid() &+ 1), 54: .denied])
        let scan = try #require(store.scanPeers(prune: false, probe: table))
        #expect(scan.records.map(\.parent) == [ProcessKey(pid: 50, startToken: "5"), nil, nil, nil, nil, nil],
                "a parent of another user, one that was refused and one without a Start Token is no parent")
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.parent) == scan.records.map(\.parent))
        // The reducer shows the same parent, and the record itself keeps what its writer claimed.
        var reducer = CollaborationReducer()
        #expect(reducer.reduce(.init(bootID: "boot", uptimeNS: 1, scan: scan)).peers.map(\.parent) == scan.records.map(\.parent))
        #expect(scan.records.map(\.presence.agentPid) == [50, 51, 52, 53, 54, 50])

        // A list of sessions names a parent only while it is proven: this process as its own parent, and a pid that
        // nobody has.
        let live = ActivityStore(directory: TestTemp.dir())
        var mine = try ownPeer(name: "mine"), orphan = try ownPeer(name: "orphan")
        (mine.agentPid, mine.agentStartToken, mine.agentName) = (getpid(), mine.startToken, "runner")
        (orphan.agentPid, orphan.agentStartToken, orphan.agentName) = (999_999, "5", "gone-launcher")
        orphan.connectedAt = mine.connectedAt.addingTimeInterval(1)
        #expect(live.writePeer(mine) && live.writePeer(orphan))
        let report = await AgentSessions.collect(store: live, attribute: false)
        #expect(report.sessions.map(\.name) == ["mine", "orphan"])
        #expect(report.sessions.map(\.agentPid) == [getpid(), nil] && report.sessions.map(\.agentName) == ["runner", nil])
        #expect(report.sessions.map(\.agentStartToken) == [mine.startToken, nil])
        let json = String(decoding: try MCPServer.encoder.encode(report), as: UTF8.self)
        #expect(!json.contains("999999") && !json.contains("gone-launcher"))
    }

    @Test func aReadThatFailsIsNotAnEmptyRegistry() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        #expect(store.scanPeers(prune: true) == ActivityStore.Scan(), "no folder yet: nobody connected")
        #expect(ActivityStore.Scan().complete && ActivityStore.Scan().omitted == 0 && ActivityStore.Scan().unreadableCount == 0)
        #expect(!FileManager.default.fileExists(atPath: store.agentsURL.path), "a read creates nothing")

        try Data("a file".utf8).write(to: store.agentsURL)
        #expect(store.scanPeers(prune: true) == nil)
        #expect(store.connectedAgents().isEmpty)
        try FileManager.default.removeItem(at: store.agentsURL)

        let own = try ownPeer(name: "codex")
        #expect(store.writePeer(own))
        #expect(store.connectedAgents().count == 1)
    }

    /// The system refuses nothing to root, so this needs another user. The run reports it as skipped, not as passed.
    @Test(.enabled(if: geteuid() != 0, "permissions do not apply to root"))
    func aFolderThatCannotBeReadSaysNothingAboutThePeers() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        #expect(store.writePeer(try ownPeer(name: "codex")))
        #expect(chmod(store.agentsURL.path, 0) == 0)
        defer { _ = chmod(store.agentsURL.path, 0o700) }
        #expect(store.scanPeers(prune: true) == nil && store.scanPeers(prune: false) == nil)
        var reducer = CollaborationReducer()
        #expect(!reducer.reduce(.init(bootID: "boot", uptimeNS: 1, scan: store.scanPeers(prune: false))).registryAvailable)
    }

    /// One record that the system does not let the reader read: the others are listed, the pass is not complete, and
    /// the peer of that record neither detaches nor replays what it reported.
    @Test(.enabled(if: geteuid() != 0, "permissions do not apply to root"))
    func aRecordThatCannotBeReadMakesThePassIncomplete() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let a = UUID(), b = UUID()
        var first = peer(a, name: "first", pid: 100, connected: 1), second = peer(b, name: "second", pid: 101, connected: 2)
        first.impulses = [CollaborationImpulse(peerID: a, sequence: 4, uptimeNS: 10, exchange: .inboundRequest(.tool))]
        second.impulses = [CollaborationImpulse(peerID: b, sequence: 9, uptimeNS: 10, exchange: .inboundRequest(.tool))]
        #expect(store.writePeer(first) && store.writePeer(second))
        let table = probe([100: running(7), 101: running(7)])
        var reducer = CollaborationReducer()
        var snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 20, scan: store.scanPeers(prune: true, probe: table)))
        #expect(snapshot.peers.map(\.clientName) == ["first", "second"] && snapshot.scanComplete)

        let hidden = store.agentsURL.appendingPathComponent(ActivityStore.peerFileName(b))
        #expect(chmod(hidden.path, 0) == 0)
        defer { _ = chmod(hidden.path, 0o600) }
        let partial = try #require(store.scanPeers(prune: true, probe: table))
        #expect(partial.records.map(\.presence.name) == ["first"])
        #expect(partial.unreadableCount == 1 && !partial.complete && partial.skipped == 0 && partial.omitted == 0)
        #expect(FileManager.default.fileExists(atPath: hidden.path), "a record that cannot be read is not pruned")
        #expect(store.connectedRecords(pruneStale: true, probe: table).map(\.presence.name) == ["first"])
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 30, scan: partial))
        #expect(snapshot.peers.map(\.clientName) == ["first", "second"] && !snapshot.scanComplete && snapshot.registryAvailable)
        #expect(snapshot.impulses.isEmpty && snapshot.activePeerCount == 2, "nobody detached")

        // It can be read again: the same record, and nothing of it is reported a second time.
        #expect(chmod(hidden.path, 0o600) == 0)
        let whole = try #require(store.scanPeers(prune: true, probe: table))
        #expect(whole.complete && whole.records.count == 2)
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 40, scan: whole))
        #expect(snapshot.peers.count == 2 && snapshot.impulses.isEmpty && snapshot.scanComplete)
    }

    /// From the scanner to the reducer, with a file in the registry that this reader can never read: every pass is
    /// incomplete. A peer whose process ended still detaches in the pass that proved it, whether the pass deletes
    /// its file or leaves it. A peer whose record cannot be read is not healthy for ever. And however many such
    /// passes follow, the reducer holds no more than the peers that live.
    @Test(.enabled(if: geteuid() != 0, "permissions do not apply to root"), arguments: [true, false])
    func aPeerThatEndedDetachesAtOnceWhileEveryPassIsIncomplete(prune: Bool) throws {
        let second: UInt64 = 1_000_000_000
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let stays = UUID(), leaves = UUID(), silent = UUID()
        var a = peer(stays, name: "stays", pid: 100, connected: 1), b = peer(leaves, name: "leaves", pid: 101, connected: 2)
        var c = peer(silent, name: "silent", pid: 102, connected: 3)
        a.impulses = [CollaborationImpulse(peerID: stays, sequence: 2, uptimeNS: second, exchange: .handshake)]
        b.impulses = [CollaborationImpulse(peerID: leaves, sequence: 4, uptimeNS: second, exchange: .handshake)]
        c.impulses = [CollaborationImpulse(peerID: silent, sequence: 6, uptimeNS: second, exchange: .handshake)]
        // `silent` wrote its last answer at 2 s.
        (c.lastReplyUptimeNS, c.lastReplyAt) = (2 * second, Date(timeIntervalSince1970: 1002))
        #expect(store.writePeer(a) && store.writePeer(b) && store.writePeer(c))
        // The record of somebody else, under an old name, that the system never lets this reader read.
        store.updatePresence(old("stranger", pid: 900))
        let stranger = store.agentsURL.appendingPathComponent("stranger.json"), hidden = store.agentsURL.appendingPathComponent(ActivityStore.peerFileName(silent))
        #expect(chmod(stranger.path, 0) == 0)
        defer { _ = chmod(stranger.path, 0o600); _ = chmod(hidden.path, 0o600) }

        var table: [Int32: Proc.Observation] = [100: running(7), 101: running(7), 102: running(7)]
        var reducer = CollaborationReducer()
        func pass(_ uptime: UInt64) throws -> (scan: ActivityStore.Scan, snapshot: CollaborationSnapshot) {
            let live = probe(table)
            let scan = try #require(store.scanPeers(prune: prune, probe: live))
            #expect(!scan.complete && scan.unreadableCount >= 1, "the file of the stranger")
            return (scan, reducer.reduce(.init(bootID: "boot", uptimeNS: uptime, scan: scan), revalidate: live.check))
        }

        var (scan, snapshot) = try pass(3 * second)
        #expect(scan.records.map(\.presence.name) == ["stays", "leaves", "silent"] && scan.endedPeerIDs.isEmpty)
        #expect(snapshot.peers.map(\.clientName) == ["stays", "leaves", "silent"] && snapshot.activePeerCount == 3 && !snapshot.scanComplete)
        #expect(snapshot.peers.map(\.evidence) == [.unknown, .unknown, .healthy] && snapshot.impulses.isEmpty)

        // The process of `leaves` ended. The pass is incomplete as every pass here, and still proves that.
        table[101] = nil
        (scan, snapshot) = try pass(4 * second)
        #expect(scan.endedPeerIDs == [leaves] && scan.records.map(\.presence.name) == ["stays", "silent"])
        #expect(FileManager.default.fileExists(atPath: store.agentsURL.appendingPathComponent(ActivityStore.peerFileName(leaves)).path) == !prune)
        #expect(snapshot.impulses == [CollaborationImpulse(peerID: leaves, sequence: 5, uptimeNS: 4 * second, exchange: .peerDetached)],
                "in the pass that proved it, not after a pass that covers everything")
        #expect(snapshot.peers.map(\.phase) == [.connected, .disconnected, .connected] && snapshot.activePeerCount == 2)
        // Once: a reader that may not delete its file meets it in every pass, and nothing follows.
        (scan, snapshot) = try pass(5 * second)
        #expect(scan.endedPeerIDs == (prune ? [] : [leaves]) && snapshot.impulses.isEmpty)
        #expect(snapshot.peers.map(\.clientName) == ["stays", "silent"] && reducer.retained.peers == 2)

        // The record of `silent` cannot be read from here on. Its process runs: it stays, behind the row that was
        // read, and is healthy only while its last answer is at most 10 s old.
        #expect(chmod(hidden.path, 0) == 0)
        (scan, snapshot) = try pass(12 * second)
        #expect(scan.records.map(\.presence.name) == ["stays"] && scan.unreadableCount == 2 && scan.endedPeerIDs.subtracting([leaves]).isEmpty)
        #expect(snapshot.peers.map(\.clientName) == ["stays", "silent"] && snapshot.peers[1].evidence == .healthy && snapshot.impulses.isEmpty)
        (scan, snapshot) = try pass(12 * second + 1)
        #expect(snapshot.peers[1].evidence == .unknown && snapshot.peers[1].phase == .connected, "its answer is older than 10 s now")
        #expect(snapshot.peers[1].server == ProcessKey(pid: 102, startToken: "7") && snapshot.activePeerCount == 2, "its process was found alive")

        // 200 more such passes. In each one a peer connects whose process is gone by the next: it detaches at once,
        // every time, and nothing of it stays behind.
        var before: UUID?
        for round in 0..<200 {
            let id = UUID(), pid = Int32(1000 + round)
            #expect(store.writePeer(peer(id, name: "short", pid: pid, connected: Double(10 + round))))
            table[pid] = running(7)
            table[pid - 1] = nil
            let now = UInt64(13 + round) * second
            (scan, snapshot) = try pass(now)
            #expect(snapshot.impulses == (before.map { [CollaborationImpulse(peerID: $0, sequence: 1, uptimeNS: now, exchange: .peerDetached)] } ?? []))
            #expect(snapshot.peers.filter { $0.phase != .disconnected }.map(\.clientName) == ["stays", "short", "silent"])
            #expect(snapshot.peers.last?.evidence == .unknown && snapshot.peers.last?.server != nil, "never healthy again without an answer")
            #expect(reducer.retained.peers == 3 && reducer.retained.marks == 2 && snapshot.omittedPeers == 0)
            before = id
        }
        #expect(names(store.agentsURL).count == (prune ? 4 : 4 + 200), "a reader that may delete leaves the file of no ended peer")

        // The process of `silent` ends while its record still cannot be read: no scan can prove that from the file,
        // and the process check does.
        table[102] = nil
        (scan, snapshot) = try pass(300 * second)
        #expect(!scan.endedPeerIDs.contains(silent) && !scan.complete)
        #expect(snapshot.impulses == [CollaborationImpulse(peerID: silent, sequence: 7, uptimeNS: 300 * second, exchange: .peerDetached)],
                "one above what it reported last")
        #expect(snapshot.activePeerCount == 2 && reducer.retained.peers == 2 && reducer.retained.marks == 1)
        (scan, snapshot) = try pass(301 * second)
        #expect(snapshot.peers.map(\.clientName) == ["stays", "short"] && snapshot.impulses.isEmpty)
    }

    /// The file of a known, live peer is damaged for a while: a writer that crashed, a disk that filled. Its data is
    /// refused, the pass is incomplete, and its peer neither detaches nor replays what it reported when the file is
    /// whole again with the same sequence.
    @Test func aDamagedPeerFileDetachesNobodyAndReplaysNothing() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let a = UUID(), b = UUID()
        var first = peer(a, name: "first", pid: 100, connected: 1), second = peer(b, name: "second", pid: 101, connected: 2)
        first.impulses = [CollaborationImpulse(peerID: a, sequence: 4, uptimeNS: 10, exchange: .inboundRequest(.tool))]
        second.impulses = [CollaborationImpulse(peerID: b, sequence: 9, uptimeNS: 10, exchange: .inboundRequest(.tool))]
        #expect(store.writePeer(first) && store.writePeer(second))
        let table = probe([100: running(7), 101: running(7)])
        var reducer = CollaborationReducer()
        var snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 20, scan: store.scanPeers(prune: true, probe: table)), revalidate: table.check)
        #expect(snapshot.peers.map(\.clientName) == ["first", "second"] && snapshot.scanComplete && snapshot.impulses.isEmpty)

        let file = store.agentsURL.appendingPathComponent(ActivityStore.peerFileName(b))
        let whole = try Data(contentsOf: file)
        var later = second, foreign = second
        later.schema = Presence.schemaVersion + 1
        foreign.peerID = UUID().uuidString
        // Half a record, nothing, a record of a later schema, and the record of another peer.
        let damage = [Data(whole.prefix(whole.count / 2)), Data(), try encoded(later), try encoded(foreign)]
        for (index, bytes) in damage.enumerated() {
            try bytes.write(to: file)
            let partial = try #require(store.scanPeers(prune: true, probe: table))
            #expect(partial.records.map(\.presence.name) == ["first"] && partial.skipped == 1, "its data is not believed")
            #expect(partial.unreadableCount == 1 && !partial.complete && partial.endedPeerIDs.isEmpty, "and its peer is not known to have left")
            #expect(FileManager.default.fileExists(atPath: file.path), "a damaged file is not pruned")
            #expect(store.connectedRecords(pruneStale: true, probe: table).map(\.presence.name) == ["first"])
            snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: UInt64(30 + index), scan: partial), revalidate: table.check)
            #expect(snapshot.peers.map(\.clientName) == ["first", "second"] && !snapshot.scanComplete && snapshot.registryAvailable)
            #expect(snapshot.impulses.isEmpty && snapshot.activePeerCount == 2 && snapshot.peers[1].phase == .connected, "nobody detached")
        }

        // The same record with the same sequence is back: nothing of it is reported a second time.
        try whole.write(to: file)
        var scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(scan.complete && scan.records.count == 2 && scan.skipped == 0)
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 40, scan: scan), revalidate: table.check)
        #expect(snapshot.peers.count == 2 && snapshot.impulses.isEmpty && snapshot.scanComplete && reducer.retained.marks == 2)
        // What it reports after that counts once, as ever.
        let next = CollaborationImpulse(peerID: b, sequence: 10, uptimeNS: 41, exchange: .inboundRequest(.ping))
        second.impulses?.append(next)
        #expect(store.writePeer(second))
        scan = try #require(store.scanPeers(prune: true, probe: table))
        #expect(reducer.reduce(.init(bootID: "boot", uptimeNS: 50, scan: scan)).impulses == [next])

        // A file that is damaged while its process ends: the file proves nothing, and the process check settles it.
        try damage[0].write(to: file)
        let gone = probe([100: running(7)])
        scan = try #require(store.scanPeers(prune: true, probe: gone))
        #expect(scan.endedPeerIDs.isEmpty && !scan.complete && FileManager.default.fileExists(atPath: file.path))
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 60, scan: scan), revalidate: gone.check)
        #expect(snapshot.impulses == [CollaborationImpulse(peerID: b, sequence: 11, uptimeNS: 60, exchange: .peerDetached)])
    }

    /// From the scanner to the reducer with the look that a reader gives it (`ProcessProbe.check`): a peer whose
    /// record passes do not reach keeps its server and its parent in its row only while a look proves each of them.
    /// A look that proves nothing renews nothing, and detaches nobody.
    @Test func aLookThatProvesNothingRenewsNoProofOfAPeerThatPassesDoNotRead() throws {
        let second: UInt64 = 1_000_000_000
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let id = UUID()
        var record = peer(id, name: "held", pid: 100, connected: 1)
        (record.agentPid, record.agentStartToken) = (50, "5")
        record.impulses = [CollaborationImpulse(peerID: id, sequence: 3, uptimeNS: second, exchange: .handshake)]
        #expect(store.writePeer(record))
        let server = ProcessKey(pid: 100, startToken: "7"), parent = ProcessKey(pid: 50, startToken: "5")
        let alive = probe([100: running(7), 50: running(5)])

        /// A reducer that read the whole registry at 1 s and proved the server and its parent.
        func seeded() throws -> CollaborationReducer {
            var reducer = CollaborationReducer()
            let scan = try #require(store.scanPeers(prune: false, probe: alive))
            let first = reducer.reduce(.init(bootID: "boot", uptimeNS: second, scan: scan), revalidate: alive.check)
            #expect(scan.complete && first.activePeerCount == 1 && first.impulses.isEmpty)
            #expect(first.peers.map(\.server) == [server] && first.peers.map(\.parent) == [parent])
            return reducer
        }
        /// A pass whose read of the folder stopped before the record.
        func unread(_ reducer: inout CollaborationReducer, at uptime: UInt64, _ table: ProcessProbe) throws -> CollaborationSnapshot {
            let scan = try #require(store.scanPeers(prune: true, probe: table, list: { _ in ([], false) }))
            #expect(!scan.complete && scan.records.isEmpty && scan.endedPeerIDs.isEmpty)
            return reducer.reduce(.init(bootID: "boot", uptimeNS: uptime, scan: scan), revalidate: table.check)
        }

        // The kernel refuses the read of the server, or gives no start time for it.
        for refused in [Proc.Observation.denied, .running(start: nil, uid: geteuid())] {
            var reducer = try seeded()
            let table = probe([100: refused, 50: running(5)])
            #expect(table.check(server) == .unknown && table.check(parent) == .matched, "\(refused)")
            var snapshot = try unread(&reducer, at: 11 * second, table)
            #expect(snapshot.activePeerCount == 1 && snapshot.peers.map(\.server) == [server], "proved 10 s ago: \(refused)")
            snapshot = try unread(&reducer, at: 60 * second, table)
            #expect(snapshot.activePeerCount == 0 && snapshot.peers.map(\.server) == [nil] && snapshot.peers.map(\.parent) == [nil], "\(refused)")
            #expect(snapshot.peers.map(\.evidence) == [.unknown] && snapshot.peers.map(\.phase) == [.connected], "\(refused)")
            #expect(snapshot.impulses.isEmpty && reducer.retained.peers == 1 && reducer.retained.marks == 1, "nobody detached: \(refused)")
            // The whole registry is read again: the same record, and nothing of it is reported a second time.
            let whole = try #require(store.scanPeers(prune: true, probe: alive))
            snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 61 * second, scan: whole), revalidate: alive.check)
            #expect(snapshot.impulses.isEmpty && snapshot.scanComplete && snapshot.activePeerCount == 1)
            #expect(snapshot.peers.map(\.server) == [server] && snapshot.peers.map(\.parent) == [parent])
        }

        // The server runs and its parent ended: the parent leaves the row in that pass, and the link stays active.
        var reducer = try seeded()
        let orphaned = probe([100: running(7)])
        #expect(orphaned.check(server) == .matched && orphaned.check(parent) == .dead)
        var snapshot = try unread(&reducer, at: 2 * second, orphaned)
        #expect(snapshot.activePeerCount == 1 && snapshot.peers.map(\.server) == [server] && snapshot.peers.map(\.parent) == [nil])
        snapshot = try unread(&reducer, at: 60 * second, orphaned)
        #expect(snapshot.activePeerCount == 1 && snapshot.peers.map(\.server) == [server] && snapshot.peers.map(\.parent) == [nil])
        #expect(snapshot.impulses.isEmpty && reducer.retained.marks == 1)

        // The server runs and its parent cannot be read: the proof of the parent ages on its own.
        reducer = try seeded()
        let veiled = probe([100: running(7), 50: .denied])
        #expect(veiled.check(server) == .matched && veiled.check(parent) == .unknown)
        snapshot = try unread(&reducer, at: 11 * second, veiled)
        #expect(snapshot.activePeerCount == 1 && snapshot.peers.map(\.parent) == [parent], "proved 10 s ago")
        snapshot = try unread(&reducer, at: 60 * second, veiled)
        #expect(snapshot.activePeerCount == 1 && snapshot.peers.map(\.server) == [server] && snapshot.peers.map(\.parent) == [nil])
        #expect(snapshot.impulses.isEmpty && reducer.retained.marks == 1)
        #expect(names(store.agentsURL) == [ActivityStore.peerFileName(id)], "no pass deleted the record of a process that was not proven dead")
    }

    /// The real probe on real processes: this process matches under its own Start Token, another token under its
    /// pid is a process that ended, and a pid that nobody has is gone.
    @Test func aLookAtARealProcessMatchesOnlyItsStartToken() throws {
        let start = try #require(Proc.usage(getpid())?.start)
        let live = ProcessProbe.live
        try #require(!live.bootID.isEmpty)
        #expect(live.check(ProcessKey(pid: getpid(), startToken: String(start))) == .matched)
        #expect(live.check(ProcessKey(pid: getpid(), startToken: String(start &+ 1))) == .dead)
        #expect(live.check(ProcessKey(pid: 0, startToken: "1")) == .dead)
        // A probe that does not know its boot proves no match, and still proves an end.
        let blind = ProcessProbe(bootID: "", uid: geteuid(), observe: { Proc.observe($0) })
        #expect(blind.check(ProcessKey(pid: getpid(), startToken: String(start))) == .unknown)
        #expect(blind.check(ProcessKey(pid: getpid(), startToken: String(start &+ 1))) == .dead)
    }

    /// "The one old record of a process" needs the whole registry. A pass that read a part of it hides no old record,
    /// and the list of agents and the reducer get the same rows from it.
    @Test func anIncompletePassHidesNoOldRecordFromEitherReader() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let proven = UUID()
        #expect(store.writePeer(peer(proven, name: "renamed", connected: 700)))
        store.updatePresence(old("codex", connected: 500))
        store.updatePresence(old("other", connected: 501))
        let table = probe([100: running(7)])
        let codex = CollaborationReducer.legacyPeerID(pid: 100, startToken: "7", key: "codex.json")
        let other = CollaborationReducer.legacyPeerID(pid: 100, startToken: "7", key: "other.json")

        // The pass did not get to `other.json`: the folder read stopped before it. One old record of the process of
        // the proven peer is in sight, and it is not the only one.
        let listed = [ActivityStore.peerFileName(proven), "codex.json"]
        let partial = try #require(store.scanPeers(prune: false, probe: table, list: { _ in (listed, false) }))
        #expect(!partial.complete && partial.records.map(\.presence.name) == ["codex", "renamed"])
        #expect(partial.records.map(\.proof) == [.legacy, .verified] && partial.records.map(\.fileName) == ["codex.json", nil])
        var reducer = CollaborationReducer()
        var snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 1, scan: partial), revalidate: table.check)
        #expect(snapshot.peers.map(\.peerID) == [codex, proven] && snapshot.activePeerCount == 1 && !snapshot.scanComplete)

        // The whole registry: two old records of one process are two sessions of an older host, and none is hidden.
        // The row that the short pass showed is the same row, so nothing detaches and nothing appears twice.
        let whole = try #require(store.scanPeers(prune: false, probe: table))
        #expect(whole.complete && whole.records.map(\.presence.name) == ["codex", "other", "renamed"])
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 2, scan: whole), revalidate: table.check)
        #expect(snapshot.peers.map(\.peerID) == [codex, other, proven] && snapshot.impulses.isEmpty)
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.presence.name) == ["codex", "other", "renamed"])

        // One old record is left and the whole registry was read: it is the session of the proven peer from before it
        // had a peer file. It is hidden from both readers, and its row leaves once.
        store.removePresence(name: "other", pid: 100)
        let single = try #require(store.scanPeers(prune: false, probe: table))
        #expect(single.complete && single.records.map(\.presence.name) == ["renamed"])
        #expect(store.connectedRecords(pruneStale: false, probe: table).map(\.presence.name) == ["renamed"])
        snapshot = reducer.reduce(.init(bootID: "boot", uptimeNS: 3, scan: single), revalidate: table.check)
        #expect(Set(snapshot.impulses.map(\.peerID)) == [codex, other] && snapshot.peers.filter { $0.phase == .connected }.map(\.peerID) == [proven])
        // The same registry in a pass that was cut short keeps the old record in sight.
        let cut = try #require(store.scanPeers(prune: false, probe: table, list: { _ in (listed, false) }))
        #expect(cut.records.map(\.presence.name) == ["codex", "renamed"] && !cut.complete)
    }

    /// The same with a real file that the system does not let the reader read: one proven peer and two old records
    /// of its process, one of them unreadable. `connectedRecords`, `connectedAgents` and the reducer read the same rows.
    @Test(.enabled(if: geteuid() != 0, "permissions do not apply to root"))
    func anOldRecordBesideAnUnreadableOneIsKeptForEveryReader() throws {
        let store = ActivityStore(directory: TestTemp.dir())
        let proven = UUID()
        var own = try ownPeer(proven, name: "renamed")
        own.connectedAt = Date(timeIntervalSince1970: 700)
        #expect(store.writePeer(own))
        let token = try #require(own.startToken)
        store.updatePresence(old("codex", pid: getpid(), token: token, connected: 500))
        store.updatePresence(old("other", pid: getpid(), token: token, connected: 501))
        let blocked = store.agentsURL.appendingPathComponent("other.json")
        #expect(chmod(blocked.path, 0) == 0)
        defer { _ = chmod(blocked.path, 0o600) }

        let scan = try #require(store.scanPeers(prune: false))
        #expect(!scan.complete && scan.unreadableCount == 1 && scan.records.map(\.presence.name) == ["codex", "renamed"])
        #expect(scan.records.map(\.proof) == [.legacy, .verified])
        #expect(store.connectedRecords(pruneStale: false).map(\.presence.name) == ["codex", "renamed"])
        #expect(store.connectedAgents(pruneStale: false).map(\.name) == ["codex", "renamed"])
        #expect(store.connectedAgents(pruneStale: true).map(\.name) == ["codex", "renamed"])
        var reducer = CollaborationReducer()
        let rows = reducer.reduce(.init(bootID: Alerts.bootID(), uptimeNS: Proc.nowNs(), scan: scan)).peers
        #expect(rows.map(\.peerID) == [CollaborationReducer.legacyPeerID(pid: getpid(), startToken: token, key: "codex.json"), proven])
        #expect(rows.map(\.clientName) == store.connectedRecords(pruneStale: false).map { CollaborationReducer.label($0.presence.client ?? $0.presence.name) })

        // Readable again: two old records of one process, and both readers show both.
        #expect(chmod(blocked.path, 0o600) == 0)
        let whole = try #require(store.scanPeers(prune: false))
        #expect(whole.complete && whole.records.map(\.presence.name) == ["codex", "other", "renamed"])
        #expect(store.connectedAgents(pruneStale: false).map(\.name) == ["codex", "other", "renamed"])
        #expect(reducer.reduce(.init(bootID: Alerts.bootID(), uptimeNS: Proc.nowNs(), scan: whole)).peers.count == 3)
    }

    /// A folder that was not read to its end, and one with more names than a pass looks at.
    @Test func anInterruptedOrOverfullFolderIsAnIncompletePass() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        let ids = (0..<3).map { _ in UUID() }
        for (index, id) in ids.enumerated() { #expect(store.writePeer(peer(id, name: "p\(index)", pid: 100, connected: Double(index)))) }
        let table = probe([100: running(7)])
        let whole = try #require(store.scanPeers(prune: false, probe: table))
        #expect(whole.complete && whole.records.count == 3)

        // The read of the folder stopped with an error after one name.
        let first = ActivityStore.peerFileName(ids[0])
        let interrupted = try #require(store.scanPeers(prune: true, probe: table, list: { _ in ([first], false) }))
        #expect(interrupted.records.map(\.presence.name) == ["p0"] && !interrupted.complete)
        #expect(interrupted.omitted == 0 && interrupted.unreadableCount == 0)
        #expect(names(store.agentsURL).count == 3)

        // The real read stops at its limit and says so.
        let folder = try #require(PrivateDirectory.open(store.agentsURL).directory)
        let all = folder.names(limit: 3), cut = folder.names(limit: 2)
        #expect(all.complete && all.names.sorted() == names(store.agentsURL))
        #expect(!cut.complete && cut.names.count == 2)
        #expect(folder.names(limit: 0) == ([], false))
        let limited = try #require(store.scanPeers(prune: false, probe: table, list: { $0.names(limit: 2) }))
        #expect(limited.records.count == 2 && !limited.complete)

        // What the reducer makes of it: the peers that the short pass did not see stay as they were.
        var reducer = CollaborationReducer()
        #expect(reducer.reduce(.init(bootID: "boot", uptimeNS: 1, scan: whole)).peers.count == 3)
        let after = reducer.reduce(.init(bootID: "boot", uptimeNS: 2, scan: interrupted))
        #expect(after.peers.count == 3 && after.impulses.isEmpty && !after.scanComplete)
    }

    /// Only a temporary file that this build made for a peer file goes, and only after its writer ended.
    @Test func aTemporaryFileGoesOnlyWhenItIsOursAndItsWriterEnded() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try makeAgents(store)
        let past = Date().addingTimeInterval(-2 * ActivityStore.abandonedAfter)
        let id = UUID().uuidString
        let abandoned = ".peer-\(id).json.4242.ab12.tmp", recent = ".peer-\(id).json.4242.cd34.tmp", busy = ".peer-\(id).json.4243.ef56.tmp"
        // Hidden files that end in `.tmp` and are not ours: another prefix, no UUID, a UUID in small letters, capitals
        // in the random part, no pid, a longer name. Each differs from ours in more than the case of its letters: the
        // volume of a test can take two names that differ only so for one file.
        let unrelated = [".DS_Store", ".peer-a.json.4242.ab12.tmp", ".menu-\(id).json.4242.ab12.tmp", ".notes.4242.ab12.tmp",
                         ".peer-\(id.lowercased()).json.4242.aa11.tmp", ".peer-\(id).json.4242.BB22.tmp", ".peer-\(id).json.x.ab12.tmp",
                         ".peer-\(id).json.4242.ab12.tmp.tmp", ".peer-\(id).json.4242.123456789.tmp", ".editor-swap.tmp"]
        for name in [abandoned, recent, busy] + unrelated {
            let url = store.agentsURL.appendingPathComponent(name)
            try Data("{".utf8).write(to: url)
            if name != recent { try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path) }
        }
        #expect(PrivateDirectory.temporaryWriter(abandoned, prefix: "peer") == 4242)
        #expect(unrelated.allSatisfy { PrivateDirectory.temporaryWriter($0, prefix: "peer") == nil })
        #expect(PrivateDirectory.temporaryWriter(".menu-\(id).json.4242.ab12.tmp", prefix: "menu") == 4242)
        let table = probe([4243: running(1)])
        #expect(store.scanPeers(prune: false, probe: table) == ActivityStore.Scan())
        #expect(names(store.agentsURL).count == 3 + unrelated.count)
        #expect(store.scanPeers(prune: true, probe: table) == ActivityStore.Scan())
        #expect(names(store.agentsURL) == ([recent, busy] + unrelated).sorted())

        // A link with such a name is not followed and not removed.
        let target = TestTemp.dir().appendingPathComponent("kept")
        try Data("x".utf8).write(to: target)
        let link = store.agentsURL.appendingPathComponent(".peer-\(UUID().uuidString).json.4242.aa.tmp")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        _ = store.scanPeers(prune: true, probe: table)
        #expect(isLink(link) && FileManager.default.fileExists(atPath: target.path))
        // The name a real write uses is one that the cleanup knows.
        let made = ".peer-\(id).json.\(getpid()).\(String(UInt32.max, radix: 16)).tmp"
        #expect(PrivateDirectory.temporaryWriter(made, prefix: "peer") == getpid())
    }

    @Test func filesBeyondTheLimitAreCountedNotRead() throws {
        let home = TestTemp.dir(), store = ActivityStore(directory: home)
        try makeAgents(store)
        let data = try encoded(Presence(name: "old", pid: 100, client: nil, connectedAt: Date(timeIntervalSince1970: 1), lastSeen: Date(timeIntervalSince1970: 1)))
        for i in 0..<(ActivityStore.maxPresenceFiles + 9) { try data.write(to: store.agentsURL.appendingPathComponent("old-\(i).json")) }
        // A peer file is read before any old name, so a full folder does not hide it.
        let id = UUID()
        #expect(store.writePeer(peer(id, name: "current", pid: 101, connected: 0)))
        let table = probe([100: running(7), 101: running(7)])
        let scan = try #require(store.scanPeers(prune: false, probe: table))
        #expect(scan.omitted == 10 && scan.records.count == ActivityStore.maxPresenceFiles && !scan.complete)
        #expect(scan.records.first?.presence.peerID == id.uuidString)
        #expect(scan.records.map(\.fileName) == store.scanPeers(prune: false, probe: table)?.records.map(\.fileName), "every pass reads the same files")
        #expect(ActivityStore.maxDirectoryEntries >= 2 * ActivityStore.maxPresenceFiles)
    }

    @Test func oldRecordsDecodeAsBeforeAndNewFieldsAreLenient() throws {
        let decoder = JSONLinesFile.decoder
        let old = try decoder.decode(Presence.self, from: Data(#"{"name":"claude-code","pid":41,"connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z","startToken":"99"}"#.utf8))
        #expect(old.isLegacy && old.peerID == nil && old.phase == nil && old.impulses == nil && old.startToken == "99")
        #expect(old.lastReplyAt == nil && old.lastReplyUptimeNS == nil)
        #expect(throws: DecodingError.self) { try decoder.decode(Presence.self, from: Data(#"{"name":"x","connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z"}"#.utf8)) }

        let id = UUID()
        let impulses = (1...12).map { #"{"peerID":"\#(id.uuidString)","sequence":\#($0),"uptimeNS":5,"exchange":"\#($0 == 2 ? "inbound:telepathy" : "inbound:ping")","count":1}"# }
        let later = #"{"name":"x","pid":41,"connectedAt":"2026-01-02T03:04:05Z","lastSeen":"2026-01-02T03:04:06Z","schema":3,"peerID":"\#(id.uuidString)","#
            + #""bootID":"boot","phase":"entangled","evidence":7,"pathMatch":"sideways","managed":"yes","lastSeenAt":"soon","lastReplyUptimeNS":"late","futureField":{"a":1},"#
            + #""impulses":[\#(impulses.joined(separator: ","))]}"#
        let read = try decoder.decode(Presence.self, from: Data(later.utf8))
        #expect(!read.isLegacy && read.schema == 3 && read.peerID == id.uuidString && read.bootID == "boot")
        #expect(read.phase == nil && read.evidence == nil && read.managed == nil && read.lastSeenAt == nil && read.lastReplyUptimeNS == nil)
        #expect(read.pathMatch == .unknown, "a tag of a later version")
        #expect(read.impulses?.count == ImpulseBuffer.capacity && read.impulses?.contains { $0.sequence == 2 } == false)

        // What changes with every exchange is not part of the comparison.
        var a = peer(id, name: "same"), b = a
        b.lastSeenAt = Date(); b.readyAt = Date(); b.initializeAt = Date(); b.lastToolCallAt = Date(); b.reverseReplyAt = Date()
        b.lastReplyAt = Date(); b.lastReplyUptimeNS = 77
        b.impulses = [CollaborationImpulse(peerID: id, sequence: 1, uptimeNS: 1, exchange: .handshake)]
        #expect(a == b && a.hashValue == b.hashValue)
        let reply = try decoder.decode(Presence.self, from: encoded(b))
        #expect(reply.lastReplyUptimeNS == 77 && reply.lastReplyAt != nil)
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

/// Stands in for the sleep before a planned write: it holds every caller until the test opens it. A caller whose task
/// was cancelled leaves at once, so a write plan that was given up keeps nothing waiting here.
private actor PauseGate {
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var cancelled: Set<Int> = []
    private var opens = 0
    private var finished = false
    /// One entry per planned write, in order: the uptime it was planned for.
    private(set) var deadlines: [UInt64] = []

    func wait(until deadline: UInt64) async {
        deadlines.append(deadline)
        // An `open` between here and the continuation counts for this caller too.
        let id = deadlines.count, entered = opens
        await withTaskCancellationHandler {
            await withCheckedContinuation { hold(id, entered, $0) }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func hold(_ id: Int, _ entered: Int, _ waiter: CheckedContinuation<Void, Never>) {
        if finished || opens != entered || cancelled.remove(id) != nil { waiter.resume() } else { waiters[id] = waiter }
    }

    private func cancel(_ id: Int) {
        if let waiter = waiters.removeValue(forKey: id) { waiter.resume() } else { cancelled.insert(id) }
    }

    /// Lets every planned write of this moment run.
    func open() {
        opens += 1
        let all = waiters.values
        waiters = [:]
        for waiter in all { waiter.resume() }
    }

    /// Opens for good: no caller waits here after the test.
    func finish() {
        finished = true
        open()
    }
}

/// A disk that holds a write until the test lets it go.
private actor Stall {
    private var held = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func hold() { held = true }
    var waiting: Int { waiters.count }

    func pass() async {
        if held { await withCheckedContinuation { waiters.append($0) } }
    }

    func release() {
        held = false
        let all = waiters
        waiters = []
        for waiter in all { waiter.resume() }
    }
}

/// What a session did with its registry, in order.
private actor Journal {
    enum Event: Equatable { case write(Presence), remove }
    private(set) var events: [Event] = []
    func add(_ event: Event) { events.append(event) }
    var writes: [Presence] { events.compactMap { if case .write(let record) = $0 { record } else { nil } } }
}

private final class Registry: Sendable {
    let started = Counter(), ended = Counter(), removals = Counter()
    let refuses = Atomic<Bool>(false)
    let stall = Stall()
    let journal = Journal()

    /// Writes that ended, well or not.
    var written: Int { ended.value }
    var removed: Int { removals.value }
    func refuse(_ value: Bool) { refuses.store(value, ordering: .sequentiallyConsistent) }
}

/// The awake time that a test sets.
private final class Uptime: Sendable {
    private let value: Atomic<UInt64>
    init(_ start: UInt64 = 5_000) { value = Atomic(start) }
    var now: UInt64 { value.load(ordering: .sequentiallyConsistent) }
    func set(_ next: UInt64) { value.store(next, ordering: .sequentiallyConsistent) }
    func advance(_ by: UInt64) { value.wrappingAdd(by, ordering: .sequentiallyConsistent) }
}

private let launch = LaunchIdentity(bootID: "boot", pid: 100, startToken: "7", version: "9.9.9", buildID: "BUILD", managed: true)

private func makeSession(_ registry: Registry, _ gate: PauseGate, _ uptime: Uptime) -> PeerSession {
    PeerSession(store: ActivityStore(directory: TestTemp.dir(create: false)), launch: launch, connectedAt: Date(timeIntervalSince1970: 1000),
                interval: 1_000, uptime: { uptime.now }, pause: { await gate.wait(until: $0) },
                write: { [registry] record in
                    registry.started.add()
                    await registry.stall.pass()
                    await registry.journal.add(.write(record))
                    registry.ended.add()
                    return !registry.refuses.load(ordering: .sequentiallyConsistent)
                },
                remove: { [registry] in
                    await registry.journal.add(.remove)
                    registry.removals.add()
                })
}

/// Runs `body` with a session whose disk, timer and clock the test holds. Whatever `body` does, nothing waits in the
/// gate or the stall afterwards and the session is closed.
private func withSession(_ uptime: Uptime = Uptime(), _ body: (PeerSession, Registry, PauseGate) async throws -> Void) async throws {
    let registry = Registry(), gate = PauseGate()
    let session = makeSession(registry, gate, uptime)
    let result: Result<Void, Error>
    do { result = .success(try await body(session, registry, gate)) } catch { result = .failure(error) }
    await registry.stall.release()
    await gate.finish()
    await session.close()
    try result.get()
}

private func handshake(requested: String = "2025-06-18", negotiated: String = "2025-06-18") -> PeerSession.Handshake {
    .init(name: "agent", client: "client", clientVersion: "1.0", requestedProtocol: requested, protocolVersion: negotiated, supportsRoots: true,
          rootsListChanged: false, parent: (pid: 50, token: "5", name: "launcher"), pathMatch: .different, at: Date(timeIntervalSince1970: 2000))
}

/// Admits and runs a handshake. Returns its ticket.
@discardableResult
private func begin(_ session: PeerSession, _ hello: PeerSession.Handshake = handshake()) async -> UInt64 {
    let generation = await session.admitInitialize()
    await session.begin(hello, generation: generation)
    return generation
}

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

private let idle = PeerSession.Load(writing: false, dirty: false, planned: false, waiting: 0)

/// True when the session planned its `count`th write since it began. The count never goes back, so this does not
/// depend on when a plan that was given up leaves the gate.
private func planned(_ gate: PauseGate, _ count: Int) async -> Bool {
    await eventually(10) { await gate.deadlines.count == count }
}

/// True when no write runs, none is planned and nobody waits for one. Nothing can write the record later then: a
/// write starts from a call, from a plan or from the end of a write, and the counts that a test reads after this
/// prove that none ran before it.
private func quiet(_ session: PeerSession) async -> Bool {
    let load = await session.load
    return !load.writing && !load.planned && load.waiting == 0
}

/// True when the session reached `load`: a write that ended is noted by the session a moment after the disk returns.
private func reached(_ session: PeerSession, _ load: PeerSession.Load = idle) async -> Bool {
    await eventually(10) { await session.load == load }
}

struct PeerSessionTests {
    @Test func theHandshakeIsWrittenAtOnce() async throws {
        try await withSession { session, registry, gate in
            #expect(await session.current == nil && registry.written == 0, "nothing exists before initialize")
            let generation = await session.admitInitialize()
            #expect(generation == 1)
            #expect(await session.begin(handshake(), generation: generation))
            #expect(registry.written == 1)
            let first = try #require(await session.current)
            #expect(first.phase == .checking && first.evidence == .unknown && first.readyAt == nil)
            #expect(first.peerID == launch.peerID.uuidString && first.bootID == "boot" && first.pid == 100 && first.startToken == "7")
            #expect(first.schema == 2 && first.serverVersion == "9.9.9" && first.serverBuildID == "BUILD" && first.managed == true)
            #expect(first.client == "client" && first.clientVersion == "1.0" && first.protocolVersion == "2025-06-18" && first.supportsRoots == true)
            #expect(first.agentPid == 50 && first.agentStartToken == "5" && first.agentName == "launcher")
            #expect(first.pathMatch == .different && first.buildMatch == .unknown && first.reverseReplyAt == nil && first.lastReplyAt == nil)
            #expect(first.initializeAt == at(2000) && first.lastSeen == at(2000))

            // A second initialize while the handshake stands gets no ticket and changes nothing.
            #expect(await session.admitInitialize() == 0)
            #expect(await !session.begin(handshake(requested: "2024-11-05", negotiated: "2024-11-05"), generation: 0))
            #expect(await !session.begin(handshake(requested: "2024-11-05", negotiated: "2024-11-05"), generation: generation))
            #expect(await session.current == first && registry.written == 1)

            #expect(await session.noteReady(generation))
            #expect(await session.ready(at: at(2001), generation: generation))
            #expect(registry.written == 2)
            #expect(await !session.ready(at: at(2005), generation: generation), "a second confirmation changes nothing")
            let ready = try #require(await session.current)
            #expect(ready.phase == .connected && ready.readyAt == at(2001) && registry.written == 2)
            #expect(ready.impulses?.map(\.exchange) == [.handshake] && ready.impulses?.first?.count == 1)
            #expect(await session.link == PeerSession.Link(phase: .connected, protocolVersion: "2025-06-18", managed: true, registry: .written))
            #expect(await gate.deadlines.isEmpty, "the handshake waits for no timer")
            #expect(await registry.journal.writes.map(\.phase) == [.checking, .connected])
            #expect(await session.load == idle)
        }
    }

    @Test func aBurstIsOneLaterWriteAndAQuietPeerIsNone() async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session)
            await session.ready(at: at(2001), generation: generation)
            #expect(await quiet(session))
            #expect(registry.written == 2)
            #expect(await gate.deadlines.isEmpty, "a quiet peer plans no write")

            let seen = at(3000)
            for _ in 0..<200 {
                await session.observe(.inboundRequest(.tool), at: seen, generation: generation)
                await session.toolCall(at: seen)
                await session.observe(.outboundTelemetry(.tool), at: seen, generation: generation)
            }
            await session.observe(nil, at: seen.addingTimeInterval(1), generation: generation)
            #expect(registry.started.value == 2, "no exchange writes by itself")
            try #require(await planned(gate, 1))
            #expect(await gate.deadlines == [6_000], "one planned write, one interval after the last one")
            #expect(await session.load == PeerSession.Load(writing: false, dirty: true, planned: true, waiting: 0))

            await gate.open()
            try #require(await eventually(10) { registry.written == 3 })
            try #require(await reached(session), "nothing follows the trailing write")
            #expect(await gate.deadlines.count == 1)

            // The next exchange plans the next write.
            await session.observe(.inboundRequest(.ping), at: seen, generation: generation)
            try #require(await planned(gate, 2))
            await gate.open()
            try #require(await eventually(10) { registry.written == 4 })

            let writes = await registry.journal.writes
            let burst = try #require(writes[2].impulses)
            #expect(burst.first { $0.exchange == .inboundRequest(.tool) }?.count == 200)
            #expect(burst.first { $0.exchange == .outboundTelemetry(.tool) }?.count == 200)
            #expect(burst.count == 3, "the handshake and one slot per direction")
            #expect(writes[2].lastSeenAt == seen.addingTimeInterval(1) && writes[2].lastToolCallAt == seen && writes[2].lastSeen == seen)
            #expect(writes[3].impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 1)
            #expect(writes[3].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence == writes[2].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence,
                    "an exchange that was written keeps its sequence, so a reader counts it once")
        }
    }

    /// A write that must go out now takes the place of the planned one: no second write of the same state follows it.
    @Test func aWaitDeadlineAndAFaultAreWrittenAtOnceAndNothingTrailsThem() async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session, handshake(requested: "1999-01-01"))
            #expect(await session.current?.evidence == .degraded(.protocolMismatch))
            #expect(await session.current?.requestedProtocol == "1999-01-01")
            // Ordinary traffic plans a write for later.
            await session.observe(.inboundRequest(.discovery), at: at(3900), generation: generation)
            try #require(await planned(gate, 1))
            #expect(await session.load.planned && registry.written == 1)

            let deadline = at(4000)
            await session.waits(until: deadline, seenAt: at(3949))
            #expect(registry.written == 2)
            #expect(await session.load == idle, "the planned write was given up: this one carried its state")
            #expect(await session.current?.waitUntil == deadline)
            #expect(await session.current?.phase == .observedWithoutReady, "a wait without a confirmed handshake")
            #expect(await session.current?.lastToolCallAt == at(3949))
            #expect(await session.current?.lastSeenAt == at(3949))

            await session.observe(.inboundRequest(.discovery), at: at(3950), generation: generation)
            try #require(await planned(gate, 2))
            #expect(await session.ready(at: at(3951), generation: generation))
            #expect(await session.current?.evidence == .unknown, "the client accepted the other version")
            #expect(await session.current?.phase == .connected && registry.written == 3)
            #expect(await session.load == idle)

            await session.observe(.inboundRequest(.discovery), at: at(3952), generation: generation)
            try #require(await planned(gate, 3))
            await session.fault(.outputFailed)
            await session.fault(.outputFailed)
            #expect(registry.written == 4)
            #expect(await session.load == idle)
            #expect(await session.current?.evidence == .degraded(.outputFailed))
            await session.waits(until: nil, seenAt: nil)
            #expect(registry.written == 5)
            #expect(await session.current?.waitUntil == at(0))

            await gate.open()
            #expect(await quiet(session))
            #expect(registry.started.value == 5, "no write follows the ones that were asked for")
            let writes = await registry.journal.writes
            #expect(writes[0].impulses?.map(\.exchange) == [.degradedFault(.protocolMismatch)])
            #expect(writes[1].impulses?.contains { $0.exchange == .inboundRequest(.discovery) } == true, "the write carried what the planned one waited for")
            #expect(writes[3].impulses?.contains { $0.exchange == .degradedFault(.outputFailed) } == true)
        }
    }

    @Test func aPingBeforeTheConfirmationMarksAnOlderClient() async throws {
        try await withSession { session, registry, gate in
            await session.observe(.inboundRequest(.ping), at: Date(), generation: 0)
            await session.toolCall(at: Date())
            await session.servedWithoutReady()
            #expect(await session.current == nil && registry.written == 0, "nothing before initialize")
            let generation = await begin(session)
            await session.observe(.inboundRequest(.ping), at: at(2500), generation: generation)
            #expect(await session.current?.phase == .observedWithoutReady)
            #expect(await session.current?.lastSeenAt == at(2500))
            #expect(await session.current?.lastSeen == at(2000), "the old field follows tool calls only")
            try #require(await eventually(10) { registry.written == 2 })
            #expect(await gate.deadlines.isEmpty, "a change of phase waits for no timer")
            await session.matched(path: .same, build: .different)
            await session.matched(path: .same, build: .different)
            let matched = await session.current
            #expect(matched?.pathMatch == .same && matched?.buildMatch == .different)
            try #require(await planned(gate, 1), "a match is ordinary news")

            // With the confirmation noted, a ping marks nothing.
            try await withSession { later, _, _ in
                let next = await later.admitInitialize()
                #expect(await later.noteReady(next))
                await later.begin(handshake(), generation: next)
                await later.observe(.inboundRequest(.ping), at: at(2500), generation: next)
                #expect(await later.current?.phase == .checking)
            }
        }
    }

    /// `initialize` and what follows it can arrive together. What comes before the record exists is kept for it, with
    /// the time it came at. What belongs to no handshake, or to an earlier one, is dropped.
    @Test func whatComesBetweenAdmissionAndTheRecordIsKeptForIt() async throws {
        let uptime = Uptime(5_000)
        try await withSession(uptime) { session, registry, gate in
            await session.observe(.inboundRequest(.discovery), at: at(1900), generation: 0)
            let generation = await session.admitInitialize()
            uptime.set(5_100)
            await session.observe(.inboundRequest(.ping), at: at(2100), generation: generation)
            uptime.set(5_200)
            await session.observe(.outboundTelemetry(.ping), at: at(2101), generation: generation)
            uptime.set(5_300)
            await session.observe(.inboundRequest(.discovery), at: at(2200), generation: generation)
            // The answer to the request from before the handshake is written only now.
            await session.observe(.outboundTelemetry(.discovery), at: at(2300), generation: 0)
            #expect(await session.current == nil && registry.started.value == 0, "the record does not exist yet, and nothing is written for it")

            uptime.set(6_000)
            #expect(await session.begin(handshake(), generation: generation))
            let first = try #require(await session.current)
            #expect(first.initializeAt == at(2000) && first.lastSeenAt == at(2200), "the latest arrival, not the time of the handshake")
            #expect(first.phase == .observedWithoutReady, "the ping came before any confirmation")
            #expect(first.impulses?.map(\.exchange) == [.inboundRequest(.ping), .outboundTelemetry(.ping), .inboundRequest(.discovery)])
            #expect(first.impulses?.map(\.uptimeNS) == [5_100, 5_200, 5_300], "with the times they came at")
            #expect(first.lastReplyAt == nil, "an answer before the confirmation is no proof of the link")
            #expect(registry.written == 1)
            #expect(await registry.journal.writes.first?.impulses?.count == 3, "the first write carries them")

            // Late callbacks of no handshake and of a generation that never was.
            await session.observe(.outboundTelemetry(.tool), at: at(2400), generation: 0)
            await session.observe(.inboundRequest(.tool), at: at(2400), generation: generation + 1)
            #expect(await session.current?.impulses?.count == 3)
            #expect(await session.current?.lastSeenAt == at(2200))
            #expect(await session.load == idle)
            #expect(await gate.deadlines.isEmpty)

            #expect(await session.noteReady(generation))
            #expect(await session.ready(at: at(2500), generation: generation))
            #expect(await session.current?.phase == .connected)
        }

        // Far more than is kept: the times stay right, the exchanges are bounded.
        try await withSession { session, _, _ in
            let generation = await session.admitInitialize()
            for second in 0..<100 { await session.observe(.inboundRequest(.ping), at: at(2100 + Double(second)), generation: generation) }
            await session.begin(handshake(), generation: generation)
            let record = try #require(await session.current)
            #expect(record.lastSeenAt == at(2199))
            #expect(record.impulses?.map(\.count) == [UInt16(PeerSession.maxPending)])
        }
    }

    /// An `initialize` that was cancelled before it ran never happened: its ticket is retired at once, and the next
    /// one inherits neither its confirmation nor its traffic.
    @Test func aCancelledHandshakeLeavesNothingBehind() async throws {
        let uptime = Uptime(5_000)
        try await withSession(uptime) { session, registry, _ in
            let first = await session.admitInitialize()
            #expect(first == 1)
            #expect(await session.noteReady(first))
            await session.observe(.inboundRequest(.discovery), at: at(2100), generation: first)
            await session.observe(.inboundRequest(.ping), at: at(2101), generation: first)
            // An answer that was written after that confirmation.
            uptime.set(5_500)
            await session.observe(.outboundTelemetry(.ping), at: at(2102), generation: first, completed: 5_400)
            await session.retire(first)
            #expect(await !session.noteReady(first), "the confirmation of a handshake that never ran means nothing")
            #expect(await !session.begin(handshake(), generation: first))
            #expect(await !session.ready(at: at(2101), generation: first))
            #expect(await session.current == nil && registry.started.value == 0)

            let second = await session.admitInitialize()
            #expect(second == first + 1, "a ticket is never given twice")
            // An answer of the cancelled handshake is written late, and its ticket is retired once more.
            await session.observe(.outboundTelemetry(.discovery), at: at(2150), generation: first, completed: 5_450)
            await session.retire(first)
            #expect(await !session.begin(handshake(), generation: first), "only the ticket that stands begins")
            #expect(await session.begin(handshake(), generation: second))
            let record = try #require(await session.current)
            #expect(record.phase == .checking && record.impulses == [] && record.lastSeenAt == at(2000))
            // No confirmation was noted for this handshake, so a ping still marks a client that works without one.
            await session.observe(.inboundRequest(.ping), at: at(2200), generation: second)
            #expect(await session.current?.phase == .observedWithoutReady)
            await session.observe(.outboundTelemetry(.ping), at: at(2201), generation: first)
            #expect(await session.current?.impulses?.map(\.exchange) == [.inboundRequest(.ping)])
            // Its own confirmation completes it, and the answer of the first handshake is no answer of this link.
            #expect(await session.noteReady(second))
            #expect(await session.ready(at: at(2300), generation: second))
            let ready = try #require(await session.current)
            #expect(ready.phase == .connected && ready.lastReplyAt == nil && ready.lastReplyUptimeNS == nil)
            let writes = await registry.journal.writes
            #expect(writes.first?.phase == .checking && writes.last?.phase == .connected && writes.allSatisfy { $0.lastReplyAt == nil })
        }

        // A second `initialize` while one stands is no handshake: it has no ticket, so its end retires nothing, and a
        // handshake that began is not retired by anything.
        try await withSession { session, _, _ in
            let one = await session.admitInitialize(), two = await session.admitInitialize()
            #expect(one == 1 && two == 0)
            await session.retire(two)
            #expect(await !session.noteReady(two))
            #expect(await !session.begin(handshake(), generation: two))
            #expect(await session.noteReady(one))
            #expect(await session.begin(handshake(), generation: one))
            await session.retire(one)
            #expect(await session.current?.phase == .checking)
            #expect(await session.admitInitialize() == 0)
            #expect(await session.ready(at: at(2100), generation: one))
        }
    }

    /// The disk holds one write for a long time. Traffic goes on through many intervals. One write is in work and
    /// nothing queues behind it: no second write, no timer, no waiting caller.
    @Test func aStalledDiskCostsOneWriteAndNoQueue() async throws {
        let uptime = Uptime(5_000)
        try await withSession(uptime) { session, registry, gate in
            let generation = await begin(session)
            await session.ready(at: at(2001), generation: generation)
            #expect(registry.written == 2)

            await registry.stall.hold()
            await session.observe(.inboundRequest(.ping), at: at(3000), generation: generation)
            try #require(await planned(gate, 1))
            await gate.open()
            try #require(await eventually(10) { await registry.stall.waiting == 1 })
            #expect(registry.started.value == 3 && registry.written == 2)

            for interval in 1...500 {
                uptime.advance(1_000)
                for _ in 0..<4 {
                    await session.observe(.inboundRequest(.ping), at: at(3000 + Double(interval)), generation: generation)
                    await session.observe(.outboundTelemetry(.ping), at: at(3000 + Double(interval)), generation: generation)
                }
                await session.toolCall(at: at(3000 + Double(interval)))
                await session.matched(path: .same, build: interval.isMultiple(of: 2) ? .same : .different)
                await gate.open()
            }
            #expect(await session.load == PeerSession.Load(writing: true, dirty: true, planned: false, waiting: 0))
            #expect(registry.started.value == 3, "one write is with the disk and none waits behind it")
            #expect(await registry.stall.waiting == 1)
            #expect(await gate.deadlines.count == 1, "no timer runs while the write does")

            // A write that must go out now waits for the one that runs. It is one caller, not a queue.
            let deadline = at(9000)
            let forced = Task { await session.waits(until: deadline, seenAt: nil) }
            try #require(await eventually(10) { await session.load.waiting == 1 })
            #expect(registry.started.value == 3)

            // The end waits for that one write and removes after it.
            await registry.stall.release()
            await forced.value
            #expect(registry.started.value == 4 && registry.written == 4)
            let writes = await registry.journal.writes
            #expect(writes[2].impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 1)
            #expect(writes[3].impulses?.first { $0.exchange == .inboundRequest(.ping) }?.count == 2000,
                    "the pings of the stall, without the one that the stalled write already carried")
            #expect(writes[3].impulses?.first { $0.exchange == .outboundTelemetry(.ping) }?.count == 2000)
            #expect(writes[3].waitUntil == deadline && writes[3].lastToolCallAt == at(3500) && writes[3].lastReplyAt == at(3500))

            uptime.advance(10_000)
            await gate.open()
            #expect(await quiet(session))
            #expect(registry.started.value == 4, "the latest state went out once")
            #expect(await session.load == idle)
            #expect(await gate.deadlines.count == 1)
        }
    }

    /// The end of a session removes the record after the one write that the disk still holds, never before it and
    /// never behind a queue of others.
    @Test func theEndRemovesAfterTheOneWriteThatRuns() async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session)
            await registry.stall.hold()
            await session.observe(.inboundRequest(.ping), at: at(2100), generation: generation)
            try #require(await eventually(10) { await registry.stall.waiting == 1 })
            for second in 0..<50 { await session.observe(.inboundRequest(.tool), at: at(2200 + Double(second)), generation: generation) }
            let waiting = Task { await session.waits(until: at(9000), seenAt: nil) }
            try #require(await eventually(10) { await session.load.waiting == 1 })

            let closing = Task { await session.close() }
            try #require(await eventually(10) { await session.load.waiting == 0 })
            await waiting.value
            #expect(registry.removed == 0 && registry.started.value == 2, "the removal waits for the write, and no other write starts")
            await registry.stall.release()
            await closing.value
            let events = await registry.journal.events
            #expect(events.count == 3 && events.last == .remove, "two writes, then the removal: \(events.count)")
            #expect(registry.removed == 1 && registry.started.value == 2)
            #expect(await !session.load.planned)
            #expect(await gate.deadlines.isEmpty)
        }
    }

    /// A write that failed carried nothing to a reader: its counts stay, and the next write that works carries them.
    @Test func countsStayUntilAWriteWorked() async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session)
            await session.ready(at: at(2001), generation: generation)
            registry.refuse(true)
            for _ in 0..<5 { await session.observe(.inboundRequest(.tool), at: at(3000), generation: generation) }
            try #require(await planned(gate, 1))
            await gate.open()
            try #require(await eventually(10) { registry.written == 3 })
            try #require(await reached(session, PeerSession.Load(writing: false, dirty: true, planned: false, waiting: 0)),
                         "what failed stays to be written, and no timer tries again")
            #expect(await session.link.registry == .unavailable)
            #expect(await gate.deadlines.count == 1)

            for _ in 0..<3 { await session.observe(.inboundRequest(.tool), at: at(3001), generation: generation) }
            try #require(await planned(gate, 2), "the next exchange plans the next write")
            registry.refuse(false)
            await gate.open()
            try #require(await eventually(10) { registry.written == 4 })
            // The registry works again: one more write says so.
            try #require(await planned(gate, 3))
            await gate.open()
            try #require(await eventually(10) { registry.written == 5 })
            try #require(await reached(session))

            await session.observe(.inboundRequest(.tool), at: at(3002), generation: generation)
            try #require(await planned(gate, 4))
            await gate.open()
            try #require(await eventually(10) { registry.written == 6 })

            let writes = await registry.journal.writes
            func tools(_ index: Int) -> UInt16? { writes[index].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.count }
            #expect(tools(2) == 5, "the write that failed")
            #expect(tools(3) == 8, "the five that never reached a reader and the three after them")
            #expect(writes[3].evidence == .degraded(.registryUnavailable) && writes[3].impulses?.contains { $0.exchange == .degradedFault(.registryUnavailable) } == true)
            #expect(writes[4].evidence == .unknown && tools(4) == 8, "the same slot again: a reader counts its sequence once")
            #expect(tools(5) == 1, "after a write that worked the count starts again")
            #expect(writes[4].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence == writes[3].impulses?.first { $0.exchange == .inboundRequest(.tool) }?.sequence)
        }
    }

    /// The proof of a link that works: an answer that was written after the client confirmed the handshake.
    @Test func onlyAnAnswerWrittenAfterTheConfirmationIsAReply() async throws {
        let uptime = Uptime(5_000)
        try await withSession(uptime) { session, _, _ in
            let generation = await begin(session)
            await session.observe(.inboundRequest(.discovery), at: at(2100), generation: generation)
            await session.observe(.outboundTelemetry(.discovery), at: at(2101), generation: generation)
            await session.servedWithoutReady()
            #expect(await session.current?.lastReplyAt == nil, "answered before the confirmation")
            await session.ready(at: at(2200), generation: generation)
            var record = try #require(await session.current)
            #expect(record.phase == .connected && record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "the handshake alone")
            await session.observe(.inboundRequest(.ping), at: at(2300), generation: generation)
            await session.observe(.inboundRequest(.tool), at: at(2301), generation: generation)
            await session.toolCall(at: at(2301))
            record = try #require(await session.current)
            #expect(record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "requests that arrived, and no answer written yet")
            #expect(record.lastToolCallAt == at(2301) && record.lastSeenAt == at(2301))

            uptime.set(9_000)
            await session.observe(.outboundTelemetry(.ping), at: at(2302), generation: generation)
            record = try #require(await session.current)
            #expect(record.lastReplyAt == at(2302) && record.lastReplyUptimeNS == 9_000)
            uptime.set(9_500)
            await session.observe(.mutualHealthCheck, at: at(2303), generation: generation)
            record = try #require(await session.current)
            #expect(record.lastReplyAt == at(2303) && record.lastReplyUptimeNS == 9_500)
            // It does not depend on the eight slots: ordinary traffic of every kind after it leaves it as it is.
            for kind in ExchangeKind.allCases { await session.observe(.inboundRequest(kind), at: at(2400), generation: generation) }
            await session.fault(.clientCheckFailed)
            record = try #require(await session.current)
            #expect(record.lastReplyUptimeNS == 9_500 && record.impulses?.count == ImpulseBuffer.capacity)
        }
    }

    /// What decides is when the write of an answer ended, by the clock the writer read right after it, against the
    /// moment the reader saw the confirmation. When the note of that write gets its turn decides nothing.
    @Test func anAnswerCountsByWhenItsWriteEndedNotByWhenItIsNoted() async throws {
        // Written before the confirmation, noted after the link was complete: no answer of the completed link.
        let uptime = Uptime(5_000)
        try await withSession(uptime) { session, _, _ in
            let generation = await begin(session)
            await session.observe(.inboundRequest(.ping), at: at(2100), generation: generation)
            // The write of the answer ends at 5,100. Its note is held up.
            uptime.set(5_200)
            #expect(await session.noteReady(generation))
            uptime.set(5_250)
            #expect(await session.ready(at: at(2200), generation: generation))
            uptime.set(5_300)
            await session.observe(.outboundTelemetry(.ping), at: at(2101), generation: generation, completed: 5_100)
            var record = try #require(await session.current)
            #expect(record.phase == .connected && record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "it was written before the confirmation")
            #expect(record.impulses?.contains { $0.exchange == .outboundTelemetry(.ping) } == true, "the exchange itself still counts")
            // One nanosecond before the confirmation is before it, and the moment of it is not.
            await session.observe(.outboundTelemetry(.ping), at: at(2102), generation: generation, completed: 5_199)
            #expect(await session.current?.lastReplyUptimeNS == nil)
            await session.observe(.outboundTelemetry(.ping), at: at(2103), generation: generation, completed: 5_200)
            record = try #require(await session.current)
            #expect(record.lastReplyAt == at(2103) && record.lastReplyUptimeNS == 5_200)
            // The time of the write is kept, not the time of the note, and an older write never moves it back.
            uptime.set(9_000)
            await session.observe(.outboundTelemetry(.tool), at: at(2300), generation: generation, completed: 6_000)
            await session.observe(.outboundTelemetry(.tool), at: at(2250), generation: generation, completed: 5_900)
            record = try #require(await session.current)
            #expect(record.lastReplyAt == at(2300) && record.lastReplyUptimeNS == 6_000)
        }

        // Written after the reader saw the confirmation, noted before `ready` got its turn: the first answer of the
        // completed link, credited when the link completes.
        let other = Uptime(5_000)
        try await withSession(other) { session, registry, _ in
            let generation = await begin(session)
            other.set(5_200)
            #expect(await session.noteReady(generation))
            other.set(5_300)
            await session.observe(.inboundRequest(.ping), at: at(2100), generation: generation)
            await session.observe(.outboundTelemetry(.ping), at: at(2101), generation: generation, completed: 5_250)
            // An answer from before the confirmation that is noted in between changes nothing.
            await session.observe(.outboundTelemetry(.discovery), at: at(2050), generation: generation, completed: 5_150)
            var record = try #require(await session.current)
            #expect(record.phase == .checking && record.lastReplyAt == nil && record.lastReplyUptimeNS == nil, "no link is complete yet")
            other.set(5_400)
            #expect(await session.ready(at: at(2200), generation: generation))
            record = try #require(await session.current)
            #expect(record.phase == .connected && record.lastReplyAt == at(2101) && record.lastReplyUptimeNS == 5_250)
            #expect(await registry.journal.writes.last?.lastReplyUptimeNS == 5_250, "the write of the completed link carries it")
        }

        // The same before the record exists: `initialize`, the confirmation and a ping arrive together.
        let early = Uptime(5_000)
        try await withSession(early) { session, _, _ in
            let generation = await session.admitInitialize()
            await session.observe(.outboundTelemetry(.ping), at: at(2090), generation: generation, completed: 5_000)
            early.set(5_100)
            #expect(await session.noteReady(generation))
            await session.observe(.outboundTelemetry(.ping), at: at(2101), generation: generation, completed: 5_150)
            early.set(5_200)
            #expect(await session.begin(handshake(), generation: generation))
            #expect(await session.current?.lastReplyUptimeNS == nil)
            #expect(await session.ready(at: at(2200), generation: generation))
            let record = try #require(await session.current)
            #expect(record.lastReplyAt == at(2101) && record.lastReplyUptimeNS == 5_150)
        }
    }

    /// A write is with the disk and carries 65,534 exchanges of one kind. One more arrives while it runs: after a
    /// write that worked the count is that one, and after one that failed nothing was taken away.
    @Test(arguments: [true, false]) func aFullCountInFlightLosesExactlyWhatTheWriteCarried(worked: Bool) async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session)
            await session.ready(at: at(2001), generation: generation)
            for _ in 0..<65_534 { await session.observe(.inboundRequest(.tool), at: at(3000), generation: generation) }
            try #require(await planned(gate, 1))
            await registry.stall.hold()
            registry.refuse(!worked)
            await gate.open()
            try #require(await eventually(10) { await registry.stall.waiting == 1 })
            await session.observe(.inboundRequest(.tool), at: at(3001), generation: generation)
            func tools(_ record: Presence?) -> UInt16? { record?.impulses?.first { $0.exchange == .inboundRequest(.tool) }?.count }
            #expect(await tools(session.current) == .max, "65,534 and one")

            await registry.stall.release()
            try #require(await eventually(10) { registry.written == 3 })
            try #require(await eventually(10) { await !session.load.writing })
            #expect(await tools(registry.journal.writes[2]) == 65_534)
            #expect(await tools(session.current) == (worked ? 1 : .max), "a write that worked took its 65,534 and no more")
            // The write after it carries what a reader does not have.
            registry.refuse(false)
            await session.observe(nil, at: at(3002), generation: generation)
            try #require(await planned(gate, 2))
            await gate.open()
            try #require(await eventually(10) { registry.written >= 4 })
            #expect(await tools(registry.journal.writes[3]) == (worked ? 1 : .max))
        }
    }

    @Test func nothingIsWrittenAfterTheEnd() async throws {
        try await withSession { session, registry, gate in
            let generation = await begin(session)
            await session.ready(at: Date(), generation: generation)
            for _ in 0..<3 { await session.observe(.inboundRequest(.tool), at: Date(), generation: generation) }
            try #require(await planned(gate, 1))
            await session.close()
            #expect(registry.removed == 1 && registry.written == 2)
            await gate.open()
            await session.observe(.inboundRequest(.tool), at: Date(), generation: generation)
            await session.toolCall(at: Date())
            await session.waits(until: nil, seenAt: nil)
            await session.waits(until: Date(), seenAt: Date())
            await session.fault(.outputFailed)
            await session.matched(path: .same, build: .same)
            #expect(await !session.ready(at: Date(), generation: generation))
            #expect(await !session.begin(handshake(), generation: generation))
            #expect(await !session.noteReady(generation))
            await session.close()
            #expect(await quiet(session))
            #expect(registry.started.value == 2 && registry.removed == 1, "the planned write was dropped and no later call writes")
            #expect(await gate.deadlines.count == 1)
            #expect(await registry.journal.events.last == .remove)
        }
    }

    @Test func aRegistryThatCannotBeWrittenIsAFaultAndNoRetryLoop() async throws {
        try await withSession { session, registry, gate in
            registry.refuse(true)
            let generation = await session.admitInitialize()
            #expect(await session.begin(handshake(), generation: generation), "the server works without its record")
            #expect(registry.written == 1)
            #expect(await session.link.registry == .unavailable)
            #expect(await session.current?.evidence == .degraded(.registryUnavailable))
            #expect(await quiet(session))
            #expect(registry.started.value == 1)
            #expect(await gate.deadlines.isEmpty, "no timer retries a registry that failed")

            registry.refuse(false)
            await session.ready(at: Date(), generation: generation)
            #expect(registry.written == 2)
            #expect(await session.link.registry == .written)
            #expect(await session.current?.evidence == .unknown)
            try #require(await planned(gate, 1))
            await gate.open()
            try #require(await eventually(10) { registry.written == 3 })
            let writes = await registry.journal.writes
            #expect(writes[1].evidence == .degraded(.registryUnavailable), "the first write that works carries the fault")
            #expect(writes[1].impulses?.contains { $0.exchange == .degradedFault(.registryUnavailable) } == true)
            #expect(writes[2].evidence == .unknown && writes[2].phase == .connected)
        }
    }

    @Test func aLateCleanupNeverBringsBackAClosedPeer() async throws {
        let store = ActivityStore(directory: TestTemp.dir())
        let own = LaunchIdentity.capture()
        let session = PeerSession(store: store, launch: own)
        let generation = await begin(session)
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
        await session.observe(.outboundTelemetry(.tool), at: Date(), generation: generation)
        // Nothing is in work that could write later.
        let load = await session.load
        #expect(!load.writing && !load.planned && load.waiting == 0)
        #expect(names(store.agentsURL).isEmpty)
    }
}
