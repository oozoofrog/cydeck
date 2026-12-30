import CydeckCore
import Foundation
import Swiftal

/// Distinct per-device visual signature for the six CYDECK hardware subsystems (`CYDECK_LOAD_VFX_SPEC.md` §6).
struct DeviceVFXSignature: Equatable, Sendable {
    let metric: MetricID
    let primary: ColorRGBA
    let secondary: ColorRGBA
    let emberSpeedTier1: Float
    let emberSpeedTier2: Float
    let arcSpeed: Float
    let accentKind: GPUProceduralEffect

    static let whiteHot = ColorRGBA(hex: 0xE2E6FF)
    static let electricBlue = ColorRGBA(hex: 0x607FFF)
    static let surgeGreen = ColorRGBA(hex: 0x39FFAA)

    static func signature(for metric: MetricID) -> DeviceVFXSignature {
        switch metric {
        case .cpu:
            return DeviceVFXSignature(
                metric: .cpu, primary: Ink.amber.rgba, secondary: Ink.fury.rgba,
                emberSpeedTier1: 1.9, emberSpeedTier2: 2.35, arcSpeed: 2.2, accentKind: .pulse)
        case .gpu:
            return DeviceVFXSignature(
                metric: .gpu, primary: Ink.magenta.rgba, secondary: Ink.cyan.rgba,
                emberSpeedTier1: 1.6, emberSpeedTier2: 2.1, arcSpeed: 2.3, accentKind: .scanline)
        case .memory:
            return DeviceVFXSignature(
                metric: .memory, primary: Ink.yellow.rgba, secondary: Ink.magenta.rgba,
                emberSpeedTier1: 1.45, emberSpeedTier2: 1.9, arcSpeed: 2.0, accentKind: .stripes)
        case .disk:
            return DeviceVFXSignature(
                metric: .disk, primary: Ink.amber.rgba, secondary: whiteHot,
                emberSpeedTier1: 1.55, emberSpeedTier2: 2.05, arcSpeed: 2.25, accentKind: .sparks)
        case .network:
            return DeviceVFXSignature(
                metric: .network, primary: Ink.cyan.rgba, secondary: electricBlue,
                emberSpeedTier1: 1.75, emberSpeedTier2: 2.25, arcSpeed: 2.8, accentKind: .sparks)
        case .battery:
            return DeviceVFXSignature(
                metric: .battery, primary: surgeGreen, secondary: SwiftalBezelFrame.criticalRim,
                emberSpeedTier1: 1.35, emberSpeedTier2: 1.85, arcSpeed: 2.4, accentKind: .pulse)
        }
    }
}

/// Exposure mode of the Alt Cunningham overload ghost layer (`CYDECK_LOAD_VFX_SPEC.md` §7.2).
enum AltGhostMode: Equatable, Sendable {
    case none
    /// Mode A: 0.40 s subliminal flicker on Stage 2 spike ignition (peak 0.14, min 8 s interval).
    case subliminalFlicker
    /// Mode B: sustained Stage 3 deep-layer bleed at `z = -18` (0.10–0.22 breathing).
    case deepBleed
    /// Mode C: Stage 4 Blackwall breach apparition (0.24–0.38 sustained, 0.48 entry pulse).
    case breach
    /// 1.5 s GPU dissolve upward after demoting from Stage 3/4 to 0/1.
    case dissolving
}

/// Resolved rendering budget for the Alt Cunningham overload ghost (`z = -18` panel / X-Ray cutaway).
struct AltGhostBudget: Equatable, Sendable {
    static let maxRawOpacity: Float = 0.52
    static let maxDampOpacity: Float = 0.14
    static let maxHUDStage3Opacity: Float = 0.14
    static let maxHUDStage4Opacity: Float = 0.22

    let mode: AltGhostMode
    let baseOpacity: Float
    let peakOpacity: Float
    let glyphDensity: Float
    let tremorActivity: Float
    let tremorIntensity: Float
    /// X-Ray HUD cutaway background opacity (`0` for Minimal HUD or when unmounted).
    let hudOpacity: Float

    var isMounted: Bool { mode != .none && (baseOpacity > 0 || peakOpacity > 0 || mode == .dissolving) }

    static let none = AltGhostBudget(
        mode: .none, baseOpacity: 0, peakOpacity: 0,
        glyphDensity: 0, tremorActivity: 0, tremorIntensity: 0, hudOpacity: 0)

