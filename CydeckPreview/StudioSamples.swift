import Foundation
import CydeckCore
@testable import CydeckMenu

/// Read-only inputs for the embedded Studio host. This never acquires an app recording lease.
@MainActor
final class StudioSamples {
    enum Mode: String, CaseIterable, Sendable { case live, recorded, pressure, lowLoad }
    typealias Receive = @MainActor (ScreenSnapshot, [HistoryPoint], [HistoryScan], [ActivityStore.Call]) -> Void

    static let previewRelease = UpdateRelease(
        version: "1.16.0",
        bytes: 18_400_000,
        digest: "sha256:4a9c2e81f0b73d6518e4a2c90f7b3e618d2a5c4f9b0e7d13a6c8f2e4b9d01a5c"
    )

    private var task: Task<Void, Never>?
    /// The stage the low-load script last sent. Nil in every other mode.
    private(set) var lowLoadStage: StudioLowLoad.Stage?
    /// The state the low-load demo holds, or the cycle through all of them. Kept across restarts.
    private(set) var lowLoadHold = StudioLowLoad.Hold.cycle
    private var lowLoadFrame: StudioFrame?
    private var lowLoadReceive: Receive?
    private var lowLoadStep = 0

    deinit { task?.cancel() }

    func stop() {
        task?.cancel()
        task = nil
        lowLoadStage = nil
        lowLoadFrame = nil
        lowLoadReceive = nil
    }

    /// Switches the low-load demo to one held state, or back to the cycle. The next sample goes out at once.
    func holdLowLoad(_ hold: StudioLowLoad.Hold) {
        lowLoadHold = hold
        lowLoadStep = 0
        if lowLoadFrame != nil { runLowLoad() }
    }

    /// Same cadence as the app's sampler, so the pace changes as fast as it does in the app.
    private func runLowLoad() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard self?.sendLowLoad() == true else { return }
                do { try await Task.sleep(for: .seconds(AppModel.refreshInterval)) }
                catch { return }
            }
        }
    }

    private func sendLowLoad() -> Bool {
        guard var frame = lowLoadFrame, let receive = lowLoadReceive else { return false }
        let stage = StudioLowLoad.stage(lowLoadStep, hold: lowLoadHold)
        frame.apply(stage)
        lowLoadFrame = frame
        lowLoadStage = stage
        lowLoadStep += 1
        receive(frame.screen, frame.points, frame.scans, frame.calls)
        return true
    }

    func start(_ mode: Mode, includeBattery: Bool = false, receive: @escaping Receive) {
        stop()
        if mode == .lowLoad {
            do {
                lowLoadFrame = try StudioFrame.example(pressure: false, includeBattery: includeBattery)
                lowLoadReceive = receive
                lowLoadStep = 0
                runLowLoad()
            } catch {
                receive(ScreenSnapshot(recordingError: error.localizedDescription), [], [], [])
            }
            return
        }
        if mode != .live {
            do {
                let frame = try StudioFrame.example(pressure: mode == .pressure, includeBattery: includeBattery)
                receive(frame.screen, frame.points, frame.scans, frame.calls)
            } catch {
                receive(ScreenSnapshot(recordingError: error.localizedDescription), [], [], [])
            }
            return
        }
        task = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            var source = StudioLiveSource()
            while !Task.isCancelled {
                let frame = source.next()
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    receive(frame.screen, frame.points, frame.scans, frame.calls)
                }
                do { try await Task.sleep(for: .seconds(AppModel.refreshInterval)) }
                catch { return }
            }
        }
    }
}

/// A looping synthetic load for the Low-Load Visual Language: busy, falling to idle, rising, then Low Power Mode.
enum StudioLowLoad {
    enum Phase: Sendable { case busy, medium, falling, idle, fanStopped, rising, lowPower }
    /// What the demo shows: the whole cycle, or one state held until another is chosen.
    enum Hold: Int, CaseIterable, Sendable { case cycle, busy, medium, idle, fanStopped, lowPower }
    struct Stage: Equatable, Sendable {
        var phase: Phase
        var cpu: Double
        var gpu: Double
        var rpm: Double
        var lowPower: Bool { phase == .lowPower }
    }

    static let stages: [Stage] = {
        func busy(_ rpm: Double = 4200, _ phase: Phase = .busy) -> Stage { .init(phase: phase, cpu: 62, gpu: 54, rpm: rpm) }
        func calm(_ rpm: Double, _ phase: Phase) -> Stage { .init(phase: phase, cpu: 6, gpu: 5, rpm: rpm) }
        return [busy(), busy(), busy()]
            + [3600, 3000, 2500, 2100, 1700, 1400, 1200, 1050].map { calm($0, .falling) }
            + [calm(1000, .idle), calm(1000, .idle), calm(1000, .idle)]
            + [busy(1800, .rising), busy(3000, .rising), busy(4200, .rising)]
            + [busy(), busy()]
            + [busy(4200, .lowPower), busy(4200, .lowPower), busy(4200, .lowPower)]
    }()

