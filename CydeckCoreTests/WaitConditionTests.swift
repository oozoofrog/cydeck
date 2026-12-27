import Foundation
import Testing
@testable import CydeckCore

@Test func conditionMinimumsAndStartObservations() async throws {
    let cases: [(WaitCondition, Double)] = [(WaitCondition.cpuIdle(.system, belowPercent: 10), 2.5),
                                 (.memoryPressureNormal, 1.5), (.portListening(12345), 1),
                                 (.diskFree(path: "/", bytes: 1), 1),
                                 (.processStarted(.name("sleep", glob: false, args: nil), newOnly: false), 1),
                                 (.processExit(pid: 1, startToken: nil), 1)]
    for (condition, minimum) in cases {
        #expect(try Args.waitTimeout(["timeoutSeconds": minimum], condition: condition) == minimum)
        #expect(throws: ToolError.self) { try Args.waitTimeout(["timeoutSeconds": minimum - 0.1], condition: condition) }
    }
    for invalid in [["condition": "cpu_idle", "startToken": "42"], ["condition": "cpu_idle", "trackId": "t", "startToken": "42"]] {
        #expect(throws: ToolError.self) { try Args.waitCondition(invalid) }
    }
    let child = try Child("/bin/sleep", ["728.41"])
    defer { child.kill() }
    let condition = try Args.waitCondition(["condition": "process_started", "name": "sleep", "argsContain": "728.41"])
    let match = try await Waiter(condition: condition, timeout: 1).run()
    #expect(match.state == "met" && match.processes?.first?.pid == child.pid)
    let newOnly = try Args.waitCondition(["condition": "process_started", "name": "sleep", "argsContain": "728.41", "newInstancesOnly": true])
    #expect(try await Waiter(condition: newOnly, timeout: 1).run().state == "timed_out")
    let disk = try await Waiter(condition: .diskFree(path: "/", bytes: 1), timeout: 1).run()
    #expect(disk.state == "met" && disk.thresholdBytes == 1 && disk.lastObservation?.diskAvailableBytes != nil)
    #expect(try await Waiter(condition: .diskFree(path: "/missing-cydeck-test-volume", bytes: 1), timeout: 1).run().state == "unavailable")
}

@Test func allConditionMinimumsAdmitTwentyConsecutiveSuccessfulWaits() async throws {
    try await waitForFreeThreads()
    let child = try Child("/bin/sleep", ["871.31"])
    defer { child.kill() }
    let cases: [(WaitCondition, Double)] = [(.cpuIdle(.system, belowPercent: 10), 2.5),
        (.memoryPressureNormal, 1.5), (.processExit(pid: child.pid, startToken: nil), 1),
        (.processStarted(.name("test", glob: false, args: nil), newOnly: false), 1),
        (.diskFree(path: "/", bytes: 1), 1), (.portListening(1000), 1)]
    try await withThrowingTaskGroup(of: Void.self) { group in
        for (condition, minimum) in cases {
            group.addTask {
                for _ in 0..<20 {
                    let waiter = Waiter(condition: condition, timeout: minimum)
                    waiter.readObservation = { _ in .init(observation: .init(at: Date(), valid: true), satisfied: true) }
                    let result = try await waiter.run()
                    #expect(result.state == "met")
                    if condition.name == "cpu_idle" { #expect((1.9...2.4).contains(result.elapsedSeconds)) }
                    if condition.name == "memory_pressure_normal" { #expect((0.9...1.3).contains(result.elapsedSeconds)) }
                }
            }
        }
        try await group.waitForAll()
    }
}

@Test func lateAndUnknownObservationsCannotSatisfyAWait() async throws {
    let late = Waiter(condition: .diskFree(path: "/", bytes: 1), timeout: 1)
    late.readObservation = { _ in
        try? await Task.sleep(for: .seconds(1.05))
        return .init(observation: .init(at: Date(), valid: true), satisfied: true)
    }
    #expect(try await late.run().state == "timed_out")
    let unknown = Waiter(condition: .memoryPressureNormal, timeout: 1.5)
    unknown.readObservation = { _ in .init(observation: .init(at: Date(), memoryPressure: "unknown", valid: false), satisfied: false) }
    #expect(try await unknown.run().state == "timed_out")
}

@Test func diskWaitUsesFreeBlocksAtTheExactByteBoundary() async throws {
    try await waitForFreeThreads()
    for available: UInt64 in [99,100,101] {
        let waiter = Waiter(condition: .diskFree(path: "/", bytes: 100), timeout: 1)
        waiter.readDisk = { _ in .init(mountPath: "/", totalBytes: 300, availableBytes: available, availableForImportantUsageBytes: 250) }
        let result = try await waiter.run()
        #expect(result.state == (available >= 100 ? "met" : "timed_out"))
        #expect(result.lastObservation?.diskAvailableBytes == available && result.thresholdBytes == 100)
    }
}

@Test func processStartCountsEveryMatchAndSelectsOnlyInstancesBornAfterStart() async throws {
    let token = String(format: "7777.%07d", Int.random(in: 1...9999999))
    var children: [Child] = []
    defer { for child in children { child.kill() } }
    for _ in 0..<8 { children.append(try Child("/bin/sleep", [token])) }
    let selector = ProcessSelector.name("sleep", glob: false, args: token)
    // On a busy Mac the first scan can miss some of the new children, so scan again until all are seen.
    var current = try await Waiter(condition: .processStarted(selector, newOnly: false), timeout: 1).run()
    try await eventually(10) {
        if current.matched != 8 { current = try await Waiter(condition: .processStarted(selector, newOnly: false), timeout: 1).run() }
        return current.matched == 8
    }
    #expect(current.matched == 8 && current.processes?.count == 5)
    let waiter = Waiter(condition: .processStarted(selector, newOnly: true), timeout: 4)
    let waiting = Task { try await waiter.run() }
    try await Task.sleep(for: .seconds(1))
    children.append(try Child("/bin/sleep", [token]))
    let result = try await waiting.value
    #expect(result.matched == 1 && result.processes?.first?.pid == children.last?.pid)
}

@Test func runAfterLaneFinishAnswersOnce() async {
    let lane = TaskLane()
    let values = Inbox<Int>()
    lane.add { values.add(1) }
    await lane.finish()
    let result = await lane.run { values.add(2); return 42 }
    #expect(result == 42)
    #expect(await values.all() == [1, 2])
}

@Test func reusedWaiterRequiresTwoFreshNormalReadings() async throws {
    let waiter = Waiter(condition: .memoryPressureNormal, timeout: 5)
    let ticks = Inbox<Bool>()
    waiter.tickPeriod = 0.01
    waiter.readObservation = { _ in
        ticks.add(true)
        return .init(observation: .init(at: Date(), valid: true), satisfied: true)
    }
    for _ in 0..<2 {
        #expect(try await waiter.run().state == "met")
    }
    #expect(await ticks.all().count == 4)
}