    /// Computes the ghost budget from the resolved stage, ICE Shield, display options, and update exclusion flag.
    static func resolve(stage: Int, ice: ICEShieldLevel, options: DisplayOptions,
                        lowPower: Bool = false, updateActive: Bool = false,
                        spikeFlickerActive: Bool = false, breachPulseActive: Bool = false,
                        dissolving: Bool = false) -> AltGhostBudget {
        // Hard exclusion gates: update active, sealed ICE, Low Power, Reduce Motion, Increase Contrast, Reduce Transparency.
        guard !updateActive, !lowPower, ice != .seal,
              !options.reduceMotion, !options.increaseContrast, !options.reduceTransparency else {
            return .none
        }
        // `.damp` blocks Stage 2–3 entirely and allows only a subtle static depth glow (`<= 0.14`) at Stage 4.
        if ice == .damp {
            if stage >= 4 {
                return AltGhostBudget(
                    mode: .breach, baseOpacity: maxDampOpacity, peakOpacity: maxDampOpacity,
                    glyphDensity: 0.56, tremorActivity: 0.14, tremorIntensity: 0.60,
                    hudOpacity: min(maxHUDStage4Opacity, 0.12))
            }
            if dissolving {
                return AltGhostBudget(
                    mode: .dissolving, baseOpacity: 0, peakOpacity: maxDampOpacity,
                    glyphDensity: 0.56, tremorActivity: 0.14, tremorIntensity: 0.60, hudOpacity: 0)
            }
            return .none
        }

        let gain = ice.multiplier
        let densityScale: Float = ice == .raw ? 1.15 : 1.0
        func clampedOpacity(_ base: Float) -> Float { min(maxRawOpacity, base * (ice == .raw ? 1.25 : gain)) }
        func clampedDensity(_ base: Float) -> Float { min(0.96, base * densityScale) }

        if stage >= 4 {
            let base = clampedOpacity(0.42)
            let peak = clampedOpacity(breachPulseActive ? 0.50 : 0.46)
            return AltGhostBudget(
                mode: .breach, baseOpacity: base, peakOpacity: peak,
                glyphDensity: clampedDensity(0.90), tremorActivity: 0.30, tremorIntensity: 0.85,
                hudOpacity: min(maxHUDStage4Opacity, 0.22 * (ice == .raw ? 1 : gain)))
        }
        if stage == 3 {
            let base = clampedOpacity(0.28)
            let peak = clampedOpacity(0.34)
            return AltGhostBudget(
                mode: .deepBleed, baseOpacity: base, peakOpacity: peak,
                glyphDensity: clampedDensity(0.76), tremorActivity: 0.20, tremorIntensity: 0.78,
                hudOpacity: min(maxHUDStage3Opacity, 0.14 * (ice == .raw ? 1 : gain)))
        }
        if stage == 2, spikeFlickerActive {
            let peak = clampedOpacity(0.20)
            return AltGhostBudget(
                mode: .subliminalFlicker, baseOpacity: 0, peakOpacity: peak,
                glyphDensity: clampedDensity(0.66), tremorActivity: 0.24, tremorIntensity: 0.82,
                hudOpacity: 0)
        }
        if dissolving {
            return AltGhostBudget(
                mode: .dissolving, baseOpacity: 0, peakOpacity: clampedOpacity(0.26),
                glyphDensity: clampedDensity(0.64), tremorActivity: 0.20, tremorIntensity: 0.80,
                hudOpacity: 0)
        }
        return .none
    }
}

/// One-shot GPU spike ignition event (`CYDECK_LOAD_VFX_SPEC.md` §4.4).
struct OverloadSpikeEvent: Equatable, Sendable {
    let device: MetricID
    let epoch: Double
    let duration: Double
    /// True when the spike carries a WCAG-rate-limited `.impact` flash.
    let triggersImpact: Bool
    /// True when a Stage 2 spike triggers the 0.40 s Alt subliminal flicker.
    let triggersAltFlicker: Bool
    /// True when entering Stage 4 triggers the 0.60 s Alt breach entry pulse.
    let triggersAltBreachPulse: Bool

    static let shockwaveDuration: Double = 0.45
    static let sandevistanDuration: Double = 0.25
    static let altFlickerDuration: Double = 0.40
    static let altBreachPulseDuration: Double = 0.60
}

/// Rising-edge overload audio cues emitted by `OverloadDynamics` (subject to per-cue cooldowns).
enum OverloadAudioEvent: Equatable, Sendable {
    case none
    /// Stage 2 spike relay tick (min 6 s cooldown).
    case spikeTick
    /// Stage 3 sustained/entering overload warning (min 8 s cooldown).
    case warning
    /// Stage 4 Blackwall breach sub-bass drop (min 10 s cooldown).
    case blackwallDrop
}

