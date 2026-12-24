import Darwin
import Foundation
import Testing
@testable import CydeckCore

@Test func interruptingStandaloneWaitExits130WithoutOutput() async throws {
    let fixture = try IntegrationFixture()
    let wait = try ProbeChild(fixture.cli, ["wait", "process_exit", "--pid", String(getpid())], home: fixture.home)

    // Wait until the executable has installed its handler. A startup-time SIGINT tests the OS default.
    var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, wait.pid]
    try #require(await eventually(3) {
        var info = kinfo_proc()
        var length = MemoryLayout.size(ofValue: info)
        guard sysctl(&query, 4, &info, &length, nil, 0) == 0, length > 0 else { return false }
        return info.kp_proc.p_sigcatch & (1 << (SIGINT - 1)) != 0
    })
    wait.signal(SIGINT)
    #expect(try await wait.wait(2) == 130)
    #expect(try wait.remainingOutput().isEmpty)
}

@Test func standaloneRecordersPersistRunsBeforeProcessExit() async throws {
    let fixture = try IntegrationFixture()
    let store = fixture.home.appendingPathComponent("durations/v1.jsonl")
    func runCount() throws -> Int { try Data(contentsOf: store).split(separator: 10).count }
    func sleeper(_ seconds: Int) throws -> ProbeChild {
        try ProbeChild(URL(fileURLWithPath: "/bin/sleep"), [String(seconds)])
    }

    let first = try sleeper(1)
    let wait = try ProbeChild(fixture.cli, ["wait", "process_exit", "--pid", String(first.pid), "--timeout", "5"],
                              home: fixture.home)
    try await first.wait(3)
    #expect(try await wait.wait(6) == 0)
    #expect(try runCount() == 1)

    let second = try sleeper(2)
    let track = try ProbeChild(fixture.cli, ["track", "--pid", String(second.pid), "--duration", "30", "--interval", "1"],
                               home: fixture.home)
    try await second.wait(5)
    track.signal(SIGINT)
    #expect(try await track.wait(10) == 0)
    let baseline = try probeObject(track.remainingOutput()).field("baseline", [String: Any].self)
    #expect(baseline["label"] as? String == "sleep")
    #expect(baseline["runs"] as? Int == 2)
    #expect(try runCount() == 2)

    let server = try await ProbeSession(fixture, client: "cli-check")
    let third = try sleeper(1)
    _ = try await server.content("track_processes", ["action": "start", "pid": third.pid,
                                              "durationSeconds": 30, "intervalSeconds": 1])
    try await third.wait(3)
    // Allow the running recorder to sample the exit while the MCP input pipe stays open.
    try await Task.sleep(for: .seconds(1.5))
    server.child.signal(SIGTERM)
    #expect(try await server.child.wait(10) == 0)
    #expect(try runCount() == 3)
}

@Test(.timeLimit(.minutes(10))) func preflightHooksBoundLatencyAndSuppressRepeatedSessionSignals() async throws {
    // This test chooses a quiet window to isolate launch latency from parallel test load.
    // PRE-005 itself has no host-idle condition.
    let settleDeadline = ContinuousClock.now + .seconds(180)
    while true {
        let start = clock()
        let before = try #require(SystemSampler.readCPUTicks())
        try await Task.sleep(for: .seconds(1))
        let after = try #require(SystemSampler.readCPUTicks())
        let busy = (after.user &- before.user) + (after.system &- before.system) + (after.nice &- before.nice)
        let idle = after.idle &- before.idle
        let used = clock() - start
        if used < CLOCKS_PER_SEC / 2 && idle * 3 > busy { break }
        if ContinuousClock.now >= settleDeadline {
            let share = 100 * Double(idle) / max(1, Double(idle) + Double(busy))
            let cpu = 100 * Double(used) / Double(CLOCKS_PER_SEC)
            Issue.record("not measured, host busy (host idle \(share)%, test CPU \(cpu)% of one core over 1 s)")
            return
        }
    }
    let fixture = try IntegrationFixture()
    let row: [String: Any] = ["t": ISO8601DateFormatter().string(from: Date()),
                              "cpuPercent": 99, "memoryPressure": "normal"]
    var history = try JSONSerialization.data(withJSONObject: row)
    history.append(10)
    try history.write(to: fixture.home.appendingPathComponent("history.jsonl"))

    func hook(_ agent: String, input: String?, deadline: TimeInterval = 2) async throws -> Data {
        // End the wall measurement at process termination. Resuming the test task and
        // decoding its captured output can be delayed by other tests on this executor.
        let (times, exit) = AsyncStream<ContinuousClock.Instant>.makeStream()
        let start = ContinuousClock.now
        let child = try ProbeChild(fixture.cli, ["preflight", "--agent", agent], home: fixture.home) {
            exit.yield(.now)
            exit.finish()
        }
        if let input {
            try child.send(Data(input.utf8))
            child.closeInput()
        }
        #expect(try await child.wait(deadline) == 0)
        let end = try #require(await times.first(where: { _ in true }))
        #expect(start.duration(to: end) < .seconds(deadline))
        return try child.remainingOutput()
    }
    func checkOutput(_ data: Data) throws {
        let result = try probeObject(data)
        #expect(Set(result.keys) == ["hookSpecificOutput"])
        let hook = try result.field("hookSpecificOutput", [String: Any].self)
        #expect(Set(hook.keys) == ["additionalContext", "hookEventName"])
        #expect(hook["hookEventName"] as? String == "PreToolUse")
        let context = try hook.field("additionalContext", String.self)
        #expect(context.utf8.count <= 512)
    }

    for _ in 0..<20 {
        try checkOutput(await hook("claude-code", input: "{}", deadline: 0.2))
    }
    try checkOutput(await hook("codex", input: "{}", deadline: 0.2))
    // Keep stdin open for the entire invocation. A blocking read would miss the hook deadline.
    try checkOutput(await hook("codex", input: nil, deadline: 0.2))
    let session = #"{"session_id":"a"}"#
    try checkOutput(await hook("codex", input: session))
    #expect(try await hook("codex", input: session).isEmpty)
    try checkOutput(await hook("codex", input: #"{"session_id":"b"}"#))
    let state = fixture.home.appendingPathComponent("preflight-sessions.json")
    let attributes = try FileManager.default.attributesOfItem(atPath: state.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(try await hook("codex", input: "malformed").isEmpty)
    try FileManager.default.removeItem(at: state)
    try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)
    #expect(try await hook("codex", input: session).isEmpty)
}
