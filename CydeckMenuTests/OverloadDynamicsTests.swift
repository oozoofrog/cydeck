import CydeckCore
import Foundation
import Swiftal
import Testing
@testable import CydeckMenu

struct OverloadDynamicsTests {
    private static func makeScreen(formFactor: MacFormFactor = .macBookPro) throws -> ScreenSnapshot {
        var screen = try PanelFixtures.screen(formFactor: formFactor)
        screen.sample?.cpu.usagePercent = 20
        screen.sample?.gpu?.usagePercent = 20
        screen.sample?.thermalState = "nominal"
        screen.sample?.memory.pressure = "normal"
        screen.sample?.memory.swapUsedBytes = 0
        screen.sample?.disk?.availableBytes = 100 * 1024 * 1024 * 1024
        screen.sample?.disk?.readBytesPerSecond = 10_000_000
        screen.sample?.disk?.writeBytesPerSecond = 10_000_000
        screen.sample?.network.receivedBytesPerSecond = 1_000_000
        screen.sample?.network.sentBytesPerSecond = 1_000_000
        screen.sample?.sensors?.systemWatts = 15
        screen.sample?.battery = Snapshot.Battery(percent: 80, isCharging: false, powerSource: "Battery Power")
        return screen
    }

    @Test func singleDeviceRunawayPromotesUpToStageThreeAndNeverReachesMeltdown() throws {
        var dynamics = OverloadDynamics()
        var screen = try Self.makeScreen(formFactor: .macStudio)
        screen.sample?.battery = nil
        screen.sample?.sensors?.systemWatts = 40

        // Prime calm at t = 0.
        dynamics.prime(sample: screen.sample, formFactor: .macStudio, strain: SystemStrain(screen.sample), at: 0)
        #expect(dynamics.effectiveStage == 0)

        // Single CPU hits 100% + thermal critical + high score (>= 95) while GPU/MEM stay below fault thresholds.
        screen.sample?.cpu.usagePercent = 100
        screen.sample?.thermalState = "critical"
        screen.sample?.gpu = nil
        if let total = screen.sample?.memory.totalBytes {
            screen.sample?.memory.usedBytes = UInt64(Double(total) * 0.92)
        }
        // Mean of (100 + 92) / 2 = 96 >= 95 while ONLY CPU is faulted!
        let strain = SystemStrain(screen.sample)
        try #require(Set(strain.faults.keys) == [.cpu] && strain.score >= 95)

        // t = 10 (0 s sustained): Stage 1 (localized fault).
        dynamics.ingest(sample: screen.sample, formFactor: .macStudio, strain: strain, ice: .standard, options: .init(), at: 10)
        #expect(dynamics.effectiveStage == 1)
        #expect(dynamics.snapshot.cascade.cascadeStage == 1)

        // t = 14 (4 s sustained): promotes to Stage 2 (single runaway).
        dynamics.ingest(sample: screen.sample, formFactor: .macStudio, strain: strain, ice: .standard, options: .init(), at: 14)
        #expect(dynamics.effectiveStage == 2)

        // t = 22 (12 s sustained, score >= 95): promotes to Stage 3 (extreme single runaway).
        dynamics.ingest(sample: screen.sample, formFactor: .macStudio, strain: strain, ice: .standard, options: .init(), at: 22)
        #expect(dynamics.effectiveStage == 3)

        // t = 120 (long sustained single device): NEVER reaches Stage 4 (meltdown requires 4+ devices).
        dynamics.ingest(sample: screen.sample, formFactor: .macStudio, strain: strain, ice: .standard, options: .init(), at: 120)
        #expect(dynamics.effectiveStage == 3)
        #expect(OverloadCascade(faults: [.cpu: .critical], effectiveStage: 4).stage == 3)
    }

