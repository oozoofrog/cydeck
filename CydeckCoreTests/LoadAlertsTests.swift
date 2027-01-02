import Foundation
import Testing
@testable import CydeckCore

@Suite("MCP Load Alerts")
struct LoadAlertsTests {
    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cydeck-load-alerts-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func structuredPayload(_ response: [String: Any]?) -> [String: Any]? {
        (response?["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
    }

    private func process(pid: Int32, name: String, cpu: Double = 0, memMiB: Double = 100,
                         diskMiBs: Double? = nil, gpu: Double? = nil,
                         netRxMiBs: Double? = nil, netTxMiBs: Double? = nil,
                         powerW: Double? = nil) -> ProcessUsage {
        let token = String(1_000_000 + UInt64(pid))
        let diskBps = diskMiBs.map { $0 * 1_048_576 }
        return ProcessUsage(
            cpuPaired: true,
            diskRate: diskBps,
            readBytesPerSecond: diskBps,
            writeBytesPerSecond: diskMiBs != nil ? 0 : nil,
            energyWatts: powerW,
            startToken: token,
            pid: pid,
            name: name,
            cpuPercent: cpu,
            memoryBytes: UInt64(memMiB * 1_048_576),
            gpuPercent: gpu,
            networkRxBytesPerSecond: netRxMiBs.map { $0 * 1_048_576 },
            networkTxBytesPerSecond: netTxMiBs.map { $0 * 1_048_576 }
        )
    }

    @Test func storePersistsClampedRulesAndEventRingWithSinceCursor() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)

        let rules = try store.upsertRule(metric: .cpu, threshold: 99_999, enabled: true, updatedBy: "claude-code")
        #expect(rules.count == 1)
        #expect(rules[0].metric == .cpu)
        #expect(rules[0].threshold == LoadAlertMetric.cpu.range.upperBound)
        #expect(rules[0].unit == "%")
        #expect(rules[0].updatedBy == "claude-code")

        _ = try store.upsertRule(metric: .gpu, threshold: 75, enabled: true, updatedBy: "codex")
        _ = try store.upsertRule(metric: .network, threshold: 40, enabled: false, updatedBy: "codex")
        let loaded = store.loadRules()
        #expect(loaded.count == 3)
        #expect(loaded.first(where: { $0.metric == .network })?.enabled == false)

        // File permissions must be 0600.
        let perms = try FileManager.default.attributesOfItem(atPath: store.rulesURL.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)

        let e1 = LoadAlertEvent(id: "ev-1", metric: .cpu, threshold: 85, value: 120, pid: 101, name: "clang")
        let e2 = LoadAlertEvent(id: "ev-2", metric: .gpu, threshold: 75, value: 92, pid: 202, name: "WindowServer")
        let e3 = LoadAlertEvent(id: "ev-3", metric: .network, threshold: 40, value: 88, pid: 303, name: "curl")
        store.appendEvents([e1, e2, e3])

        #expect(store.readEvents(limit: 10).map(\.id) == ["ev-1", "ev-2", "ev-3"])
        #expect(store.readEvents(since: "ev-1", limit: 10).map(\.id) == ["ev-2", "ev-3"])
        #expect(store.readEvents(since: "ev-1", metric: .gpu, limit: 10).map(\.id) == ["ev-2"])
        #expect(store.readEvents(since: "ev-3", limit: 10).isEmpty)

        // Removing one metric keeps the others.
        let afterRemove = try store.removeRule(metric: .gpu)
        #expect(afterRemove.map(\.metric) == [LoadAlertMetric.cpu, .network])
        #expect(try store.removeRule(metric: nil).isEmpty)
    }

