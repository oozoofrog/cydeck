import AppKit
import Combine
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

private final class BayTestPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

@MainActor
struct HistoryProcessBayTests {
    private func sampleZoneProcesses(socketsFallback: Bool = false) -> ZoneProcessSnapshot {
        let cpu = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.92, primaryValue: 184.0),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.24, primaryValue: 48.0),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.16, primaryValue: 32.0),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.09, primaryValue: 18.2),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.04, primaryValue: 8.1)
        ]
        let mem = [
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.85, primaryValue: 6_871_947_674),
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.56, primaryValue: 4_509_715_660),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.28, primaryValue: 2_254_857_830),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.14, primaryValue: 1_127_428_915),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.04, primaryValue: 168_820_736)
        ]
        let gpu = [
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.78, primaryValue: 78.4),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.42, primaryValue: 42.1),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.19, primaryValue: 19.3),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.07, primaryValue: 7.0),
            ZoneProcessRow(pid: 3102, name: "Final Cut Pro", fraction: 0.02, primaryValue: 2.1)
        ]
        let disk = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.82, secondaryFraction: 0.91,
                           primaryValue: 182_000_000, secondaryValue: 64_000_000, tertiaryValue: 118_000_000),
            ZoneProcessRow(pid: 33821, name: "mdworker_shared", fraction: 0.61, secondaryFraction: 0.12,
                           primaryValue: 28_500_000, secondaryValue: 26_000_000, tertiaryValue: 2_500_000),
            ZoneProcessRow(pid: 9012, name: "xcodebuild", fraction: 0.45, secondaryFraction: 0.55,
                           primaryValue: 14_200_000, secondaryValue: 5_100_000, tertiaryValue: 9_100_000),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.22, secondaryFraction: 0.30,
                           primaryValue: 1_800_000, secondaryValue: 600_000, tertiaryValue: 1_200_000),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.08, secondaryFraction: 0.05,
                           primaryValue: 82_000, secondaryValue: 50_000, tertiaryValue: 32_000)
        ]
        let net: [ZoneProcessRow] = socketsFallback ? [
            ZoneProcessRow(pid: 4668, name: "CoreDeviceService", fraction: 1.0, primaryValue: 117, isSocketFallback: true),
            ZoneProcessRow(pid: 52335, name: "Mail", fraction: 0.45, primaryValue: 16, isSocketFallback: true),
            ZoneProcessRow(pid: 838, name: "cloudflared", fraction: 0.25, primaryValue: 8, isSocketFallback: true)
        ] : [
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.76, secondaryFraction: 0.42,
                           primaryValue: 18_400_000, secondaryValue: 16_200_000, tertiaryValue: 2_200_000),
            ZoneProcessRow(pid: 838, name: "cloudflared", fraction: 0.52, secondaryFraction: 0.68,
                           primaryValue: 6_400_000, secondaryValue: 1_900_000, tertiaryValue: 4_500_000),
            ZoneProcessRow(pid: 560, name: "rapportd", fraction: 0.30, secondaryFraction: 0.25,
                           primaryValue: 420_000, secondaryValue: 280_000, tertiaryValue: 140_000),
            ZoneProcessRow(pid: 248, name: "mDNSResponder", fraction: 0.14, secondaryFraction: 0.10,
                           primaryValue: 42_000, secondaryValue: 28_000, tertiaryValue: 14_000),
            ZoneProcessRow(pid: 55920, name: "Orca Helper", fraction: 0.08, secondaryFraction: 0.06,
                           primaryValue: 12_000, secondaryValue: 8_000, tertiaryValue: 4_000)
        ]
        let power = [
            ZoneProcessRow(pid: 4120, name: "swift-frontend", fraction: 0.95, primaryValue: 14.2),
            ZoneProcessRow(pid: 65512, name: "CydeckMenu", fraction: 0.38, primaryValue: 5.7),
            ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.24, primaryValue: 3.6),
            ZoneProcessRow(pid: 8821, name: "Google Chrome", fraction: 0.12, primaryValue: 1.8),
            ZoneProcessRow(pid: 545, name: "tccd", fraction: 0.04, primaryValue: 0.42)
        ]
        return ZoneProcessSnapshot(observedAt: Date(), rows: [
            .cpu: cpu, .memory: mem, .gpu: gpu, .disk: disk, .network: net, .battery: power
        ], isPrimed: true)
    }

    private func bayState(zone: MetricID, phase: HistoryBayState.Phase = .open,
                          formFactor: MacFormFactor = .macBookPro,
                          options: DisplayOptions = .init(),
                          language: L10n.Language = .ko,
                          width: CGFloat = 360,
                          socketsFallback: Bool = false) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen(formFactor: formFactor)
        screen.panelAppearance = .dem
        if formFactor == .macMini { screen.sample?.battery = nil }
        screen.zoneProcesses = sampleZoneProcesses(socketsFallback: socketsFallback)
        var state = SwiftalPanelState(
            data: PanelData(screen),
            theme: Theme(options: options),
            size: CGSize(width: width, height: HistoryProcessBayGeometry.expandedPanelHeight),
            pinnedPhase: 0,
            language: language
        )
        state.historyBay = HistoryBayState(zone: zone, phase: phase, generation: 1)
        return state
    }

    private func scene(_ state: SwiftalPanelState) -> RenderScene {
        SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildSceneSync()
    }

    // MARK: - 1. Pure Telemetry Builder & Parsers

    @Test func zoneSamplerParsesNettopCSVAndGPUCreatorsCleanly() {
        let csv = """
        ,bytes_in,bytes_out,
        com.apple.WebKi.1234,90484809,36960649,
        cloudflared.838,428920,740906,
        badline
        launchd.0,10,20,
        """
        let parsed = ZoneProcessSampler.parseNettop(csv)
        #expect(parsed.count == 2)
        #expect(parsed[1234]?.name == "com.apple.WebKi")
        #expect(parsed[1234]?.rx == 90_484_809)
        #expect(parsed[1234]?.tx == 36_960_649)
        #expect(parsed[838]?.name == "cloudflared")

        let creator = ZoneProcessSampler.parseGPUCreator("pid 173, WindowServer")
        #expect(creator?.pid == 173 && creator?.name == "WindowServer")
        #expect(ZoneProcessSampler.parseGPUCreator("invalid") == nil)
    }

    @Test func zoneSamplerBuildsConsistentRankingsAcrossAllSixZones() {
        var p1 = ProcessUsage(startToken: "1", ppid: 1, pid: 101, name: "compiler", cpuPercent: 180, memoryBytes: 4_000_000_000)
        p1.readBytesPerSecond = 40_000_000; p1.writeBytesPerSecond = 80_000_000; p1.energyWatts = 8.4
        var p2 = ProcessUsage(startToken: "2", ppid: 1, pid: 102, name: "browser", cpuPercent: 25, memoryBytes: 9_000_000_000)
        p2.readBytesPerSecond = 1_000_000; p2.writeBytesPerSecond = 500_000; p2.energyWatts = 1.2
        let gpu = [ZoneProcessRow(pid: 173, name: "WindowServer", fraction: 0.25, primaryValue: 25)]
        let net = [ZoneProcessRow(pid: 838, name: "cloudflared", fraction: 0.6, secondaryFraction: 0.4, primaryValue: 100_000)]

        let built = ZoneProcessSampler.build(from: [p1, p2], logicalCores: 12, memoryTotal: 32_000_000_000,
                                             gpu: gpu, network: net, limit: 5)
        #expect(built[.cpu]?.first?.pid == 101)
        #expect(built[.cpu]?.first?.fraction == 1.0)
        #expect(built[.memory]?.first?.pid == 102)
        #expect(built[.disk]?.first?.pid == 101)
        #expect((built[.disk]?.first?.secondaryFraction ?? 0) > (built[.disk]?.first?.fraction ?? 0))
        #expect(built[.battery]?.first?.pid == 101)
        #expect(built[.gpu]?.first?.pid == 173)
        #expect(built[.network]?.first?.pid == 838)
    }

    // MARK: - 2. Transformer Rigid-Body Invariants (`scale == 1`, `opacity == 1`, Stowed Occlusion)

    @Test(arguments: MetricID.allCases)
    func stowedCassetteFitsBehindOpaqueB2AndMaintainsRigidScale(_ zone: MetricID) throws {
        let board = HistoryBoard(try PanelFixtures.screen().sample)
        let g = HistoryProcessBayGeometry(zone: zone, board: board)

        // Stowed 100 pt center core stays strictly inside the opaque B2 cluster [22...236] and behind top = -0.35.
        let halfCore = HistoryProcessBayGeometry.centerCoreWidth / 2
        #expect(g.stowedCenterX - halfCore >= 22 - 0.1)
        #expect(g.stowedCenterX + halfCore <= 236 + 0.1)
        #expect(HistoryProcessBayGeometry.stowedZ < -0.35)

        // Left wing folds strictly into -Z (negative yaw); right wing folds into -Z (positive yaw).
        #expect(HistoryProcessBayGeometry.leftWingFoldedYaw < 0)
        #expect(HistoryProcessBayGeometry.rightWingFoldedYaw > 0)

        // Every single part preserves exact 1:1 physical scale and full opacity in both stowed and open poses.
        for part in HistoryProcessBayLayer.allCases {
            for open in [false, true] {
                let pose = part.transform(in: g, open: open)
                #expect(pose.scale == .one, "\(zone) \(part) open=\(open) must keep 1:1 scale")
                #expect(pose.opacity == 1, "\(zone) \(part) open=\(open) must never fade opacity")
            }
        }
    }

    @Test func bayDriveSchedulesFourStageUnfoldReverseFoldAndNeverRestartsOnLiveTelemetry() throws {
        let drive = HistoryProcessBayDrive()
        let opened = try bayState(zone: .memory, phase: .open)
        let openScene = scene(opened)

        // Bounded fixed 26 layer IDs.
        let bayLayers = openScene.spatialLayers.filter { $0.id.hasPrefix(HistoryProcessBayLayer.prefix) }
        #expect(bayLayers.count == HistoryProcessBayLayer.allCases.count)

        let t0: Double = 100
        let unfold = drive.advance(openScene, at: t0)
        #expect(unfold.count == HistoryProcessBayLayer.allCases.count)
        let byID = Dictionary(uniqueKeysWithValues: unfold.map { ($0.id, $0) })

        // Verify strict causal 4-stage ordering: Stage 1 hatch -> Stage 2 drop/slide -> Stage 3 row cascade -> Stage 4 wings & shutters.
        let hatch = try #require(byID[HistoryProcessBayLayer.hatch.id])
        let drop = try #require(byID[HistoryProcessBayLayer.drop.id])
        let slide = try #require(byID[HistoryProcessBayLayer.slide.id])
        let row0 = try #require(byID[HistoryProcessBayLayer.row(0).id])
        let row4 = try #require(byID[HistoryProcessBayLayer.row(4).id])
        let wingL0 = try #require(byID[HistoryProcessBayLayer.rowLeft(0).id])
        let shutter0 = try #require(byID[HistoryProcessBayLayer.shutter(0).id])
        #expect(hatch.timeline.startTime < drop.timeline.startTime)
        #expect(drop.timeline.startTime < slide.timeline.startTime)
        #expect(slide.timeline.startTime < row0.timeline.startTime)
        #expect(row0.timeline.startTime < row4.timeline.startTime)
        #expect(row0.timeline.startTime < wingL0.timeline.startTime)
        #expect(wingL0.timeline.startTime < shutter0.timeline.startTime)
        #expect(unfold.allSatisfy { $0.from.scale == .one && $0.to.scale == .one && $0.from.opacity == 1 && $0.to.opacity == 1 })

        // A live telemetry refresh on the same open zone must NOT restart the Transformer sequence.
        #expect(drive.advance(openScene, at: t0 + 0.5).isEmpty)

        // Closing reverses exact order: shutters first -> wings -> rows -> slide -> drop -> hatch last.
        let closingScene = scene(try bayState(zone: .memory, phase: .closing))
        let fold = drive.advance(closingScene, at: t0 + 2.0)
        #expect(fold.count == HistoryProcessBayLayer.allCases.count)
        let fByID = Dictionary(uniqueKeysWithValues: fold.map { ($0.id, $0) })
        #expect(try #require(fByID[HistoryProcessBayLayer.shutter(4).id]).timeline.startTime
            < #require(fByID[HistoryProcessBayLayer.rowLeft(4).id]).timeline.startTime)
        #expect(try #require(fByID[HistoryProcessBayLayer.rowLeft(0).id]).timeline.startTime
            < #require(fByID[HistoryProcessBayLayer.row(0).id]).timeline.startTime)
        #expect(try #require(fByID[HistoryProcessBayLayer.row(0).id]).timeline.startTime
            < #require(fByID[HistoryProcessBayLayer.hatch.id]).timeline.startTime)
    }

    @Test func stillBoardEmitsZeroAnimatedBayLayersOrPrimitives() throws {
        for options in [DisplayOptions(reduceMotion: true), DisplayOptions(lowPower: true)] {
            let s = try bayState(zone: .cpu, options: options)
            let built = scene(s)
            #expect(!built.spatialLayers.contains { $0.id.hasPrefix(HistoryProcessBayLayer.prefix) })
            #expect(!built.primitives.contains { $0.motion.isAnimated })
        }
    }

    @Test func ssdCrossbarEngagesReadReedsIndependentlyWhenWriteExceedsRead() {
        let writeHeavy = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.82, writeLevel: 0.91)
        #expect(writeHeavy.read == 8 && writeHeavy.write == 9, "top read reeds must engage independently even when write > read")
        let readOnly = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.65, writeLevel: 0)
        #expect(readOnly.read == 7 && readOnly.write == 0)
        let writeOnly = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0, writeLevel: 0.55)
        #expect(writeOnly.read == 0 && writeOnly.write == 6)
        let idle = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.9, writeLevel: 0.9, active: false)
        #expect(idle.read == 0 && idle.write == 0)
    }

    @Test func lowPowerAndIncreaseContrastEmitZeroShadowsOrGlowAcrossAllSevenBays() throws {
        let zones: [(String, MetricID, MacFormFactor)] = MetricID.allCases.map { ($0.rawValue, $0, .macBookPro) }
            + [("pwr", .battery, .macMini)]
        let modes: [(String, DisplayOptions)] = [
            ("lowPower", .init(lowPower: true)),
            ("increaseContrast", .init(increaseContrast: true)),
            ("lowPower+IC", .init(increaseContrast: true, lowPower: true))
        ]
        let railY = HistoryPlinth.boardTop + HistoryPlinth.railTop
        for (modeName, options) in modes {
            for (label, zone, ff) in zones {
                let s = try bayState(zone: zone, formFactor: ff, options: options, language: .ko, width: 380)
                let built = scene(s)
                let bayPrims = built.primitives.filter { $0.frame.y >= railY - 2 }
                #expect(!bayPrims.isEmpty, "\(modeName) \(label) emitted no bay primitives")
                #expect(!bayPrims.contains { $0.kind == .shadow }, "\(modeName) \(label) emitted drop shadow")
                #expect(!bayPrims.contains { $0.glowRadius > 0 }, "\(modeName) \(label) emitted positive glowRadius")
            }
        }
    }

    // MARK: - 3. Rendering & Text Legibility Across All 6 B2 Zones

    @Test(arguments: MetricID.allCases, [L10n.Language.ko, .en])
    func everyZoneProcessBayRendersWithoutOverflowOrClipping(_ zone: MetricID, language: L10n.Language) throws {
        for formFactor in [MacFormFactor.macBookPro, .macMini] {
            let s = try bayState(zone: zone, formFactor: formFactor, language: language, width: 320)
            let built = scene(s)
            #expect(built.accessibilityNodes.contains { $0.identifier == "history.bay.close" })
            #expect(built.accessibilityNodes.contains { $0.identifier == "history.bay.row.0" })
            for run in built.textRuns {
                let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                #expect(measured <= run.frame.width + 0.6, "\(zone) \(language): '\(run.text)' \(measured) > \(run.frame.width)")
            }
        }
    }

    @Test func processBayCanvasRespectsPanelLanguageOutsideCallerLocale() throws {
        try L10n.withLocale("en") {
            let s = try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko, width: 360)
            let texts = Set(scene(s).textRuns.map(\.text))
            #expect(texts.contains("수납") && texts.contains("연동 중") && texts.contains("상위 5 프로세스"), "\(texts)")
            #expect(!texts.contains("STOW") && !texts.contains("COUPLED") && !texts.contains("TOP 5 PROCESSES"), "\(texts)")
        }
    }

    // MARK: - 4. Live PanelHost & DeckHost Integration (Resize, Escape, On-Demand Scanning)

    @Test func touchingB2TileGrowsWindowDownwardTriggersScanAndEscapeFoldsItBack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-bay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let suite = "cydeck.bay.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let sample = try #require(try PanelFixtures.screen(formFactor: .macBookPro).sample)
        actor Counter {
            var count = 0
            var zones: [ZoneProcessMetric?] = []
            func record(_ z: ZoneProcessMetric?) { count += 1; zones.append(z) }
        }
        let counter = Counter()
        let snapshot = sampleZoneProcesses()
        let lanes = AppModel.SamplingLanes(fast: { sample }, processes: { req in
            await counter.record(req.inspectedZone)
            var result = AppModel.ProcessScanResult()
            result.fresh = true
            result.zoneProcesses = snapshot
            return result
        })
        let model = AppModel(directory: directory, defaults: defaults, lanes: lanes, ticks: false)
        model.setPanelAppearance(.dem)
        try await waitUntil { model.screen.sample != nil }

        let screen = try #require(NSScreen.main)
        let window = BayTestPanel()
        let deck = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        defer { deck.hide(); window.orderOut(nil) }
        deck.open(statusItemFrame: CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY, width: 24, height: 24), screen: screen)
        try #require(deck.mode == .expanded)

        // Closed board: compact height, zero process scans!
        let closedFrame = window.frame
        #expect(closedFrame.height == HistoryBoard.panelHeight)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await counter.count == 0)

        // Touch GPU B2 tile -> unfolds downward from fixed top-left, triggers on-demand GPU scan!
        deck.panel.toggleHistoryZone(.gpu)
        let openFrame = window.frame
        #expect(openFrame.height == S.fit(CGSize(width: S.panelWidth, height: HistoryProcessBayGeometry.expandedPanelHeight), on: screen).height)
        #expect(openFrame.minX == closedFrame.minX && abs(openFrame.maxY - closedFrame.maxY) < 0.5)
        try await waitUntil { await counter.count >= 1 }
        #expect(await counter.zones.contains(.gpu))

        // Switch to SSD tile directly under Reduce Motion -> updates active zone & triggers SSD scan.
        deck.panel.toggleHistoryZone(.disk)
        #expect(deck.panel.activeHistoryZone == .disk)
        try await waitUntil { await counter.zones.contains(.disk) }

        // Escape folds the bay back BEFORE closing the panel, restoring exact compact height!
        deck.panel.handleEscape()
        #expect(deck.panel.activeHistoryZone == nil && deck.panel.isExposed)
        #expect(window.frame == closedFrame)
    }

    // MARK: - 5. Visual Snapshot Exporter (Gated by CYDECK_BAY_SNAPSHOTS)

    @Test func renderProcessBaySnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_BAY_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func render(_ state: SwiftalPanelState, time: Double? = nil, to name: String) throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let root = SwiftalMainPanelView(state: state, streams: streams)
            let vp = Size2D(width: Float(state.size.width), height: Float(state.size.height))
            var overrides: [String: Transform3D] = [:]
            if let time {
                let built = SwiftalEngine(root: root, viewport: vp, scale: 2, clearColor: .clear).buildSceneSync()
                let flights = HistoryProcessBayDrive().advance(built, at: 0)
                for f in flights { overrides[f.id] = f.transform(at: time) }
            }
            let image = try SwiftalSnapshot.render(
                root: root, viewport: vp, scale: 2, clearColor: Ink.ground.rgba,
                streams: [streams.cpu, streams.gpu], animationClock: time ?? 0.4,
                spatialTransforms: overrides
            ).image
            let rep = NSBitmapImageRep(cgImage: image)
            try #require(rep.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name))
        }

        // 1. Settled snapshots of all 6 B2 zones (plus desktop PWR & NET socket fallback).
        for zone in MetricID.allCases {
            try render(try bayState(zone: zone, formFactor: .macBookPro, language: .ko), to: "bay-\(zone.rawValue).png")
        }
        try render(try bayState(zone: .battery, formFactor: .macMini, language: .ko), to: "bay-pwr.png")
        try render(try bayState(zone: .network, formFactor: .macBookPro, language: .ko, socketsFallback: true), to: "bay-network-sockets.png")

        // 2. 4-stage Transformer unfolding sequence from MEM (left tile) and CPU (center tile)!
        for (tag, t) in [("s1-hatch", 0.16), ("s2-drop-slide", 0.36), ("s3-cascade-wings", 0.68), ("s4-open", 1.08)] {
            try render(try bayState(zone: .memory, formFactor: .macBookPro, language: .ko), time: t, to: "xf-mem-\(tag).png")
            try render(try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko), time: t, to: "xf-cpu-\(tag).png")
        }
    }
}