    @Test func fourSimultaneousFaultedDevicesEnterTotalMeltdownStageFour() throws {
        var dynamics = OverloadDynamics()
        var screen = try Self.makeScreen(formFactor: .macBookPro)
        dynamics.prime(sample: screen.sample, formFactor: .macBookPro, strain: SystemStrain(screen.sample), at: 0)

        // CPU + GPU + MEM + PWR (low battery <= 7%) = 4 simultaneous devices.
        screen.sample?.cpu.usagePercent = 96
        screen.sample?.gpu?.usagePercent = 96
        screen.sample?.memory.pressure = "critical"
        screen.sample?.battery = Snapshot.Battery(percent: 5, isCharging: false, powerSource: "Battery Power")
        let strain = SystemStrain(screen.sample)
        let res = dynamics.ingest(sample: screen.sample, formFactor: .macBookPro, strain: strain,
                                  ice: .standard, options: .init(), at: 10)
        #expect(res.snapshot.faults[.battery] == .critical)
        #expect(res.snapshot.lowBatteryFault)
        #expect(res.snapshot.effectiveStage == 4)
        #expect(res.snapshot.cascade.stage == 4)
        #expect(res.audio == .blackwallDrop)
        #expect(res.admittedSpike?.triggersImpact == true)
        #expect(res.admittedSpike?.triggersAltBreachPulse == true)
    }

    @Test func hysteresisPreventsBoundaryChatterAndDwellProtectsShortDips() throws {
        var dynamics = OverloadDynamics()
        var screen = try Self.makeScreen(formFactor: .macMini)
        screen.sample?.battery = nil
        dynamics.prime(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample), at: 0)