/// Immutable snapshot of `OverloadDynamics` consumed by views and `SwiftalMacSchematic` (zero layout timers).
struct OverloadDynamicsSnapshot: Equatable, Sendable {
    let faults: [MetricID: ComponentFault]
    let cascade: OverloadCascade
    let effectiveStage: Int
    /// Last admitted spike shockwave (`nil` when expired or sealed).
    let spike: OverloadSpikeEvent?
    /// Per-device cooldown afterglow start epochs (`1.4 s` GPU fade when a critical device clears).
    let dieCooldowns: [MetricID: Double]
    /// Grid/rim thermal cool-down start epoch (`1.0 s`).
    let gridCooldownEpoch: Double?
    /// Alt ghost dissolve start epoch (`1.5 s` upward fade when demoting from Stage 3/4 to 0/1).
    let altDissolveEpoch: Double?
    /// Active Stage 2 subliminal flicker epoch (`0.40 s`).
    let altFlickerEpoch: Double?
    /// Active Stage 4 breach entry pulse epoch (`0.60 s`).
    let altBreachPulseEpoch: Double?
    /// Low-battery (`<= 15%` non-charging) flag for PWR brownout pulse vs high-wattage capacitor arc.
    let lowBatteryFault: Bool
    /// High-wattage (`systemWatts >= warn`) flag for PWR capacitor discharge arc.
    let highPowerFault: Bool
    /// Critical low-space (`availableBytes < 5 GiB`) flag for DISK warning border pulse.
    let lowDiskSpaceFault: Bool
    /// Normalized memory compression pressure `0...1` for MEM `.stripes` speed scaling.
    let memoryCompressionRatio: Float
    /// Active swap transfer flag (`swapUsedBytes > 0`) for MEM→SSD trace pulse.
    let swapActive: Bool

    static let calm = OverloadDynamicsSnapshot(
        faults: [:], cascade: OverloadCascade(faults: [:], effectiveStage: 0), effectiveStage: 0,
        spike: nil, dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: nil,
        altFlickerEpoch: nil, altBreachPulseEpoch: nil,
        lowBatteryFault: false, highPowerFault: false, lowDiskSpaceFault: false,
        memoryCompressionRatio: 0, swapActive: false)

    func isSpikeActive(at now: Double) -> Bool {
        guard let spike else { return false }
        return now >= spike.epoch && now < spike.epoch + spike.duration
    }

    func isAltFlickerActive(at now: Double) -> Bool {
        guard let epoch = altFlickerEpoch else { return false }
        return now >= epoch && now < epoch + OverloadSpikeEvent.altFlickerDuration
    }

    func isAltBreachPulseActive(at now: Double) -> Bool {
        guard let epoch = altBreachPulseEpoch else { return false }
        return now >= epoch && now < epoch + OverloadSpikeEvent.altBreachPulseDuration
    }

    func isAltDissolving(at now: Double) -> Bool {
        guard let epoch = altDissolveEpoch else { return false }
        return now >= epoch && now < epoch + OverloadDynamics.altDissolveDuration
    }

    /// Remaining cooldown progress `0...1` (`1` just started, `0` expired) for a cooled die.
    func dieCooldownFraction(for metric: MetricID, at now: Double) -> Float {
        guard let epoch = dieCooldowns[metric], now >= epoch else { return 0 }
        let elapsed = now - epoch
        guard elapsed < OverloadDynamics.dieCooldownDuration else { return 0 }
        return Float(1 - elapsed / OverloadDynamics.dieCooldownDuration)
    }

    /// Remaining grid cooldown fraction `0...1` when returning to calm.
    func gridCooldownFraction(at now: Double) -> Float {
        guard let epoch = gridCooldownEpoch, now >= epoch else { return 0 }
        let elapsed = now - epoch
        guard elapsed < OverloadDynamics.gridCooldownDuration else { return 0 }
        return Float(1 - elapsed / OverloadDynamics.gridCooldownDuration)
    }
}