    /// A rule that this version cannot read must not cost the user the other rules.
    @Test(arguments: ["{ broken", #"{"version":1,"rules":[{"metric":"cpu","threshold":90},{"metric":"fan","threshold":2}]}"#])
    func aRulesFileThatCannotBeReadIsNeverOverwritten(_ text: String) throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        #expect(try store.readRules().isEmpty, "no file is no rule")
        try Data(text.utf8).write(to: store.rulesURL)
        #expect(throws: StoreError.self) { try store.readRules() }
        #expect(throws: StoreError.self) { try store.upsertRule(metric: .gpu, threshold: 80, enabled: true, updatedBy: nil) }
        #expect(throws: StoreError.self) { try store.removeRule(metric: nil) }
        #expect(try String(contentsOf: store.rulesURL, encoding: .utf8) == text)
    }

    private func event(_ n: Int32, metric: LoadAlertMetric = .cpu, threshold: Double = 85, at date: Date = Date()) -> LoadAlertEvent {
        LoadAlertEvent(id: "ev-\(n)", date: date, metric: metric, threshold: threshold, value: 120, pid: n, startToken: "1", name: "clang")
    }

    /// Two evaluators with their own state and pace watch one process, as the open panel, the minute check and a session do.
    @Test func oneCrossingSeenByTwoCheckersIsStoredOnce() {
        // Stored dates have whole seconds.
        let rules = [LoadAlertRule(metric: .cpu, threshold: 80)], start = Date(timeIntervalSince1970: 1_800_000_000)
        /// Each step is (evaluator, seconds, CPU). Answers the seconds of the stored events.
        func stored(_ steps: [(Int, TimeInterval, Double)]) -> [Int] {
            let dir = makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = LoadAlertStore(directory: dir), monitors = [LoadAlertMonitor(), LoadAlertMonitor()]
            for (who, seconds, cpu) in steps {
                store.appendEvents(monitors[who].evaluate(processes: [process(pid: 1, name: "p", cpu: cpu)], rules: rules, at: start + seconds))
            }
            return store.readEvents(limit: 100).map { Int($0.date.timeIntervalSince(start).rounded()) }
        }
        // The session sees it first, the minute check up to a minute later.
        #expect(stored([(0, 0, 1), (1, 1, 1), (0, 2, 90), (1, 61, 90)]) == [2])
        // The panel was closed while the session saw it, for a short or a long time.
        #expect(stored([(0, 0, 1), (1, 0, 1), (1, 1, 90), (0, 15, 90)]) == [1])
        #expect(stored([(0, 0, 1), (1, 0, 1), (1, 1, 90), (0, 3600, 90)]) == [1])
        // The latest moment at which a second checker can still see the same crossing.
        #expect(stored([(0, 0, 1), (1, 0, 1), (1, 1, 90), (0, 16, 60), (0, 16 + LoadAlertMonitor.maxPause, 90)]) == [1])
        // The mean of the panel over its longer interval is still low after the session saw the crossing.
        #expect(stored([(0, 0, 1), (1, 0, 1), (1, 2, 90), (0, 9, 60), (0, 18, 90)]) == [2])
        // The minute check sees it also when one turn is missing. After a longer pause nobody knows when it rose.
        #expect(stored([(0, 0, 1), (0, 120, 90)]) == [120])
        #expect(stored([(0, 0, 1), (0, 3600, 90)]).isEmpty)
        #expect(stored([(0, 0, 1), (0, 3600, 90), (0, 3602, 1), (0, 3604, 90)]) == [3604])
        // A second crossing counts after five minutes.
        #expect(stored([(0, 0, 1), (0, 2, 90), (0, 30, 1), (0, 32, 90)]) == [2])
        #expect(stored([(0, 0, 1), (0, 2, 90), (0, 300, 1), (0, 302, 90)]) == [2, 302])
        // A value that swings around the threshold for twenty minutes.
        #expect(stored((0..<600).map { (0, Double($0) * 2, $0.isMultiple(of: 2) ? 1 : 90) }) == [2, 302, 602, 902])
    }

    /// The panel keeps its own rule in step and nothing else.
    @Test func thePanelThresholdLeavesOtherRulesAlone() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        func rules() -> [String] { store.loadRules().map { "\($0.metric.rawValue) \(Int($0.threshold)) \($0.enabled) \($0.updatedBy ?? "-")" } }
        try store.upsertRule(metric: .memory, threshold: 4096, enabled: true, updatedBy: "Settings")
        try store.mirrorPanelRule(metric: .memory, threshold: 1024, enabled: false)
        try store.mirrorPanelRule(metric: .disk, threshold: 5, enabled: false)
        #expect(rules() == ["memory 4096 true Settings"], "choosing a metric in the panel changes no rule")
        try store.mirrorPanelRule(metric: .cpu, threshold: 90, enabled: true)
        try store.mirrorPanelRule(metric: .cpu, threshold: 95, enabled: true)
        #expect(rules() == ["cpu 95 true CydeckMenu", "memory 4096 true Settings"])
        try store.mirrorPanelRule(metric: .memory, threshold: 1024, enabled: true)
        #expect(rules() == ["cpu 95 false CydeckMenu", "memory 4096 true Settings"])
        _ = try store.removeRule(metric: nil)
        #expect(store.hasRulesFile && rules().isEmpty, "the next start must not bring the rule back")
    }

