import AppKit
import Swiftal
import Testing

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

/// In-place DEM caliber parting & selected-panel transformation tests (`B2` 6 tiles + `PROC`/`AGENT`/`ALERT` pods).
@MainActor
struct HistoryCaliberMorphTests {
    private static func makeState(zone: MetricID? = nil,
                                  plinth: HistoryPlinthScreen? = nil,
                                  options: DisplayOptions = .init(),
                                  language: L10n.Language = .ko,
                                  width: CGFloat = 360,
                                  process: SwiftalProcessPanelState = .init()) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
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

    private static func scene(_ state: SwiftalPanelState) -> RenderScene {
        let streams = SwiftalPanelChartStreams(state.data.screen)
        let view = SwiftalMainPanelView(state: state, streams: streams,
                                        processes: SwiftalProcessController(state.processState))
        return SwiftalEngine(root: view,
                             viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                             scale: 2, clearColor: .clear).buildSceneSync()
    }

    @Test func allNinePanelsTransformInPlaceWithinWatchFootprint() throws {
        // Every B2 tile stays at exact 280 pt closed watch height (zero separate lower panel).
        for zone in MetricID.allCases {
            let s = try Self.makeState(zone: zone)
            #expect(s.size.height == HistoryBoard.panelHeight, "\(zone) should stay at 280 pt")
            let rendered = Self.scene(s)
            #expect(HistoryCaliberParting.parseMarker(from: rendered)?.target == .zone(zone))
            #expect(HistoryProcessBayDrive.parseMarker(from: rendered)?.zone == zone)
            let bayVP = try #require(rendered.viewports3D.first { $0.id == HistoryProcessBayGeometry.viewportID })
            #expect(abs(bayVP.frame.height - HistoryBoard.size.height) < 0.5)
        }
        // Standard PROC / AGENT / ALERT states also fit cleanly inside 280 pt.
        for screen in HistoryPlinthScreen.allCases {
            let s = try Self.makeState(plinth: screen)
            #expect(s.size.height == HistoryBoard.panelHeight, "\(screen) standard state should stay at 280 pt")
            let rendered = Self.scene(s)
            #expect(HistoryCaliberParting.parseMarker(from: rendered)?.target == .pod(screen))
            #expect(HistoryPlinth.state(in: rendered)?.screen == screen)
        }
    }

    @Test func partingDrivePreservesRigidBodyInvariantsAndSelectedOriginContinuity() throws {
        let drive = HistoryPartingDrive()

        // Selecting CPU parts all 8 board parts; non-selected pods stay bolted (no redundant no-op flights).
        let cpuScene = Self.scene(try Self.makeState(zone: .cpu))
        let cpuFlights = drive.advance(cpuScene, at: 1.0)
        #expect(cpuFlights.count == HistoryPartingLayer.boardCases.count)
        for f in cpuFlights {
            #expect(f.from.scale == SIMD3<Float>.one && f.to.scale == SIMD3<Float>.one)
            #expect(f.from.opacity == 1 && f.to.opacity == 1)
        }
        let cpuTile = try #require(cpuFlights.first { $0.id == HistoryPartingLayer.tile(.cpu).id })
        let memTile = try #require(cpuFlights.first { $0.id == HistoryPartingLayer.tile(.memory).id })
        #expect(cpuTile.to.translation.z <= -30, "selected CPU tile hands off strictly behind z = 0 header core")
        #expect(memTile.to.translation.x < -15 && memTile.to.rotationEuler.y > 1.0, "MEM parts leftward into -Z")

        // Selecting PROC pod keeps the PROC pod anchored under the cursor (`translation == .zero`, 0-pt click-close!)
        // while parting all 8 board parts cleanly behind the workbench.
        let procScene = Self.scene(try Self.makeState(plinth: .trace))
        let procFlights = drive.advance(procScene, at: 2.0)
        #expect(!procFlights.contains { $0.id == HistoryPartingLayer.pod(.trace).id })
        // B2 bay also exposes all 6 direct 1-click switcher keys on the top Brass Index Bar.
        for zone in HistoryProcessBayGeometry.indexOrder {
            #expect(cpuScene.accessibilityNodes.contains { $0.identifier == "history.bay.switch." + zone.rawValue })
        }
    }

    @Test func stillModeEmitsZeroAnimatedPartingLayers() throws {
        let s = Self.scene(try Self.makeState(zone: .gpu, options: .init(reduceMotion: true)))
        #expect(s.spatialLayers.filter { $0.id.hasPrefix(HistoryPartingLayer.prefix) }.isEmpty)
        let drive = HistoryPartingDrive()
        #expect(drive.advance(s, at: 1.0).isEmpty)
    }

    @Test func renderMorphSnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_MORPH_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func capture(_ name: String, state: SwiftalPanelState) throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let image = try SwiftalSnapshot.render(
                root: SwiftalMainPanelView(state: state, streams: streams,
                                           processes: SwiftalProcessController(state.processState)),
                viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                scale: 2, clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4
            ).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(name + ".png"))
        }

        try capture("00_closed_watch", state: try Self.makeState())
        try capture("01_morph_cpu", state: try Self.makeState(zone: .cpu))
        try capture("02_morph_mem", state: try Self.makeState(zone: .memory))
        try capture("03_morph_gpu", state: try Self.makeState(zone: .gpu))
        try capture("04_morph_ssd", state: try Self.makeState(zone: .disk))
        try capture("05_morph_net", state: try Self.makeState(zone: .network))
        try capture("06_morph_bat", state: try Self.makeState(zone: .battery))
        try capture("07_morph_proc", state: try Self.makeState(plinth: .trace))
        try capture("08_morph_agent", state: try Self.makeState(plinth: .agents))
        var alarm = SwiftalProcessPanelState()
        alarm.alerts = true
        try capture("09_morph_alert", state: try Self.makeState(plinth: .alerts, process: alarm))
        try capture("10_morph_cpu_320", state: try Self.makeState(zone: .cpu, language: .en, width: 320))
    }
}