/// Result of feeding one telemetry sample into `OverloadDynamics`.
struct OverloadTransitionResult: Equatable, Sendable {
    let snapshot: OverloadDynamicsSnapshot
    /// Newly admitted spike event on this tick (nil if none or rate-limited).
    let admittedSpike: OverloadSpikeEvent?
    /// Rising-edge audio cue for this tick.
    let audio: OverloadAudioEvent
    /// True when the Alt ghost newly entered dissolve on this tick.
    let startedAltDissolve: Bool
    /// True when the Alt ghost should fire a fresh GPU transition (flicker / breach pulse / dissolve).
    var needsHostQuickeningUntil: Double?
}

/// Pure value-type hybrid load state machine (`CYDECK_LOAD_VFX_SPEC.md` §4).
/// Integrates 6-device fault evaluation (`PWR` included), single-device runaway promotion (capped at Stage 3),
/// 4-device total meltdown gate (Stage 4), attack/release hysteresis with minimum dwell, rate-limited spike
/// ignition, and GPU cooldown afterglow timelines.
struct OverloadDynamics: Equatable, Sendable {
    // MARK: Spec constants

    static let singleRunawaySeconds: Double = 4.0
    static let extremeRunawaySeconds: Double = 12.0
    static let minimumDwellSeconds: Double = 2.5
    static let percentHysteresis: Double = 5.0
    static let scoreHysteresis: Int = 5
    static let deviceSpikeCooldown: Double = 3.0
    static let altFlickerCooldown: Double = 8.0
    static let spikeTickAudioCooldown: Double = 6.0
    static let warningAudioCooldown: Double = 8.0
    static let blackwallAudioCooldown: Double = 10.0

    static let dieCooldownDuration: Double = 1.4
    static let gridCooldownDuration: Double = 1.0
    static let altDissolveDuration: Double = 1.5

    static let diskWarnThroughput: Double = 1_500_000_000   // 1.5 GB/s
    static let diskCritThroughput: Double = 3_000_000_000   // 3.0 GB/s
    static let memorySwapWarnPercent: Double = 88.0
    static let batteryWarnPercent: Int = 15
    static let batteryCritPercent: Int = 7

    /// Form-factor specific power thresholds (`CYDECK_LOAD_VFX_SPEC.md` §4.1).
    static func powerThresholds(for formFactor: MacFormFactor) -> (warn: Double, critical: Double) {
        switch formFactor {
        case .macBookAir: return (25, 35)
        case .macBookPro: return (65, 95)
        case .macMini: return (45, 70)
        case .macStudio, .macPro: return (120, 180)
        case .iMac: return (85, 130)
        case .unknown: return (90, 140)
        }
    }

    // MARK: Mutable state

    private(set) var faults: [MetricID: ComponentFault] = [:]
    private(set) var effectiveStage: Int = 0
    private var stageEnteredAt: Double = -.infinity
    private var criticalSince: [MetricID: Double] = [:]
    private var previousScore: Int?
    private var previousUtilizations: [MetricID: Double] = [:]
    private var lastSpikeByDevice: [MetricID: Double] = [:]
    private var lastAltFlickerAt: Double = -.infinity
    private var lastAudioAt: [OverloadAudioEvent: Double] = [:]
    private var impactLimiter = CRTImpactLimiter()

    private var activeSpike: OverloadSpikeEvent?
    private var dieCooldowns: [MetricID: Double] = [:]
    private var gridCooldownEpoch: Double?
    private var altDissolveEpoch: Double?
    private var altFlickerEpoch: Double?
    private var altBreachPulseEpoch: Double?

    private(set) var snapshot: OverloadDynamicsSnapshot = .calm

    // MARK: Evaluation helpers

