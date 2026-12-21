import AppKit
import CydeckCore
import Foundation
import simd
import Swiftal
import Testing
@testable import CydeckMenu

/// Mechanical and optical checks for the HIS numeric displays.
@MainActor
struct HistoryNumericVisualLanguageTests {

    private func buildCounterScene(
        text: String,
        counterID: String = "record",
        reduced: Bool = false,
        contrast: Bool = false,
        size: Size2D = Size2D(width: 280, height: 120)
    ) -> RenderScene {
        let view = HistoryRenderMode.$increaseContrast.withValue(contrast) {
            ZStack(alignment: .topLeading) {
                Surface3D(id: reduced ? "his.case.still" : "his.case.frame", transform: .identity) {
                    HistoryReadout(counterID, size.width, size.height) { f, out in
                        out.fitted(text, Rect2D(x: 6, y: 24, width: f.width - 12, height: 48),
                                   FontSpec(size: 36, weight: .bold), HistoryMechanism.ivory, alignment: .leading)
                        out.fitted("CPU", Rect2D(x: f.width - 54, y: 37, width: 46, height: 22),
                                   FontSpec(size: 12, weight: .bold), HistorySheet.teal, alignment: .trailing)
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }
        return SwiftalEngine(root: view, viewport: size, scale: 2, clearColor: .clear).buildSceneSync()
    }

    private func makeHistoryWindow(prior: Int, current: Int) throws -> HistoryWindow {
        let screen = try PanelFixtures.screen()
        let sample = try #require(screen.sample)
        var p0 = HistoryPoint(snapshot: sample)
        p0.t = Date(timeIntervalSince1970: 10)
        p0.cpuPercent = Double(prior)
        var p1 = HistoryPoint(snapshot: sample)
        p1.t = Date(timeIntervalSince1970: 40)
        p1.cpuPercent = Double(current)
        return HistoryWindow(points: [p0, p1], span: .quarterHour, through: Date(timeIntervalSince1970: 895))
    }

    private func buildRegisterScene(
        prior: Int,
        current: Int,
        reduced: Bool = false,
        contrast: Bool = false
    ) throws -> RenderScene {
        let patched = try makeHistoryWindow(prior: prior, current: current)
        let display = HistoryDisplay(window: patched, pinned: 1, activity: PanelFixtures.historyActivity(patched))
        let plot = HistoryPlot(display, metric: .cpu, battery: true, contrast: contrast, section: .system)
        let size = Size2D(width: 120, height: 100)
        let bank = try #require(HistoryRenderMode.$increaseContrast.withValue(contrast) {
            HistoryFigureBank(plot: plot, language: .ko)
        })
        var camera = Camera3D.standard2D(viewport: size)
        camera.orthographic = true
        let root = Viewport3D(id: reduced ? "his.exchange.still" : "his.exchange.ready", camera: camera, depthBuffer: .automatic) {
            ZStack(alignment: .topLeading) {
                Surface3D(id: reduced ? "his.case.still" : "his.case.frame", transform: .identity) {
                    bank.padding(EdgeInsets(top: 10, leading: 11))
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
        return SwiftalEngine(root: root, viewport: size, scale: 2, clearColor: .clear).buildSceneSync()
    }

    @Test func decimalCarouselNeverSkipsRepeatsOrReversesPrintedLeaves() {
        for from in 0...9 {
            for to in 0...9 {
                let pairs = HistoryNumericPhysics.burstSequence(from: from, to: to)
                #expect(pairs.count == (to - from + 10) % 10)
                var digit = from
                for leaf in pairs {
                    #expect(leaf.front == digit)
                    digit = (digit + 1) % 10
                    #expect(leaf.back == digit)
                }
                #expect(digit == to)
                guard !pairs.isEmpty else { continue }
                for transfer in [false, true] {
                    let profile = HistoryNumericPhysics.profile(magnitude: abs(to - from), isTransfer: transfer)
                    let timing = HistoryNumericPhysics.FlapTiming(count: pairs.count, profile: profile)
                    #expect(timing.leafDuration >= 0.085)
                    #expect(timing.duration < 0.45)
                    #expect(abs(timing.release(pairs.count - 1) + timing.leafDuration - timing.duration) < 0.0001)
                }
            }
        }
    }

    @Test func nineStepTransferRetainsEveryLeafUntilCoveredAndStopsForReducedMotion() throws {
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        func scene(_ value: String, _ time: Double, reduced: Bool = false) -> RenderScene {
            HistoryNumericMemory.$clockOverride.withValue(time) {
                buildCounterScene(text: value, counterID: "update", reduced: reduced)
            }
        }
        _ = drive.advance(scene("9%", 0), at: 0)
        _ = drive.advance(scene("8%", 1), at: 1)
        let final = "his.flap.update.0.3"
        for i in 0..<8 {
            let name = "his.fleaf.\(i).update.0.3"
            let next = i == 7 ? final : "his.fleaf.\(i + 1).update.0.3"
            let fall = try #require(drive.flights["his.fdrop." + next])
            let face = try #require(drive.flights[name])
            let covered = fall.timeline.startTime + Double(fall.timeline.duration)
            #expect(abs(face.timeline.startTime - covered) < 0.0001)
            #expect(face.from.opacity == 1 && face.to.opacity == 0)
        }
        let recoil = try #require(drive.flights["his.fstop." + final])
        #expect(abs(recoil.timeline.startTime + Double(recoil.timeline.duration) - 1.425) < 0.0001)
        _ = drive.advance(scene("8%", 1.1, reduced: true), at: 1.1)
        for flight in drive.flights.values where flight.id.hasPrefix("his.f") {
            #expect(flight.timeline.duration == 0)
        }
    }

    @Test func reversingToTheStartingDigitFinishesTheReleasedLeafThenWraps() throws {
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        func scene(_ value: String, _ time: Double) -> RenderScene {
            HistoryNumericMemory.$clockOverride.withValue(time) {
                buildCounterScene(text: value, counterID: "update")
            }
        }
        _ = drive.advance(scene("4%", 0), at: 0)
        _ = drive.advance(scene("5%", 1), at: 1)
        let finalID = "his.flap.update.0.3"
        let original = try #require(drive.flights["his.fdrop." + finalID])
        let interruption = 1.030
        let reversed = scene("4%", interruption)
        #expect(reversed.meshes3D.filter { $0.id.hasPrefix("his.fleaf.") }.count == 9)
        _ = drive.advance(reversed, at: interruption)
        let retained = try #require(drive.flights["his.fdrop.his.fleaf.0.update.0.3"])
        #expect(original.timeline == retained.timeline)
        #expect(original.transform(at: interruption) == retained.transform(at: interruption))
        let final = try #require(drive.flights[finalID])
        #expect(abs(final.to.rotationEuler.x + 4 * .pi / 5) < 0.0001)
        let landed = final.timeline.startTime + Double(final.timeline.duration)
        #expect(abs(landed - 1.510) < 0.0001)
        let redraw = scene("4%", 1.46)
        #expect(redraw.meshes3D.filter { $0.id.hasPrefix("his.fleaf.") }.count == 9)
        #expect(drive.advance(redraw, at: 1.46).isEmpty)
        #expect(!scene("4%", 1.52).meshes3D.contains { $0.id.hasPrefix("his.fleaf.") })
    }

    @Test func rapidTransferCoalescesPendingLeavesAndPreservesBothActiveStrokes() throws {
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        func publish(_ digit: Int, _ time: Double) -> RenderScene {
            let scene = HistoryNumericMemory.$clockOverride.withValue(time) {
                buildCounterScene(text: "\(digit)%", counterID: "update")
            }
            _ = drive.advance(scene, at: time)
            return scene
        }
        _ = publish(9, 0)
        _ = publish(8, 1)
        let active = drive.flights
        let reversal = publish(0, 1.052)
        #expect(reversal.meshes3D.filter { $0.id.hasPrefix("his.fleaf.") }.count == 10)
        for index in 0...1 {
            for axis in ["fdrop", "faccel"] {
                let id = "his.\(axis).his.fleaf.\(index).update.0.3"
                let before = try #require(active[id])
                let after = try #require(drive.flights[id])
                #expect(after.timeline == before.timeline)
                #expect(after.transform(at: 1.052) == before.transform(at: 1.052))
            }
        }
        for i in 1...24 {
            let now = 1.052 + Double(i) * 0.016
            let digit = (7 * i) % 10
            let scene = publish(digit, now)
            #expect(scene.meshes3D.filter { $0.id.hasPrefix("his.fleaf.") }.count <= 10)
            let final = try #require(drive.flights["his.flap.update.0.3"])
            #expect(abs(final.to.rotationEuler.x + Float(digit) * .pi / 5) < 0.0001)
            #expect(final.timeline.startTime + Double(final.timeline.duration) < now + 0.511)
        }
    }

    @Test func retargetingToTheSeatedFaceCancelsUnreleasedLeaves() throws {
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        for (time, value) in [(0.0, "4%"), (1.0, "5%"), (1.03, "4%"), (1.078, "5%")] {
            let scene = HistoryNumericMemory.$clockOverride.withValue(time) {
                buildCounterScene(text: value, counterID: "update")
            }
            _ = drive.advance(scene, at: time)
        }
        let leaf = try #require(drive.flights["his.flap.update.0.3"])
        #expect(leaf.timeline.duration == 0)
        #expect(abs(leaf.to.rotationEuler.x + .pi) < 0.0001)
    }

    /// Verifies Grammar 1 (Asymmetric Ballistic Drop + Stopper Recoil & Geneva Detent Snap-Back)
    /// and Grammar 4 (Magnitude-Coupled Dynamics: fine / medium / surge / transfer).
    @Test func grammar1And4BallisticDropRecoilAndMagnitudeScaling() throws {
        // Profiles govern tempo and rebound. The printed sequence is fixed.
        let fine = HistoryNumericPhysics.profile(magnitude: 1)
        let medium = HistoryNumericPhysics.profile(magnitude: 5)
        let surge = HistoryNumericPhysics.profile(magnitude: 66)
        let transfer = HistoryNumericPhysics.profile(magnitude: 12, isTransfer: true)
        #expect(fine.duration == 0.12 && fine.flapRecoilRadians == HistoryNumericPhysics.constantFlapRecoilRadians)
        #expect(medium.duration == 0.18 && medium.flapRecoilRadians == HistoryNumericPhysics.constantFlapRecoilRadians)
        #expect(surge.duration == 0.24 && surge.flapRecoilRadians == HistoryNumericPhysics.constantFlapRecoilRadians)
        #expect(fine.releaseStride > medium.releaseStride && medium.releaseStride > surge.releaseStride)
        #expect(transfer.duration == 0.085)
        #expect(fine.spindlePulseRadians < medium.spindlePulseRadians && medium.spindlePulseRadians < surge.spindlePulseRadians)

        // Composite GPU ballistic curve verification on a real `82.0% → 83.0%` (`|Δ| = 1`, fine) transition.
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        let s0 = HistoryNumericMemory.$clockOverride.withValue(0) { buildCounterScene(text: "82.0%") }
        _ = drive.advance(s0, at: 0)
        // Unchanged scene emits zero transitions.
        #expect(drive.advance(s0, at: 0.05).isEmpty)

        let s1 = HistoryNumericMemory.$clockOverride.withValue(1.0) { buildCounterScene(text: "83.0%") }
        _ = drive.advance(s1, at: 1.0)
        let onesID = "his.flap.record.0.3" // Units wheel, independent of suffix length.
        let drop = try #require(drive.flights["his.fdrop." + onesID])
        let accel = try #require(drive.flights["his.faccel." + onesID])
        let stop = try #require(drive.flights["his.fstop." + onesID])
        let leaf = try #require(drive.flights[onesID])
        let targetX = leaf.to.rotationEuler.x

        func totalOffset(at time: Double) -> Float {
            drop.transform(at: time).rotationEuler.x
                + accel.transform(at: time).rotationEuler.x
                + stop.transform(at: time).rotationEuler.x
                + (leaf.transform(at: time).rotationEuler.x - targetX)
        }

        // Exact start `0°` (`+π` offset relative to settled `-π` face).
        #expect(abs(totalOffset(at: 1.0) - .pi) < 0.001)
        // Accelerating gravity drop: second quarter covers strictly MORE angle than first quarter!
        let dQ1 = abs(totalOffset(at: 1.0 + 0.025) - totalOffset(at: 1.0))
        let dQ2 = abs(totalOffset(at: 1.0 + 0.050) - totalOffset(at: 1.0 + 0.025))
        #expect(dQ2 > dQ1 * 1.5)
        let impactT = 1.0 + Double(fine.duration * HistoryNumericPhysics.flapDropFraction)
        #expect(abs(totalOffset(at: impactT)) < 0.0001)
        let peak = impactT + Double(stop.timeline.duration) / 3
        #expect(abs(totalOffset(at: peak) - fine.flapRecoilRadians) < 0.0001)
        for frame in 0...100 {
            let t = Float(frame) / 100
            let expected = HistoryNumericPhysics.ballisticFlapAngle(normalizedTime: t, recoil: fine.flapRecoilRadians)
            let actual = totalOffset(at: 1 + Double(t * fine.duration))
            #expect(actual >= -0.0001 && actual <= .pi + 0.0001)
            #expect(abs(actual - .pi - expected) < 0.0001)
        }

        // Both wheels in 23 → 89 require six sequential leaves, each with
        // its own minimum drop time even when the nominal profile is shorter.
        HistoryNumericMemory.reset()
        var surgeDrive = HistoryDrive()
        let low = HistoryNumericMemory.$clockOverride.withValue(0) { buildCounterScene(text: "23.0%") }
        _ = surgeDrive.advance(low, at: 0)
        let high = HistoryNumericMemory.$clockOverride.withValue(1.0) { buildCounterScene(text: "89.0%") }
        _ = surgeDrive.advance(high, at: 1.0)
        let timing = HistoryNumericPhysics.FlapTiming(count: 6, profile: surge)
        for place in [3, 4] {
            let suffix = "record.0.\(place)"
            let extras = high.meshes3D.filter { $0.id.hasPrefix("his.fleaf.") && $0.id.hasSuffix(suffix) }
            #expect(extras.count == 5)
            for i in 0...5 {
                let id = i < 5 ? "his.fleaf.\(i)." + suffix : "his.flap." + suffix
                let fall = try #require(surgeDrive.flights["his.fdrop." + id])
                #expect(abs(fall.timeline.startTime - 1 - Double(timing.release(i))) < 0.0001)
                #expect(abs(fall.timeline.duration - timing.leafDuration * HistoryNumericPhysics.flapDropFraction) < 0.0001)
            }
            let finalLeaf = try #require(surgeDrive.flights["his.flap." + suffix])
            let landed = finalLeaf.timeline.startTime + Double(finalLeaf.timeline.duration)
            #expect(abs(landed - 1 - Double(timing.duration)) < 0.0001)
        }
    }

    /// Verifies Grammar 2 (Unidirectional Gravity Flaps, Signed Drum Direction, and exact 75% Geneva Carry Delay).
    @Test func grammar2DirectionalityAndGenevaCarryStrike() throws {
        // 1. Flaps ALWAYS drop forward (positive `fdrop + faccel` start -> 0), even when value DECREASES (`89% → 23%`).
        HistoryNumericMemory.reset()
        var flapDrive = HistoryDrive()
        let hi = HistoryNumericMemory.$clockOverride.withValue(0) { buildCounterScene(text: "89%") }
        _ = flapDrive.advance(hi, at: 0)
        let lo = HistoryNumericMemory.$clockOverride.withValue(1.0) { buildCounterScene(text: "23%") }
        _ = flapDrive.advance(lo, at: 1.0)
        let dropDown = try #require(flapDrive.flights["his.fdrop.his.flap.record.0.3"])
        #expect(dropDown.from.rotationEuler.x > 0 && dropDown.to.rotationEuler.x == 0)

        // 2. Drums obey mathematical sign (`2 → 8` turns forward `+6` steps = `-6π/5`, NEVER backward `-4`!).
        #expect(HistoryNumericPhysics.drumSignedSteps(from: 2, to: 8, rowSign: 1) == 6)
        #expect(HistoryNumericPhysics.drumSignedSteps(from: 8, to: 2, rowSign: -1) == -6)
        #expect(HistoryNumericPhysics.drumSignedSteps(from: 9, to: 0, rowSign: 1) == 1)
        #expect(HistoryNumericPhysics.drumSignedSteps(from: 0, to: 9, rowSign: -1) == -1)

        // 3. Exact 75% Geneva Carry Strike on `79 → 80` vs zero tens motion on `81 → 82`.
        HistoryNumericMemory.reset()
        var drumDrive = HistoryDrive()
        let r79 = try HistoryNumericMemory.$clockOverride.withValue(0) { try buildRegisterScene(prior: 70, current: 79) }
        _ = drumDrive.advance(r79, at: 0)
        let r80 = try HistoryNumericMemory.$clockOverride.withValue(1.0) { try buildRegisterScene(prior: 70, current: 80) }
        _ = drumDrive.advance(r80, at: 1.0)
        // Row 2 is `current` (`79 → 80`, col 2 = ones, col 1 = tens, col 0 = hundreds).
        let ones = try #require(drumDrive.flights["his.figure.2.2"])
        let tens = try #require(drumDrive.flights["his.figure.2.1"])
        let expectedCarryDelay = Double(HistoryNumericPhysics.profile(magnitude: 1).duration) * 0.75
        #expect(abs(ones.timeline.startTime - 1.0) < 0.0001)
        #expect(abs((tens.timeline.startTime - ones.timeline.startTime) - expectedCarryDelay) < 0.001)
        // Verify Geneva detent snap-back overshoot (`~1.8°`) on ones drum at `82%`.
        let kick = try #require(drumDrive.flights["his.regkick.2.2"])
        let detent = try #require(drumDrive.flights["his.regdetent.2.2"])
        let sweepEnd = ones.timeline.startTime + Double(ones.timeline.duration)
        let detentOffsetAtEnd = kick.transform(at: sweepEnd).rotationEuler.x + detent.transform(at: sweepEnd).rotationEuler.x
        #expect(abs(detentOffsetAtEnd + HistoryNumericPhysics.profile(magnitude: 1).drumDetentRadians) < 0.002)
        #expect(abs(detent.transform(at: sweepEnd + 0.1).rotationEuler.x) < 0.0001)

        // Verify `2 → 8` forward signed rotation on real `HistoryFigureBank` scene (`current: 12 → 18`, `+6`).
        HistoryNumericMemory.reset()
        var signDrive = HistoryDrive()
        let r12 = try HistoryNumericMemory.$clockOverride.withValue(0) { try buildRegisterScene(prior: 10, current: 12) }
        _ = signDrive.advance(r12, at: 0)
        let r18 = try HistoryNumericMemory.$clockOverride.withValue(1.0) { try buildRegisterScene(prior: 10, current: 18) }
        _ = signDrive.advance(r18, at: 1.0)
        let onesFwd = try #require(signDrive.flights["his.figure.2.2"])
        let deltaX = onesFwd.to.rotationEuler.x - onesFwd.from.rotationEuler.x
        #expect(abs(deltaX - (-6 * Float.pi / 5)) < 0.001)
    }

    /// Verifies Grammar 3 (True 3-Layer Split-Flap, Metal Lighting, Dynamic Shadow, Increase Contrast)
    /// and Grammar 5 (Detent Pawl Kick, Rocking Red Carry Lever, Adjacent Spindle Torque Pulse).
    @Test func grammar3And5OpticsShadowsPawlsCarryLeverAndSpindlePulse() throws {
        // 1. Metal faces are lit (`isUnlit == false`, unit normals), dark engraved ink stays `isUnlit == true`.
        let leafMesh = HistoryCounter.buildFallingLeaf(frontDigit: 7, backDigit: 8,
                                                       center: Point2D(x: 40, y: 40),
                                                       width: 24, height: 36, contrast: false)
        let litMetal = leafMesh.vertices.filter { !$0.isUnlit }
        let unlitInk = leafMesh.vertices.filter { $0.isUnlit }
        #expect(!litMetal.isEmpty && !unlitInk.isEmpty)
        for v in litMetal {
            #expect(abs(simd_length(v.normal) - 1.0) < 0.001)
        }
        let hiContrastLeaf = HistoryCounter.buildFallingLeaf(frontDigit: 7, backDigit: 8,
                                                             center: Point2D(x: 40, y: 40),
                                                             width: 24, height: 36, contrast: true)
        #expect((hiContrastLeaf.vertices.first { !$0.isUnlit }?.emissive ?? 0) > (litMetal.first?.emissive ?? 0))

        let drumMesh = HistoryFigureBank.drum(.zero, r: 10, marked: true, sum: false, contrast: false)
        #expect(drumMesh.vertices.contains { !$0.isUnlit } && drumMesh.vertices.contains { $0.isUnlit })

        // 2. Dynamic shadow, old bottom overlay, side brass pawl kick (`~14°`), and adjacent spindle torque pulse!
        HistoryNumericMemory.reset()
        var drive = HistoryDrive()
        let s0 = HistoryNumericMemory.$clockOverride.withValue(0) { buildCounterScene(text: "82.0%") }
        _ = drive.advance(s0, at: 0)
        let s1 = HistoryNumericMemory.$clockOverride.withValue(1.0) { buildCounterScene(text: "83.0%") }
        _ = drive.advance(s1, at: 1.0)

        let fbot = try #require(drive.flights["his.fbot.record.0.3"])
        #expect(fbot.from.opacity == 1 && fbot.to.opacity == 0)
        #expect(fbot.timeline.startTime > 1.08)

        let shdIn = try #require(drive.flights["his.fshdin.record.0.3"])
        let shdOut = try #require(drive.flights["his.fshd.record.0.3"])
        #expect(shdIn.from.scale.y < 0.1 && shdIn.to.scale.y == 1.0 && shdIn.to.opacity > 0.5)
        #expect(shdOut.from.opacity == 1 && shdOut.to.opacity == 0)

        // Increase Contrast caps shadow opacity (`<= 0.25`).
        HistoryNumericMemory.reset()
        var hcDrive = HistoryDrive()
        let hc0 = HistoryNumericMemory.$clockOverride.withValue(0) { buildCounterScene(text: "82.0%", contrast: true) }
        _ = hcDrive.advance(hc0, at: 0)
        let hc1 = HistoryNumericMemory.$clockOverride.withValue(1.0) {
            HistoryRenderMode.$increaseContrast.withValue(true) { buildCounterScene(text: "83.0%", contrast: true) }
        }
        HistoryRenderMode.$increaseContrast.withValue(true) { _ = hcDrive.advance(hc1, at: 1.0) }
        let hcShd = try #require(hcDrive.flights["his.fshdin.record.0.3"])
        #expect(hcShd.to.opacity <= 0.25)

        // Brass detent pawl kick (`14°` lift during drop, click back to `0°` on landing).
        let pawlUp = try #require(drive.flights["his.fpawlup.record.0"])
        let pawlDown = try #require(drive.flights["his.fpawl.record.0"])
        let pawlMid = pawlUp.transform(at: 1.05).rotationEuler.z + pawlDown.transform(at: 1.05).rotationEuler.z
        #expect(abs(pawlMid - HistoryNumericPhysics.pawlLiftRadians) < 0.01)
        let pawlEnd = pawlUp.transform(at: 1.20).rotationEuler.z + pawlDown.transform(at: 1.20).rotationEuler.z
        #expect(abs(pawlEnd) < 0.001)

        // Adjacent inline spindle torque pulse (`+0.42 rad` forward surge around X).
        let pulse = try #require(drive.flights.values.first { $0.id.hasPrefix("his.spindlepulse.his.spindle.record.") })
        #expect(abs((pulse.to.rotationEuler.x - pulse.from.rotationEuler.x) - HistoryNumericPhysics.profile(magnitude: 1).spindlePulseRadians) < 0.001)

        // 3. Drum detent pawl kick (`~14°`) + Rocking red carry lever (`~18°`) on `79 → 80` carry!
        HistoryNumericMemory.reset()
        var regDrive = HistoryDrive()
        let r79 = try HistoryNumericMemory.$clockOverride.withValue(0) { try buildRegisterScene(prior: 70, current: 79) }
        _ = regDrive.advance(r79, at: 0)
        let r80 = try HistoryNumericMemory.$clockOverride.withValue(1.0) { try buildRegisterScene(prior: 70, current: 80) }
        _ = regDrive.advance(r80, at: 1.0)
        let regPawlUp = try #require(regDrive.flights["his.regpawlup.2"])
        let regPawlDown = try #require(regDrive.flights["his.regpawl.2"])
        #expect(abs((regPawlUp.transform(at: 1.04).rotationEuler.z + regPawlDown.transform(at: 1.04).rotationEuler.z)
                    - HistoryNumericPhysics.pawlLiftRadians) < 0.01)
        let carryUp = try #require(regDrive.flights["his.regcarryup.2"])
        let carryDown = try #require(regDrive.flights["his.regcarry.2"])
        let strikeT = 1.0 + Double(HistoryNumericPhysics.profile(magnitude: 1).duration) * 0.75
        let carryPeak = abs(carryUp.transform(at: strikeT + 0.008).rotationEuler.z
                            + carryDown.transform(at: strikeT + 0.008).rotationEuler.z)
        #expect(carryPeak > 0.25)

        // 4. Real Metal pixel-level verification of the 3-layer split-flap across 5 stroke phases (`0°, 45°, 90°, 135°, 180°`).
        let renderer = try MetalBackgroundRenderer()
        let transitions = Array(drive.flights.values)
        var hashes: [Int] = []
        for frac in [0.0, 0.35, 0.62, 0.84, 1.0] {
            let t = 1.0 + frac * Double(HistoryNumericPhysics.profile(magnitude: 1).duration)
            let img = try renderer.renderOffscreen(scene: s1, animationClock: t, spatialTransitions: transitions)
            let rep = NSBitmapImageRep(cgImage: img)
            var sum = 0
            for y in stride(from: 40, to: rep.pixelsHigh - 40, by: 6) {
                for x in stride(from: 20, to: rep.pixelsWide - 20, by: 6) {
                    if let c = rep.colorAt(x: x, y: y) {
                        sum &+= Int(c.redComponent * 255) &+ Int(c.greenComponent * 255) * 3 &+ Int(c.blueComponent * 255) * 7
                    }
                }
            }
            hashes.append(sum)
        }
        #expect(Set(hashes).count >= 4)
    }

    /// Optional zoomed-in close-up Metal movie + storyboard demonstrating all 5 v1.0 numeric physics
    /// grammars in real-time and 0.20× ultra-slow-motion (`CYDECK_HIS_NUMERIC_MOVIE`).
    @Test func renderNumericPhysicsMovie() throws {
        guard let path = ProcessInfo.processInfo.environment["CYDECK_HIS_NUMERIC_MOVIE"] else { return }
        let renderer = try MetalBackgroundRenderer()
        let bg = RGB(hex: 0x020307).rgba
        let stageSize = Size2D(width: 268, height: 180)

        func makeStageScene(prior: Int, current: Int, text: String) throws -> RenderScene {
            let patched = try makeHistoryWindow(prior: prior, current: current)
            let display = HistoryDisplay(window: patched, pinned: 1, activity: PanelFixtures.historyActivity(patched))
            let plot = HistoryPlot(display, metric: .cpu, battery: true, contrast: false, section: .system)
            guard let bank = HistoryFigureBank(plot: plot, language: .ko) else {
                struct MissingBankError: Error {}
                throw MissingBankError()
            }
            var cam = Camera3D.standard2D(viewport: stageSize)
            cam.orthographic = true
            let root = Viewport3D(id: "his.exchange.ready", camera: cam, depthBuffer: .automatic) {
                ZStack(alignment: .topLeading) {
                    Surface3D(id: "his.case.frame", transform: .identity) {
                        ZStack(alignment: .topLeading) {
                            HistoryCounter(id: "record", size: stageSize, exposed: true) { out in
                                out.fitted(text, Rect2D(x: 8, y: 18, width: 146, height: 52),
                                           FontSpec(size: 38, weight: .bold), HistoryMechanism.ivory, alignment: .leading)
                                out.fitted("CPU", Rect2D(x: 214, y: 33, width: 44, height: 22),
                                           FontSpec(size: 12, weight: .bold), HistorySheet.teal, alignment: .trailing)
                                out.fitted("Δ", Rect2D(x: 10, y: 112, width: 32, height: 26),
                                           FontSpec(size: 16, weight: .bold), HistoryMechanism.brass, alignment: .leading)
                            }
                            bank.padding(EdgeInsets(top: 86, leading: 154))
                        }.frame(width: stageSize.width, height: stageSize.height)
                    }.frame(width: stageSize.width, height: stageSize.height)
                }.frame(width: stageSize.width, height: stageSize.height)
            }.frame(width: stageSize.width, height: stageSize.height)
            return SwiftalEngine(root: root, viewport: stageSize, scale: 3, clearColor: bg).buildSceneSync()
        }

        // 4 showcase transitions (each rendered in real-time AND 0.20× ultra-slow-motion @ 24fps):
        //   1. 79.0% → 80.0% (|Δ|=1 fine: 1-leaf ballistic drop + 1.5° recoil + 75% Geneva carry + red carry lever rock)
        //   2. 80.0% → 85.0% (|Δ|=5 medium: 5-leaf cascade + 2.0° recoil + +5 forward drum)
        //   3. 23.0% → 89.0% (|Δ|=66 surge: 6-leaf cascade + 2.5° recoil + +6 forward drum + +60% spindle torque pulse)
        //   4. 89.0% → 23.0% (|Δ|=-66 reverse: flaps STILL drop forward by gravity while drums reverse -6!)
        struct Event {
            let fromPrior: Int, fromCurr: Int, fromText: String
            let toPrior: Int, toCurr: Int, toText: String
            let span: Double
            let slowFactor: Double
        }
        let events: [Event] = [
            Event(fromPrior: 70, fromCurr: 79, fromText: "79.0%", toPrior: 70, toCurr: 80, toText: "80.0%", span: 0.34, slowFactor: 1.0),
            Event(fromPrior: 70, fromCurr: 79, fromText: "79.0%", toPrior: 70, toCurr: 80, toText: "80.0%", span: 0.34, slowFactor: 0.20),
            Event(fromPrior: 70, fromCurr: 80, fromText: "80.0%", toPrior: 70, toCurr: 85, toText: "85.0%", span: 0.32, slowFactor: 0.20),
            Event(fromPrior: 20, fromCurr: 23, fromText: "23.0%", toPrior: 20, toCurr: 89, toText: "89.0%", span: 0.38, slowFactor: 0.20),
            Event(fromPrior: 20, fromCurr: 89, fromText: "89.0%", toPrior: 20, toCurr: 23, toText: "23.0%", span: 0.38, slowFactor: 0.20),
        ]

        let fps = 24.0
        var frameIdx = 0
        var clockBase = 10.0

        for ev in events {
            HistoryNumericMemory.reset()
            var drive = HistoryDrive()
            let sFrom = try HistoryNumericMemory.$clockOverride.withValue(clockBase) {
                try makeStageScene(prior: ev.fromPrior, current: ev.fromCurr, text: ev.fromText)
            }
            _ = drive.advance(sFrom, at: clockBase)

            // Hold initial reading (0.45s).
            let holdStart = 11
            for f in 0..<holdStart {
                let t = clockBase + Double(f) / fps * ev.slowFactor
                try autoreleasepool {
                    let img = try renderer.renderOffscreen(scene: sFrom, animationClock: t,
                                                           spatialTransitions: Array(drive.flights.values))
                    let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(String(format: "%04d.png", frameIdx)))
                }
                frameIdx += 1
            }

            let triggerTime = clockBase + 1.0
            let sTo = try HistoryNumericMemory.$clockOverride.withValue(triggerTime) {
                try makeStageScene(prior: ev.toPrior, current: ev.toCurr, text: ev.toText)
            }
            _ = drive.advance(sTo, at: triggerTime)
            let activeTransitions = Array(drive.flights.values)

            let animFrames = max(8, Int((ev.span / ev.slowFactor * fps).rounded()))
            for f in 0..<animFrames {
                let elapsed = Double(f) / Double(max(1, animFrames - 1)) * ev.span
                let t = triggerTime + elapsed
                try autoreleasepool {
                    let img = try renderer.renderOffscreen(scene: sTo, animationClock: t,
                                                           spatialTransitions: activeTransitions)
                    let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(String(format: "%04d.png", frameIdx)))
                }
                frameIdx += 1
            }

            // Hold settled reading (0.45s).
            for f in 0..<11 {
                let t = triggerTime + ev.span + Double(f) / fps * ev.slowFactor
                try autoreleasepool {
                    let img = try renderer.renderOffscreen(scene: sTo, animationClock: t,
                                                           spatialTransitions: activeTransitions)
                    let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(String(format: "%04d.png", frameIdx)))
                }
                frameIdx += 1
            }
            clockBase += 10.0
        }

