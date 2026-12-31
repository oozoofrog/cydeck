import Darwin
import Foundation
import Testing
@testable import CydeckCore

/// One point per second that ends at `now`.
private func minute(_ cpu: [Double?], memory: Double? = 50, now: Date) throws -> [HistoryPoint] {
    try cpu.enumerated().map { i, value in
        var row: [String: Any] = ["t": ISO8601DateFormatter().string(from: now.addingTimeInterval(Double(i + 1 - cpu.count))), "memoryPressure": "normal"]
        row["cpuPercent"] = value
        row["memoryUsedPercent"] = memory
        return try JSONLinesFile.decoder.decode(HistoryPoint.self, from: JSONSerialization.data(withJSONObject: row))
    }
}

private let wholeSecond = Date(timeIntervalSince1970: 1_800_000_000)

private func repeated(_ value: Double?, _ count: Int) -> [Double?] { Array(repeating: value, count: count) }

private func calm(cpu: Double) -> Snapshot {
    var snapshot = SystemSampler().sample()
    snapshot.cpu.logicalCores = 12
    snapshot.cpu.loadAverage1m = 1
    snapshot.cpu.usagePercent = cpu
    snapshot.memory.pressure = "normal"
    snapshot.thermalState = "nominal"
    snapshot.disk = .init(mountPath: "/", totalBytes: 1 << 40, availableBytes: 1 << 39)
    snapshot.battery = nil
    snapshot.unavailable = nil
    return snapshot
}

private func normal(_ cpu: Double) -> LoadLevel { .init(state: .normal, cpuPercent: cpu, memoryUsedPercent: 50) }
private let overloaded = LoadLevel(state: .overloaded, cpuPercent: 95, memoryUsedPercent: 60)

