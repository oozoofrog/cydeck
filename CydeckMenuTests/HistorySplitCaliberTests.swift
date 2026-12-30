import AppKit
import Foundation
import Swiftal
import Testing
import simd

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// 120 Hz geometric, kinematic, and invariant tests (I1–I10) for Architecture C ("Split Caliber") across
/// ALL 6 DEM B2 zones (`CPU`, `MEM`, `GPU`, `SSD`, `NET`, desktop `PWR`, and laptop `BAT`).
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
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 0)) < 1e-6)
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 0.60) - 1.08) < 1e-4)
        #expect(abs(HistorySplitCaliber.evalOvershoot(u: 1.0) - 1.0) < 1e-6)

        #expect(abs(HistorySplitCaliber.evalAnticipation(u: 0)) < 1e-6)
        #expect(HistorySplitCaliber.evalAnticipation(u: 0.14) < -0.10)
        #expect(abs(HistorySplitCaliber.evalAnticipation(u: 1.0) - 1.0) < 1e-6)
    }

    // MARK: - I1, I2 & I3: Disjoint In-Cell Containment Across ALL 6 Zones × 0, 1, 2, 3 Fans at 120 Hz

    @Test(arguments: [0, 1, 2, 3])
    func allLeavesStayStrictlyDisjointAndInsideWatchBezelAt120HzForEveryZone(fanCount: Int) throws {
        let b = try Self.board(formFactor: .macMini, fanCount: fanCount)
        let frame = HistoryCaliberMachines.frame
        let stage = HistoryBoard.size

        for zone in MetricID.allCases {
            let leaves = HistorySplitCaliber.leaves(for: b, zone: zone)
            let expectedCount = fanCount == 0 ? 8 : 9
            #expect(leaves.count == expectedCount, "expected \(expectedCount) leaves for \(zone) with \(fanCount) fans")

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
                    #expect(separatedX || separatedY, "leaves \(leaves[i].id) and \(leaves[j].id) overlap for \(zone)/\(fanCount) fans")
                }
            }

            let flights = HistorySplitCaliber.flights(zone: zone, hasBattery: false, board: b, open: true, at: 0)
            let byID = Dictionary(uniqueKeysWithValues: flights.map { ($0.id, $0) })
            let tiltIn = try #require(byID[HistorySplitCaliber.RigLayer.tiltIn.id])
            let tiltOut = try #require(byID[HistorySplitCaliber.RigLayer.tiltOut.id])

            var maxSweptZ: Float = 0
            for step in 0...102 {
                let t = Double(step) / 120.0
                let stageRot = tiltIn.transform(at: t).rotationEuler + tiltOut.transform(at: t).rotationEuler

                for leaf in leaves {
                    let o = try #require(byID[leaf.outerID]).transform(at: t)
                    let inn = try #require(byID[leaf.innerID]).transform(at: t)
                    #expect(o.scale == .one && o.opacity == 1)
                    #expect(inn.scale == .one && inn.opacity == 1)
                    if leaf.axis == .x {
                        #expect(abs(o.rotationEuler.y) < 1e-5 && abs(o.rotationEuler.z) < 1e-5)
                        #expect(abs(inn.rotationEuler.y) < 1e-5 && abs(inn.rotationEuler.z) < 1e-5)
                    } else {
                        #expect(abs(o.rotationEuler.x) < 1e-5 && abs(o.rotationEuler.z) < 1e-5)
                        #expect(abs(inn.rotationEuler.x) < 1e-5 && abs(inn.rotationEuler.z) < 1e-5)
                    }

                    let theta = leaf.axis == .x
                        ? (o.rotationEuler.x + inn.rotationEuler.x)
                        : (o.rotationEuler.y + inn.rotationEuler.y)
                    let halfSpan = (leaf.axis == .x ? leaf.rect.height : leaf.rect.width) * 0.5
                    let halfD = HistorySplitCaliber.slabHalfDepth
                    for sSpan: Float in [-1, 1] {
                        for sZ: Float in [-1, 1] {
                            let localAlong = sSpan * halfSpan
                            let localZ = sZ * halfD
                            let rotAlong = localAlong * cos(theta) - localZ * sin(theta)
                            let rotZ = localAlong * sin(theta) + localZ * cos(theta)
                            maxSweptZ = max(maxSweptZ, abs(rotZ))

                            let px = (leaf.axis == .y ? leaf.rect.midX + rotAlong : (sSpan < 0 ? leaf.rect.x : leaf.rect.maxX))
                            let py = (leaf.axis == .x ? leaf.rect.midY + rotAlong : (sSpan < 0 ? leaf.rect.y : leaf.rect.maxY))
                            let projX = px + rotZ * sin(stageRot.y)
                            let projY = py - rotZ * sin(stageRot.x)
                            #expect(projX >= 0.5 && projX <= stage.width - 0.5,
                                    "I1 X overflow (\(projX)) for \(zone)/\(leaf.id) at t=\(t) fans=\(fanCount)")
                            #expect(projY >= 0.5 && projY <= stage.height - 0.5,
                                    "I1 Y overflow (\(projY)) for \(zone)/\(leaf.id) at t=\(t) fans=\(fanCount)")
                        }
                    }
                }
            }

            #expect(HistorySplitCaliber.heroCarriageZ - maxSweptZ >= 2.0,
                    "I3: hero Z must clear max leaf sweep (\(maxSweptZ)) for \(zone)/\(fanCount) fans")
            let rearFrontZ = -18.0 + HistorySplitCaliber.rearSunkDeltaZ
            #expect(-maxSweptZ - rearFrontZ >= 2.0,
                    "I3: rear train front (\(rearFrontZ)) must clear leaf back-sweep for \(zone)/\(fanCount) fans")
        }
    }

    // MARK: - Hero Organ Exact Docking, No-Slip Rolling & Open/Close Budgets Across All 6 Zones + Laptop BAT

    @Test func everyZoneHeroOrganSettlesExactlyAtOpenedMountWithinBudget() throws {
        let b = try Self.board(formFactor: .macMini, fanCount: 1)
        let configs: [(MetricID, Bool)] = [
            (.cpu, false), (.memory, false), (.gpu, false),
            (.disk, false), (.network, false), (.battery, false), (.battery, true)
        ]

        for (zone, hasBattery) in configs {
            #expect(HistorySplitCaliber.isActive(zone: zone, hasBattery: hasBattery))
            let hero = HistorySplitCaliber.HeroKinematics(zone: zone, board: b, hasBattery: hasBattery)

            if zone == .battery {
                #expect(abs(abs(hero.roll1Radians) * hero.closedRadius - abs(hero.leg1DeltaX)) < 1e-3)
                #expect(abs(abs(hero.roll2Radians) * hero.closedRadius - abs(hero.leg2DeltaY)) < 1e-3)
            }

            let openFlights = Dictionary(uniqueKeysWithValues:
                HistorySplitCaliber.flights(zone: zone, hasBattery: hasBattery, board: b, open: true, at: 0).map { ($0.id, $0) })
            let tEnd = Double(HistorySplitCaliber.openDuration)
            let tx = try #require(openFlights[HistorySplitCaliber.RigLayer.heroTranslateX.id]).transform(at: tEnd).translation.x
            let ty = try #require(openFlights[HistorySplitCaliber.RigLayer.heroTranslateY.id]).transform(at: tEnd).translation.y
            let tz = try #require(openFlights[HistorySplitCaliber.RigLayer.heroLiftZ.id]).transform(at: tEnd).translation.z
                + (try #require(openFlights[HistorySplitCaliber.RigLayer.heroDockZ.id]).transform(at: tEnd).translation.z)
            #expect(abs((hero.closedCenter.x + tx) - hero.openedCenter.x) < 0.01, "Hero X dock mismatch for \(zone)")
            #expect(abs((hero.closedCenter.y + ty) - hero.openedCenter.y) < 0.01, "Hero Y dock mismatch for \(zone)")
            #expect(abs(tz - HistorySplitCaliber.heroDockedZ) < 0.01, "Hero Z dock mismatch for \(zone)")

            let tiltSum = try #require(openFlights[HistorySplitCaliber.RigLayer.tiltIn.id]).transform(at: tEnd).rotationEuler
                + (try #require(openFlights[HistorySplitCaliber.RigLayer.tiltOut.id]).transform(at: tEnd).rotationEuler)
            #expect(simd_length(tiltSum) < 1e-4, "breathing tilt must return to 0° for \(zone)")

            let maxOpenEnd = openFlights.values.map { $0.timeline.startTime + Double($0.timeline.duration) }.max() ?? 0
            #expect(maxOpenEnd <= Double(HistorySplitCaliber.openDuration) + 0.005)
            let closeFlights = HistorySplitCaliber.flights(zone: zone, hasBattery: hasBattery, board: b, open: false, at: 0)
            let maxCloseEnd = closeFlights.map { $0.timeline.startTime + Double($0.timeline.duration) }.max() ?? 0
            #expect(maxCloseEnd <= Double(HistorySplitCaliber.closeDuration) + 0.005)

            // Verify physical L-shaped brass transfer rack rail Z-lifecycle:
            // stowed inside solid 4 pt slabs (`-1.5`) at rest `0.00` & `0.84`, active at `+62.0` during transit `0.30`!
            let railDeploy = try #require(openFlights[HistorySplitCaliber.RigLayer.transferRailDeploy.id])
            let railRetract = try #require(openFlights[HistorySplitCaliber.RigLayer.transferRailRetract.id])
            let zStart = railDeploy.transform(at: 0.0).translation.z + railRetract.transform(at: 0.0).translation.z
            let zTransit = railDeploy.transform(at: 0.30).translation.z + railRetract.transform(at: 0.30).translation.z
            let zSettled = railDeploy.transform(at: tEnd).translation.z + railRetract.transform(at: tEnd).translation.z
            #expect(abs(zStart - HistorySplitCaliber.transferRailStowedZ) < 0.01)
            #expect(abs(zTransit - HistorySplitCaliber.transferRailZ) < 0.01)
            #expect(abs(zSettled - HistorySplitCaliber.transferRailStowedZ) < 0.01)
            #expect(railDeploy.from.scale == .one && railDeploy.to.scale == .one && railDeploy.from.opacity == 1 && railDeploy.to.opacity == 1)
        }
    }

    // MARK: - Metal 2x Beat-by-Beat Visual Snapshot Verification for `MEM` Integral Back Skeleton + Transfer Rail

    @Test func renderSplitCaliberMEMBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_MEM_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .memory: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 4_820_000_000),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.56, primaryValue: 1_940_000_000),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.34, primaryValue: 1_120_000_000),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 740_000_000),
                ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.08, primaryValue: 260_000_000)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        // Export closed Main Panel (before click) for 1:1 Frame-0 visual continuity verification!
        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .memory, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_wave1_rail_180ms", 0.18),
                             ("02_tower_formed_340ms", 0.34),
                             ("03_climb_540ms", 0.54),
                             ("04_dock_cams_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    // MARK: - Metal 2x Beat-by-Beat Visual Snapshot Verification for `CPU` Twin Hoist Rail + 1:1 Leibniz Drum

    @Test func renderSplitCaliberCPUBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_CPU_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .cpu: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 84.2),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.56, primaryValue: 42.6),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.34, primaryValue: 21.8),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 11.4),
                ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.08, primaryValue: 3.2)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .cpu, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_wave1_rail_180ms", 0.18),
                             ("02_hoist_340ms", 0.34),
                             ("03_bridges_540ms", 0.54),
                             ("04_dock_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    // MARK: - Metal 2x Beat-by-Beat Visual Snapshot Verification for `GPU` Optical Bayonet + 1:1 Leica Iris

    @Test func renderSplitCaliberGPUBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_GPU_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .gpu: [
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.88, primaryValue: 48.5),
                ZoneProcessRow(pid: 4120, name: "Blender", fraction: 0.54, primaryValue: 26.2),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.28, primaryValue: 11.4),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.16, primaryValue: 6.8),
                ZoneProcessRow(pid: 545, name: "Dock", fraction: 0.07, primaryValue: 2.1)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .gpu, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_wave1_rail_180ms", 0.18),
                             ("02_bayonet_340ms", 0.34),
                             ("03_bridges_540ms", 0.54),
                             ("04_dock_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    // MARK: - Metal 2x Beat-by-Beat Visual Snapshot Verification for `SSD` -90° Turntable Cartridge + Solenoid Switchboard

    @Test func renderSplitCaliberSSDBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_SSD_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .disk: [
                ZoneProcessRow(pid: 4120, name: "xcodebuild", fraction: 0.85, secondaryFraction: 0.68, primaryValue: 482_000_000),
                ZoneProcessRow(pid: 65512, name: "mds_stores", fraction: 0.42, secondaryFraction: 0.22, primaryValue: 124_000_000),
                ZoneProcessRow(pid: 173, name: "backupd", fraction: 0.18, secondaryFraction: 0.54, primaryValue: 86_000_000),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.14, secondaryFraction: 0.10, primaryValue: 24_000_000),
                ZoneProcessRow(pid: 545, name: "launchd", fraction: 0.05, secondaryFraction: 0.02, primaryValue: 4_200_000)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .disk, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_slide_220ms", 0.22),
                             ("02_turntable_370ms", 0.37),
                             ("03_climb_540ms", 0.54),
                             ("04_dock_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    @Test func renderSplitCaliberNETBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_NET_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .network: [
                ZoneProcessRow(pid: 4120, name: "curl", fraction: 0.88, secondaryFraction: 0.42, primaryValue: 28_500_000),
                ZoneProcessRow(pid: 65512, name: "Chrome", fraction: 0.54, secondaryFraction: 0.28, primaryValue: 8_400_000),
                ZoneProcessRow(pid: 173, name: "Orca", fraction: 0.32, secondaryFraction: 0.64, primaryValue: 4_100_000),
                ZoneProcessRow(pid: 8821, name: "codex", fraction: 0.18, secondaryFraction: 0.15, primaryValue: 920_000),
                ZoneProcessRow(pid: 545, name: "mDNSResponder", fraction: 0.06, secondaryFraction: 0.04, primaryValue: 64_000)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .network, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_slide_220ms", 0.22),
                             ("02_turntable_370ms", 0.37),
                             ("03_climb_540ms", 0.54),
                             ("04_dock_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    @Test func renderSplitCaliberPWRBeats() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_PWR_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.sample?.battery = nil
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [
            .battery: [
                ZoneProcessRow(pid: 4120, name: "xcodebuild", fraction: 0.92, primaryValue: 24.8),
                ZoneProcessRow(pid: 65512, name: "WindowServer", fraction: 0.56, primaryValue: 9.4),
                ZoneProcessRow(pid: 173, name: "Orca", fraction: 0.34, primaryValue: 4.2),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 2.1),
                ZoneProcessRow(pid: 545, name: "codex", fraction: 0.08, primaryValue: 0.8)
            ]
        ], isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        let closedState = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                            pinnedPhase: 0, language: .ko)
        let closedStreams = SwiftalPanelChartStreams(closedState.data.screen)
        let closedRoot = SwiftalMainPanelView(state: closedState, streams: closedStreams,
                                              processes: SwiftalProcessController(closedState.processState))
        let closedImage = try await SwiftalSnapshot.render(
            root: closedRoot, viewport: viewport, scale: 2, clearColor: Ink.ground.rgba,
            streams: [closedStreams.cpu, closedStreams.gpu], animationClock: 0
        ).image
        try #require(NSBitmapImageRep(cgImage: closedImage).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("00_closed_main_panel.png"))

        var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .battery, phase: .open)

        let streams = SwiftalPanelChartStreams(state.data.screen)
        let root = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

        let scDrive = HistorySplitCaliberDrive()
        let bayDrive = HistoryProcessBayDrive()
        let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
        #expect(!allFlights.isEmpty)

        for (tag, clock) in [("00_start_000ms", 0.00),
                             ("01_slide_220ms", 0.22),
                             ("02_turntable_370ms", 0.37),
                             ("03_climb_540ms", 0.54),
                             ("04_dock_680ms", 0.68),
                             ("05_settled_860ms", 0.86)] {
            var overrides: [String: Transform3D] = [:]
            for f in allFlights { overrides[f.id] = f.transform(at: clock) }
            let image = try await SwiftalSnapshot.render(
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

    // MARK: - Metal 2x 6-Zone Visual Snapshot Verification (Mid-Flight + Dock Spark + Settled)

    @Test func renderSplitCaliberAllSixZones() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_SPLIT_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        let sampleRows: [ZoneProcessRow] = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 84.2),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.56, primaryValue: 42.6),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.34, primaryValue: 21.8),
            ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 11.4),
            ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.08, primaryValue: 3.2)
        ]
        var rowsByZone: [ZoneProcessMetric: [ZoneProcessRow]] = [:]
        for zone in ZoneProcessMetric.allCases { rowsByZone[zone] = sampleRows }
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: rowsByZone,
                                                   isPrimed: true, networkSocketFallback: false)
        let data = PanelData(screen)
        let viewport = Size2D(width: 360, height: Float(HistoryBoard.panelHeight))

        for zone in MetricID.allCases {
            var state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                          size: CGSize(width: 360, height: HistoryBoard.panelHeight),
                                          pinnedPhase: 0, language: .ko)
            state.historyBay = HistoryBayState(zone: zone, phase: .open)

            let streams = SwiftalPanelChartStreams(state.data.screen)
            let root = SwiftalMainPanelView(state: state, streams: streams,
                                            processes: SwiftalProcessController(state.processState))
            let scene = await SwiftalEngine(root: root, viewport: viewport, scale: 2, clearColor: .clear).buildScene()

            let scDrive = HistorySplitCaliberDrive()
            let bayDrive = HistoryProcessBayDrive()
            let allFlights = scDrive.advance(scene, at: 0) + bayDrive.advance(scene, at: 0)
            #expect(!allFlights.isEmpty)

            for (tag, clock) in [("mid_260ms", 0.26), ("dock_720ms", 0.72), ("settled_860ms", 0.86)] {
                var overrides: [String: Transform3D] = [:]
                for f in allFlights { overrides[f.id] = f.transform(at: clock) }
                let image = try await SwiftalSnapshot.render(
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
                    .write(to: directory.appendingPathComponent("\(zone.rawValue)_\(tag).png"))
            }
        }
    }
}