    @Test func aMisspelledMetricRemovesNothing() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        try store.upsertRule(metric: .cpu, threshold: 90, enabled: true, updatedBy: nil)
        let env = ["HOME": dir.path, "CYDECK_HOME": dir.path]
        #expect(try await runCydeck(["load-alerts", "remove", "--metirc=cpu"], environment: env).status != 0)
        #expect(try await runCydeck(["load-alerts", "remove", "--metirc", "cpu"], environment: env).status != 0)
        #expect(try await runCydeck(["load-alerts", "remove", "--disabled"], environment: env).status != 0)
        // A threshold that cannot be watched is an error, not another threshold.
        #expect(try await runCydeck(["load-alerts", "set", "--metric", "network", "--threshold", "0.5"], environment: env).status != 0)
        let h = MCPHarness(home: dir)
        await h.initialize()
        for (id, args) in [["action": "remove", "metrics": "cpu"], ["action": "remove", "metric": NSNull()], ["action": "remove", "enabled": false], ["action": "remove", "limit": NSNull()],
                           ["action": "set", "metric": "cpu", "threshold": 50, "subscribe": "maybe"],
                           ["action": "set", "metric": "network", "threshold": 0.5]].enumerated() as EnumeratedSequence<[[String: Any]]> {
            h.call(id + 1, "configure_load_alerts", args)
            #expect((await h.response(id + 1)?["result"] as? [String: Any])?["isError"] as? Bool == true)
        }
        // A wait for a value that cannot be watched says so at once.
        h.call(9, "wait_for", ["condition": "load_alert", "metric": "cpu", "threshold": 2000, "timeoutSeconds": 3])
        #expect((await h.response(9)?["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect(store.loadRules().map(\.metric) == [.cpu] && store.loadRules().first?.threshold == 90)
        // A client that fills in the defaults of the schema can still remove one rule.
        try store.upsertRule(metric: .gpu, threshold: 80, enabled: true, updatedBy: nil)
        h.call(10, "configure_load_alerts", ["action": "remove", "metric": "gpu", "enabled": true, "limit": 10])
        #expect((await h.response(10)?["result"] as? [String: Any])?["isError"] as? Bool != true)
        #expect(store.loadRules().map(\.metric) == [.cpu])
        h.close()
        #expect(await h.ended(within: 5))
    }

    @Test func aReaderThatFollowsTheCursorMissesNoEvent() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        store.appendEvents((0...60).map { event($0) })
        #expect(store.readEvents(limit: 2).map(\.pid) == [59, 60])
        #expect(store.readEvents(since: "ev-0", limit: 2).map(\.pid) == [1, 2])

        // A response holds fewer events than `limit`. The cursor then stands at the last one that it holds.
        let h = MCPHarness(home: dir)
        await h.initialize()
        var seen: [String] = [], cursor = "ev-0"
        for id in 1...20 where seen.last != "ev-60" {
            h.call(id, "configure_load_alerts", ["action": "events", "since": cursor, "limit": 20])
            let body = try #require(structuredPayload(await h.response(id)))
            seen += try #require(body["events"] as? [[String: Any]]).compactMap { $0["id"] as? String }
            cursor = try #require(body["cursor"] as? String)
            #expect(cursor == seen.last)
        }
        #expect(seen == (1...60).map { "ev-\($0)" })
        h.close()
        #expect(await h.ended(within: 5))
    }

    /// A sample without a pair has no rates. It must not make the monitor forget what it saw.
    @Test func aSampleWithoutValuesKeepsWhatWasSeen() {
        let monitor = LoadAlertMonitor(), rules = [LoadAlertRule(metric: .cpu, threshold: 80)], high = [process(pid: 1, name: "p", cpu: 90)]
        var unpaired = high
        unpaired[0].cpuPaired = false
        #expect(monitor.evaluate(processes: [process(pid: 1, name: "p", cpu: 1)], rules: rules).isEmpty)
        #expect(monitor.evaluate(processes: unpaired, rules: rules).isEmpty)
        #expect(monitor.evaluate(processes: high, rules: rules).count == 1)
    }

    /// An event that fits into no response must not be skipped by the cursor.
    @Test func aResponseWithoutRoomKeepsTheCursor() {
        var report = LoadAlertReport(action: "events", rules: [], subscribed: false, events: [event(1), event(2)], cursor: "ev-2", since: "ev-0")
        var cursors: [String?] = []
        while report.trim() { cursors.append(report.cursor) }
        #expect(cursors == ["ev-1", "ev-0"] && report.events?.isEmpty == true && report.eventsOmitted == 2)
    }

    @Test func aProcessNameCannotAddLinesForAnAgent() {
        let monitor = LoadAlertMonitor(), rules = [LoadAlertRule(metric: .cpu, threshold: 80)]
        _ = monitor.evaluate(processes: [process(pid: 1, name: "a\nb\u{2028}c", cpu: 1)], rules: rules)
        let fired = monitor.evaluate(processes: [process(pid: 1, name: "a\nb\u{2028}c", cpu: 90)], rules: rules)
        #expect(fired.map(\.name) == ["a\u{FFFD}b\u{FFFD}c"])
    }

    @Test func monitorUsesHysteresisAcrossAllSixAxes() {
        let monitor = LoadAlertMonitor()
        let rules = [
            LoadAlertRule(metric: .cpu, threshold: 80),
            LoadAlertRule(metric: .memory, threshold: 1024),
            LoadAlertRule(metric: .disk, threshold: 20),
            LoadAlertRule(metric: .gpu, threshold: 70),
            LoadAlertRule(metric: .network, threshold: 10),
            LoadAlertRule(metric: .power, threshold: 15),
        ]

        // Sample 1: all processes below threshold -> seeds below-set, fires nothing.
        let quiet = [
            process(pid: 1, name: "p1", cpu: 20, memMiB: 512, diskMiBs: 2, gpu: 10, netRxMiBs: 1, netTxMiBs: 1, powerW: 3)
        ]
        #expect(monitor.evaluate(processes: quiet, rules: rules).isEmpty)

        // Sample 2: crosses all 6 thresholds -> fires 6 events (one per axis).
        let hot = [
            process(pid: 1, name: "p1", cpu: 120, memMiB: 2048, diskMiBs: 45, gpu: 85, netRxMiBs: 8, netTxMiBs: 5, powerW: 22)
        ]
        let fired = monitor.evaluate(processes: hot, rules: rules)
        #expect(Set(fired.map(\.metric)) == Set(LoadAlertMetric.allCases))

        // Sample 3: still above threshold -> hysteresis suppresses duplicate alerts.
        #expect(monitor.evaluate(processes: hot, rules: rules).isEmpty)

        // Sample 4: drops back below CPU threshold, then spikes again -> fires only CPU.
        let cooledCPU = [
            process(pid: 1, name: "p1", cpu: 30, memMiB: 2048, diskMiBs: 45, gpu: 85, netRxMiBs: 8, netTxMiBs: 5, powerW: 22)
        ]
        #expect(monitor.evaluate(processes: cooledCPU, rules: rules).isEmpty)
        let refired = monitor.evaluate(processes: hot, rules: rules)
        #expect(refired.map(\.metric) == [.cpu])
    }

    @Test func mcpConfigureLoadAlertsAndPushNotificationEndToEnd() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let h = MCPHarness(home: dir)
        h.server.loadAlertPollInterval = 0.2
        await h.initialize()

        // Initialize advertises logging capability for notifications/message push.
        let initResp = try #require(await h.response(0))
        let caps = (initResp["result"] as? [String: Any])?["capabilities"] as? [String: Any]
        #expect(caps?["logging"] != nil)

        // Configure a rule + subscribe in one call.
        h.call(1, "configure_load_alerts", ["action": "set", "metric": "gpu", "threshold": 80, "subscribe": true])
        let setResp = try #require(await h.response(1))
        let setBody = try #require(structuredPayload(setResp))
        #expect(setBody["subscribed"] as? Bool == true)
        let setRules = try #require(setBody["rules"] as? [[String: Any]])
        #expect(setRules.count == 1)
        #expect(setRules[0]["metric"] as? String == "gpu")
        #expect((setRules[0]["threshold"] as? NSNumber)?.doubleValue == 80)

        let line1 = try #require(await h.line(1))
        #expect(line1.utf8.count <= MCPServer.maxResponseBytes)

        // Simulate a threshold crossing persisted by CydeckMenu or another watcher; subscribed server pushes notifications/message.
        let store = LoadAlertStore(directory: dir)
        let pushedEvent = LoadAlertEvent(id: "push-gpu-1", metric: .gpu, threshold: 80, value: 94.5, pid: 777, name: "MetalBench")
        store.appendEvents([pushedEvent])

        let gotPush = await eventually(5) {
            let msgs = await h.messages()
            return msgs.contains { msg in
                guard msg["method"] as? String == "notifications/message",
                      let params = msg["params"] as? [String: Any],
                      params["logger"] as? String == "cydeck.load_alerts",
                      let data = params["data"] as? [String: Any] else { return false }
                return data["id"] as? String == "push-gpu-1" && data["metric"] as? String == "gpu"
            }
        }
        #expect(gotPush, "subscribed MCP session must receive real-time notifications/message push")

        // Pull events with cursor + verify get_alerts surfaces recent load alerts within 4 KiB budget.
        h.call(2, "configure_load_alerts", ["action": "events", "limit": 5])
        let evBody = try #require(structuredPayload(await h.response(2)))
        let evList = try #require(evBody["events"] as? [[String: Any]])
        #expect(evList.contains { $0["id"] as? String == "push-gpu-1" })
        let cursor = try #require(evBody["cursor"] as? String)

        h.call(3, "configure_load_alerts", ["action": "events", "since": cursor])
        let afterCursor = try #require(structuredPayload(await h.response(3)))
        #expect((afterCursor["events"] as? [[String: Any]])?.isEmpty == true)

        h.call(4, "get_alerts")
        let alertsResp = try #require(await h.response(4))
        let alertsBody = try #require(structuredPayload(alertsResp))
        #expect((alertsBody["activeLoadRules"] as? Int) == 1)
        #expect((alertsBody["loadAlerts"] as? [[String: Any]])?.contains { $0["id"] as? String == "push-gpu-1" } == true)
        let alertsLine = try #require(await h.line(4))
        #expect(alertsLine.utf8.count <= MCPServer.maxResponseBytes)

        // get_alerts still rejects non-empty arguments.
        h.call(5, "get_alerts", ["unexpected": true])
        let badResp = await h.response(5)
        let badResult = badResp?["result"] as? [String: Any]
        #expect(badResult?["isError"] as? Bool == true)

        // Unsubscribe and clean up.
        h.call(6, "configure_load_alerts", ["action": "unsubscribe"])
        let unsubBody = try #require(structuredPayload(await h.response(6)))
        #expect(unsubBody["subscribed"] as? Bool == false)

        // Set without subscribe should guide the agent on how to receive live pushes.
        h.call(7, "configure_load_alerts", ["action": "set", "metric": "memory", "threshold": 2048])
        let unsubscribedSetBody = try #require(structuredPayload(await h.response(7)))
        let setNote = unsubscribedSetBody["note"] as? String ?? ""
        #expect(setNote.contains("action=subscribe") && unsubscribedSetBody["subscribed"] as? Bool == false)
        #expect(setNote.contains("gets no events"), "unsubscribe also ends the automatic delivery")

        h.close()
        #expect(await h.ended(within: 5))
    }

    @Test func waitForLoadAlertTriggersOnPersistedOrLiveCrossing() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        _ = try store.upsertRule(metric: .cpu, threshold: 90, enabled: true, updatedBy: "test")

        let h = MCPHarness(home: dir)
        await h.initialize()

        // Start wait_for(condition: "load_alert") using configured rules, then append a crossing event.
        h.call(10, "wait_for", ["condition": "load_alert", "timeoutSeconds": 6])
        try await Task.sleep(for: .milliseconds(350))
        store.appendEvents([LoadAlertEvent(id: "wait-ev-1", metric: .cpu, threshold: 90, value: 145.0, pid: 888, name: "swift-frontend")])

        let resp = try #require(await h.response(10, timeout: 10))
        let body = try #require(structuredPayload(resp))
        #expect(body["state"] as? String == "met")
        #expect(body["condition"] as? String == "load_alert")
        let alerts = try #require(body["loadAlerts"] as? [[String: Any]])
        #expect(alerts.contains { $0["id"] as? String == "wait-ev-1" })

        let line = try #require(await h.line(10))
        #expect(line.utf8.count <= MCPServer.maxResponseBytes)

        h.close()
        #expect(await h.ended(within: 5))
    }

    /// A wait is private: its own threshold neither takes smaller events of other rules nor tells other sessions anything.
    @Test func aWaitUsesItsOwnThresholdAndStoresNothing() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)
        let h = MCPHarness(home: dir)
        await h.initialize()
        h.call(1, "wait_for", ["condition": "load_alert", "metric": "cpu", "threshold": 1600, "timeoutSeconds": 3])
        try await Task.sleep(for: .milliseconds(350))
        store.appendEvents([event(1)])
        let body = try #require(structuredPayload(await h.response(1, timeout: 10)))
        #expect(body["state"] as? String == "timed_out", "120 % is below the 1600 % of this wait")

        // This process is above 256 MiB from the start, which ends the wait at once.
        let block = [UInt8](repeating: 1, count: 320 << 20)
        h.call(2, "wait_for", ["condition": "load_alert", "metric": "memory", "threshold": 256, "timeoutSeconds": 8])
        let own = try #require(structuredPayload(await h.response(2, timeout: 10)))
        #expect(own["state"] as? String == "met" && block.last == 1)
        #expect(store.readEvents(limit: 100).map(\.id) == ["ev-1"])
        h.close()
        #expect(await h.ended(within: 5))
    }

    @Test func singleWriterLeaseAllowsOnlyOneActiveEvaluatorAtATime() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeA = LoadAlertStore(directory: dir)
        let storeB = LoadAlertStore(directory: dir)
        let leaseA = try #require(storeA.tryAcquireEvaluatorLease())
        #expect(storeB.tryAcquireEvaluatorLease() == nil, "second evaluator must not scan concurrently")
        leaseA.release()
        let leaseB = try #require(storeB.tryAcquireEvaluatorLease())
        leaseB.release()
    }

    @Test func newMCPSessionAutoReceivesLoadAlertsViaReadOnlyEventTailer() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LoadAlertStore(directory: dir)

        let h = MCPHarness(home: dir)
        h.server.loadAlertTailInterval = 0.05
        await h.initialize()
        await h.ready()
        // Never call configure_load_alerts(action: "subscribe") — read-only tailer starts on notifications/initialized.
        try await Task.sleep(for: .milliseconds(120))

        store.appendEvents([LoadAlertEvent(id: "auto-tail-1", metric: .gpu, threshold: 80, value: 93.5, pid: 777, name: "MetalCompiler")])

        let gotPush = await eventually(5) {
            let msgs = await h.messages()
            return msgs.contains { msg in
                guard msg["method"] as? String == "notifications/message",
                      let params = msg["params"] as? [String: Any],
                      params["logger"] as? String == "cydeck.load_alerts",
                      let data = params["data"] as? [String: Any] else { return false }
                return data["id"] as? String == "auto-tail-1" && data["metric"] as? String == "gpu"
            }
        }
        #expect(gotPush, "expected automatic notifications/message from read-only event tailer")

        // One check can write many events at once.
        store.appendEvents((1...40).map { event($0) })
        let gotAll = await eventually(5) {
            let ids = await h.messages().compactMap { (($0["params"] as? [String: Any])?["data"] as? [String: Any])?["id"] as? String }
            return ids == ["auto-tail-1"] + (1...40).map { "ev-\($0)" }
        }
        #expect(gotAll)

        h.close()
        #expect(await h.ended(within: 5))
    }
}
