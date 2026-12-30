import AppKit
@testable import CydeckMenu
import Swiftal
import SwiftUI

/// Live Xcode Canvas `#Preview` studio for CYDECK Load VFX Phase 1 (6-device signatures,
/// hybrid runaway promotion, Alt Cunningham `z = -18` ghost + `0.65×` hover parallax,
/// GPU spike shockwaves, cooldown dissolve, ICE Shield 4 tiers, and HUD tiers).
///
/// Hosted in `CydeckPreview` so Xcode Previews uses `CydeckPreview.app` rather than colliding
/// with a running menu-bar `/Applications/Cydeck.app` instance. All previews pump live GPU
/// Metal frames inside Xcode Canvas (including continuous load simulation & hover parallax).
@MainActor
private struct LoadVFXMetalCanvasView: NSViewRepresentable {
    var scenario: LoadVFXPreviewScenario
    var ice: ICEShieldLevel
    var crtEnabled: Bool
    var autoCycle: Bool = false
    var manualLoad: Double? = nil
    var spikeToken: Int = 0
    var cooldownToken: Int = 0
    var onLiveStatus: ((Int, Double) -> Void)? = nil

    final class Coordinator {
        var host: LoadVFXPreviewHost?
        var lastSpikeToken = 0
        var lastCooldownToken = 0
        var lastAutoCycle = false
        var lastManualLoad: Double? = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        var initial = LoadVFXPreviewState()
        initial.scenario = scenario
        initial.ice = ice
        initial.crtEnabled = crtEnabled
        if scenario == .stage2Spike {
            let now = GPUMotionClock.now()
            initial.spikeEpoch = now
            initial.altFlickerEpoch = now
        }
        do {
            let host = try LoadVFXPreviewHost(initial: initial)
            host.onLiveStatusChange = onLiveStatus
            context.coordinator.host = host
            context.coordinator.lastSpikeToken = spikeToken
            context.coordinator.lastCooldownToken = cooldownToken
            context.coordinator.lastAutoCycle = autoCycle
            context.coordinator.lastManualLoad = manualLoad
            if autoCycle {
                host.setAutoCycle(true)
            } else if let manualLoad {
                host.applyLiveLoad(manualLoad)
            }
            return host.view
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let host = context.coordinator.host else { return }
        host.onLiveStatusChange = onLiveStatus
        if autoCycle != context.coordinator.lastAutoCycle {
            context.coordinator.lastAutoCycle = autoCycle
            host.setAutoCycle(autoCycle)
            if !autoCycle && manualLoad == nil {
                host.update { $0.liveLoadLevel = nil }
            }
        }
        if !autoCycle && manualLoad != context.coordinator.lastManualLoad {
            context.coordinator.lastManualLoad = manualLoad
            if let manualLoad {
                host.applyLiveLoad(manualLoad)
            } else {
                host.update { $0.liveLoadLevel = nil }
            }
        }
        if host.state.scenario != scenario || host.state.ice != ice || host.state.crtEnabled != crtEnabled {
            let scenarioChanged = host.state.scenario != scenario
            host.update { s in
                s.scenario = scenario
                s.ice = ice
                s.crtEnabled = crtEnabled
                if scenarioChanged {
                    s.liveLoadLevel = nil
                    s.coolingToCalm = false
                    s.dieCooldowns = [:]
                    s.altDissolveEpoch = nil
                    s.spikeEpoch = scenario == .stage2Spike ? GPUMotionClock.now() : nil
                    s.altFlickerEpoch = scenario == .stage2Spike ? GPUMotionClock.now() : nil
                    s.altBreachPulseEpoch = nil
                    s.empEpoch = nil
                }
            }
        }
        if spikeToken != context.coordinator.lastSpikeToken {
            context.coordinator.lastSpikeToken = spikeToken
            host.triggerSpike()
        }
        if cooldownToken != context.coordinator.lastCooldownToken {
            context.coordinator.lastCooldownToken = cooldownToken
            host.triggerCooldown()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.host?.retireSurface()
        coordinator.host = nil
    }
}

@MainActor
private struct LoadVFXStudioCanvas: SwiftUI.View {
    @State private var scenario: LoadVFXPreviewScenario
    @State private var ice: ICEShieldLevel
    @State private var crtEnabled = true
    @State private var autoCycle: Bool
    @State private var manualLoad: Double? = nil
    @State private var sliderValue: Double = 0.92
    @State private var liveStage: Int = 4
    @State private var spikeToken = 0
    @State private var cooldownToken = 0

    init(scenario: LoadVFXPreviewScenario = .stage4Meltdown,
         ice: ICEShieldLevel = .standard,
         autoCycle: Bool = false) {
        _scenario = State(initialValue: scenario)
        _ice = State(initialValue: ice)
        _autoCycle = State(initialValue: autoCycle)
    }

    private var stageTint: SwiftUI.Color {
        switch liveStage {
        case 4: return SwiftUI.Color(red: 1.0, green: 0.12, blue: 0.28)
        case 3: return SwiftUI.Color(red: 1.0, green: 0.34, blue: 0.12)
        case 2: return SwiftUI.Color(red: 1.0, green: 0.68, blue: 0.12)
        case 1: return SwiftUI.Color(red: 0.20, green: 0.84, blue: 0.95)
        default: return SwiftUI.Color(red: 0.55, green: 0.65, blue: 0.72)
        }
    }

