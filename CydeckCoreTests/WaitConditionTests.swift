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
    for available: UInt64 in [99,100,101] {
        let waiter = Waiter(condition: .diskFree(path: "/", bytes: 100), timeout: 1)
        waiter.readDisk = { _ in .init(mountPath: "/", totalBytes: 300, availableBytes: available, availableForImportantUsageBytes: 250) }
        let result = try await waiter.run()
        #expect(result.state == (available >= 100 ? "met" : "timed_out"))
        #expect(result.lastObservation?.diskAvailableBytes == available && result.thresholdBytes == 100)
    }
}

/// Waits on a dead mount share one blocked thread, so that the waits on other volumes and the whole process go on.
@Test func waitsOnADeadMountKeepOneThread() async throws {
    let dead = "/Volumes/Dead-\(UUID().uuidString.prefix(8))", gate = Gate()
    defer { gate.open() }
    @Sendable func wait(_ path: String) async throws -> WaitResult {
        let waiter = Waiter(condition: .diskFree(path: path, bytes: 1), timeout: 1)
        waiter.readDisk = {
            if $0.hasPrefix(dead) { gate.pass() }
            return .init(mountPath: $0, totalBytes: 2, availableBytes: 2, availableForImportantUsageBytes: 2)
        }
        return try await waiter.run()
    }
    let waits = ProcessInfo.processInfo.activeProcessorCount * 2
    let results = try await withThrowingTaskGroup(of: WaitResult.self) { group in
        for i in 0..<waits { group.addTask { try await wait(i.isMultiple(of: 2) ? dead : dead + "/") } }
        #expect(try await wait("/").state == "met")
        return try await group.reduce(into: [WaitResult]()) { $0.append($1) }
    }
    #expect(results.count == waits)
    #expect(results.allSatisfy { $0.state == "timed_out" && $0.reason == "Volume did not answer" })
    #expect(gate.arrivals == 1, "one blocked read per path, not one per wait")
}

/// A slow volume still answers a wait that has time left, also when an earlier wait on it was cancelled or ran out of time.
@Test func aWaitOutlivesAnEarlierOneOnTheSameVolume() async throws {
    for cancels in [true, false] {
        let path = "/Volumes/Slow-\(UUID().uuidString.prefix(8))", gate = Gate()
        @Sendable func wait(_ seconds: Double) async throws -> WaitResult {
            let waiter = Waiter(condition: .diskFree(path: path, bytes: 1), timeout: seconds)
            waiter.readDisk = {
                gate.pass()
                return .init(mountPath: $0, totalBytes: 2, availableBytes: 2, availableForImportantUsageBytes: 2)
            }
            return try await waiter.run()
        }
        let first = Task { try await wait(1) }
        #expect(await eventually(5) { gate.arrivals == 1 })
        let second = Task { try await wait(30) }
        if cancels { first.cancel() }
        _ = await first.result
        try await Task.sleep(for: .milliseconds(50))
        gate.open(); gate.open()
        #expect(try await second.value.state == "met")
    }
}

@Test func processStartCountsEveryMatchAndSelectsOnlyInstancesBornAfterStart() async throws {
    let token = String(format: "7777.%07d", Int.random(in: 1...9999999))
    var children: [Child] = []
    defer { for child in children { child.kill() } }
    for _ in 0..<8 { children.append(try Child("/bin/sleep", [token])) }
    let selector = ProcessSelector.name("sleep", glob: false, args: token)
    let current = try await Waiter(condition: .processStarted(selector, newOnly: false), timeout: 1).run()
    #expect(current.matched == 8 && current.processes?.count == 5)
    let waiter = Waiter(condition: .processStarted(selector, newOnly: true), timeout: 4)
    let waiting = Task { try await waiter.run() }
    try await Task.sleep(for: .seconds(1))
    children.append(try Child("/bin/sleep", [token]))
    let result = try await waiting.value
    #expect(result.matched == 1 && result.processes?.first?.pid == children.last?.pid)
}