    static func stage(_ step: Int, hold: Hold = .cycle) -> Stage {
        switch hold {
        case .cycle: stages[step % stages.count]
        case .busy: .init(phase: .busy, cpu: 62, gpu: 54, rpm: 4200)
        case .medium: .init(phase: .medium, cpu: 35, gpu: 30, rpm: 2200)
        case .idle: .init(phase: .idle, cpu: 6, gpu: 5, rpm: 1000)
        case .fanStopped: .init(phase: .fanStopped, cpu: 6, gpu: 5, rpm: 0)
        case .lowPower: .init(phase: .lowPower, cpu: 62, gpu: 54, rpm: 4200)
        }
    }
}

private struct StudioFrame {
    var screen = ScreenSnapshot()
    var points: [HistoryPoint] = []
    var scans: [HistoryScan] = []
    var calls: [ActivityStore.Call] = []

    /// One scripted sample: the fixture machine with this stage's load and fan speed.
    mutating func apply(_ stage: StudioLowLoad.Stage) {
        guard var sample = screen.sample else { return }
        sample.timestamp = sample.timestamp.addingTimeInterval(AppModel.refreshInterval)
        sample.cpu.usagePercent = stage.cpu
        sample.cpu.userPercent = stage.cpu * 0.72
        sample.cpu.systemPercent = stage.cpu * 0.28
        if sample.cpu.pCorePercent != nil { sample.cpu.pCorePercent = stage.cpu * 0.9 }
        if sample.cpu.eCorePercent != nil { sample.cpu.eCorePercent = min(100, stage.cpu * 1.2) }
        sample.gpu?.usagePercent = stage.gpu
        if sample.gpu?.rendererPercent != nil { sample.gpu?.rendererPercent = stage.gpu }
        if var sensors = sample.sensors {
            for index in sensors.fans.indices { sensors.fans[index].rpm = stage.rpm }
            sample.sensors = sensors
        }
        screen.sample = sample
        points.append(HistoryPoint(snapshot: sample))
        if points.count > 720 { points.removeFirst(points.count - 720) }
        updateCharts()
    }

    mutating func updateCharts() {
        let tail = points.suffix(AppModel.sparklineLength)
        func series(_ key: KeyPath<HistoryPoint, Double?>) -> [CPUPoint] {
            tail.enumerated().compactMap { index, point in
                point[keyPath: key].map { CPUPoint(id: UInt64(index), value: $0) }
            }
        }
        screen.cpuHistory = series(\.cpuPercent)
        screen.gpuHistory = series(\.gpuPercent)
        screen.recentCalls = Array(calls.suffix(AppModel.visibleCallLimit).reversed())
        screen.revision &+= 1
    }

    /// Synthetic scenarios deliberately share the fixture process identities and one fixed clock.
    static func example(pressure: Bool, includeBattery: Bool = false) throws -> Self {
        var screen = try PanelFixtures.processScreen()
        let machine = try pressure ? PanelFixtures.cyberpsychosisScreen() : PanelFixtures.screen()
        guard var sample = machine.sample, let tree = screen.tree else { return .init(screen: screen) }
        let sampleTimestamp = sample.timestamp
        sample.battery = includeBattery
            ? Snapshot.Battery(percent: pressure ? 19 : 82, isCharging: false,
                               powerSource: "Battery Power", minutesRemaining: pressure ? 42 : 215)
            : nil
        sample.disk?.readAt = sampleTimestamp
        for index in screen.topProcesses.indices {
            let pid = screen.topProcesses[index].pid
            screen.topProcesses[index].startToken = tree.nodes[pid]?.startToken
        }
        screen.terminations = []
        sample.topProcesses = screen.topProcesses
        screen.sample = sample
        let now = sample.timestamp
        screen.agents = tree.sessions.map {
            .init(name: $0.name, pid: $0.serverPid, client: $0.name,
                  connectedAt: tree.nodes[$0.serverPid]?.started ?? now, lastSeen: now)
        }
        var frame = StudioFrame(screen: screen)
        let latest = HistoryPoint(snapshot: sample)
        let leaders = HistoryScan(tree: tree, top: screen.topProcesses).rows
        let tools = ["get_system_stats", "diagnose_system", "get_top_processes", "find_processes"]
        for i in (0..<720).reversed() {
            let age = Double(i * 5)
            let time = now.addingTimeInterval(-age)
            let load = (sin(age / 53) + cos(age / 29) + 2) / 4
            let peak = pressure && (age < 50 || (380...410).contains(age))
            var point = latest
            if i != 0 {
                point.t = time
                point.cpuPercent = peak ? 85 + 12 * load : 17 + 48 * load
                point.gpuPercent = peak ? 84 : 30 + 18 * cos(age / 32)
                point.memoryPressure = peak ? "critical" : pressure && age < 90 ? "warning" : "normal"
                let used = peak ? 0.94 : 0.54 + load * 0.16
                point.memoryUsedPercent = used * 100
                point.memoryUsedBytes = UInt64(Double(sample.memory.totalBytes) * used)
                point.receivedBytesPerSecond = 500_000 + 4_000_000 * load
                point.sentBytesPerSecond = 75_000 + 300_000 * load
                let diskStep = ceil(age / 30)
                point.diskAvailableBytes = latest.diskAvailableBytes.map { $0 + UInt64(diskStep) * 1_048_576 }
                point.diskReadAt = now.addingTimeInterval(-diskStep * 30)
                if includeBattery {
                    point.batteryPercent = min(100, (sample.battery?.percent ?? 82) + Int(age / 240))
                }
            }
            frame.points.append(point)
            let rows = leaders.compactMap { row -> HistoryScan.Entry? in
                if let node = tree.nodes[row.pid], node.started > time { return nil }
                let factor = i == 0 ? 1 : peak ? 1.8 : 0.45 + load
                return .init(name: row.name, pid: row.pid, cpu: row.cpu * factor, agent: row.agent)
            }
            frame.scans.append(HistoryScan(at: time, rows: rows))
            if i % 4 == 0 || i < 5 {
                frame.calls.append(.init(date: time, agent: i % 8 == 0 ? "codex" : "claude-code",
                                         tool: tools[(i / 4 + i) % tools.count]))
            }
        }
        frame.updateCharts()
        return frame
    }
}

