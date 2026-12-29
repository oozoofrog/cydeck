import AppKit
import Foundation
import Swiftal
import Testing
import simd

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// 120 Hz geometric, kinematic, and invariant tests (I1–I10) for Architecture C ("Split Caliber") desktop `PWR`.
@MainActor
struct HistorySplitCaliberTests {
    private static func board(formFactor: MacFormFactor, fanCount: Int) throws -> HistoryBoard {
        var screen = try PanelFixtures.screen(formFactor: formFactor)
        if var sample = screen.sample {
            let fans = (0..<fanCount).map { _ in
                Snapshot.HardwareSensors.Fan(rpm: 1800, minRPM: 1000, maxRPM: 5000)
            }
            var sensors = sample.sensors ?? Snapshot.HardwareSensors()
            sensors.fans = fans
            sample.sensors = sensors
            screen.sample = sample
        }
        return HistoryBoard(screen.sample)
    }

    // MARK: - Coaxial 2-Layer Curve Synthesis (Zero Engine Changes)

    @Test func coaxialCubicCurvesDeliverExactOvershootAndAnticipation() {
        // Overshoot: 1.5 * easeOut - 0.5 * easeInOut -> 0 at 0, +8.0% peak at 0.60, exact 1.0 at 1.0.
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 0)) < 1e-6)
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 0.60) - 1.08) < 1e-4)
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 1.0) - 1.0) < 1e-6)

        // Anticipation: 1.5 * easeInOut - 0.5 * easeOut -> 0 at 0, -10.2% trough near 0.14, exact 1.0 at 1.0.
        #expect(abs(HistorySplitCaliber.evalAnticipation(u: 0)) < 1e-6)
        #expect(HistorySplitCaliber.evalAnticipation(u: 0.14) < -0.10)
        #expect(abs(HistorySplitCaliber.evalAnticipation(u: 1.0) - 1.0) < 1e-6)
    }

    // MARK: - I1 & I2: Disjoint In-Cell Containment Across 0, 1, 2, 3 Fans at 120 Hz

    @Test(arguments: [0, 1, 2, 3])
    func allLeavesStayStrictlyDisjointAndInsideWatchBezelAt120Hz(fanCount: Int) throws {
        let b = try Self.board(formFactor: .macMini, fanCount: fanCount)
        let leaves = HistorySplitCaliber.leaves(for: b)
        let expectedCount = fanCount == 0 ? 8 : 9
        #expect(leaves.count == expectedCount, "expected \(expectedCount) leaves for \(fanCount) fans")

        // 1. Pairwise disjoint with >= 0.55 pt gap, strictly inside `HistoryCaliberMachines.frame`.
        let frame = HistoryCaliberMachines.frame
        for leaf in leaves {
            #expect(leaf.rect.x >= frame.x && leaf.rect.maxX <= frame.maxX + 0.01)
            #expect(leaf.rect.y >= frame.y && leaf.rect.maxY <= frame.maxY + 0.01)
            #expect(leaf.rect.width > 10 && leaf.rect.height > 10)
        }
        for i in 0..<leaves.count {
            for j in (i + 1)..<leaves.count {
                let a = leaves[i].rect, c = leaves[j].rect
                let separatedX = a.maxX + 0.55 <= c.x || c.maxX + 0.55 <= a.x
                let separatedY = a.maxY + 0.55 <= c.y || c.maxY + 0.55 <= a.y
                #expect(separatedX || separatedY, "leaves \(leaves[i].id) and \(leaves[j].id) overlap for \(fanCount) fans")
            }
        }

        // 2. Sample all 3D corners of every 4 pt turning leaf AND breathing 2.0° stage tilt at 120 Hz (`0.00...0.85 s`).
        let flights = HistorySplitCaliber.flights(board: b, open: true, at: 0)
        let byID = Dictionary(uniqueKeysWithValues: flights.map { ($0.id, $0) })
        let stage = HistoryBoard.size
        let tiltIn = try #require(byID[HistorySplitCaliber.RigLayer.tiltIn.id])
        let tiltOut = try #require(byID[HistorySplitCaliber.RigLayer.tiltOut.id])

        var maxSweptZ: Float = 0
        for step in 0...102 {
            let t = Double(step) / 120.0
            let tIn = tiltIn.transform(at: t)
            let tOut = tiltOut.transform(at: t)
            let stageRot = tIn.rotationEuler + tOut.rotationEuler

            for leaf in leaves {
                let o = try #require(byID[leaf.outerID]).transform(at: t)
                let inn = try #require(byID[leaf.innerID]).transform(at: t)
                // I4 & I5: Solid leaves keep scale == .one, opacity == 1, principal axis only.
                #expect(o.scale == .one && o.opacity == 1)
                #expect(inn.scale == .one && inn.opacity == 1)
                if leaf.axis == .x {
                    #expect(abs(o.rotationEuler.y) < 1e-5 && abs(o.rotationEuler.z) < 1e-5)
                    #expect(abs(inn.rotationEuler.y) < 1e-5 && abs(inn.rotationEuler.z) < 1e-5)
                } else {
                    #expect(abs(o.rotationEuler.x) < 1e-5 && abs(o.rotationEuler.z) < 1e-5)
                }

                let theta = leaf.axis == .x
                    ? (o.rotationEuler.x + inn.rotationEuler.x)
                    : (o.rotationEuler.y + inn.rotationEuler.y)
                let halfSpan = (leaf.axis == .x ? leaf.rect.height : leaf.rect.width) * 0.5
                let halfD = HistorySplitCaliber.slabHalfDepth
                // Project all 4 extreme cross-section corners under leaf rotation + breathing stage tilt.
                for sSpan: Float in [-1, 1] {
                    for sZ: Float in [-1, 1] {
                        let localAlong = sSpan * halfSpan
                        let localZ = sZ * halfD
                        let rotAlong = localAlong * cos(theta) - localZ * sin(theta)
                        let rotZ = localAlong * sin(theta) + localZ * cos(theta)
                        maxSweptZ = max(maxSweptZ, abs(rotZ))

                        let px = (leaf.axis == .y ? leaf.rect.midX + rotAlong : (sSpan < 0 ? leaf.rect.x : leaf.rect.maxX))
                        let py = (leaf.axis == .x ? leaf.rect.midY + rotAlong : (sSpan < 0 ? leaf.rect.y : leaf.rect.maxY))
                        // First-order orthographic projection under small stage tilt (`<= 2°`).
                        let projX = px + rotZ * sin(stageRot.y)
                        let projY = py - rotZ * sin(stageRot.x)
                        #expect(projX >= 0.5 && projX <= stage.width - 0.5,
                                "I1 X overflow (\(projX)) for \(leaf.id) at t=\(t) fans=\(fanCount)")
                        #expect(projY >= 0.5 && projY <= stage.height - 0.5,
                                "I1 Y overflow (\(projY)) for \(leaf.id) at t=\(t) fans=\(fanCount)")
                    }
                }
            }
        }

        // I3: Strict >= 2 pt Z-clearance between hero carriage (+64), leaf sweep, and sunk rear train (-66).
        #expect(HistorySplitCaliber.heroCarriageZ - maxSweptZ >= 2.0,
                "I3: hero Z (\(HistorySplitCaliber.heroCarriageZ)) must clear max leaf sweep (\(maxSweptZ)) by >= 2 pt")
        let rearFrontZ = -18.0 + HistorySplitCaliber.rearSunkDeltaZ // -66.0
        #expect(-maxSweptZ - rearFrontZ >= 2.0,
                "I3: rear train front (\(rearFrontZ)) must clear max leaf back-sweep (\(-maxSweptZ)) by >= 2 pt")
    }

    // MARK: - No-Slip Rolling Hero Flywheel & Exact Open/Close Timing (I7, I8)

    @Test func pwrHeroFlywheelRollsWithoutSlippingAndSettlesAtOpenedMount() throws {
        let b = try Self.board(formFactor: .macMini, fanCount: 1)
        let hero = HistorySplitCaliber.HeroFlywheel(board: b)

        // Exact no-slip rack-and-pinion rolling relation: |Δθ * r| == |Δs| on both straight rack legs.
        #expect(abs(abs(hero.roll1Radians) * hero.closedRadius - abs(hero.leg1DeltaX)) < 1e-3)
        #expect(abs(abs(hero.roll2Radians) * hero.closedRadius - abs(hero.leg2DeltaY)) < 1e-3)

        // At t = openDuration, hero center lands on `hero.openedCenter` within 0.01 pt, and docked Z == heroDockedZ.
        let openFlights = Dictionary(uniqueKeysWithValues:
            HistorySplitCaliber.flights(board: b, open: true, at: 0).map { ($0.id, $0) })
        let tEnd = Double(HistorySplitCaliber.openDuration)
        let tx = try #require(openFlights[HistorySplitCaliber.RigLayer.heroTranslateX.id]).transform(at: tEnd).translation.x
        let ty = try #require(openFlights[HistorySplitCaliber.RigLayer.heroTranslateY.id]).transform(at: tEnd).translation.y
        let tz = try #require(openFlights[HistorySplitCaliber.RigLayer.heroLiftZ.id]).transform(at: tEnd).translation.z
            + (try #require(openFlights[HistorySplitCaliber.RigLayer.heroDockZ.id]).transform(at: tEnd).translation.z)
        #expect(abs((hero.closedCenter.x + tx) - hero.openedCenter.x) < 0.01)
        #expect(abs((hero.closedCenter.y + ty) - hero.openedCenter.y) < 0.01)
        #expect(abs(tz - HistorySplitCaliber.heroDockedZ) < 0.01)

        // Stage breathing tilt returns to exact 0° at tEnd!
        let tiltSum = try #require(openFlights[HistorySplitCaliber.RigLayer.tiltIn.id]).transform(at: tEnd).rotationEuler
            + (try #require(openFlights[HistorySplitCaliber.RigLayer.tiltOut.id]).transform(at: tEnd).rotationEuler)
        #expect(simd_length(tiltSum) < 1e-4, "breathing tilt must return cleanly to 0° before settled state")

        // I8: All open flights end <= openDuration; all close flights end <= closeDuration.
        let maxOpenEnd = openFlights.values.map { $0.timeline.startTime + Double($0.timeline.duration) }.max() ?? 0
        #expect(maxOpenEnd <= Double(HistorySplitCaliber.openDuration) + 0.005)
        let closeFlights = HistorySplitCaliber.flights(board: b, open: false, at: 0)
        let maxCloseEnd = closeFlights.map { $0.timeline.startTime + Double($0.timeline.duration) }.max() ?? 0
        #expect(maxCloseEnd <= Double(HistorySplitCaliber.closeDuration) + 0.005)
    }

    // MARK: - Metal 2x Beat-by-Beat Visual Snapshot Verification (0% / 21% / 40% / 67% / 100%)

    @Test func renderSplitCaliberPWRBeats() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_SPLIT_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .battery: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 18.4),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.52, primaryValue: 6.2),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.34, primaryValue: 3.8),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 1.9),
                ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.08, primaryValue: 0.45)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .battery, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildSceneSync()

        // Run BOTH drives at t = 0 so every `history.sc.*` and `history.xf.*` flight is live!
        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_stroke1_180ms", 0.18),
                             ("02_stroke2_340ms", 0.34),
                             ("03_emerge_580ms", 0.58),
                             ("04_dock_720ms", 0.72),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights {
                overrides[f.id] = f.transform(at: clock)
            }
            let image = try SwiftalSnapshot.render(
                root: root,
                viewport: viewport,
                scale: 2,
                clearColor: Ink.ground.rgba,
                streams: [streams.cpu, streams.gpu],
                animationClock: clock,
                spatialTransforms: overrides
            ).image
            let rep = NSBitmapImageRep(cgImage: image)
            try #require(rep.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(tag + ".png"))
        }
    }
}
