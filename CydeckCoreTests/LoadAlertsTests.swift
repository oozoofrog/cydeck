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

        h.close()
        #expect(await h.ended(within: 5))
    }
}