        // Export 6-frame close-up inspection keyframes for `79.0% → 80.0%` (Geneva carry) and `23.0% → 89.0%` (6-leaf cascade).
        if let cmpDir = ProcessInfo.processInfo.environment["CYDECK_HIS_NUMERIC_COMPARE"] {
            let cases: [(String, Int, Int, String, Int, Int, String, [Double])] = [
                ("carry79_80", 70, 79, "79.0%", 70, 80, "80.0%", [0.000, 0.048, 0.072, 0.098, 0.145, 0.230]),
                ("surge23_89", 20, 23, "23.0%", 20, 89, "89.0%", [0.000, 0.045, 0.095, 0.155, 0.205, 0.275]),
            ]
            for (tag, fp, fc, ft, tp, tc, tt, times) in cases {
                HistoryNumericMemory.reset()
                var drive = HistoryDrive()
                let s0 = try HistoryNumericMemory.$clockOverride.withValue(0) {
                    try makeStageScene(prior: fp, current: fc, text: ft)
                }
                _ = drive.advance(s0, at: 0)
                let s1 = try HistoryNumericMemory.$clockOverride.withValue(1.0) {
                    try makeStageScene(prior: tp, current: tc, text: tt)
                }
                _ = drive.advance(s1, at: 1.0)
                let tr = Array(drive.flights.values)
                for (idx, dt) in times.enumerated() {
                    let img = try renderer.renderOffscreen(scene: s1, animationClock: 1.0 + dt, spatialTransitions: tr)
                    let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: cmpDir).appendingPathComponent("\(tag)-\(idx).png"))
                }
            }
        }
    }

    @Test func fixedSlotsReserveLeadingBlankLeavesAndKeepBaselineFixed() throws {
        func makeLine(_ text: String) throws -> HistoryNumberLine {
            let run = TextRun(
                text: text,
                frame: Rect2D(x: 0, y: 0, width: 200, height: 32),
                font: HistoryFoundry.instrumentFont(20, weight: .bold),
                color: HistoryFoundry.ivory,
                alignment: .leading,
                lineLimit: 1
            )
            return try #require(HistoryNumberLine(run, fixedIntegerSlots: 3))
        }
        let one = try makeLine("9%")
        let two = try makeLine("23%")
        let three = try makeLine("100%")
        #expect(one.parts == [.blank(place: 5), .blank(place: 4), .digit(9, place: 3, magnitude: 9), .unit("%")])
        #expect(two.parts == [.blank(place: 5), .digit(2, place: 4, magnitude: 23), .digit(3, place: 3, magnitude: 23), .unit("%")])
        #expect(three.parts == [.digit(1, place: 5, magnitude: 100), .digit(0, place: 4, magnitude: 100), .digit(0, place: 3, magnitude: 100), .unit("%")])
        #expect(abs(one.width - two.width) < 0.001)
        #expect(abs(two.width - three.width) < 0.001)
    }

    @Test func unitAndPrecisionBoundariesDoNotInflateMagnitudeAndPruneGhostSlots() {
        HistoryNumericMemory.reset()
        let keyOnes = "his.flap.net.0.3"
        let keyTens = "his.flap.net.0.4"

        // Crossing unit boundary (`KB/s` -> `MB/s`) clamps magnitude to `2` (.medium) rather than raw `990 - 10`.
        _ = HistoryNumericMemory.$clockOverride.withValue(0) {
            HistoryNumericMemory.resolveFlap(id: keyOnes, newDigit: 0, rowValue: 990, isTransfer: false,
                                             unitSignature: "KB/s", precision: 0)
        }
        let unitCross = HistoryNumericMemory.$clockOverride.withValue(1.0) {
            HistoryNumericMemory.resolveFlap(id: keyOnes, newDigit: 1, rowValue: 10, isTransfer: false,
                                             unitSignature: "MB/s", precision: 1)
        }
        #expect(unitCross.magnitude == 2)
        #expect(HistoryNumericPhysics.profile(magnitude: unitCross.magnitude).band == .medium)

        // Crossing precision boundary (`99.9` -> `100`) also clamps magnitude to `2`.
        HistoryNumericMemory.reset()
        _ = HistoryNumericMemory.$clockOverride.withValue(0) {
            HistoryNumericMemory.resolveFlap(id: keyOnes, newDigit: 9, rowValue: 999, isTransfer: false,
                                             unitSignature: "%", precision: 1)
        }
        let precCross = HistoryNumericMemory.$clockOverride.withValue(1.0) {
            HistoryNumericMemory.resolveFlap(id: keyOnes, newDigit: 0, rowValue: 100, isTransfer: false,
                                             unitSignature: "%", precision: 0)
        }
        #expect(precCross.magnitude == 2)

        // Pruning disappeared leading slots prevents `10% -> 9% -> 20%` from animating from stale `1`.
        HistoryNumericMemory.reset()
        _ = HistoryNumericMemory.$clockOverride.withValue(0) {
            HistoryNumericMemory.resolveFlap(id: keyTens, newDigit: 1, rowValue: 10, isTransfer: false)
        }
        HistoryNumericMemory.pruneDisappearedFlaps(counterID: "net", row: 0, activeKeys: [keyOnes])
        let reappeared = HistoryNumericMemory.$clockOverride.withValue(1.0) {
            HistoryNumericMemory.resolveFlap(id: keyTens, newDigit: 2, rowValue: 20, isTransfer: false)
        }
        #expect(reappeared.oldDigit == 2 && reappeared.newDigit == 2 && !reappeared.changed)
    }

    @Test func bourdonNeedleOvershootsSettlesAndJittersUnderHighLoad() throws {
        func boardScene(cpu: Double, reduced: Bool = false) throws -> RenderScene {
            var screen = try PanelFixtures.screen()
            screen.panelAppearance = .his
            screen.sample?.cpu.usagePercent = cpu
            let options = DisplayOptions(reduceMotion: reduced)
            let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false,
                                                   options: options, panelWidth: 360)
            let layout = MacAnatomyLayout(presentation.formFactor, historyBoard: presentation.historyBoard)
            let size = presentation.estimatedSize()
            let geo = AnatomyStageGeometry(layout: layout, width: Float(size.width))
            let schematic = SwiftalMacSchematic(layout: layout, readings: presentation.cutaway,
                                                selection: .cpu, options: options, phase: nil)
            let view = HistoryDeviceSurface(scene: schematic, geometry: geo)
            return SwiftalEngine(root: view, viewport: Size2D(width: Float(size.width), height: Float(size.height))).buildSceneSync()
        }

        var drive = HistoryDrive()
        let low = try boardScene(cpu: 25)
        _ = drive.advance(low, at: 0)

        let high = try boardScene(cpu: 85)
        _ = drive.advance(high, at: 1.0)
        let needle = try #require(drive.flights.values.first { $0.id.hasPrefix("his.bourdon.cpu") && !$0.id.hasSuffix(".settle") })
        let settle = try #require(drive.flights[needle.id + ".settle"])
        #expect(needle.id.hasSuffix(".hot"))
        #expect(needle.to.rotationEuler.z > needle.from.rotationEuler.z)
        #expect(abs(settle.from.rotationEuler.z) > 0.01)
        #expect(settle.timeline.duration == HistoryNumericPhysics.bourdonSettleDuration)

        // Settled hot needle enters continuous mechanical micro-jitter.
        _ = drive.advance(high, at: 1.6)
        let jitter = try #require(drive.flights[needle.id + ".settle"])
        #expect(jitter.timeline.repeats)
        #expect(abs(jitter.to.rotationEuler.z - HistoryNumericPhysics.bourdonJitterRadians) < 0.001)

        // Reduce Motion snaps needle and cancels repeating jitter.
        let still = try boardScene(cpu: 85, reduced: true)
        _ = drive.advance(still, at: 2.0)
        let snappedNeedle = try #require(drive.flights[needle.id])
        let snappedSettle = try #require(drive.flights[needle.id + ".settle"])
        #expect(snappedNeedle.timeline.duration == 0 && !snappedNeedle.timeline.repeats)
        #expect(snappedSettle.timeline.duration == 0 && !snappedSettle.timeline.repeats)
    }
}
