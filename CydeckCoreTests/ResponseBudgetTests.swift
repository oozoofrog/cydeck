import Darwin
import Foundation
import Testing
@testable import CydeckCore

@Test func historyBudgetRetainsWholeWindowAndMatchingText() async throws {
    try await waitForFreeThreads()
    let dir = TestTemp.dir()
    let now = Date()
    var point = HistoryPoint(snapshot: SystemSampler().sample())
    point.cpuPercent = 98
    point.memoryUsedPercent = 95
    point.memoryPressure = "critical"
    point.receivedBytesPerSecond = 1_000_000_000
    point.sentBytesPerSecond = 2_000_000_000
    point.batteryPercent = 15
    var history = Data()
    for i in 0..<HistoryStore.capacity {
        point.t = now.addingTimeInterval(Double(i - HistoryStore.capacity + 1) * 2)
        try history.append(JSONLinesFile.encoder.encode(point))
        history.append(10)
    }
    try history.write(to: dir.appendingPathComponent("history.jsonl"))
    let harness = MCPHarness(home: dir)
    defer { harness.close() }
    await harness.initialize()
    for count in [10, 60] {
        harness.call(count, "get_stats_history", ["minutes": 60, "maxPoints": count])
        let result = try #require(await harness.response(count)?["result"] as? [String: Any])
        let body = try #require(result["structuredContent"] as? [String: Any])
        let text = try #require((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        let data = try #require(text.split(separator: "\n").last.map { Data($0.utf8) })
        #expect(data.count <= 4096)
        #expect(try (JSONSerialization.jsonObject(with: data) as? NSDictionary) == body as NSDictionary)
        let summary = try #require(body["summary"] as? [String: Any])
        let points = try #require(summary["points"] as? [[String: Any]])
        #expect(points.count + (summary["pointsOmitted"] as? Int ?? 0) == count)
        #expect(points.last?["t"] as? String == summary["to"] as? String)
        #expect(summary["sampleCount"] as? Int == HistoryStore.capacity)
        for key in ["cpuPercent", "memoryUsedPercent", "receivedBytesPerSecond", "sentBytesPerSecond"] {
            #expect((summary[key] as? [String: Double])?.keys.sorted() == ["average","max","min"])
        }
        let formatter = ISO8601DateFormatter()
        let dates = points.compactMap { ($0["t"] as? String).flatMap(formatter.date(from:)) }
        let gaps = zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) }
        #expect(dates.count == points.count && (gaps.max() ?? 0) - (gaps.min() ?? 0) <= 2)
        #expect(points.allSatisfy { $0["memoryUsedBytes"] == nil })
        if count == 10 { #expect(summary["pointsOmitted"] == nil) }
        #expect((await harness.line(count)?.utf8.count ?? Int.max) <= 9216)
    }
}

/// The tools size an answer with the short text, so an answer that fits with that text is sent and not refused.
@Test func anAnswerThatFitsWithTheShortTextIsSent() throws {
    let h = MCPHarness()
    defer { h.close() }
    var atTheLimit = 0
    for width in 1...2000 {
        // JSONSerialization writes 34.7 as 34.700000000000003.
        let report = AgentSessions(observedAt: Date(timeIntervalSince1970: 0), caller: String(repeating: "c", count: width), sessions: [],
                                   recentCalls: [], busy: [.init(pid: 1, startToken: "1", name: "w", cpuPercent: 34.7, memoryBytes: 1)])
        func answer(_ text: String) throws -> [String: Any] { try ["jsonrpc": "2.0", "id": 1, "result": h.server.leanResult(text, report)] }
        let full = try answer("Agent sessions and recent calls."), short = MCPServer.encodeLine(try answer("Result details follow."))
        guard MCPServer.encodeLine(full).count > MCPServer.maxResponseBytes, short.count <= MCPServer.maxResponseBytes else { continue }
        atTheLimit += 1
        #expect(MCPServer.line(full, toolCall: true) == short, "width \(width)")
    }
    #expect(atTheLimit > 0)
}

