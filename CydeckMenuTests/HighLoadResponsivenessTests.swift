import Foundation
import CydeckCore
import Testing
@testable import CydeckMenu

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func fixtureRegistration(_ home: URL) -> AppModel.RegistrationOperations {
    let environment = RegistrationEnvironment(home: home, variables: [:], cliSearchPaths: [], appSearchPaths: [])
    return .init(AgentRegistrar(binaryPath: "/fixtures/cydeck", environment: environment))
}

/// A gate a lane waits at until the test opens it; once open it never blocks again.
private actor Valve {
    private var isOpen = false

    func wait() async {
        while !isOpen, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
    }

    func open() { isOpen = true }
}

@MainActor private final class LeaseLog {
    private(set) var acquired = 0, released = 0

    var lease: ActivityLease {
        ActivityLease(acquire: {
            MainActor.assumeIsolated { self.acquired += 1 }
            return NSObject()
        }, release: { _ in MainActor.assumeIsolated { self.released += 1 } })
    }
}

private func inertLease() -> ActivityLease {
    ActivityLease(acquire: { NSObject() }, release: { _ in })
}

// MARK: Single-flight lanes

@Test @MainActor func rapidRefreshesCoalesceBehindABlockedFastSample() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let sample = try #require(try PanelFixtures.screen().sample)
    let calls = Box(0)
    let valve = Valve()
    defer { await valve.open() }
    let lanes = AppModel.SamplingLanes(fast: {
        await calls.change { $0 += 1 }
        await valve.wait()
        return sample
    }, processes: { _ in .init() })
    // The 2 s timer would add a pass of its own when the machine is slow.
    let model = AppModel(directory: directory, registration: fixtureRegistration(directory), lanes: lanes,
                         activityLease: inertLease(), ticks: false)

    // `init` started the first pass, which is now blocked as if the CPU were pinned.
    try await waitUntil(seconds: 5) { await calls.value == 1 }
    for _ in 0..<8 { model.refresh() }
    try await Task.sleep(for: .milliseconds(150))
    #expect(await calls.value == 1, "ticks never stack on the sampler queue while a pass is in flight")
    #expect(model.screen.sample == nil)

    await valve.open()
    try await waitUntil(seconds: 5) { await calls.value == 2 && model.screen.sample != nil }
    try await Task.sleep(for: .milliseconds(150))
    #expect(await calls.value == 2, "8 ticks collapse into the active pass plus one coalesced pass")
    #expect(model.screen.cpuHistory.count >= 2)
}

@Test @MainActor func fastTelemetryPublishesWhileProcessScanIsStalled() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let sample = try #require(try PanelFixtures.screen().sample)
    let top = Array((sample.topProcesses ?? []).prefix(2))
    try #require(top.count == 2)
    let fastCalls = Box(0), scans = Box([UInt64]())
    let valve = Valve()
    defer { await valve.open() }
    let lanes = AppModel.SamplingLanes(fast: {
        await fastCalls.change { $0 += 1 }
        return sample
    }, processes: { request in
        await scans.change { $0.append(request.generation) }
        await valve.wait()
        var result = AppModel.ProcessScanResult()
        result.fresh = true
        result.top = top
        return result
    })
    let gate = ProcessGeneration()
    let model = AppModel(directory: directory, registration: fixtureRegistration(directory), processGate: gate,
                         lanes: lanes, activityLease: inertLease())
    var published = 0
    let subscription = model.screenUpdates.sink { if $0.sample != nil { published += 1 } }
    defer { subscription.cancel() }

    #expect(model.setExposed("window", exposed: true))
    try await waitUntil(seconds: 5) { await scans.value.count == 1 }
    let stalledFast = await fastCalls.value
    for _ in 0..<4 {
        let before = model.screen.revision
        model.refresh()
        try await waitUntil(seconds: 5) { model.screen.revision > before && model.screen.sample != nil }
    }
    #expect(await fastCalls.value > stalledFast, "fast telemetry keeps sampling behind a stalled scan")
    #expect(published >= 4, "the HUD keeps publishing while the process scan is stalled")
    #expect(model.screen.topProcesses.isEmpty)
    #expect(await scans.value.count == 1, "overlapping ticks never start a second scan")

    // Re-exposing resets the backoff, but the stalled scan stays single-flight: one rescan once it finishes.
    model.setExposed("window", exposed: false)
    #expect(model.setExposed("window", exposed: true))
    model.refresh()
    #expect(await scans.value.count == 1)

    await valve.open()
    try await waitUntil(seconds: 5) { await scans.value.count == 2 && model.screen.topProcesses.count == 2 }
    let generations = await scans.value
    #expect(generations[0] != generations[1], "the stale scan is discarded; the rescan uses the new generation")
    #expect(model.screen.topProcesses.map(\.pid) == top.map(\.pid))
}