private func structured(_ response: [String: Any]?) -> [String: Any]? {
    (response?["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
}

struct LoadAdviceTests {
    // MARK: - The last minute

    @Test func overloadIsAOneMinuteAverageOfNinetyPercent() throws {
        func load(_ cpu: [Double?], memory: Double? = 50) throws -> LoadLevel { LoadLevel.make(try minute(cpu, memory: memory, now: wholeSecond), now: wholeSecond) }
        #expect(try load(repeated(90, 90)).state == .overloaded)
        #expect(try load(repeated(89, 90)).state == .normal)
        #expect(try load(repeated(20, 90), memory: 90).state == .overloaded && load(repeated(20, 90), memory: 89).state == .normal)
        // Exactly the last minute counts: 10 s at 100 % and 50 s at 40 %.
        #expect(try load(repeated(100, 40) + repeated(40, 50)).cpuPercent == 50)
        // Ten seconds at 100 % are no overload, and an overload ends with its minute.
        #expect(try load(repeated(50, 80) + repeated(100, 10)).state == .normal)
        #expect(try load(repeated(100, 90) + repeated(85, 60)) == .init(state: .normal, cpuPercent: 85, memoryUsedPercent: 50))
        #expect(try load(repeated(20, 90), memory: 91) == .init(state: .overloaded, cpuPercent: 20, memoryUsedPercent: 91))
    }

    @Test func aReadingCountsForItsTime() throws {
        // 40 s at 100 % in readings of one second, 20 s at 10 % in readings of two seconds: 70 % by time, 78 % by count.
        let points = try minute(repeated(100, 41) + repeated(10, 20), now: wholeSecond)
        let sparse = points.prefix(41) + points.suffix(20).enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        #expect(LoadLevel.make(Array(sparse), now: wholeSecond).cpuPercent == 70)
    }

    @Test func loadWithoutAFullFreshMinuteIsUnknown() throws {
        let points = try minute(repeated(95, 90), now: wholeSecond)
        #expect(LoadLevel.make([], now: wholeSecond) == .unknown)
        #expect(LoadLevel.make(points, now: wholeSecond.addingTimeInterval(14)).state == .overloaded)
        #expect(LoadLevel.make(points, now: wholeSecond.addingTimeInterval(15)) == .unknown)
        #expect(LoadLevel.make(points, now: wholeSecond.addingTimeInterval(-2)) == .unknown)
        // One reading, or 44 s of them, does not stand for a minute. 45 s do.
        #expect(LoadLevel.make(Array(points.suffix(1)), now: wholeSecond) == .unknown)
        #expect(LoadLevel.make(Array(points.suffix(45)), now: wholeSecond) == .unknown)
        #expect(LoadLevel.make(Array(points.suffix(46)), now: wholeSecond).state == .overloaded)
        #expect(LoadLevel.make(points.enumerated().filter { $0.offset % 10 == 9 }.map(\.element), now: wholeSecond) == .unknown)
        #expect(LoadLevel.make(try minute(repeated(20, 90), memory: nil, now: wholeSecond), now: wholeSecond).state == .unknown)
        #expect(LoadLevel.make(try minute(repeated(nil, 90), now: wholeSecond), now: wholeSecond) == .init(state: .unknown, memoryUsedPercent: 50))
    }

    @Test(arguments: [300.0, 20]) func pointsFromBeforeAClockThatWasSetBackDoNotCount(step: Double) throws {
        let old = try minute(repeated(95, 90), now: wholeSecond.addingTimeInterval(step))
        func load(_ seconds: Int) throws -> LoadLevel { LoadLevel.make(old + (try minute(repeated(10, seconds), now: wholeSecond)), now: wholeSecond) }
        #expect(try load(1) == .unknown && load(10) == .unknown)
        #expect(try load(46) == .init(state: .normal, cpuPercent: 10, memoryUsedPercent: 50))
    }

    @Test func theTailHoldsAMinuteAndDamagedLinesAreLeftOut() throws {
        let home = TestTemp.dir(), store = HistoryStore(directory: home)
        #expect(LoadLevel.read(store, now: wholeSecond) == .unknown)
        // The app writes one point per second while its overlay shows, here with all its fields. 15 s at 100 % and 45 s at 80 %.
        let file = home.appendingPathComponent("history.jsonl"), lines = (0..<1800).map { i in
            #"{"batteryPercent":100,"cpuPercent":\#(i < 1755 ? "100.0" : "80.0"),"diskAvailableBytes":1915548168192,"diskReadAt":"2026-12-31T16:42:49Z","# +
                #""gpuPercent":100,"memoryPressure":"critical","memoryUsedBytes":120972175360,"memoryUsedPercent":81.4,"receivedBytesPerSecond":1250000000.0,"# +
                #""sentBytesPerSecond":1250000000.0,"t":"\#(ISO8601DateFormatter().string(from: wholeSecond.addingTimeInterval(Double(i - 1799))))"}"# + "\n"
        }
        try Data(lines.joined().utf8).write(to: file)
        let minute = LoadLevel(state: .normal, cpuPercent: 85, memoryUsedPercent: 81.4)
        #expect(LoadLevel.read(store, now: wholeSecond) == minute)
        // The app is in the middle of a line.
        try Data((lines.joined() + lines[1799].prefix(200)).utf8).write(to: file)
        #expect(LoadLevel.read(store, now: wholeSecond) == minute)
        try Data(repeating: 0xFF, count: 200_000).write(to: file)
        #expect(LoadLevel.read(store, now: wholeSecond) == .unknown)
    }

    // MARK: - Who makes the load

    @Test func everyProcessCountsInOneOfFourGroups() {
        var processes: [ProcessUsage] = [], table: [Proc.Entry] = []
        func add(_ pid: Int32, _ ppid: Int32, _ name: String, cores: Double, gib: UInt64 = 0, start: Int? = nil) {
            processes.append(.init(startToken: "\(pid)", pid: pid, name: "old name", cpuPercent: cores * 100, memoryBytes: gib << 30))
            table.append(.init(pid: pid, ppid: ppid, comm: name, startSec: start ?? Int(pid), startUsec: 0))
        }
        add(10, 1, "claude", cores: 0.5, gib: 1)
        add(11, 10, "zsh", cores: 0)
        add(12, 11, "python3", cores: 2, gib: 4)
        add(13, 11, "xcodebuild", cores: 0.5)
        add(14, 13, "xctest", cores: 3, gib: 2)
        // An agent below a job of another agent is an agent program again.
        add(15, 12, "codex", cores: 0.2)
        add(16, 15, "node", cores: 1)
        add(20, 1, "launchd_sim", cores: 0)
        add(21, 20, "SomeBuilderApp", cores: 1.5, gib: 3)
        add(30, 1, "Music", cores: 4, gib: 8)
        // Its parent pid was used again by a younger agent.
        add(5, 40, "helper", cores: 1)
        add(40, 1, "agy", cores: 0)
        // Two reused pids that name each other as the parent.
        add(50, 51, "helper", cores: 0, start: 50)
        add(51, 50, "helper", cores: 0, start: 50)
        let agents = [10, 15, 40].map { ProcessKey(pid: $0, startToken: "\($0)") }
        let makers = LoadMakers.make(processes, table: table, agents: agents)
        #expect(makers.apps == .init(cores: 5.7, memoryBytes: 9 << 30))
        #expect(makers.builds == .init(cores: 3.5, memoryBytes: 2 << 30))
        #expect(makers.simulators == .init(cores: 1.5, memoryBytes: 3 << 30))
        #expect(makers.agentJobs == .init(cores: 3, memoryBytes: 4 << 30))
        #expect(makers.text == "In use: apps 5.7 cores and 9.0 GB, builds 3.5 cores and 2.0 GB, simulators 1.5 cores and 3.0 GB, agents' jobs 3.0 cores and 4.0 GB")
        // A Start Token of another process with that pid is no agent.
        #expect(LoadMakers.make(processes, table: table, agents: [ProcessKey(pid: 10, startToken: "1")]).agentJobs == .init())
    }

    // MARK: - The number and the text

    @Test func parallelJobsAreTheFreeCoresOfTheLastMinute() throws {
        func room(_ load: LoadLevel, second: Double? = 0, pressure: String = "normal") -> LoadRoom? { LoadRoom(load, second: second, cores: 12, pressure: pressure) }
        #expect(room(normal(0))?.parallelJobs == 12 && room(normal(30))?.parallelJobs == 8 && room(normal(75))?.parallelJobs == 3)
        #expect(room(normal(89))?.parallelJobs == 1 && room(normal(99))?.parallelJobs == 1 && room(overloaded)?.parallelJobs == 1)
        #expect(room(normal(30), pressure: "warning")?.parallelJobs == 4 && room(normal(30), pressure: "critical")?.parallelJobs == 1)
        // The second that was just measured counts only when the minute was not recorded.
        #expect(room(normal(30), second: 99)?.source == .lastMinute)
        let second = try #require(room(.unknown, second: 50))
        #expect(second.parallelJobs == 6 && second.source == .lastSecond)
        #expect(second.advice(caution: false) == "Use at most 6 parallel jobs (CPU 50% in the last second, the minute was not recorded).")
        #expect(room(.unknown, second: nil) == nil)
    }

    @Test func aFullMemoryLeavesOneJobAndIsTheReason() {
        func check(_ load: LoadLevel, second: Double?, pressure: String = "normal", _ source: LoadRoom.Source, _ reason: String) {
            let room = LoadRoom(load, second: second, cores: 12, pressure: pressure)
            #expect(room?.parallelJobs == 1 && room?.source == source)
            #expect(room?.advice(caution: true) == "Use at most 1 parallel job (\(reason)). If the job can wait, start it later.")
        }
        let memory = LoadLevel(state: .overloaded, memoryUsedPercent: 95)
        check(memory, second: nil, .lastMinute, "memory 95% over the last minute, overloaded")
        check(memory, second: 20, .lastMinute, "memory 95% over the last minute, overloaded")
        check(.init(state: .overloaded, cpuPercent: 10, memoryUsedPercent: 95), second: 20, .lastMinute, "CPU 10% and memory 95% over the last minute, overloaded")
        check(.unknown, second: nil, pressure: "critical", .lastSecond, "memory pressure critical")
        check(.unknown, second: 20, pressure: "critical", .lastSecond, "CPU 20% in the last second, the minute was not recorded, memory pressure critical")
    }

    @Test(arguments: [1, 2, 11, 12]) func aJobCanStartLaterWhenFewerThanHalfOfTheCoresAreFree(cores: Int) throws {
        func later(_ cpu: Double) throws -> Bool {
            try #require(LoadRoom(normal(cpu), second: nil, cores: cores, pressure: "normal")).advice(caution: false).contains("start it later")
        }
        #expect(try !later(50) && later(50.1) && later(80))
    }

    @Test func heavyWorkSaysWhatTheAgentCanDo() {
        func heavy(_ load: LoadLevel, cpu: Double) -> Diagnosis { Diagnosis.make(purpose: "heavy_work", snapshot: calm(cpu: cpu), top: [], load: load, makers: .init()) }
        let quiet = heavy(normal(30), cpu: 20)
        #expect(quiet.readiness == "ready" && quiet.parallelJobs == 8 && quiet.parallelJobsSource == "last_minute" && quiet.makers != nil)
        #expect(quiet.advice == "Use at most 8 parallel jobs (CPU 30% over the last minute).")
        #expect(quiet.summaryLine.hasPrefix("heavy_work: no clear issue, readiness ready. \(quiet.advice!) In use: apps 0.0 cores"))
        let busy = heavy(normal(80), cpu: 80)
        #expect(busy.readiness == "ready" && busy.advice == "Use at most 2 parallel jobs (CPU 80% over the last minute). If the job can wait, start it later.")
        let full = heavy(overloaded, cpu: 20)
        #expect(full.readiness == "caution" && full.evidence.map(\.metric) == ["cpuAverage"] && full.parallelJobs == 1)
        #expect(full.advice == "Use at most 1 parallel job (CPU 95% over the last minute, overloaded). If the job can wait, start it later.")
        #expect(full.summaryLine.hasPrefix("heavy_work: issue detected, readiness caution. \(full.advice!) Findings: overloaded: CPU 95%"))
        #expect(full.summaryLine.contains("agents' jobs 0.0 cores"))
        #expect(heavy(.init(state: .overloaded, cpuPercent: 20, memoryUsedPercent: 92), cpu: 20).evidence.map(\.metric) == ["memoryAverage"])
        // Another finding is a reason to wait too, with most cores free.
        var small = calm(cpu: 20)
        small.disk = .init(mountPath: "/", totalBytes: 1 << 40, availableBytes: 1 << 30)
        let disk = Diagnosis.make(purpose: "heavy_work", snapshot: small, top: [], load: normal(30))
        #expect(disk.readiness == "caution" && disk.advice == "Use at most 8 parallel jobs (CPU 30% over the last minute). If the job can wait, start it later.")
        // Without a recorded minute the verdict is the one of the second, as before.
        let alone = heavy(.unknown, cpu: 50)
        #expect(alone.readiness == "ready" && alone.parallelJobs == 6 && alone.parallelJobsSource == "last_second")
    }

    @Test func aMissingCPUReadingGivesNoNumber() {
        var snapshot = calm(cpu: 0)
        snapshot.unavailable = ["cpu"]
        let result = Diagnosis.make(purpose: "heavy_work", snapshot: snapshot, top: [])
        #expect(result.readiness == "unknown" && result.parallelJobs == nil && result.advice == "How many parallel jobs fit is unknown.")
    }

    @Test func aSlowdownDiagnosisStaysAsItWas() {
        let result = Diagnosis.make(purpose: "slowdown", snapshot: calm(cpu: 20), top: [])
        #expect(result.load == nil && result.parallelJobs == nil && result.parallelJobsSource == nil && result.makers == nil && result.advice == nil)
        #expect(result.summaryLine == "slowdown: no clear issue")
        // With evidence too, and the last minute adds none.
        let busy = Diagnosis.make(purpose: "slowdown", snapshot: calm(cpu: 99), top: [], load: overloaded)
        #expect(busy.evidence.map(\.metric) == ["cpu"] && busy.summaryLine == "slowdown: issue detected — CPU 99% busy across 12 cores")
    }

    @Test func preflightGivesTheSameNumber() {
        func preflight(_ load: LoadLevel) -> Preflight { Preflight.assess(calm(cpu: 20), cpu: 20, load: load, at: Date(), start: Proc.nowNs()) }
        let full = preflight(overloaded), diagnosis = Diagnosis.make(purpose: "heavy_work", snapshot: calm(cpu: 20), top: [], load: overloaded)
        #expect(full.readiness == "caution" && full.parallelJobs == 1 && full.advice == diagnosis.advice && full.signals.map(\.metric) == ["cpuAverage"])
        #expect(full.context == "cpuAverage 95.0 (>=90.0 percent). Use at most 1 parallel job. If the job can wait, start it later (wait_for or cydeck wait). "
            + "Details: diagnose_system or cydeck diagnose, purpose heavy_work.")
        #expect(preflight(normal(30)).parallelJobs == 8 && preflight(normal(30)).readiness == "ready")
        // One reading of the app is not enough for a number. The text says who gives it.
        let unknown = preflight(.unknown)
        #expect(unknown.parallelJobs == nil && unknown.advice == nil && unknown.context.contains("how many parallel jobs fit"))
        let memory = preflight(.init(state: .overloaded, memoryUsedPercent: 95))
        #expect(memory.parallelJobs == 1 && memory.context.contains("Use at most 1 parallel job."))
    }

    @Test func instructionsLeadToTheDiagnosisBeforeAHeavyJob() throws {
        // Codex 0.180.0 shows its model the first line, up to 194 characters, and nothing else.
        let first = try #require(MCPServer.instructions.split(separator: "\n").first)
        #expect(first.count <= 190 && first.hasPrefix("Before a build, tests or heavy job") && first.hasSuffix(" Current user only."))
        #expect(first.contains(": diagnose_system (purpose heavy_work says how many parallel jobs fit now)"))
    }

    @Test func theServerReadsTheRecordedMinute() async throws {
        let home = TestTemp.dir(), store = HistoryStore(directory: home), h = MCPHarness(home: home)
        await h.initialize()
        for point in try minute(repeated(97, 90), now: Date()) { try store.record(point) }
        // This process stands for an agent that is connected, and the command below it for its job.
        let job = try ProbeChild(URL(fileURLWithPath: "/bin/cat"), []), token = String(try #require(Proc.usage(getpid())).start)
        var peer = ActivityStore.Presence(name: "agent", pid: getpid(), client: "agent", connectedAt: Date(), lastSeen: Date(), startToken: token)
        peer.schema = ActivityStore.Presence.schemaVersion
        peer.peerID = UUID().uuidString
        peer.bootID = Alerts.bootID()
        peer.agentPid = getpid()
        peer.agentStartToken = token
        try #require(ActivityStore(directory: home).writePeer(peer))
        h.call(1, "diagnose_system", ["purpose": "heavy_work"])
        let answer = try #require(structured(await h.response(1)))
        #expect(answer["readiness"] as? String == "caution" && answer["parallelJobs"] as? Int == 1 && answer["parallelJobsSource"] as? String == "last_minute")
        #expect((answer["load"] as? [String: Any])?["state"] as? String == "overloaded")
        for group in ["apps", "agentJobs"] {
            #expect(((answer["makers"] as? [String: Any])?[group] as? [String: Any])?["memoryBytes"] as? UInt64 ?? 0 > 0, "\(group)")
        }
        job.closeInput()
        h.call(2, "diagnose_system")
        #expect(structured(await h.response(2))?["parallelJobs"] == nil)
        h.close()
        #expect(await h.ended(within: 5))
    }
}