    /// Pure 6-device fault evaluation with release hysteresis against `previousFaults`.
    /// Missing/unavailable readings are excluded and never treated as zero.
    static func evaluateFaults(sample: Snapshot?, formFactor: MacFormFactor, strain: SystemStrain,
                               previousFaults: [MetricID: ComponentFault] = [:]) -> (
        faults: [MetricID: ComponentFault],
        lowBattery: Bool,
        highPower: Bool,
        lowDiskSpace: Bool,
        compressionRatio: Float,
        swapActive: Bool
    ) {
        guard let s = sample else { return ([:], false, false, false, 0, false) }
        var result: [MetricID: ComponentFault] = [:]

        func percentFault(_ value: Double, warn: Double, crit: Double, prior: ComponentFault) -> ComponentFault {
            let critRelease = crit - percentHysteresis
            let warnRelease = warn - percentHysteresis
            if value >= crit || (prior == .critical && value >= critRelease) { return .critical }
            if value >= warn || (prior >= .warning && value >= warnRelease) { return .warning }
            return .none
        }

        // 1. CPU (usage + thermalState)
        var cpuFault: ComponentFault = .none
        if s.isAvailable("cpu") {
            cpuFault = percentFault(s.cpu.usagePercent, warn: SystemStrain.busyPercent,
                                    crit: SystemStrain.saturatedPercent, prior: previousFaults[.cpu] ?? .none)
        }
        switch s.thermalState {
        case "critical": cpuFault = max(cpuFault, .critical)
        case "serious": cpuFault = max(cpuFault, .warning)
        default: break
        }
        if cpuFault != .none { result[.cpu] = cpuFault }

        // 2. GPU
        if let gpu = s.gpu, s.isAvailable("gpu") {
            let gpuFault = percentFault(gpu.usagePercent, warn: SystemStrain.busyPercent,
                                        crit: SystemStrain.saturatedPercent, prior: previousFaults[.gpu] ?? .none)
            if gpuFault != .none { result[.gpu] = gpuFault }
        }

        // 3. MEM (pressure + swap-assisted high utilization)
        var memFault: ComponentFault = .none
        if s.isAvailable("memoryPressure") {
            switch s.memory.pressure {
            case "critical": memFault = max(memFault, .critical)
            case "warning": memFault = max(memFault, .warning)
            default: break
            }
        }
        let swapActive = s.isAvailable("swap") && s.memory.swapUsedBytes > 0
        if s.isAvailable("memory"), s.memory.totalBytes > 0, swapActive {
            let priorMem = previousFaults[.memory] ?? .none
            let memWarnThreshold = priorMem >= .warning ? memorySwapWarnPercent - percentHysteresis : memorySwapWarnPercent
            if s.memory.usedPercent >= memWarnThreshold {
                memFault = max(memFault, .warning)
            }
        }
        if memFault != .none { result[.memory] = memFault }

        let compressionRatio: Float = (s.isAvailable("memory") && s.memory.totalBytes > 0)
            ? Float(min(1, max(0, Double(s.memory.compressedBytes) / Double(s.memory.totalBytes) * 4)))
            : 0

        // 4. DISK (low free space + aggregate block throughput)
        var diskFault: ComponentFault = .none
        var lowDiskSpace = false
        if let disk = s.disk, s.isAvailable("disk") {
            if disk.totalBytes > 0 && disk.availableBytes < SystemStrain.lowDiskBytes {
                if disk.availableBytes < SystemStrain.criticalDiskBytes {
                    diskFault = max(diskFault, .critical)
                    lowDiskSpace = true
                } else {
                    diskFault = max(diskFault, .warning)
                }
            }
            if disk.readBytesPerSecond != nil || disk.writeBytesPerSecond != nil {
                let total = max(0, disk.readBytesPerSecond ?? 0) + max(0, disk.writeBytesPerSecond ?? 0)
                let prior = previousFaults[.disk] ?? .none
                if total >= diskCritThroughput || (prior == .critical && total >= diskCritThroughput * 0.95) {
                    diskFault = max(diskFault, .critical)
                } else if total >= diskWarnThroughput || (prior >= .warning && total >= diskWarnThroughput * 0.95) {
                    diskFault = max(diskFault, .warning)
                }
            }
        }
        if diskFault != .none { result[.disk] = diskFault }

        // 5. NET
        if s.isAvailable("network") {
            let totalRate = max(0, s.network.receivedBytesPerSecond) + max(0, s.network.sentBytesPerSecond)
            let prior = previousFaults[.network] ?? .none
            if totalRate >= SystemStrain.saturatedNetworkBytesPerSecond
                || (prior == .critical && totalRate >= SystemStrain.saturatedNetworkBytesPerSecond * 0.95) {
                result[.network] = .critical
            } else if totalRate >= SystemStrain.busyNetworkBytesPerSecond
                || (prior >= .warning && totalRate >= SystemStrain.busyNetworkBytesPerSecond * 0.95) {
                result[.network] = .warning
            }
        }

        // 6. PWR / BAT (low non-charging battery OR high systemWatts by form factor)
        var pwrFault: ComponentFault = .none
        var lowBattery = false
        var highPower = false
        let priorPwr = previousFaults[.battery] ?? .none
        if let bat = s.battery, !bat.isCharging {
            let critRelease = batteryCritPercent + Int(percentHysteresis)
            let warnRelease = batteryWarnPercent + Int(percentHysteresis)
            if bat.percent <= batteryCritPercent || (priorPwr == .critical && bat.percent <= critRelease) {
                pwrFault = max(pwrFault, .critical)
                lowBattery = true
            } else if bat.percent <= batteryWarnPercent || (priorPwr >= .warning && bat.percent <= warnRelease) {
                pwrFault = max(pwrFault, .warning)
                lowBattery = true
            }
        }
        if let watts = s.sensors?.systemWatts, watts.isFinite {
            let thresholds = powerThresholds(for: formFactor)
            if watts >= thresholds.critical || (priorPwr == .critical && watts >= thresholds.critical * 0.95) {
                pwrFault = max(pwrFault, .critical)
                highPower = true
            } else if watts >= thresholds.warn || (priorPwr >= .warning && watts >= thresholds.warn * 0.95) {
                pwrFault = max(pwrFault, .warning)
                highPower = true
            }
        }
        if pwrFault != .none { result[.battery] = pwrFault }

        return (result, lowBattery, highPower, lowDiskSpace, compressionRatio, swapActive)
    }