/// The Deus Ex board lists no process, so only an alert rule starts a scan there.
@Test @MainActor func theDeusExBoardStartsNoScanWithoutAnAlertRule() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "cydeck.scan." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let sample = try #require(try PanelFixtures.screen().sample)
    let top = Array((sample.topProcesses ?? []).prefix(2)), treeScans = Box(0), zoneScans = Box(0)
    let lanes = AppModel.SamplingLanes(fast: { sample }, processes: { request in
        if request.buildsTree { await treeScans.change { $0 += 1 } }
        else { await zoneScans.change { $0 += 1 } }
        var result = AppModel.ProcessScanResult()
        result.fresh = true
        if request.buildsTree { result.top = top }
        return result
    })
    let model = AppModel(directory: directory, registration: fixtureRegistration(directory), defaults: defaults,
                         lanes: lanes, activityLease: inertLease(), ticks: false)
    model.setPanelAppearance(.dem)
    #expect(model.setExposed("window", exposed: true))
    try await waitUntil(seconds: 5) { await zoneScans.value >= 1 }
    #expect(await treeScans.value == 0, "bare DEM runs lightweight 6-zone sampling without building the process tree")
    #expect(model.screen.tree == nil && model.screen.topProcesses.isEmpty)

    model.setPanelAppearance(.cydeck)
    try await waitUntil(seconds: 5) { model.screen.topProcesses.count == 2 }
    #expect(await treeScans.value == 1, "the other theme builds the process tree at once")

    model.setPanelAppearance(.dem)
    defaults.set(true, forKey: "originAlerts")
    model.setExposed("window", exposed: false)
    #expect(model.setExposed("window", exposed: true))
    try await waitUntil(seconds: 5) { await treeScans.value == 2 }
}

/// The backoff follows the scan's own work. A scan that only waits for a busy main actor does not slow the next one.
@Test @MainActor func scanDurationExcludesTheWaitForTheMainActor() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = AppModel(directory: directory, registration: fixtureRegistration(directory), activityLease: inertLease())
    #expect(model.setExposed("window", exposed: true))
    try await waitUntil(seconds: 10) { model.scanPolicy.lastScanDuration != nil }
    model.setExposed("window", exposed: false)
    #expect(model.setExposed("window", exposed: true))
    model.refresh()
    usleep(1_200_000)
    try await waitUntil(seconds: 10) { model.scanPolicy.lastScanDuration != nil }
    #expect(try #require(model.scanPolicy.lastScanDuration) < 1)
}

// MARK: Activity lease

@Test @MainActor func exposedActivityLeaseFollowsFirstAndLastExposure() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let sample = try #require(try PanelFixtures.screen().sample)
    let log = LeaseLog()
    let lanes = AppModel.SamplingLanes(fast: { sample }, processes: { _ in .init() })
    var model: AppModel? = AppModel(directory: directory, registration: fixtureRegistration(directory), lanes: lanes,
                                    activityLease: log.lease)
    #expect(log.acquired == 0, "hidden: no latency-critical activity")

    model?.setExposed("popover", exposed: true)
    #expect(log.acquired == 1 && log.released == 0)
    model?.setExposed("window", exposed: true)
    #expect(log.acquired == 1, "a second Host does not take a second lease")
    model?.setExposed("popover", exposed: false)
    #expect(log.released == 0, "still exposed through the window")
    model?.setExposed("window", exposed: false)
    #expect(log.acquired == 1 && log.released == 1)
    model?.setExposed("window", exposed: false)
    #expect(log.released == 1, "no double release")

    model?.setExposed("window", exposed: true)
    #expect(log.acquired == 2)
    weak var released = model
    model = nil
    try await waitUntil(seconds: 5) { released == nil }
    #expect(log.released == 2, "deinit ends a lease still held")
}

