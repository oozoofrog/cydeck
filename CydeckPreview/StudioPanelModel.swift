import Combine
import CydeckCore
@testable import CydeckMenu
import Foundation

/// Studio has no AppModel, persistent defaults, process gate, notification service or registrar.
@MainActor final class StudioPanelModel: PanelModel {
    let screenUpdates = PassthroughSubject<ScreenSnapshot, Never>()
    private(set) var screen = ScreenSnapshot()
    private(set) var historyPoints: [HistoryPoint] = []
    private(set) var observedScans: [HistoryScan] = []
    private(set) var recordedCalls: [ActivityStore.Call] = []
    var historyThrough: Date { historyPoints.last?.t ?? Date() }
    var unavailable: () -> Void = {}
    private let samples = StudioSamples()
    private(set) var includeBattery = false
    /// The scripted stage behind the current screen while the low-load demo runs.
    var lowLoadStage: StudioLowLoad.Stage? { samples.lowLoadStage }
    var lowLoadHold: StudioLowLoad.Hold { samples.lowLoadHold }
    func holdLowLoad(_ hold: StudioLowLoad.Hold) { samples.holdLowLoad(hold) }
    func setIncludeBattery(_ enabled: Bool) { includeBattery = enabled }

    init() {
        screen.panelAppearance = .dem
        screen.overlayOptions.isEnabled = true
        screen.soundEnabled = false
        screen.crtEffectEnabled = false
    }

    func start(_ mode: StudioSamples.Mode) {
        let ingest: StudioSamples.Receive = { [weak self] input, points, scans, calls in
            guard let self else { return }
            historyPoints = points
            observedScans = scans
            recordedCalls = calls
            var next = input
            next.panelAppearance = screen.panelAppearance
            next.overlayOptions = screen.overlayOptions
            next.menuBarOptions = screen.menuBarOptions
            next.soundEnabled = screen.soundEnabled
            next.crtEffectEnabled = screen.crtEffectEnabled
            next.iceShield = screen.iceShield
            next.launchAtLogin = screen.launchAtLogin
            next.revision = screen.revision
            next.sampleSequence = screen.sampleSequence &+ (next.sample == nil ? 0 : 1)
            screen = next
            publish()
        }
        if mode == .live { ingest(ScreenSnapshot(), [], [], []) }
        samples.start(mode, includeBattery: includeBattery, receive: ingest)
    }

    func stop() { samples.stop() }

    /// Injects synthetic CPU/GPU readings into the current in-memory sample so
    /// Deus Ex split-flap counters and registers animate without touching disk.
    func applySyntheticMetrics(cpu: Double, gpu: Double) {
        guard var sample = screen.sample else { return }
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
        screen.sample = sample
        historyPoints.append(HistoryPoint(snapshot: sample))
        if historyPoints.count > 720 {
            historyPoints.removeFirst(historyPoints.count - 720)
        }
        let tail = historyPoints.suffix(AppModel.sparklineLength)
        screen.cpuHistory = tail.enumerated().compactMap { index, point in
            point.cpuPercent.map { CPUPoint(id: UInt64(index), value: $0) }
        }
        screen.gpuHistory = tail.enumerated().compactMap { index, point in
            point.gpuPercent.map { CPUPoint(id: UInt64(index), value: $0) }
        }
        publish()
    }

    private func publish() {
        screen.revision &+= 1
        screenUpdates.send(screen)
    }

    func setPanelAppearance(_ appearance: PanelAppearance) { screen.panelAppearance = appearance; publish() }
    func setOverlayOptions(_ next: OverlayHUDOptions) { screen.overlayOptions = next; publish() }
    func setMenuBarOptions(_ next: MenuBarOptions) { screen.menuBarOptions = next.normalized(); publish() }
    func setCRTEffectEnabled(_ enabled: Bool) { screen.crtEffectEnabled = enabled; publish() }
    func setICEShield(_ level: ICEShieldLevel) { screen.iceShield = level; publish() }
    func setSoundEnabled(_ enabled: Bool) { screen.soundEnabled = enabled; publish() }
    func setLaunchAtLogin(_ enabled: Bool) {
        screen.launchAtLogin.status = enabled ? .enabled : .notRegistered
        publish()
    }

    func refresh() {}
    func setExposed(_ id: String, exposed: Bool) -> Bool { true }
    func perform(_ action: AppModel.Action, _ target: AgentTarget) { unavailable() }
    func refreshRegistrations() { unavailable() }
    func openLoginItemsSettings() { unavailable() }
    func requestMemoryReliefNotification() { unavailable() }
    func cancelMemoryReliefNotification() { unavailable() }
}