        var transitions = 0
        var lastStage = dynamics.effectiveStage
        // Oscillate CPU between 86% (warning) and 84% (inside 5%p hysteresis band) 10 times across 20 seconds.
        for step in 1...20 {
            screen.sample?.cpu.usagePercent = step.isMultiple(of: 2) ? 84.0 : 86.0
            dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                            ice: .standard, options: .init(), at: Double(step))
            if dynamics.effectiveStage != lastStage {
                transitions += 1
                lastStage = dynamics.effectiveStage
            }
        }
        #expect(transitions == 1 && dynamics.effectiveStage == 1)

        // Drop well below hysteresis (75% < 80%) — still held during 2.5 s minimum dwell, then clears.
        screen.sample?.cpu.usagePercent = 75.0
        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 20.5)
        // Because stageEnteredAt was 1.0, dwell already elapsed -> clears at 20.5.
        #expect(dynamics.effectiveStage == 0)

        // Re-enter at t = 30, immediately drop to 20% at t = 31 (< 2.5 s dwell) -> held at Stage 1 until t = 32.5.
        screen.sample?.cpu.usagePercent = 90.0
        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 30.0)
        #expect(dynamics.effectiveStage == 1)

        screen.sample?.cpu.usagePercent = 20.0
        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 31.0)
        #expect(dynamics.effectiveStage == 1, "minimum 2.5 s dwell holds stage")

        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 32.6)
        #expect(dynamics.effectiveStage == 0, "clears once 2.5 s dwell elapses")

        // Immediate stop bypasses dwell when ICE is `.seal`, Reduce Motion, or Low Power.
        screen.sample?.cpu.usagePercent = 90.0
        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 40.0)
        #expect(dynamics.effectiveStage == 1)
        screen.sample?.cpu.usagePercent = 20.0
        dynamics.ingest(sample: screen.sample, formFactor: .macMini, strain: SystemStrain(screen.sample),
                        ice: .seal, options: .init(), at: 40.2)
        #expect(dynamics.effectiveStage == 0, ".seal bypasses dwell immediately")
    }

    @Test func powerDiskAndMemoryExtendedFaultRulesIgnoreMissingReadings() throws {
        var screen = try Self.makeScreen(formFactor: .macBookAir)
        // Missing battery and nil watts never fault.
        screen.sample?.battery = nil
        screen.sample?.sensors?.systemWatts = nil
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.battery] == nil)

        // MacBook Air 25 W warn / 35 W crit.
        screen.sample?.sensors?.systemWatts = 26
        let airWarn = OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                      strain: SystemStrain(screen.sample))
        #expect(airWarn.faults[.battery] == .warning && airWarn.highPower)
        // Same 26 W is completely calm on Mac Studio (120 W / 180 W).
        let studioCalm = OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macStudio,
                                                         strain: SystemStrain(screen.sample))
        #expect(studioCalm.faults[.battery] == nil)

        // Charging battery at 5% does NOT fault (non-charging rule).
        screen.sample?.sensors?.systemWatts = 10
        screen.sample?.battery = Snapshot.Battery(percent: 5, isCharging: true, powerSource: "AC Power")
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.battery] == nil)

        // Disk throughput 1.6 GB/s warn, 3.2 GB/s critical.
        screen.sample?.disk?.readBytesPerSecond = 1_000_000_000
        screen.sample?.disk?.writeBytesPerSecond = 600_000_000
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.disk] == .warning)
        screen.sample?.disk?.writeBytesPerSecond = 2_200_000_000
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.disk] == .critical)

        // Memory >= 88% with active swap warns even if kernel pressure string is "normal".
        if let total = screen.sample?.memory.totalBytes {
            screen.sample?.memory.usedBytes = UInt64(Double(total) * 0.90)
        }
        screen.sample?.memory.swapUsedBytes = 512 * 1024 * 1024
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.memory] == .warning)
        screen.sample?.unavailable = ["swap"]
        #expect(OverloadDynamics.evaluateFaults(sample: screen.sample, formFactor: .macBookAir,
                                                strain: SystemStrain(screen.sample)).faults[.memory] == nil)
    }

    @Test func spikeCooldownImpactLimitAndCooldownAfterglowCancelOnReEscalation() throws {
        var dynamics = OverloadDynamics()
        var screen = try Self.makeScreen(formFactor: .macBookPro)
        dynamics.prime(sample: screen.sample, formFactor: .macBookPro, strain: SystemStrain(screen.sample), at: 0)

        // Sudden +75%p CPU + GPU + MEM jump into Stage 3 at t = 10 -> spike admitted + impact admitted.
        screen.sample?.cpu.usagePercent = 96
        screen.sample?.gpu?.usagePercent = 96
        screen.sample?.memory.pressure = "critical"
        let hot = SystemStrain(screen.sample)
        let first = dynamics.ingest(sample: screen.sample, formFactor: .macBookPro, strain: hot,
                                    ice: .standard, options: .init(), at: 10.0)
        #expect(first.admittedSpike?.device == .cpu && first.admittedSpike?.triggersImpact == true)
        #expect(first.audio == .warning)

        // Re-trigger same device within 3.0 s cooldown (t = 11.5) -> blocked.
        screen.sample?.cpu.usagePercent = 30
        dynamics.ingest(sample: screen.sample, formFactor: .macBookPro, strain: SystemStrain(screen.sample),
                        ice: .standard, options: .init(), at: 11.0)
        screen.sample?.cpu.usagePercent = 98
        let blocked = dynamics.ingest(sample: screen.sample, formFactor: .macBookPro, strain: SystemStrain(screen.sample),
                                      ice: .standard, options: .init(), at: 11.5)
        #expect(blocked.admittedSpike == nil)

        // Demote Stage 3 -> 0 after dwell (t = 20.0) -> records die cooldowns, grid cooldown, and Alt dissolve!
        let calmScreen = try Self.makeScreen(formFactor: .macBookPro)
        let cooled = dynamics.ingest(sample: calmScreen.sample, formFactor: .macBookPro,
                                     strain: SystemStrain(calmScreen.sample), ice: .standard, options: .init(), at: 20.0)
        #expect(cooled.snapshot.effectiveStage == 0)
        #expect(cooled.snapshot.dieCooldowns[.cpu] == 20.0)
        #expect(cooled.snapshot.gridCooldownEpoch == 20.0)
        #expect(cooled.snapshot.altDissolveEpoch == 20.0 && cooled.startedAltDissolve)
        #expect(cooled.snapshot.isAltDissolving(at: 20.4))
        #expect(!cooled.snapshot.isAltDissolving(at: 21.6))

        // Re-escalate mid-cooldown (t = 20.4) -> immediately cancels cooldown & Alt dissolve!
        let reEscalated = dynamics.ingest(sample: screen.sample, formFactor: .macBookPro, strain: hot,
                                          ice: .standard, options: .init(), at: 20.4)
        #expect(reEscalated.snapshot.effectiveStage == 3)
        #expect(reEscalated.snapshot.gridCooldownEpoch == nil)
        #expect(reEscalated.snapshot.altDissolveEpoch == nil)
        #expect(reEscalated.snapshot.dieCooldowns[.cpu] == nil)
    }

    @Test func altGhostBudgetEnforcesStageGatesICEAndAccessibilityCaps() {
        // Stage 0-1: never mounted.
        #expect(!AltGhostBudget.resolve(stage: 0, ice: .raw, options: .init()).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 1, ice: .raw, options: .init(), spikeFlickerActive: true).isMounted)

        // Stage 2: only during spike flicker, peak 0.20 at standard (zero HUD ghost).
        #expect(!AltGhostBudget.resolve(stage: 2, ice: .standard, options: .init(), spikeFlickerActive: false).isMounted)
        let flicker = AltGhostBudget.resolve(stage: 2, ice: .standard, options: .init(), spikeFlickerActive: true)
        #expect(flicker.mode == .subliminalFlicker && flicker.peakOpacity == 0.20 && flicker.hudOpacity == 0)

        // Stage 3-4: standard monotonic, `.raw` strictly capped at 0.52.
        let s3 = AltGhostBudget.resolve(stage: 3, ice: .standard, options: .init())
        let s4 = AltGhostBudget.resolve(stage: 4, ice: .standard, options: .init(), breachPulseActive: true)
        let s4Raw = AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(), breachPulseActive: true)
        #expect(s3.mode == .deepBleed && s3.baseOpacity > flicker.peakOpacity && s3.hudOpacity <= 0.14)
        #expect(s4.mode == .breach && s4.baseOpacity > s3.baseOpacity && s4.peakOpacity == 0.50 && s4.hudOpacity <= 0.22)
        #expect(s4Raw.peakOpacity <= AltGhostBudget.maxRawOpacity && s4Raw.baseOpacity <= AltGhostBudget.maxRawOpacity)

        // `.damp`: blocks Stage 2-3, caps Stage 4 at 0.14.
        #expect(!AltGhostBudget.resolve(stage: 3, ice: .damp, options: .init()).isMounted)
        let damp4 = AltGhostBudget.resolve(stage: 4, ice: .damp, options: .init())
        #expect(damp4.isMounted && damp4.peakOpacity <= 0.14)

        // Hard exclusion gates: update active, `.seal`, Reduce Motion, Increase Contrast, Reduce Transparency, Low Power.
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(), updateActive: true).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .seal, options: .init()).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(reduceMotion: true)).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(increaseContrast: true)).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(reduceTransparency: true)).isMounted)
        #expect(!AltGhostBudget.resolve(stage: 4, ice: .raw, options: .init(), lowPower: true).isMounted)
    }

    @Test func allSixDevicesHaveDistinctVFXColorSignatures() {
        let signatures = OverloadCascade.devices.map(DeviceVFXSignature.signature(for:))
        #expect(signatures.count == 6)
        let colorPairs = Set(signatures.map { "\($0.primary.r),\($0.primary.g),\($0.primary.b)|\($0.secondary.r),\($0.secondary.g),\($0.secondary.b)" })
        #expect(colorPairs.count == 6, "every hardware device must have a unique primary/secondary color pair")
    }
}