// MARK: HighLoadPolicy

@Test func heavyScanIntervalBacksOffWithLoad() {
    typealias P = HighLoadPolicy
    #expect(P.scanInterval(cpuPercent: nil, lastScanDuration: nil) == 2)
    #expect(P.scanInterval(cpuPercent: 40, lastScanDuration: 0.02) == 2)
    #expect(P.scanInterval(cpuPercent: 84.9, lastScanDuration: 0.149) == 2)
    #expect(P.scanInterval(cpuPercent: 85, lastScanDuration: 0.02) == 4)
    #expect(P.scanInterval(cpuPercent: 30, lastScanDuration: 0.15) == 4)
    #expect(P.scanInterval(cpuPercent: 94.9, lastScanDuration: 0.349) == 4)
    #expect(P.scanInterval(cpuPercent: 95, lastScanDuration: 0.02) == 6)
    #expect(P.scanInterval(cpuPercent: 10, lastScanDuration: 0.35) == 6)
    #expect(P.scanInterval(cpuPercent: 100, lastScanDuration: 3) == 6)
    for interval in [P.normalScanInterval, P.highLoadScanInterval, P.saturatedScanInterval] {
        #expect(interval < SystemSampler.maxProcessInterval, "process CPU must stay fresh across scans")
        #expect(interval - P.dueSlack >= SystemSampler.minProcessInterval)
    }

    var policy = HighLoadPolicy()
    #expect(policy.isDue(at: 100, cpuPercent: 99))
    policy.began(at: 100)
    policy.finished(duration: 0.4)
    #expect(policy.scanInterval(cpuPercent: 20) == 6, "a slow scan alone backs off")
    #expect(!policy.isDue(at: 104, cpuPercent: 20))
    #expect(policy.isDue(at: 106, cpuPercent: 20))
    policy.began(at: 106)
    policy.finished(duration: 0.01)
    // Requested at 106, but it waited for the main actor until 107.9: the next scan needs a full interval from there.
    var late = policy
    late.finished(duration: 0.01, readAt: 107.9)
    #expect(!late.isDue(at: 108, cpuPercent: 10) && late.isDue(at: 109.9, cpuPercent: 10))
    #expect(!policy.isDue(at: 107, cpuPercent: 20))
    #expect(policy.isDue(at: 107.98, cpuPercent: 20), "a 2 s tick that fires slightly early still scans")
    #expect(!policy.isDue(at: 109, cpuPercent: 96))
    policy.reset()
    #expect(policy.isDue(at: 106.1, cpuPercent: 99), "exposure resets the backoff")
}

@Test @MainActor func allLoopsAdvanceAtSaturationUntilReduceMotion() throws {
    var time = 10.0
    let motion = HostMotion(host: "saturation", clock: AnimationClock(time: { time }))
    let token = Exposure()
    defer {
        token.invalidate()
        motion.pause(closing: true)
    }
    var screen = try PanelFixtures.cyberpsychosisScreen()
    screen.sample?.cpu.usagePercent = 60
    motion.expose(token, data: PanelData(screen))
    let ids: [EffectID] = [.grid, .shimmer, .chartScan, .spark, .hazard]
    for id in ids {
        let cell = try #require(motion.cells[id])
        cell.recordDraw(cell.frame)
    }
    for cpu in [96.0, 100.0] {
        screen.sample?.cpu.usagePercent = cpu
        motion.update(PanelData(screen))
        let previous = ids.map { motion.cells[$0]?.frame.phase }
        time += 0.31
        #expect(motion.nextDeadline(at: time) != nil)
        motion.tick(time)
        for (id, phase) in zip(ids, previous) {
            let cell = try #require(motion.cells[id])
            #expect(cell.loopSeed != nil)
            #expect(cell.frame.phase != nil && cell.frame.phase != phase, "\(id.traceName) advances at \(cpu)%")
        }
    }
    motion.settings(DisplayOptions(reduceMotion: true))
    for cpu in [100.0, 20.0] {
        screen.sample?.cpu.usagePercent = cpu
        motion.update(PanelData(screen))
        #expect(motion.nextDeadline(at: time) == nil)
        for id in ids { #expect(motion.cells[id]?.loopSeed == nil) }
    }
}