/// The session list gives up calls, then lower ranks, then other sessions: the busiest process and the caller stay together.
@Test func theSessionListKeepsTheBusiestProcessAndTheCaller() throws {
    let h = MCPHarness()
    defer { h.close() }
    let now = Date()
    var report = AgentSessions(
        observedAt: now, caller: "probe-7",
        sessions: (0..<8).map { .init(name: "probe-\($0)", serverPid: Int32($0 + 100), client: "probe", connectedAt: now, lastSeen: now,
                                      agentPid: 50, agentStartToken: "1798069821750000", agentName: "agent") },
        recentCalls: (0..<20).map { .init(date: now.addingTimeInterval(-Double($0)), agent: "probe-7", tool: "get_agent_sessions") },
        busy: (1...15).map { .init(pid: Int32($0), startToken: "1798069821750000", name: String(repeating: "n", count: 32),
                                   cpuPercent: 100.1 - Double($0), memoryBytes: 1 << 30, agentPid: 50) })
    let calls = report.recentCalls.map(\.date)
    try report.fit { step in
        #expect(step.recentCalls.map(\.date) == Array(calls.prefix(step.recentCalls.count)), "the oldest call goes first")
        #expect(step.busyOmitted == nil || step.recentCalls.isEmpty, "calls go before processes")
        #expect(step.sessionsOmitted == nil || step.busy?.count == 1, "processes go before sessions")
        let answer: [String: Any] = try ["jsonrpc": "2.0", "id": 1, "result": h.server.leanResult("Agent sessions and recent calls.", step)]
        return MCPServer.encodeLine(answer).count <= MCPServer.maxResponseBytes
    }
    #expect(report.busy?.map(\.pid) == [1] && report.busyOmitted == 14)
    #expect(report.sessions.contains { $0.name == "probe-7" } && report.sessions.count + (report.sessionsOmitted ?? 0) == 8)
    #expect(report.recentCalls.isEmpty && report.recentCallsOmitted == 20 && report.truncated)
}

