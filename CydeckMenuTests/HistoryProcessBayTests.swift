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
        ], isPrimed: true, networkSocketFallback: socketsFallback)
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
            size: CGSize(width: width, height: HistoryBoard.panelHeight),
            pinnedPhase: 0,
            language: language
        )
        state.historyBay = HistoryBayState(zone: zone, phase: phase, generation: 1)
        return state
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildScene()
    }

    // MARK: - 1. Pure Telemetry Builder & Parsers

    @Test func zoneSamplerDecodesKernelNetworkPacketsAndGPUCreatorsCleanly() {
        // Synthetic XNU NSTAT_MSG_TYPE_SRC_UPDATE (10006) TCP packet (512 bytes)
        var tcp = [UInt8](repeating: 0, count: 512)
        tcp.withUnsafeMutableBytes { buf in
            buf.storeBytes(of: UInt64(1).littleEndian, toByteOffset: 0, as: UInt64.self)
            buf.storeBytes(of: UInt32(10006).littleEndian, toByteOffset: 8, as: UInt32.self)
            buf.storeBytes(of: UInt16(512).littleEndian, toByteOffset: 12, as: UInt16.self)
            buf.storeBytes(of: UInt64(42).littleEndian, toByteOffset: 16, as: UInt64.self)
            buf.storeBytes(of: UInt64(90_484_809).littleEndian, toByteOffset: 40, as: UInt64.self)
            buf.storeBytes(of: UInt64(36_960_649).littleEndian, toByteOffset: 56, as: UInt64.self)
            buf.storeBytes(of: UInt32(2).littleEndian, toByteOffset: 144, as: UInt32.self) // TCP_KERNEL
            buf.storeBytes(of: Int32(1234).littleEndian, toByteOffset: 268, as: Int32.self)
            buf.storeBytes(of: Int32(1234).littleEndian, toByteOffset: 272, as: Int32.self)
            for (i, b) in Array("cloudflared".utf8).enumerated() { buf[348 + i] = b }
        }
        let parsed = tcp.withUnsafeBytes { KernelNetworkStats.parseSourceUpdate($0) }
        #expect(parsed?.pid == 1234)
        #expect(parsed?.name == "cloudflared")
        #expect(parsed?.rxBytes == 90_484_809)
        #expect(parsed?.txBytes == 36_960_649)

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

    // MARK: - 2. Bottom Plate Geometry & Still-Mode Invariants

    @Test func b2DetailPlateDocksBelowTheUncoveredWatchBoard() async throws {
        let built = await scene(try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko, width: 360))
        let boardVP = try #require(built.viewports3D.first { $0.id == HistoryBoard.viewportID })
        #expect(abs(boardVP.frame.height - HistoryBoard.size.height) < 0.5, "board viewport must stay 248 pt tall")
        let plateVP = try #require(built.viewports3D.first { $0.id == "history.plate" })
        #expect(abs(plateVP.frame.y - HistoryTopProcessPlate.dockTop) < 0.5)
        #expect(abs(plateVP.frame.height - HistoryTopProcessPlate.size.height) < 0.5)
        // The cover lies on the first row, and the processes have the rows below it.
        #expect((0..<HistoryDetailBottomPlate.rowCount).map(HistoryDetailBottomPlate.rowRect) == HistoryTopProcessPlate.zones.dropFirst().map { HistoryTopProcessPlate.cellRect(for: $0) })
        let cover = HistoryPlateCover.frame, row = HistoryTopProcessPlate.rowRect(0), latch = HistoryPlateCover.latchFrame
        #expect(cover.x > row.x && cover.maxX < row.maxX && cover.y > row.y && cover.maxY < row.maxY)
        #expect(latch.x > cover.x && latch.maxX <= cover.maxX && latch.y >= cover.y && latch.maxY <= cover.maxY)
    }

    @Test func stillBoardEmitsZeroAnimatedBayLayersOrPrimitives() async throws {
        for options in [DisplayOptions(reduceMotion: true), DisplayOptions(lowPower: true)] {
            let s = try bayState(zone: .cpu, options: options)
            let built = await scene(s)
            #expect(!built.spatialLayers.contains { $0.id.hasPrefix(HistoryPlateDrive.turn) || $0.id.hasPrefix(HistoryPlateDrive.slide) })
            #expect(!built.primitives.contains { $0.motion.isAnimated })
        }
    }

    @Test func lowPowerAndIncreaseContrastEmitZeroShadowsOrGlowAcrossAllSevenBays() async throws {
        let zones: [(String, MetricID, MacFormFactor)] = MetricID.allCases.map { ($0.rawValue, $0, .macBookPro) }
            + [("pwr", .battery, .macMini)]
        let modes: [(String, DisplayOptions)] = [
            ("lowPower", .init(lowPower: true)),
            ("increaseContrast", .init(increaseContrast: true)),
            ("lowPower+IC", .init(increaseContrast: true, lowPower: true))
        ]
        for (modeName, options) in modes {
            for (label, zone, ff) in zones {
                let s = try bayState(zone: zone, formFactor: ff, options: options, language: .ko, width: 380)
                let view = HistoryZoneDetailPlateView(
                    zone: zone,
                    rows: s.plateRows,
                    snapshot: s.data.screen.zoneProcesses,
                    figures: s.figures,
                    assembly: nil,
                    options: s.theme.options,
                    focusedID: s.focusedID,
                    language: s.language,
                    onClose: {}
                )
                let built = await SwiftalEngine(root: view, viewport: HistoryTopProcessPlate.size, scale: 2, clearColor: .clear).buildScene()
                #expect(!built.primitives.isEmpty, "\(modeName) \(label) emitted no plate primitives")
                #expect(!built.primitives.contains { $0.kind == .shadow }, "\(modeName) \(label) emitted drop shadow")
                #expect(!built.primitives.contains { $0.glowRadius > 0 }, "\(modeName) \(label) emitted positive glowRadius")
            }
        }
    }

    // MARK: - 3. Rendering & Text Legibility Across All 6 B2 Zones

    @Test(arguments: MetricID.allCases, [L10n.Language.ko, .en])
    func everyZoneProcessBayRendersWithoutOverflowOrClipping(_ zone: MetricID, language: L10n.Language) async throws {
        for formFactor in [MacFormFactor.macBookPro, .macMini] {
            let s = try bayState(zone: zone, formFactor: formFactor, language: language, width: 320)
            let built = await scene(s)
            #expect(built.accessibilityNodes.contains { $0.identifier == "history.bay.bottom.stow" })
            #expect(built.accessibilityNodes.contains { $0.identifier == "history.bay.bottom.row.0" })
            for run in built.textRuns where run.frame.y >= HistoryTopProcessPlate.dockTop - 1 {
                // Single-character split-flap cells and drum wheels fit their apertures; header & label words stay whole.
                let isCellGlyph = run.text.count == 1
                #expect(run.isWhole || isCellGlyph, "\(zone) \(language): '\(run.text)' at \(run.font.size) in \(run.frame.width) × \(run.frame.height)")
            }
        }
    }

    @Test func processBayCanvasRespectsPanelLanguageOutsideCallerLocale() async throws {
        try await L10n.withLocale("en") {
            let s = try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko, width: 360)
            let texts = Set(await scene(s).textRuns.map(\.text))
            let koTitle = L10n.withLocale("ko") { L10n.text("bay.topProcesses") }
            let enTitle = L10n.withLocale("en") { L10n.text("bay.topProcesses") }
            #expect(texts.contains(koTitle), "expected Korean bottom detail title '\(koTitle)' in \(texts)")
            #expect(!texts.contains(enTitle), "unexpected English bottom detail title '\(enTitle)' in \(texts)")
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

        // Closed DEM board: includes the 6-zone Top-Load Index Plate (`348 pt`) and immediately runs native all-zone sampling.
        let closedFrame = window.frame
        #expect(closedFrame.height == HistoryBoard.panelHeight)
        try await waitUntil { await counter.count >= 1 }

        // Touch GPU B2 tile -> unfolds in-place at the exact same panel height, triggers GPU scan!
        deck.panel.toggleHistoryZone(.gpu)
        let openFrame = window.frame
        #expect(openFrame.height == S.fit(CGSize(width: S.panelWidth, height: HistoryBoard.panelHeight), on: screen).height)
        #expect(openFrame.minX == closedFrame.minX && abs(openFrame.maxY - closedFrame.maxY) < 0.5)
        try await waitUntil { await counter.zones.contains(.gpu) }

        // Switch to SSD tile directly under Reduce Motion -> updates active zone & triggers SSD scan.
        deck.panel.toggleHistoryZone(.disk)
        #expect(deck.panel.activeHistoryZone == .disk)
        try await waitUntil { await counter.zones.contains(.disk) }

        // Escape folds the bay back BEFORE closing the panel, restoring exact compact height!
        deck.panel.handleEscape()
        #expect(deck.panel.activeHistoryZone == nil && deck.panel.isExposed)
        #expect(window.frame == closedFrame)
    }

    @Test(arguments: [CGFloat(320), CGFloat(380)], [L10n.Language.ko, .en])
    func demMainPanelDisplaysTopProcessForAllSixZonesWithoutClippingOrGlow(width: CGFloat, language: L10n.Language) async throws {
        for formFactor in [MacFormFactor.macBookPro, .macMini] {
            var screen = try PanelFixtures.screen(formFactor: formFactor)
            screen.panelAppearance = .dem
            if formFactor == .macMini { screen.sample?.battery = nil }
            screen.zoneProcesses = sampleZoneProcesses()
            let options = DisplayOptions(increaseContrast: true, lowPower: true)
            let state = SwiftalPanelState(
                data: PanelData(screen),
                theme: Theme(options: options),
                size: CGSize(width: width, height: HistoryBoard.panelHeight),
                pinnedPhase: 0,
                language: language
            )
            let built = await scene(state)
            let platePrims = built.primitives.filter { $0.frame.y >= HistoryTopProcessPlate.dockTop - 3 }
            #expect(!platePrims.isEmpty, "top-process manifest plate must render beneath the 6 o'clock PTO boss")
            #expect(!platePrims.contains { $0.kind == .shadow || $0.glowRadius > 0 }, "DEM manifest plate must emit zero shadow or glow")
            let plateRuns = built.textRuns.filter { $0.frame.y >= HistoryTopProcessPlate.dockTop - 3 }
            #expect(!plateRuns.isEmpty)
            #expect(plateRuns.allSatisfy { $0.font.design == .serif || $0.font.monospaced },
                    "DEM manifest plate must use only horological serif or odometer monospace, never digital sans-serif")

            let expectedLeaders: [MetricID: String] = [
                .cpu: "swift-frontend", .gpu: "CydeckMenu", .memory: "Google Chrome",
                .disk: "swift-frontend", .network: "Google Chrome", .battery: "swift-frontend"
            ]
            for zone in HistoryTopProcessPlate.zones {
                let id = HistoryTopProcessPlate.accessibilityID(for: zone)
                let node = try #require(built.accessibilityNodes.first { $0.identifier == id }, "missing \(id)")
                #expect(node.frame.y >= HistoryTopProcessPlate.dockTop - 0.5)
                #expect(node.frame.maxY <= Float(HistoryBoard.panelHeight) + 0.5)
                let leader = try #require(expectedLeaders[zone])
                #expect(node.label?.contains(leader) == true, "\(zone) spoken label '\(node.label ?? "")' missing \(leader)")
            }
        }
    }

    @Test func b2AndPlinthDetailScreensTransformBottomPanelWithoutCoveringWatchBoard() async throws {
        // 1. Every B2 zone detail transforms the bottom 143 pt slot into `HistoryZoneDetailPlateView` with zero lowPower shadows/glow.
        for zone in MetricID.allCases {
            var state = try bayState(zone: zone, formFactor: .macBookPro, language: .en)
            state.theme = Theme(options: DisplayOptions(lowPower: true))
            let vp = Size2D(width: Float(state.size.width), height: Float(state.size.height))
            let built = await SwiftalEngine(
                root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                viewport: vp, scale: 2, clearColor: .clear
            ).buildScene()
            let bottomPrims = built.primitives.filter { $0.frame.y >= HistoryTopProcessPlate.dockTop - 3 }
            #expect(!bottomPrims.isEmpty, "\(zone): bottom detail plate must render in y >= 265")
            #expect(!bottomPrims.contains { $0.kind == .shadow || $0.glowRadius > 0 }, "\(zone): zero shadow/glow in lowPower")
            let stow = try #require(built.accessibilityNodes.first { $0.identifier == "history.bay.bottom.stow" })
            #expect(stow.frame.y >= HistoryTopProcessPlate.dockTop && stow.frame.maxY <= Float(HistoryBoard.panelHeight))
            for i in 0..<HistoryDetailBottomPlate.rowCount {
                let row = try #require(built.accessibilityNodes.first { $0.identifier == "history.bay.bottom.row.\(i)" })
                #expect(row.frame.y >= HistoryTopProcessPlate.dockTop && row.frame.maxY <= Float(HistoryBoard.panelHeight))
            }
        }

        // 2. Every PROC / AGENT / ALERT plinth docks `HistoryPlinthView` strictly in the bottom slot (`y = 265 pt`) without covering the watch board.
        var screen = try PanelFixtures.processScreen()
        screen.panelAppearance = .dem
        screen.zoneProcesses = sampleZoneProcesses()
        let data = PanelData(screen)
        let procState = SwiftalProcessPanelState()
        for plinthScreen in HistoryPlinthScreen.allCases {
            let h = HistoryPlinth.panelHeight(screen: plinthScreen, process: procState, data: data)
            var state = SwiftalPanelState(
                data: data,
                theme: Theme(options: DisplayOptions(lowPower: true)),
                size: CGSize(width: 360, height: h),
                pinnedPhase: 0,
                language: .en
            )
            state.historyPlinth = HistoryPlinthState(screen: plinthScreen, phase: .open)
            let vp = Size2D(width: 360, height: Float(h))
            let built = await SwiftalEngine(
                root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                viewport: vp, scale: 2, clearColor: .clear
            ).buildScene()
            let plinthVP = try #require(built.viewports3D.first { $0.id == "history.plinth" })
            #expect(abs(plinthVP.frame.y - HistoryTopProcessPlate.dockTop) < 0.5, "\(plinthScreen): plinth must dock at y=\(HistoryTopProcessPlate.dockTop)")
            let stow = try #require(built.accessibilityNodes.first { $0.identifier == "history.plinth.close" })
            #expect(stow.frame.y >= HistoryTopProcessPlate.dockTop && stow.frame.maxY <= Float(h))
            let bottomPrims = built.primitives.filter { $0.frame.y >= HistoryTopProcessPlate.dockTop - 3 }
            #expect(!bottomPrims.isEmpty)
            #expect(!bottomPrims.contains { $0.kind == .shadow || $0.glowRadius > 0 }, "\(plinthScreen): zero shadow/glow in lowPower")
        }
    }

    // MARK: - 5. Visual Snapshot Exporter (Gated by CYDECK_BAY_SNAPSHOTS)

    @Test func renderProcessBaySnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_BAY_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func render(_ state: SwiftalPanelState, time: Double? = nil, to name: String) async throws {
            let streams = SwiftalPanelChartStreams(state.data.screen)
            let vp = Size2D(width: Float(state.size.width), height: Float(state.size.height))
            var overrides: [String: Transform3D] = [:], shown = state
            if let time {
                // The plate showed the index before, and every tag, flap and drum turns from its figure there.
                let drive = HistoryPlateDrive()
                for (bay, now) in [(nil, -10.0), (state.historyBay, 0)] {
                    shown.historyBay = bay
                    shown.figures.update(HistoryFigures.current(shown.readings, shown.data.screen.sample, plate: shown.plateRows))
                    let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: shown, streams: streams), viewport: vp, scale: 2, clearColor: .clear).buildScene()
                    let flights = drive.advance(scene, at: now)
                    if now == 0 {
                        #expect(flights.contains { $0.id.hasPrefix(HistoryPlateDrive.turn) && $0.timeline.duration > 0 })
                        for flight in flights { overrides[flight.id] = flight.transform(at: time) }
                    }
                }
            }
            let root = SwiftalMainPanelView(state: shown, streams: streams)
            let image = try await SwiftalSnapshot.render(
                root: root, viewport: vp, scale: 2, clearColor: Ink.ground.rgba,
                streams: [streams.cpu, streams.gpu], animationClock: time ?? 0.4,
                spatialTransforms: overrides
            ).image
            let rep = NSBitmapImageRep(cgImage: image)
            try #require(rep.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name))
        }

        // 0. Closed DEM main panel with 6-zone mechanical Top-Load Index Plate.
        var closedScreen = try PanelFixtures.screen(formFactor: .macBookPro)
        closedScreen.panelAppearance = .dem
        closedScreen.zoneProcesses = sampleZoneProcesses()
        let closedState = SwiftalPanelState(
            data: PanelData(closedScreen),
            size: CGSize(width: 360, height: HistoryBoard.panelHeight),
            pinnedPhase: 0,
            language: .ko
        )
        try await render(closedState, to: "dem-main-top-plate.png")

        // 0b. Plinth detail screens (`PROC`, `AGENT`, `ALERT`) with companion bottom mechanical plates.
        var plinthScreen = try PanelFixtures.processScreen()
        plinthScreen.panelAppearance = .dem
        plinthScreen.zoneProcesses = sampleZoneProcesses()
        plinthScreen.loadAlertRules = [
            LoadAlertRule(metric: .cpu, threshold: 85, enabled: true, updatedBy: "claude-code"),
            LoadAlertRule(metric: .gpu, threshold: 80, enabled: true, updatedBy: "Settings"),
            LoadAlertRule(metric: .memory, threshold: 4096, enabled: true, updatedBy: "codex"),
        ]
        plinthScreen.recentLoadAlertEvents = [
            LoadAlertEvent(id: "snap-1", metric: .gpu, threshold: 80, value: 92.4, pid: 412, name: "MetalCompiler"),
        ]
        let plinthData = PanelData(plinthScreen)
        let plinthProcess = SwiftalProcessPanelState()
        for screen in HistoryPlinthScreen.allCases {
            let h = HistoryPlinth.panelHeight(screen: screen, process: plinthProcess, data: plinthData)
            var ps = SwiftalPanelState(
                data: plinthData,
                size: CGSize(width: 360, height: h),
                pinnedPhase: 0,
                language: .ko
            )
            ps.historyPlinth = HistoryPlinthState(screen: screen, phase: .open)
            try await render(ps, to: "plinth-\(screen.rawValue).png")
        }
        // Two-fan ALERT verification snapshot (proves outboard alertHornSeamX clears B1 E-core barrel).
        var twoFanAlert = try PanelFixtures.processScreen()
        twoFanAlert.panelAppearance = .dem
        twoFanAlert.sample?.sensors?.fans = [
            .init(rpm: 1545, minRPM: 1000, maxRPM: 5000),
            .init(rpm: 1610, minRPM: 1000, maxRPM: 5000)
        ]
        let twoFanData = PanelData(twoFanAlert)
        let twoFanH = HistoryPlinth.panelHeight(screen: .alerts, process: plinthProcess, data: twoFanData)
        var twoFanState = SwiftalPanelState(data: twoFanData, size: CGSize(width: 360, height: twoFanH), pinnedPhase: 0, language: .ko)
        twoFanState.historyPlinth = HistoryPlinthState(screen: .alerts, phase: .open)
        try await render(twoFanState, to: "plinth-alerts-2fan.png")

        // 1. Settled snapshots of all 6 B2 zones (plus desktop PWR & NET socket fallback).
        for zone in MetricID.allCases {
            try await render(try bayState(zone: zone, formFactor: .macBookPro, language: .ko), to: "bay-\(zone.rawValue).png")
        }
        try await render(try bayState(zone: .battery, formFactor: .macMini, language: .ko), to: "bay-pwr.png")
        try await render(try bayState(zone: .network, formFactor: .macBookPro, language: .ko, socketsFallback: true), to: "bay-network-sockets.png")

        // 2. The plate turns from the index to MEM (left tile) and CPU (center tile).
        for time in [0.1, 0.2, 0.3, 0.6] {
            for zone in [MetricID.memory, .cpu] {
                try await render(try bayState(zone: zone, formFactor: .macBookPro, language: .ko), time: time, to: "turn-\(zone.rawValue)-\(Int(time * 1000)).png")
            }
        }
    }
}
