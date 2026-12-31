import Combine
import CydeckCore
@testable import CydeckMenu
import Foundation

/// Studio has no AppModel, persistent defaults, process gate, notification service or registrar.
@MainActor final class StudioPanelModel: PanelModel {
    private var points: [HistoryPoint] = []
    var unavailable: () -> Void = {}
    private let samples = StudioSamples()
    /// The scripted stage behind the current screen while the low-load demo runs.
    var lowLoadStage: StudioLowLoad.Stage? { samples.lowLoadStage }
    var lowLoadHold: StudioLowLoad.Hold { samples.lowLoadHold }
    func holdLowLoad(_ hold: StudioLowLoad.Hold) { samples.holdLowLoad(hold) }

    override init() {
        super.init()
        var first = ScreenSnapshot()
        first.panelAppearance = .dem
        first.overlayOptions.isEnabled = true
        first.soundEnabled = false
        first.crtEffectEnabled = false
        show(first)
    }

    func start(_ mode: StudioSamples.Mode) {
        let ingest: StudioSamples.Receive = { [weak self] input, points in
            guard let self else { return }
            self.points = points
            var next = input
            next.panelAppearance = screen.panelAppearance
            next.overlayOptions = screen.overlayOptions
            next.menuBarOptions = screen.menuBarOptions
            next.soundEnabled = screen.soundEnabled
            next.crtEffectEnabled = screen.crtEffectEnabled
            next.iceShield = screen.iceShield
            next.launchAtLogin = screen.launchAtLogin
            next.debugZoneLabelsEnabled = screen.debugZoneLabelsEnabled
            show(next)
        }
        if mode == .live { ingest(ScreenSnapshot(), []) }
        samples.start(mode, receive: ingest)
    }

    func stop() { samples.stop() }

    /// Injects synthetic CPU/GPU readings into the current in-memory sample so
    /// the panel animates a numeric change without touching disk.
    func applySyntheticMetrics(cpu: Double, gpu: Double) {
        var next = screen
        guard var sample = next.sample else { return }
        let clampedCPU = min(100, max(0, cpu))
        let clampedGPU = min(100, max(0, gpu))
        sample.timestamp = sample.timestamp.addingTimeInterval(5)
        sample.cpu.usagePercent = clampedCPU
        sample.cpu.userPercent = clampedCPU * 0.72
        sample.cpu.systemPercent = clampedCPU * 0.28
        if sample.gpu != nil {
            sample.gpu?.usagePercent = clampedGPU
            if sample.gpu?.rendererPercent != nil {
                sample.gpu?.rendererPercent = clampedGPU
            }
        } else {
            sample.gpu = Snapshot.GPU(usagePercent: clampedGPU)
        }
        next.sample = sample
        points.append(HistoryPoint(snapshot: sample))
        if points.count > 720 {
            points.removeFirst(points.count - 720)
        }
        let tail = points.suffix(AppModel.sparklineLength)
        next.cpuHistory = tail.enumerated().compactMap { index, point in
            point.cpuPercent.map { CPUPoint(id: UInt64(index), value: $0) }
        }
        next.gpuHistory = tail.enumerated().compactMap { index, point in
            point.gpuPercent.map { CPUPoint(id: UInt64(index), value: $0) }
        }
        show(next)
    }

    override func perform(_ action: AppModel.Action, _ target: AgentTarget) { unavailable() }
    override func refreshRegistrations() { unavailable() }
}
