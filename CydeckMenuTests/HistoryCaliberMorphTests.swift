import AppKit
import Swiftal
import Testing

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// In-place DEM caliber parting & selected-panel transformation tests (`B2` 6 tiles + `PROC`/`AGENT`/`ALERT` pods).
@MainActor
struct HistoryCaliberMorphTests {
    private static func populatedZoneProcesses() -> ZoneProcessSnapshot {
        ZoneProcessSnapshot(observedAt: Date(), rows: [
            .cpu: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 184.0),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.34, primaryValue: 48.0),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.22, primaryValue: 32.0),
                ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.14, primaryValue: 18.2),
                ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.07, primaryValue: 8.1)
            ],
            .memory: [
                ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.85, primaryValue: 6_871_947_674),
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.56, primaryValue: 4_509_715_660),
                ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.32, primaryValue: 2_254_857_830),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.18, primaryValue: 1_127_428_915),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.08, primaryValue: 418_820_736)
            ],
            .gpu: [
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.82, primaryValue: 78.4),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.48, primaryValue: 42.1),
                ZoneProcessRow(pid: 8821, name: "Chrome GPU", fraction: 0.28, primaryValue: 19.3),
                ZoneProcessRow(pid: 55920, name: "Orca Render", fraction: 0.14, primaryValue: 9.2),
                ZoneProcessRow(pid: 3102, name: "Metal HUD", fraction: 0.06, primaryValue: 3.1)
            ],
            .disk: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.84, secondaryFraction: 0.92,
                               primaryValue: 182_000_000, secondaryValue: 64_000_000, tertiaryValue: 118_000_000),
                ZoneProcessRow(pid: 33821, name: "mdworker", fraction: 0.65, secondaryFraction: 0.18,
                               primaryValue: 28_500_000, secondaryValue: 26_000_000, tertiaryValue: 2_500_000),
                ZoneProcessRow(pid: 9012, name: "xcodebuild", fraction: 0.48, secondaryFraction: 0.60,
                               primaryValue: 14_200_000, secondaryValue: 5_100_000, tertiaryValue: 9_100_000),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.25, secondaryFraction: 0.34,
                               primaryValue: 1_800_000, secondaryValue: 600_000, tertiaryValue: 1_200_000),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.12, secondaryFraction: 0.10,
                               primaryValue: 82_000, secondaryValue: 50_000, tertiaryValue: 32_000)
            ],
            .network: [
                ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.78, secondaryFraction: 0.44,
                               primaryValue: 18_400_000, secondaryValue: 16_200_000, tertiaryValue: 2_200_000),
                ZoneProcessRow(pid: 838, name: "cloudflared", fraction: 0.54, secondaryFraction: 0.72,
                               primaryValue: 6_400_000, secondaryValue: 1_900_000, tertiaryValue: 4_500_000),
                ZoneProcessRow(pid: 560, name: "rapportd", fraction: 0.32, secondaryFraction: 0.28,
                               primaryValue: 420_000, secondaryValue: 280_000, tertiaryValue: 140_000),
                ZoneProcessRow(pid: 248, name: "mDNSResponder", fraction: 0.16, secondaryFraction: 0.12,
                               primaryValue: 42_000, secondaryValue: 28_000, tertiaryValue: 14_000),
                ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.10, secondaryFraction: 0.08,
                               primaryValue: 12_000, secondaryValue: 8_000, tertiaryValue: 4_000)
            ],
            .battery: [
                ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.94, primaryValue: 14.2),
                ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.48, primaryValue: 5.7),
                ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.32, primaryValue: 3.6),
                ZoneProcessRow(pid: 8821, name: "Chrome", fraction: 0.18, primaryValue: 1.8),
                ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.08, primaryValue: 0.42)
            ]
        ], isPrimed: true, networkSocketFallback: false)
    }

    private static func makeState(zone: MetricID? = nil,
                                  plinth: HistoryPlinthScreen? = nil,
                                  options: DisplayOptions = .init(),
                                  language: L10n.Language = .ko,
                                  width: CGFloat = 360,
                                  process: SwiftalProcessPanelState = .init()) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = populatedZoneProcesses()
        let data = PanelData(screen)
        let h: CGFloat = if let plinth {
            HistoryPlinth.panelHeight(screen: plinth, process: process, data: data)
        } else if zone != nil {
            HistoryProcessBayGeometry.expandedPanelHeight
        } else {
            HistoryBoard.panelHeight
        }
        var state = SwiftalPanelState(data: data, theme: Theme(options: options),
                                      size: CGSize(width: width, height: h),
                                      pinnedPhase: 0, language: language)
        state.processState = process
        state.historyBay = zone.map { HistoryBayState(zone: $0, phase: .open) }
        state.historyPlinth = plinth.map { HistoryPlinthState(screen: $0, phase: .open) }
        return state
    }

    private static func scene(_ state: SwiftalPanelState) async -> RenderScene {
        let streams = SwiftalPanelChartStreams(state.data.screen)
        let view = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        return await SwiftalEngine(root: view,
                             viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                             scale: 2, clearColor: .clear).buildScene()
    }

    @Test func allNinePanelsTransformBottomPanelWithoutCoveringWatchBoard() async throws {
        // Every B2 zone keeps the 258×248 watch board 100% uncovered & interactive and transforms the bottom 143 pt plate (`418 pt` total).
        for zone in MetricID.allCases {
            let s = try Self.makeState(zone: zone)
            #expect(s.size.height == HistoryBoard.panelHeight, "\(zone) should stay at \(HistoryBoard.panelHeight) pt")
            let rendered = await Self.scene(s)
            #expect(HistoryCaliberParting.parseMarker(from: rendered) == nil, "\(zone) must not part or cover the main watch board")
            #expect(HistorySplitCaliber.parseMarker(from: rendered) == nil, "\(zone) must not mount Split Caliber over the watch board")
            #expect(HistoryProcessBayDrive.parseMarker(from: rendered)?.zone == zone)
            let bayVP = try #require(rendered.viewports3D.first { $0.id == HistoryBoard.viewportID })
            #expect(abs(bayVP.frame.height - HistoryBoard.size.height) < 0.5)
            // Every B2 tile stays enabled on the live watch board, with the selected zone marked selected.
            for id in MetricID.allCases {
                let tile = try #require(rendered.accessibilityNodes.first { $0.identifier == "history.b2." + id.rawValue })
                #expect(tile.isEnabled, "\(id) tile must remain interactive while \(zone) detail is open")
                #expect(tile.isSelected == (id == zone))
            }
            let bottomVP = try #require(rendered.viewports3D.first { $0.id == HistoryDetailBottomPlate.viewportID })
            #expect(bottomVP.frame.y >= HistoryDetailBottomPlate.dockTop - 0.5)
            #expect(abs(bottomVP.frame.height - HistoryDetailBottomPlate.height) < 0.5)
        }
        // Every PROC / AGENT / ALERT plinth keeps the watch board uncovered and docks `HistoryPlinthView` in the bottom slot (`y = 265 pt`).
        for screen in HistoryPlinthScreen.allCases {
            let s = try Self.makeState(plinth: screen)
            #expect(s.size.height > HistoryBoard.panelHeight, "\(screen) bottom-docked plinth extends cleanly below watch board")
            let rendered = await Self.scene(s)
            #expect(HistoryCaliberParting.parseMarker(from: rendered) == nil, "\(screen) must not part or cover the main watch board")
            #expect(HistoryPlinth.state(in: rendered)?.screen == screen)
            let plinthVP = try #require(rendered.viewports3D.first { $0.id == "history.plinth" })
            #expect(abs(plinthVP.frame.y - HistoryTopProcessPlate.dockTop) < 0.5, "\(screen) plinth must dock at y=\(HistoryTopProcessPlate.dockTop)")
            for id in MetricID.allCases {
                let tile = try #require(rendered.accessibilityNodes.first { $0.identifier == "history.b2." + id.rawValue })
                #expect(tile.isEnabled, "\(id) tile must remain interactive while \(screen) plinth is open")
            }
        }
    }

    @Test func bottomPlateAndPlinthDrivesPreserveRigidBodyInvariants() async throws {
        let bayDrive = HistoryProcessBayDrive()
        let plinthDrive = HistoryPlinthDrive()

        // Selecting CPU drives the 6 mechanical louver rows (`history.bottom.row.0..5`) in the bottom panel
        // with rigid-body `scale == .one` and `opacity == 1`, leaving the watch board uncovered.
        let cpuScene = await Self.scene(try Self.makeState(zone: .cpu))
        let cpuFlights = bayDrive.advance(cpuScene, at: 1.0)
        #expect(cpuFlights.count == HistoryDetailBottomPlate.slotCount)
        for f in cpuFlights {
            #expect(f.from.scale == SIMD3<Float>.one && f.to.scale == SIMD3<Float>.one)
            #expect(f.from.opacity == 1 && f.to.opacity == 1)
        }
        let stowNode = try #require(cpuScene.accessibilityNodes.first { $0.identifier == "history.bay.bottom.stow" })
        #expect(stowNode.frame.y >= HistoryDetailBottomPlate.dockTop && stowNode.frame.maxY <= Float(HistoryBoard.panelHeight))

        // Selecting PROC drives the bottom-docked plinth bay via `HistoryPlinthDrive` without parting the watch board.
        let procScene = await Self.scene(try Self.makeState(plinth: .trace))
        let procFlights = plinthDrive.advance(procScene, at: 2.0)
        #expect(!procFlights.isEmpty)
        for f in procFlights {
            #expect(f.from.scale == SIMD3<Float>.one && f.to.scale == SIMD3<Float>.one)
            #expect(f.from.opacity == 1 && f.to.opacity == 1)
        }
        #expect(HistoryPartingDrive().advance(procScene, at: 2.0).isEmpty)
    }

    @Test func stillModeEmitsZeroAnimatedBottomDetailLayers() async throws {
        let s = await Self.scene(try Self.makeState(zone: .gpu, options: .init(reduceMotion: true)))
        #expect(s.spatialLayers.filter { $0.id.hasPrefix(HistoryDetailBottomPlate.rowLayerPrefix) }.isEmpty)
        #expect(s.spatialLayers.filter { $0.id.hasPrefix(HistoryPartingLayer.prefix) }.isEmpty)
        #expect(HistoryProcessBayDrive().advance(s, at: 1.0).isEmpty)
    }

    @Test func renderMorphSnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_MORPH_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func capture(_ name: String, state: SwiftalPanelState) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try await SwiftalSnapshot.render(
                root: SwiftalMainPanelView(state: state, streams: streams,
                                           processes: SwiftalProcessController(state.processState)),
                viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                scale: 2, clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4
            ).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(name + ".png"))
        }

        try await capture("00_closed_watch", state: try Self.makeState())
        try await capture("01_morph_cpu", state: try Self.makeState(zone: .cpu))
        try await capture("02_morph_mem", state: try Self.makeState(zone: .memory))
        try await capture("03_morph_gpu", state: try Self.makeState(zone: .gpu))
        try await capture("04_morph_ssd", state: try Self.makeState(zone: .disk))
        try await capture("05_morph_net", state: try Self.makeState(zone: .network))
        try await capture("06_morph_bat", state: try Self.makeState(zone: .battery))
        try await capture("07_morph_proc", state: try Self.makeState(plinth: .trace))
        try await capture("08_morph_agent", state: try Self.makeState(plinth: .agents))
        var alarm = SwiftalProcessPanelState()
        alarm.alerts = true
        try await capture("09_morph_alert", state: try Self.makeState(plinth: .alerts, process: alarm))
        try await capture("10_morph_cpu_320", state: try Self.makeState(zone: .cpu, language: .en, width: 320))
    }
}