/// One background task owns the sampler. A paused or removed stage has no polling work.
private struct StudioLiveSource {
    private let sampler = SystemSampler(slowMetricsInterval: AppModel.slowMetricsInterval, includeImportantDiskUsage: false)
    private var policy = HighLoadPolicy()
    private var frame = StudioFrame()
    private var activityToken: String?
    private var lastPresenceRead = Date.distantPast
    private let activity = ActivityStore()

    init() {
        let cutoff = Date().addingTimeInterval(-3600)
        let recent: [HistoryPoint] = Self.readTail("history.jsonl", limit: HistoryStore.capacity)
        frame.points = recent.filter { $0.t >= cutoff }
    }

    mutating func next() -> StudioFrame {
        let start = ProcessInfo.processInfo.systemUptime
        let due = policy.isDue(at: start, cpuPercent: frame.points.last?.cpuPercent)
        var entries: [Proc.Entry] = []
        var sample = sampler.sample { _ in
            guard due else { return nil }
            entries = Proc.currentUserTable() ?? []
            return entries.map(\.pid)
        }
        let now = sample.timestamp
        let cutoff = now.addingTimeInterval(-3600)
        let token = activity.changeToken()
        if token != activityToken || now.timeIntervalSince(lastPresenceRead) >= AppModel.agentRecheckInterval {
            frame.screen.agents = activity.connectedAgents(pruneStale: false)
            frame.calls = Self.readTail("activity.jsonl", limit: ActivityStore.logCapacity)
            activityToken = token
            lastPresenceRead = now
        }
        if due {
            policy.began(at: start)
            if sampler.processCPUIsFresh, let rows = sample.topProcesses {
                let top = sampler.topProcesses(sortedBy: .cpu, limit: 3, from: rows, includeParent: false)
                let tree = ProcessTree(entries: entries, processes: rows, sessions: frame.screen.agents, at: now)
                frame.screen.topProcesses = top
                frame.screen.tree = tree
                if !top.isEmpty { frame.scans.append(.init(tree: tree, top: top)) }
            }
            policy.finished(duration: ProcessInfo.processInfo.systemUptime - start)
        }
        sample.topProcesses = nil
        frame.screen.sample = sample
        frame.scans.removeAll { $0.at < cutoff || $0.at > now }
        frame.points.removeAll { $0.t < cutoff || $0.t > now }
        frame.points.append(.init(snapshot: sample))
        if frame.screen.revision.isMultiple(of: 2) && !Task.isCancelled {
            frame.screen.externalDevices = ExternalDeviceProbe.collect()
        }
        frame.updateCharts()
        return frame
    }

    /// The app's normal store creates a lock file even on reads. Read only complete
    /// records directly from the already present local log, ignoring a partial append.
    private static func readTail<T: Decodable>(_ name: String, limit: Int) -> [T] {
        let url = CydeckPaths.home.appendingPathComponent(name)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        let bound = 2 * 1024 * 1024
        guard let size = try? file.seekToEnd() else { return [] }
        let offset = size > bound ? size - UInt64(bound) : 0
        guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: bound) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let lines = data.split(separator: 10, omittingEmptySubsequences: false)
        return lines.dropFirst(offset > 0 ? 1 : 0).dropLast().suffix(limit).compactMap { try? decoder.decode(T.self, from: $0) }
    }
}