    private static func utilizations(for sample: Snapshot?) -> [MetricID: Double] {
        guard let s = sample else { return [:] }
        var map: [MetricID: Double] = [:]
        if s.isAvailable("cpu") { map[.cpu] = s.cpu.usagePercent }
        if let gpu = s.gpu, s.isAvailable("gpu") { map[.gpu] = gpu.usagePercent }
        if s.isAvailable("memory"), s.memory.totalBytes > 0 { map[.memory] = s.memory.usedPercent }
        return map
    }

    // MARK: Reset & Ingestion

    mutating func reset() {
        self = OverloadDynamics()
    }

    /// Primes baseline readings without emitting spikes, cooldowns, or audio cues (first sample of an exposure).
    mutating func prime(sample: Snapshot?, formFactor: MacFormFactor, strain: SystemStrain, at now: Double) {
        let eval = Self.evaluateFaults(sample: sample, formFactor: formFactor, strain: strain)
        faults = eval.faults
        let cascade = OverloadCascade(faults: eval.faults)
        effectiveStage = cascade.stage
        stageEnteredAt = now
        criticalSince = [:]
        for (id, fault) in eval.faults where fault == .critical { criticalSince[id] = now }
        previousScore = strain.score
        previousUtilizations = Self.utilizations(for: sample)
        activeSpike = nil
        dieCooldowns = [:]
        gridCooldownEpoch = nil
        altDissolveEpoch = nil
        altFlickerEpoch = nil
        altBreachPulseEpoch = nil
        snapshot = OverloadDynamicsSnapshot(
            faults: eval.faults,
            cascade: OverloadCascade(faults: eval.faults, effectiveStage: effectiveStage),
            effectiveStage: effectiveStage,
            spike: nil, dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: nil,
            altFlickerEpoch: nil, altBreachPulseEpoch: nil,
            lowBatteryFault: eval.lowBattery, highPowerFault: eval.highPower,
            lowDiskSpaceFault: eval.lowDiskSpace,
            memoryCompressionRatio: eval.compressionRatio, swapActive: eval.swapActive)
    }