/// The answer that a client receives for `report`. An error in place of the list is a failure.
private func sessionAnswer(_ server: MCPServer, _ report: AgentSessions, id: Int = 1) throws -> (line: Data, body: [String: Any]) {
    let line = MCPServer.line(try server.sessionsResponse(report, id: id), toolCall: true)
    let result = try #require((JSONSerialization.jsonObject(with: line) as? [String: Any])?["result"] as? [String: Any])
    #expect(result["isError"] as? Bool == false)
    return (line, try #require(result["structuredContent"] as? [String: Any], "\(String(decoding: line, as: UTF8.self))"))
}

/// `count` sessions, oldest first. Session i has server pid 100 + i and agent pid 1000 + i, and nothing called Cydeck since it connected.
private func sessionReport(_ count: Int, caller: Int, title: (Int) -> String, path: String = "agent") -> AgentSessions {
    let start = Date(timeIntervalSince1970: 1_798_000_000)
    return AgentSessions(observedAt: start.addingTimeInterval(90_000), caller: title(caller), sessions: (0..<count).map { i in
        let date = start.addingTimeInterval(Double(i))
        return .init(name: title(i), serverPid: Int32(100 + i), client: title(i), connectedAt: date, lastSeen: date,
                     agentPid: Int32(1000 + i), agentStartToken: "1974864634992", agentName: path)
    }, recentCalls: [])
}

@Test(arguments: [1, 2, 8, 24, 100]) func aSessionListOfAnyLengthIsAnAnswerWithCounts(count: Int) throws {
    let h = MCPHarness()
    defer { h.close() }
    let korean = "세션 제목이 아주 길어서 한 줄에 다 들어가지 않는 경우를 확인합니다"
    let names = [("s", "agent"), (String(repeating: "t", count: 120), "/Users/someone/개발/" + String(repeating: "p", count: 220)),
                 (korean, String(repeating: "가", count: 85)), (korean.decomposedStringWithCanonicalMapping, "agent"),
                 (String(repeating: "\"\\", count: 60), String(repeating: "\"", count: 255))]
    let caller = count / 2
    for (title, path) in names {
        for shape in ["list", "busy", "origin"] {
            var report = sessionReport(count, caller: caller, title: { "\($0) \(title)" }, path: path)
            report.recentCalls = (0..<20).map { .init(date: report.observedAt.addingTimeInterval(-Double($0)), agent: title, tool: "wait_for") }
            let node = OriginSnapshot.Node(pid: 1, startToken: "1974864634992", name: path)
            if shape != "list" {
                report.busy = (1...15).map { .init(chain: shape == "origin" ? Array(repeating: node, count: 9) : nil, pid: Int32($0), startToken: "1974864634992",
                                                   name: path, cpuPercent: 34.7, memoryBytes: 1 << 34, unattributed: "no_agent_ancestor") }
            }
            let label: Comment = "\(count) \(shape) \(title.prefix(8)) \(path.prefix(8))"
            let (line, body) = try sessionAnswer(h.server, report)
            #expect(line.count <= MCPServer.maxResponseBytes, label)
            func shown(_ key: String) -> Int { (body[key] as? [Any])?.count ?? 0 }
            func omitted(_ key: String) -> Int { body[key + "Omitted"] as? Int ?? 0 }
            #expect(shown("sessions") + omitted("sessions") == count, label)
            #expect(shown("recentCalls") + omitted("recentCalls") == 20, label)
            #expect(shown("busy") + omitted("busy") == (report.busy?.count ?? 0), label)
            let rows = try #require(body["sessions"] as? [[String: Any]])
            let own = try #require(rows.first { $0["serverPid"] as? Int == 100 + caller }, label)
            var uncut = body
            uncut["truncated"] = false
            let whole = try JSONSerialization.jsonObject(with: MCPServer.encoder.encode(report)) as? NSDictionary
            #expect(body["truncated"] as? Bool == (whole != uncut as NSDictionary), label)
            if shape == "origin" {
                #expect(body["omittedRows"] as? Int == body["busyOmitted"] as? Int, label)
                for row in try #require(body["busy"] as? [[String: Any]]) {
                    #expect(try #require(row["chain"] as? [Any]).count + (row["omittedNodes"] as? Int ?? 0) == 9, label)
                }
            }
            #expect(own["name"] as? String == body["caller"] as? String, label)
            if shape != "list" { #expect(((body["busy"] as? [[String: Any]])?.first?["pid"] as? Int) == 1, label) }
            // Only a name that is still too long beside the last session and process is cut, and "…" marks the cut.
            let last = rows.count == 1 && shown("busy") <= 1
            for row in body["busy"] as? [[String: Any]] ?? [] {
                let text = try #require(row["name"] as? String)
                #expect(text == path || (last && text.hasSuffix("…") && path.hasPrefix(text.dropLast())), label)
            }
            for (key, whole) in [("name", "\(caller) \(title)"), ("client", "\(caller) \(title)"), ("agentName", path)] {
                let text = try #require(own[key] as? String)
                #expect(text == whole || (last && text.hasSuffix("…") && whole.hasPrefix(text.dropLast())), label)
            }
        }
    }
}

@Test(arguments: [true, false]) func theSessionListIsWholeAtTheLimitAndLosesOneItemOneByteAbove(calls: Bool) throws {
    let h = MCPHarness()
    defer { h.close() }
    var report = sessionReport(5, caller: 0, title: { "\($0) 한국어 세션 제목" })
    if calls { report.recentCalls = (0..<2).map { .init(date: report.observedAt.addingTimeInterval(-Double($0)), agent: "한국어", tool: "wait_for") } }
    var found: Set<Int> = []
    // One more byte in a name adds two to the line, one more digit in the id adds one.
    for width in 0..<2000 where found.count < 2 {
        report.sessions[0].client = String(repeating: "c", count: width)
        for id in [1, 10, 100] {
            let whole = MCPServer.encodeLine(["jsonrpc": "2.0", "id": id, "result": try h.server.leanResult("Result details follow.", report)])
            guard whole.count == 4096 || whole.count == 4097, found.insert(whole.count).inserted else { continue }
            let (line, body) = try sessionAnswer(h.server, report, id: id)
            if whole.count == 4096 {
                #expect(line == whole)
                #expect(body["truncated"] as? Bool == false)
            } else {
                #expect(line.count <= 4096 && body["truncated"] as? Bool == true)
                #expect(body["recentCallsOmitted"] as? Int == (calls ? 1 : nil))
                #expect(body["sessionsOmitted"] as? Int == (calls ? nil : 1))
            }
        }
    }
    #expect(found == [4096, 4097])
}

@Test func theCallerAndTheSessionsThatWorkOrWaitKeepTheirPlace() throws {
    let h = MCPHarness()
    defer { h.close() }
    var report = sessionReport(24, caller: 23, title: { "session-\($0)" })
    report.sessions[22].lastSeen = report.observedAt
    report.waiting = ["session-9"]
    func names(_ report: AgentSessions) throws -> [String] {
        try #require(sessionAnswer(h.server, report).body["sessions"] as? [[String: Any]]).compactMap { $0["name"] as? String }
    }
    #expect(try names(report).starts(with: ["session-23", "session-9", "session-22", "session-21"]))
    report.busy = [(1, nil), (2, 1004), (3, 1002), (4, 1004)].map { pid, agent in
        .init(pid: pid, startToken: "1", name: "worker", cpuPercent: 100 - Double(pid), memoryBytes: 1, agentPid: agent,
              unattributed: agent == nil ? "no_agent_ancestor" : nil)
    }
    #expect(try names(report).starts(with: ["session-23", "session-4", "session-2", "session-9", "session-22"]))
    // A list that fits keeps the order of connection.
    report.sessions = Array(report.sessions.suffix(3))
    #expect(try names(report) == ["session-21", "session-22", "session-23"])
}

@Test func aCallWithSixtyLiveSessionsReturnsTheCallerAndTheSessionThatWaits() async throws {
    let dir = TestTemp.dir()
    let store = ActivityStore(directory: dir)
    let token = try #require(Proc.usage(getpid())).start
    for i in 0..<60 {
        store.updatePresence(.init(name: "\(i) 한국어로 쓴 긴 세션 제목", pid: getpid(), client: "client", connectedAt: Date(),
                                   lastSeen: Date().addingTimeInterval(i < 3 ? -50 : 60), startToken: String(token)))
    }
    // Session 0 can still wait, and so can session 1, where a subagent made the later call. The wait of session 2 is over.
    for (i, tool, age) in [(2, "wait_for", 70.0), (0, "wait_for", 40), (1, "wait_for", 40), (1, "get_system_stats", 30)] {
        store.record(.init(date: Date().addingTimeInterval(-age), agent: "\(i) 한국어로 쓴 긴 세션 제목", tool: tool))
    }
    let harness = MCPHarness(home: dir)
    defer { harness.close() }
    await harness.initialize()
    for (id, attribute) in [(10, false), (11, true)] {
        harness.call(id, "get_agent_sessions", ["attribute": attribute])
        let result = try #require(await harness.response(id)?["result"] as? [String: Any])
        let body = try #require(result["structuredContent"] as? [String: Any], "\(result)")
        let rows = try #require(body["sessions"] as? [[String: Any]])
        #expect(rows.first?["name"] as? String == body["caller"] as? String && body["caller"] != nil)
        #expect(Set(rows.dropFirst().prefix(2).compactMap { ($0["name"] as? String)?.prefix(2) }) == ["0 ", "1 "])
        #expect(!rows.contains { ($0["name"] as? String)?.hasPrefix("2 ") == true } && body["waiting"] == nil)
        #expect(rows.count + (body["sessionsOmitted"] as? Int ?? 0) == 61)
        #expect((await harness.line(id)?.utf8.count ?? .max) <= MCPServer.maxResponseBytes)
    }
}

private func checkBudget(_ rpc: [String: Any], strict: Bool = false, summary: String? = nil) throws -> [String: Any] {
    typealias Object = [String: Any]
    let line = MCPServer.line(rpc, toolCall: true)
    #expect(line.count <= (strict ? 4096 : 9216))
    let message = try #require(JSONSerialization.jsonObject(with: line) as? Object)
    let result = try #require(message["result"] as? Object)
    #expect(result["isError"] as? Bool == false)
    let body = try #require(result["structuredContent"] as? Object)
    let text = try #require((result["content"] as? [Object])?.first?["text"] as? String)
    let parts = try #require(text.range(of: "\n\n", options: .backwards))
    #expect(text[..<parts.lowerBound].utf8.count <= 512)
    if let summary { #expect(text[..<parts.lowerBound] == summary) }
    let data = Data(text[parts.upperBound...].utf8)
    #expect(data.count <= 4096)
    #expect(try (JSONSerialization.jsonObject(with: data) as? NSDictionary) == body as NSDictionary)
    #expect(MCPServer.line(rpc, toolCall: true) == line)
    return body
}

@Test func worstCaseToolPayloadsRetainTheirFactsAndRankOrder() async throws {
    typealias Object = [String: Any]
    let h = MCPHarness()
    defer { h.close() }
    let server = h.server
    func simple<T: Encodable>(_ summary: String, _ value: T) throws -> Object {
        try checkBudget(["jsonrpc": "2.0", "id": 1, "result": server.leanResult(summary, value)])
    }
    let rows: [ProcessUsage] = (1...50).map { (i: Int) -> ProcessUsage in
        let bytes: UInt64 = 10_000_000_000 - UInt64(i)
        return ProcessUsage(startToken: String(i), ppid: 1, pid: Int32(i + 10), name: String(repeating: "z", count: 255),
                     cpuPercent: Double(1000 - i), memoryBytes: bytes)
    }
    // Fixed readings with the fields of a first sample. The length of live ones changes with the Mac, and the rows fit only just.
    var sample = Snapshot(timestamp: Date(timeIntervalSince1970: 1_798_000_000), sampleIntervalSeconds: 0,
                          cpu: .init(usagePercent: 99, userPercent: 61.4, systemPercent: 37.6, logicalCores: 12,
                                     loadAverage1m: 36, loadAverage5m: 11.05, loadAverage15m: 10.32),
                          memory: .init(totalBytes: 25_769_803_776, usedBytes: 18_032_885_760, appBytes: 8_088_076_288, wiredBytes: 5_451_595_776,
                                        compressedBytes: 4_493_213_696, cachedBytes: 6_126_534_656, swapUsedBytes: 11_705_843_712, pressure: "critical"),
                          disk: .init(mountPath: "/", totalBytes: 20 << 30, availableBytes: 1024),
                          network: .init(receivedBytesPerSecond: 0, sentBytesPerSecond: 0, receivedTotalBytes: 2_096_974_848,
                                         sentTotalBytes: 843_419_648, interfaces: ["en0", "en1", "en11"]),
                          uptimeSeconds: 412_683, thermalState: "critical")
    sample.battery = .init(percent: 1, isCharging: false, powerSource: "Battery Power")
    sample.gpu = .init(usagePercent: 56, rendererPercent: 51, tilerPercent: 16, memoryInUseBytes: 1_700_511_744, memoryAllocatedBytes: 4_206_034_944, name: "Apple M4 Pro")
    sample.sensors = .init(fans: [.init(rpm: 1348, minRPM: 1000, maxRPM: 4900)], cpuTempCelsius: 94.3, gpuTempCelsius: 76.5, ssdTempCelsius: 58.8,
                           systemWatts: 59.21, activeExternalPorts: 26)
    sample.topProcesses = Array(rows.prefix(5))
    let full = try checkBudget(server.snapshotResponse(sample, since: nil, id: 1))
    #expect(full["topProcessesOmitted"] as? Int == 0 && (full["topProcesses"] as? [Object])?.count == 5)
    for sort in ProcessSort.allCases {
        for n in [10, 50] {
            let out = try checkBudget(server.topResponse(Array(rows.prefix(n)), sort: sort, id: 1))
            let repeated = try checkBudget(server.topResponse(Array(rows.prefix(n)), sort: sort, id: 1))
            #expect((out as NSDictionary).isEqual(to: repeated))
            let shown = try #require(out["processes"] as? [Object])
            #expect(shown.compactMap { $0["pid"] as? Int32 } == rows.prefix(shown.count).map(\.pid))
            #expect(shown.count + (out["processesOmitted"] as? Int ?? 0) == n)
            if n == 10 { #expect(shown.count == 10) }
        }
    }
    let share = LoadMakers.Share(cores: 123.4, memoryBytes: 123_456_789_012)
    let diagnosis = Diagnosis.make(purpose: "heavy_work", snapshot: sample, top: rows,
                                   load: .init(state: .overloaded, cpuPercent: 99.9, memoryUsedPercent: 99.9),
                                   makers: .init(apps: share, builds: share, simulators: share, agentJobs: share))
    // The summary does not fit, so the text is the advice alone.
    let facts = try checkBudget(["jsonrpc": "2.0", "id": 1, "result": server.leanResult(diagnosis.summaryLine, diagnosis)], strict: true, summary: diagnosis.advice)
    #expect(facts["readiness"] as? String == "caution" && (facts["evidence"] as? [Object])?.count == 4)
    // Three names of 255 bytes do not fit next to the makers. The number and the makers stay.
    let omitted = try #require(facts["topProcessesOmitted"] as? Int)
    #expect(omitted > 0 && ((facts["topProcesses"] as? [Object])?.count ?? 0) + omitted == 3)
    #expect(facts["parallelJobs"] as? Int == 1 && (facts["makers"] as? Object)?.count == 4 && facts["advice"] as? String == diagnosis.advice)
    let slowdown = Diagnosis.make(purpose: "slowdown", snapshot: sample, top: rows)
    #expect((try simple(slowdown.summaryLine, slowdown)["topProcesses"] as? [Object])?.count == 3)
    let wait = WaitResult(state: "timed_out", condition: "cpu_idle", elapsedSeconds: 20, timeoutSeconds: 20,
                          culprits: rows.prefix(3).map { .init(startToken: $0.startToken, ppid: 1, pid: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent) })
    let outcome = try simple(wait.summaryLine, wait)
    #expect((outcome["culprits"] as? [Object])?.count == 3 && outcome["state"] as? String == "timed_out")
    let path = "/" + String(repeating: "p", count: 1023)
    var env = await EnvironmentProbe.collect(includeToolchain: false)
    env.toolchain = .init(developerDir: path, developerDirSource: "DEVELOPER_DIR",
                          errors: ["unavailable toolchain"], checkedAt: Date())
    let environment = try simple(env.summaryLine, env)
    #expect((environment["toolchain"] as? Object)?["developerDir"] as? String == path)
    let found = FindResult(observedAt: Date(), scope: "current_user", selector: "path",
                           processes: rows.prefix(15).map { .init(pid: $0.pid, startToken: $0.startToken, name: $0.name,
                                                             ppid: 1, footprintBytes: $0.memoryBytes, path: path) }, matched: 15, truncated: false)
    let matches = try checkBudget(server.findResponse(found, id: 1), strict: true)
    #expect((matches["processes"] as? [Object] ?? []).count + (matches["processesOmitted"] as? Int ?? 0) == 15)
    let repeated = try checkBudget(server.findResponse(found, id: 1), strict: true)
    #expect((matches as NSDictionary).isEqual(to: repeated))
    #expect(matches["matched"] as? Int == 15)
}

struct SystemStatsBudgetTests {
    typealias Object = [String: Any]

    private func snapshot() -> Snapshot {
        let leaders = (0..<5).map { i -> ProcessUsage in
            ProcessUsage(startToken: String(1_798_069_821_750_000 + i), ppid: 12345, pid: Int32(54321 + i),
                         name: "Worker \(i) — Background Compilation Service", cpuPercent: 80.7 - Double(i),
                         memoryBytes: 2_345_678_912)
        }
        return Snapshot(
            timestamp: Date(timeIntervalSince1970: 1_798_000_000), sampleIntervalSeconds: 0.508,
            cpu: .init(usagePercent: 40.9, userPercent: 31.7, systemPercent: 9.2, logicalCores: 12,
                       loadAverage1m: 7.32, loadAverage5m: 6.17, loadAverage15m: 5.93,
                       pCorePercent: 50.2, eCorePercent: 22.3, pCoreCount: 8, eCoreCount: 4),
            gpu: .init(usagePercent: 28, rendererPercent: 19, tilerPercent: 12, memoryInUseBytes: 1_700_511_744,
                       memoryAllocatedBytes: 4_206_034_944, name: "Apple M4 Pro"),
            memory: .init(totalBytes: 25_769_803_776, usedBytes: 18_032_885_760, appBytes: 8_088_076_288,
                          wiredBytes: 5_451_595_776, compressedBytes: 4_493_213_696, cachedBytes: 6_126_534_656,
                          swapUsedBytes: 11_705_843_712, pressure: "normal"),
            disk: .init(mountPath: "/", totalBytes: 494_384_795_648, availableBytes: 150_577_549_312,
                        availableForImportantUsageBytes: 160_577_549_312, readBytesPerSecond: 1_482_752, writeBytesPerSecond: 873_416),
            network: .init(receivedBytesPerSecond: 546_780, sentBytesPerSecond: 195_687, receivedTotalBytes: 120_096_974_848,
                           sentTotalBytes: 31_843_419_648, interfaces: ["en0", "en1", "en11"]),
            uptimeSeconds: 412_683, thermalState: "nominal", topProcesses: leaders,
            sensors: .init(fans: [.init(rpm: 1348, minRPM: 1000, maxRPM: 4900)], cpuTempCelsius: 80.7,
                           gpuTempCelsius: 65.8, ssdTempCelsius: 40.9, systemWatts: 42.21, activeExternalPorts: 26))
    }

    private func response(_ sample: Snapshot, server: MCPServer, since: String? = nil) throws -> Object {
        let rpc = try server.snapshotResponse(sample, since: since, id: 1)
        let body = try checkBudget(rpc, strict: true)
        let line = MCPServer.line(rpc, toolCall: true)
        let result = try #require(rpc["result"] as? Object)
        let data = try #require((result["structuredContent"] as? RawJSON)?.data)
        #expect(data.count <= 4096)
        #expect(line.range(of: data) != nil)
        if let rows = body["topProcesses"] as? [Object] {
            print("get_system_stats structured=\(data.count) line=\(line.count) leaders=\(rows.count) omitted=\(body["topProcessesOmitted"] as? Int ?? 0)")
        }
        return body
    }

    @Test func fullSnapshotKeepsAllCPULeaders() throws {
        let harness = MCPHarness()
        defer { harness.close() }
        let sample = snapshot()
        let body = try response(sample, server: harness.server)
        let rows = try #require(body["topProcesses"] as? [Object])
        #expect(rows.count == 5)
        #expect(body["topProcessesOmitted"] as? Int == 0)
        #expect(rows.compactMap { $0["pid"] as? Int32 } == sample.topProcesses?.map(\.pid))
        #expect(rows.compactMap { $0["startToken"] as? String } == sample.topProcesses?.compactMap(\.startToken))
        #expect(rows.allSatisfy { $0["ppid"] as? Int == 12345 && $0["memoryBytes"] as? UInt64 == 2_345_678_912 })
        #expect(rows.first?["cpuPercent"] as? Double == 80.7)
        #expect((body["cpu"] as? Object)?["usagePercent"] as? Double == 40.9)
        let sensors = try #require(body["sensors"] as? Object)
        #expect(sensors["activeExternalPorts"] as? Int == 26)
        #expect((sensors["fans"] as? [Object])?.first?["rpm"] as? Int == 1348)
        #expect((body["gpu"] as? Object)?["usagePercent"] as? Int == 28)
        #expect((body["gpu"] as? Object)?["name"] == nil)
        let cursor = try #require(body["cursor"] as? String)
        let delta = try response(sample, server: harness.server, since: cursor)
        #expect((delta["unchanged"] as? [String])?.contains("topProcesses") == true)
        #expect((delta["gpu"] as? Object)?["name"] as? String == sample.gpu?.name)
    }

    @Test(arguments: 0...5) func availableLeadersWithAdditionalHardware(count: Int) throws {
        let harness = MCPHarness()
        defer { harness.close() }
        var sample = snapshot()
        sample.topProcesses = sample.topProcesses?.prefix(count).map { row in
            var row = row
            row.name = "긴프로세스이름을가진백그라운드컴파일서비스-\(row.pid)"
            return row
        }
        sample.sensors?.cpuWatts = 13.1042
        sample.sensors?.gpuWatts = 4.1203
        sample.sensors?.dramWatts = 2.1071
        sample.sensors?.aneWatts = 0.0123
        sample.battery = .init(percent: 72, isCharging: false, powerSource: "Battery Power", minutesRemaining: 234)
        let body = try response(sample, server: harness.server)
        let rows = try #require(body["topProcesses"] as? [Object])
        #expect(rows.count == count)
        #expect(rows.allSatisfy { ($0["name"] as? String)?.hasPrefix("긴프로") == true })
        #expect(body["topProcessesOmitted"] as? Int == 0)
    }

    @Test func verboseDeviceListsAreCountedBeforeDroppingLeaders() throws {
        let harness = MCPHarness()
        defer { harness.close() }
        var sample = snapshot()
        sample.network.interfaces = (0..<500).map { "utun\($0)" }
        let body = try response(sample, server: harness.server)
        let network = try #require(body["network"] as? Object)
        let names = try #require(network["interfaces"] as? [String])
        let omitted = try #require(network["interfacesOmitted"] as? Int)
        #expect(names.count + omitted == sample.network.interfaces.count)
        #expect(names == Array(sample.network.interfaces.prefix(names.count)))
        #expect((body["topProcesses"] as? [Object])?.count == 5)
        #expect(body["topProcessesOmitted"] as? Int == 0)
    }

    @Test func oversizedProcessIdentitiesCountOnlyMissingSuffix() throws {
        let harness = MCPHarness()
        defer { harness.close() }
        var sample = snapshot()
        sample.topProcesses?[3].startToken = String(repeating: "9", count: 5000)
        let body = try response(sample, server: harness.server)
        let rows = try #require(body["topProcesses"] as? [Object])
        #expect(rows.compactMap { $0["pid"] as? Int32 } == [54321, 54322, 54323])
        #expect(body["topProcessesOmitted"] as? Int == 2)
    }
}