    var body: some SwiftUI.View {
        SwiftUI.VStack(spacing: 8) {
            SwiftUI.VStack(spacing: 6) {
                SwiftUI.HStack(spacing: 6) {
                    SwiftUI.Picker("Scenario", selection: $scenario) {
                        SwiftUI.ForEach(LoadVFXPreviewScenario.allCases, id: \.self) { item in
                            SwiftUI.Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .onChange(of: scenario) { _, _ in
                        autoCycle = false
                        manualLoad = nil
                    }

                    SwiftUI.Toggle("CRT", isOn: $crtEnabled)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    SwiftUI.Button(autoCycle ? "⏸ 정지" : "▶ 자동") {
                        if !autoCycle && scenario.isHUD { scenario = .stage4Meltdown }
                        manualLoad = nil
                        autoCycle.toggle()
                    }
                    .controlSize(.small)
                    .tint(autoCycle ? .red : .cyan)
                }

                SwiftUI.HStack(spacing: 6) {
                    SwiftUI.Picker("ICE", selection: $ice) {
                        SwiftUI.Text("SEAL").tag(ICEShieldLevel.seal)
                        SwiftUI.Text("DAMP").tag(ICEShieldLevel.damp)
                        SwiftUI.Text("STD").tag(ICEShieldLevel.standard)
                        SwiftUI.Text("RAW").tag(ICEShieldLevel.raw)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)

                    SwiftUI.Button("⚡ 스파이크") {
                        autoCycle = false
                        spikeToken += 1
                    }
                    .controlSize(.small)

                    SwiftUI.Button("❄ 급냉각") {
                        autoCycle = false
                        manualLoad = nil
                        cooldownToken += 1
                    }
                    .controlSize(.small)
                }

                SwiftUI.HStack(spacing: 8) {
                    SwiftUI.Text("실시간 부하")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    SwiftUI.Slider(value: $sliderValue, in: 0...1) { editing in
                        if editing {
                            autoCycle = false
                            if scenario.isHUD { scenario = .stage4Meltdown }
                        }
                    }
                    .controlSize(.small)
                    .onChange(of: sliderValue) { _, newValue in
                        if !autoCycle {
                            if scenario.isHUD { scenario = .stage4Meltdown }
                            manualLoad = newValue
                        }
                    }
                    SwiftUI.Text("\(Int((sliderValue * 100).rounded()))%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .frame(width: 34, alignment: .trailing)
                    SwiftUI.Text("S\(liveStage)")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(stageTint.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(stageTint)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            LoadVFXMetalCanvasView(
                scenario: scenario,
                ice: ice,
                crtEnabled: crtEnabled,
                autoCycle: autoCycle,
                manualLoad: manualLoad,
                spikeToken: spikeToken,
                cooldownToken: cooldownToken,
                onLiveStatus: { stage, level in
                    liveStage = stage
                    if autoCycle { sliderValue = level }
                }
            )
            .frame(
                width: scenario.isHUD ? (scenario == .hudXRayStage4 ? 236 : 196) : S.panelWidth,
                height: scenario.isHUD ? (scenario == .hudXRayStage4 ? 128 : 42) : S.panelHeight
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
    }
}

#Preview("Load VFX · 인터랙티브 스튜디오", traits: .fixedLayout(width: 396, height: 804)) {
    LoadVFXStudioCanvas(scenario: .stage4Meltdown, ice: .standard, autoCycle: false)
}

#Preview("실시간 부하 사이클 (0→4→냉각)", traits: .fixedLayout(width: 396, height: 804)) {
    LoadVFXStudioCanvas(scenario: .stage4Meltdown, ice: .standard, autoCycle: true)
}

#Preview("Stage 4 · 블랙월 붕괴 + 알트", traits: .fixedLayout(width: 360, height: 690)) {
    LoadVFXMetalCanvasView(scenario: .stage4Meltdown, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}

#Preview("Stage 3 · CPU 단독 폭주", traits: .fixedLayout(width: 360, height: 690)) {
    LoadVFXMetalCanvasView(scenario: .stage3CPURunaway, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}

#Preview("Stage 4 · Z1 PROC 알트 잔상", traits: .fixedLayout(width: 360, height: 690)) {
    LoadVFXMetalCanvasView(scenario: .stage4ProcAlt, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}

#Preview("Stage 2 · 스파이크 + 알트 스침", traits: .fixedLayout(width: 360, height: 690)) {
    LoadVFXMetalCanvasView(scenario: .stage2Spike, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}

#Preview("업데이트 배타 (Alt + Cube)", traits: .fixedLayout(width: 360, height: 690)) {
    LoadVFXMetalCanvasView(scenario: .updateExclusion, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}

#Preview("X-Ray HUD · Stage 4", traits: .fixedLayout(width: 248, height: 140)) {
    LoadVFXMetalCanvasView(scenario: .hudXRayStage4, ice: .standard, crtEnabled: true)
        .background(SwiftUI.Color(red: 0.06, green: 0.065, blue: 0.08))
        .preferredColorScheme(.dark)
}