    /// Advances the state machine on a new telemetry sample at `now` (`GPUMotionClock.now()`).
    @discardableResult
    mutating func ingest(sample: Snapshot?, formFactor: MacFormFactor, strain: SystemStrain,
                         ice: ICEShieldLevel, options: DisplayOptions, lowPower: Bool = false,
                         at now: Double) -> OverloadTransitionResult {
        guard now.isFinite else {
            return OverloadTransitionResult(snapshot: snapshot, admittedSpike: nil, audio: .none,
                                            startedAltDissolve: false, needsHostQuickeningUntil: nil)
        }

        // Immediate stop bypasses minimum dwell when user seals ICE or enables Reduce Motion / Low Power.
        let suppressAllMotion = ice == .seal || options.reduceMotion || lowPower

        let priorFaults = faults
        let priorStage = effectiveStage
        let eval = Self.evaluateFaults(sample: sample, formFactor: formFactor, strain: strain,
                                       previousFaults: suppressAllMotion ? [:] : priorFaults)
        let newFaults = eval.faults

        // Track sustained critical duration per device.
        for id in OverloadCascade.devices {
            if newFaults[id] == .critical {
                if criticalSince[id] == nil { criticalSince[id] = now }
            } else {
                criticalSince[id] = nil
            }
        }

        let rawCascade = OverloadCascade(faults: newFaults)
        let cascadeStage = rawCascade.cascadeStage

        // Single-device runaway promotion (max stage 3; stage 4 strictly requires 4+ faulted devices).
        let scoreForRunaway = priorStage >= 3 ? (95 - Self.scoreHysteresis) : 95
        let scoreForSingle = priorStage >= 2 ? (90 - Self.scoreHysteresis) : 90
        let criticalCondition = sample?.thermalState == "critical"
            || (sample?.isAvailable("memoryPressure") == true && sample?.memory.pressure == "critical")
            || strain.score >= scoreForSingle

        var singleRunaway = false
        var extremeRunaway = false
        for (id, fault) in newFaults where fault == .critical {
            let sustained = max(0, now - (criticalSince[id] ?? now))
            if sustained >= Self.singleRunawaySeconds && criticalCondition {
                singleRunaway = true
                if sustained >= Self.extremeRunawaySeconds && strain.score >= scoreForRunaway {
                    extremeRunaway = true
                }
            }
        }
        let anyCritical = newFaults.values.contains(.critical)
        let runawayStage = extremeRunaway ? 3 : singleRunaway ? 2 : (rawCascade.faulted.count == 1 && anyCritical ? 1 : 0)
        let targetStage = max(cascadeStage, runawayStage)

        // Attack (immediate) vs Release (minimum dwell 2.5 s, unless suppressed).
        let nextStage: Int
        if suppressAllMotion {
            nextStage = targetStage
            stageEnteredAt = now
        } else if targetStage > priorStage {
            nextStage = targetStage
            stageEnteredAt = now
        } else if targetStage < priorStage {
            if now - stageEnteredAt >= Self.minimumDwellSeconds {
                nextStage = targetStage
                stageEnteredAt = now
            } else {
                nextStage = priorStage
            }
        } else {
            nextStage = priorStage
        }

        faults = newFaults
        effectiveStage = nextStage

        // Prune expired cooldowns and spikes.
        dieCooldowns = dieCooldowns.filter { id, epoch in
            newFaults[id] == nil && now >= epoch && now < epoch + Self.dieCooldownDuration
        }
        if let gridEpoch = gridCooldownEpoch, now >= gridEpoch + Self.gridCooldownDuration { gridCooldownEpoch = nil }
        if let dissolveEpoch = altDissolveEpoch, now >= dissolveEpoch + Self.altDissolveDuration { altDissolveEpoch = nil }
        if let flickerEpoch = altFlickerEpoch, now >= flickerEpoch + OverloadSpikeEvent.altFlickerDuration { altFlickerEpoch = nil }
        if let breachEpoch = altBreachPulseEpoch, now >= breachEpoch + OverloadSpikeEvent.altBreachPulseDuration { altBreachPulseEpoch = nil }
        if let spike = activeSpike, now >= spike.epoch + spike.duration { activeSpike = nil }

        // Handle immediate motion suppression (`.seal` / Reduce Motion / Low Power).
        if suppressAllMotion {
            activeSpike = nil
            dieCooldowns.removeAll()
            gridCooldownEpoch = nil
            altDissolveEpoch = nil
            altFlickerEpoch = nil
            altBreachPulseEpoch = nil
            previousScore = strain.score
            previousUtilizations = Self.utilizations(for: sample)
            snapshot = OverloadDynamicsSnapshot(
                faults: newFaults,
                cascade: OverloadCascade(faults: newFaults, effectiveStage: nextStage),
                effectiveStage: nextStage,
                spike: nil, dieCooldowns: [:], gridCooldownEpoch: nil, altDissolveEpoch: nil,
                altFlickerEpoch: nil, altBreachPulseEpoch: nil,
                lowBatteryFault: eval.lowBattery, highPowerFault: eval.highPower,
                lowDiskSpaceFault: eval.lowDiskSpace,
                memoryCompressionRatio: eval.compressionRatio, swapActive: eval.swapActive)
            return OverloadTransitionResult(snapshot: snapshot, admittedSpike: nil, audio: .none,
                                            startedAltDissolve: false, needsHostQuickeningUntil: nil)
        }

        // Re-escalation immediately cancels running cooldown timelines (§4.4).
        var startedAltDissolve = false
        if nextStage > priorStage {
            gridCooldownEpoch = nil
            altDissolveEpoch = nil
        } else if priorStage >= 2 && nextStage <= 1 {
            gridCooldownEpoch = now
            if priorStage >= 3 {
                altDissolveEpoch = now
                startedAltDissolve = true
            }
        }
        for id in OverloadCascade.devices {
            if (priorFaults[id] ?? .none) == .critical && (newFaults[id] ?? .none) == .none {
                dieCooldowns[id] = now
            } else if newFaults[id] != nil {
                dieCooldowns[id] = nil
            }
        }

        // Spike ignition detection (§4.4) in deterministic device order.
        let currentUtils = Self.utilizations(for: sample)
        var spikeDevice: MetricID?
        for id in OverloadCascade.devices {
            guard let value = currentUtils[id], let prev = previousUtilizations[id] else { continue }
            if value - prev >= 35.0, (newFaults[id] ?? .none) != .none {
                spikeDevice = id
                break
            }
        }
        let scoreSpike = previousScore.map { strain.score - $0 >= 20 && strain.score >= 60 } ?? false
        let stageJump = (priorStage <= 1 && nextStage >= 2) || (priorStage < 4 && nextStage >= 4)
        if spikeDevice == nil && (scoreSpike || stageJump) {
            spikeDevice = rawCascade.faulted.first { newFaults[$0] == .critical }
                ?? rawCascade.faulted.first
                ?? .cpu
        }

        var admittedSpike: OverloadSpikeEvent?
        var quickenUntil: Double?
        if let device = spikeDevice, !options.increaseContrast {
            let lastForDevice = lastSpikeByDevice[device] ?? -.infinity
            if now - lastForDevice >= Self.deviceSpikeCooldown {
                lastSpikeByDevice[device] = now
                let wantsImpact = (newFaults[device] == .critical || nextStage >= 3)
                let triggersImpact = impactLimiter.admit(escalating: wantsImpact, at: now)
                var triggersFlicker = false
                if nextStage == 2 && ice != .damp && !options.reduceTransparency
                    && now - lastAltFlickerAt >= Self.altFlickerCooldown {
                    lastAltFlickerAt = now
                    altFlickerEpoch = now
                    triggersFlicker = true
                }
                var triggersBreachPulse = false
                if nextStage >= 4 && priorStage < 4 && triggersImpact && ice != .damp && !options.reduceTransparency {
                    altBreachPulseEpoch = now
                    triggersBreachPulse = true
                }
                let event = OverloadSpikeEvent(
                    device: device, epoch: now, duration: OverloadSpikeEvent.shockwaveDuration,
                    triggersImpact: triggersImpact, triggersAltFlicker: triggersFlicker,
                    triggersAltBreachPulse: triggersBreachPulse)
                activeSpike = event
                admittedSpike = event
                quickenUntil = now + max(OverloadSpikeEvent.shockwaveDuration,
                                         triggersFlicker ? OverloadSpikeEvent.altFlickerDuration : 0)
            }
        }

        // Rising-edge audio cue gating (§5.1).
        var audio: OverloadAudioEvent = .none
        if nextStage >= 4 && priorStage < 4 {
            if now - (lastAudioAt[.blackwallDrop] ?? -.infinity) >= Self.blackwallAudioCooldown {
                lastAudioAt[.blackwallDrop] = now
                audio = .blackwallDrop
            }
        } else if nextStage >= 3 && priorStage < 3 {
            if now - (lastAudioAt[.warning] ?? -.infinity) >= Self.warningAudioCooldown {
                lastAudioAt[.warning] = now
                audio = .warning
            }
        } else if nextStage == 2, admittedSpike != nil {
            if now - (lastAudioAt[.spikeTick] ?? -.infinity) >= Self.spikeTickAudioCooldown {
                lastAudioAt[.spikeTick] = now
                audio = .spikeTick
            }
        }

        previousScore = strain.score
        previousUtilizations = currentUtils

        snapshot = OverloadDynamicsSnapshot(
            faults: newFaults,
            cascade: OverloadCascade(faults: newFaults, effectiveStage: nextStage),
            effectiveStage: nextStage,
            spike: activeSpike,
            dieCooldowns: dieCooldowns,
            gridCooldownEpoch: gridCooldownEpoch,
            altDissolveEpoch: altDissolveEpoch,
            altFlickerEpoch: altFlickerEpoch,
            altBreachPulseEpoch: altBreachPulseEpoch,
            lowBatteryFault: eval.lowBattery,
            highPowerFault: eval.highPower,
            lowDiskSpaceFault: eval.lowDiskSpace,
            memoryCompressionRatio: eval.compressionRatio,
            swapActive: eval.swapActive)

        return OverloadTransitionResult(snapshot: snapshot, admittedSpike: admittedSpike, audio: audio,
                                        startedAltDissolve: startedAltDissolve, needsHostQuickeningUntil: quickenUntil)
    }
}
