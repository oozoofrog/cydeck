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
            size: CGSize(width: width, height: HistoryProcessBayGeometry.expandedPanelHeight),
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

    // MARK: - 2. Transformer Rigid-Body Invariants (`scale == 1`, `opacity == 1`, Stowed Occlusion)

    @Test(arguments: MetricID.allCases)
    func stowedCassetteFitsBehindOpaqueB2AndMaintainsRigidScale(_ zone: MetricID) throws {
        let board = HistoryBoard(try PanelFixtures.screen().sample)
        let g = HistoryProcessBayGeometry(zone: zone, board: board)

        // Selected tile morphs straight out of its resting center (`stowedCenterX == tileRect.midX`).
        #expect(abs(g.stowedCenterX - g.tileRect.midX) < 0.01)
        #expect(HistoryProcessBayGeometry.stowedZ < -0.35)

        // Left wing folds strictly into -Z (negative yaw); right wing folds into -Z (positive yaw).
        #expect(HistoryProcessBayGeometry.leftWingFoldedYaw < 0)
        #expect(HistoryProcessBayGeometry.rightWingFoldedYaw > 0)

        // Every single part preserves exact 1:1 physical scale and full opacity in both stowed and open poses;
        // open poses stay axially aligned (`rotationEuler == .zero`), while stowed sub-assemblies fold cleanly
        // behind the Reverso gimbal backplate (`chassis` at `-π`, internal parts edge-on at `-89.4°`).
        for part in HistoryProcessBayLayer.allCases {
            for open in [false, true] {
                let pose = part.transform(in: g, open: open)
                #expect(pose.scale == .one, "\(zone) \(part) open=\(open) must keep 1:1 scale")
                #expect(pose.opacity == 1, "\(zone) \(part) open=\(open) must never fade opacity")
                if open {
                    #expect(pose.rotationEuler == .zero, "\(zone) \(part) open must stay axially aligned")
                }
            }
        }
    }

    @Test func bayDriveSchedulesBottomPlateTransformReverseFoldAndNeverRestartsOnLiveTelemetry() async throws {
        let drive = HistoryProcessBayDrive()
        let opened = try bayState(zone: .memory, phase: .open)
        let openScene = await scene(opened)

        // Bounded fixed 6 mechanical louver row layer IDs (`history.bottom.row.0..5`) matching `HistoryTopProcessPlate`.
        let bottomLayers = openScene.spatialLayers.filter { $0.id.hasPrefix(HistoryDetailBottomPlate.rowLayerPrefix) }
        #expect(bottomLayers.count == HistoryDetailBottomPlate.slotCount)

        let t0: Double = 100
        let unfold = drive.advance(openScene, at: t0)
        #expect(unfold.count == HistoryDetailBottomPlate.slotCount)
        let byID = Dictionary(uniqueKeysWithValues: unfold.map { ($0.id, $0) })

        // Top-to-bottom mechanical cascade on open (`row.0 < row.1 < ... < row.5`), rigid-body `scale == .one`, `opacity == 1`.
        for slot in 0..<(HistoryDetailBottomPlate.slotCount - 1) {
            let cur = try #require(byID[HistoryDetailBottomPlate.rowLayerID(slot)])
            let next = try #require(byID[HistoryDetailBottomPlate.rowLayerID(slot + 1)])
            #expect(cur.timeline.startTime < next.timeline.startTime)
        }
        #expect(unfold.allSatisfy { $0.from.scale == .one && $0.to.scale == .one && $0.from.opacity == 1 && $0.to.opacity == 1 })

        // A live telemetry refresh on the same open zone must NOT restart the transform sequence.
        #expect(drive.advance(openScene, at: t0 + 0.5).isEmpty)

        // Closing reverses bottom-to-top (`row.5 < row.4 < ... < row.0`).
        let closingScene = await scene(try bayState(zone: .memory, phase: .closing))
        let fold = drive.advance(closingScene, at: t0 + 2.0)
        #expect(fold.count == HistoryDetailBottomPlate.slotCount)
        let fByID = Dictionary(uniqueKeysWithValues: fold.map { ($0.id, $0) })
        for slot in 0..<(HistoryDetailBottomPlate.slotCount - 1) {
            let upper = try #require(fByID[HistoryDetailBottomPlate.rowLayerID(slot)])
            let lower = try #require(fByID[HistoryDetailBottomPlate.rowLayerID(slot + 1)])
            #expect(lower.timeline.startTime < upper.timeline.startTime)
        }
    }

    /// A new sample carries the gauges of a row and leaves the unfold flights alone.
    @Test(arguments: [(MetricID.cpu, ["fill", "carriage"]), (.gpu, ["slit", "top", "bottom"]), (.network, ["capsule.0", "capsule.1"]), (.battery, ["column", "column.float"])])
    func aNewShareGlidesTheRowGauges(_ zone: MetricID, _ parts: [String]) async throws {
        func directBay(_ fraction: Double) async throws -> RenderScene {
            var state = try bayState(zone: zone)
            var screen = state.data.screen
            let others = ZoneProcessRow(pid: 2, name: "b", fraction: 0.9, primaryValue: 9)
            screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [zone.zoneProcessMetric: [
                others, ZoneProcessRow(pid: 1, name: "a", fraction: fraction, secondaryFraction: fraction, primaryValue: 1)]], isPrimed: true)
            state.data = PanelData(screen)
            let view = HistoryProcessBayView(
                bay: try #require(state.historyBay),
                board: HistoryBoard(screen.sample),
                readings: state.readings,
                snapshot: screen.zoneProcesses,
                pressure: nil,
                options: state.theme.options,
                focusedID: nil,
                language: state.language,
                onClose: {}
            )
            return await SwiftalEngine(root: view, viewport: HistoryProcessBayGeometry.expandedStageSize, scale: 2, clearColor: .clear).buildScene()
        }
        let bay = HistoryProcessBayDrive(), glides = HistoryGlideDrive(), low = try await directBay(0.3), high = try await directBay(0.8)
        #expect(!bay.advance(low, at: 0).isEmpty)
        #expect(glides.advance(low, at: 0).allSatisfy { $0.timeline.duration == 0 })
        #expect(bay.advance(high, at: 0.2).isEmpty)
        let flights = glides.advance(high, at: 0.2).filter { $0.id.contains("Row") }
        #expect(Set(flights.map(\.id)) == Set(parts.map { HistoryGlideDrive.prefix + "\(zone.rawValue)Row1." + $0 }))
        #expect(flights.allSatisfy { $0.from != $0.to && $0.timeline.curve == .easeInOut })
        #expect(flights.allSatisfy { $0.timeline.duration == (zone == .battery ? HistoryGlideDrive.heavyDuration : HistoryGlideDrive.duration) })
        #expect(!HistoryCaliberMachines.gauges(1, zone: zone, rows: [], socketsFallback: false, still: false, contrast: false).contains { _ in true })
    }

    /// The gauges of the rows are squeezed too. A small share is a short bar and no wide smear.
    @Test(arguments: [MetricID.cpu, .gpu, .battery]) func aSqueezedRowGaugeChangesNoPixelOutsideItself(_ zone: MetricID) async throws {
        var state = try bayState(zone: zone), screen = state.data.screen
        let rows = [0.9, 0.15, 0.05, 0.01, 0].enumerated().map { ZoneProcessRow(pid: Int32($0 + 1), name: "a", fraction: $1, primaryValue: $1) }
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [zone.zoneProcessMetric: rows], isPrimed: true)
        state.data = PanelData(screen)
        let view = HistoryProcessBayView(
            bay: try #require(state.historyBay),
            board: HistoryBoard(screen.sample),
            readings: state.readings,
            snapshot: screen.zoneProcesses,
            pressure: nil,
            options: state.theme.options,
            focusedID: nil,
            language: state.language,
            onClose: {}
        )
        let directScene = await SwiftalEngine(root: view, viewport: HistoryProcessBayGeometry.expandedStageSize, scale: 2, clearColor: .clear).buildScene()
        let reaches = try await directScene.reachOfSqueezedLayers().filter { $0.key.contains("Row") }
        #expect(reaches.count == rows.count)
        for (id, reach) in reaches.sorted(by: { $0.key < $1.key }) { #expect(reach <= 0.75, "\(id) runs \(reach) pt out") }
    }

    /// A squeezed bar has the colors of a bar that is drawn in its place.
    @Test(arguments: [(MetricID.gpu, Float(0.25)), (.battery, 0.3)]) func aSqueezedRowGaugeKeepsItsColors(_ zone: MetricID, _ down: Float) async throws {
        let size = HistoryBoard.size
        func picture(_ root: some SwiftalView) async throws -> ShownBoard.Picture {
            try ShownBoard.Picture(await SwiftalSnapshot.render(root: root, viewport: .init(width: size.width, height: size.height), clearColor: .black, streams: [], animationClock: 1).image)
        }
        for fraction in [0.1, 0.3, 0.45, 0.6, 0.68, 0.8, 0.88, 0.94, 1] {
            let row = ZoneProcessRow(pid: 1, name: "a", fraction: fraction, primaryValue: 1), color = HistoryPhysicalLoad.temperColor(heat: max(0.3, fraction))
            let part = try #require(HistoryCaliberMachines.gauges(0, zone: zone, rows: [row], socketsFallback: false, still: false, contrast: false).first)
            var out = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            part.draw(&out)
            let shape = try #require(out.primitives.first), stretch = part.transform.scale.y, foot = part.transform.anchor.y * size.height
            let across = shape.frame.intersected(with: shape.clipRect)
            let bar = Rect2D(x: across.x, y: foot + (shape.frame.y - foot) * stretch, width: across.width, height: shape.frame.height * stretch)
            let squeezed = try await picture(HistoryPartLayers(parts: [part], still: false))
            let plain = try await picture(Canvas(size: size) { f, out in
                out.translated(by: f.origin) { $0.roundedRect(bar, fill: color, cornerRadius: 0, gradient: HistoryFoundry.lit(color, 0.35, down)) }
            })
            let inside = bar.expanded(-1), scale = Float(plain.width) / size.width
            let most = squeezed.largestDifference(to: plain) { inside.contains(Point2D(x: (Float($0) + 0.5) / scale, y: (Float($1) + 0.5) / scale)) }
            #expect(most.value <= 1, "\(fraction): \(most)")
        }
    }

    @Test func b2DetailPlateDocksBelowUncoveredWatchBoardWithSixMatchingRowSlots() async throws {
        let s = try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko, width: 360)
        let built = await scene(s)
        let boardVP = try #require(built.viewports3D.first { $0.id == HistoryBoard.viewportID })
        #expect(abs(boardVP.frame.height - HistoryBoard.size.height) < 0.5, "board viewport must stay 248 pt tall")
        let bottomVP = try #require(built.viewports3D.first { $0.id == HistoryDetailBottomPlate.viewportID })
        #expect(abs(bottomVP.frame.y - HistoryDetailBottomPlate.dockTop) < 0.5)
        #expect(abs(bottomVP.frame.height - HistoryDetailBottomPlate.height) < 0.5)
        let rowLayers = built.spatialLayers.filter { $0.id.hasPrefix(HistoryDetailBottomPlate.rowLayerPrefix) }
        #expect(rowLayers.count == HistoryDetailBottomPlate.slotCount)
        #expect(rowLayers.allSatisfy { $0.viewportID == HistoryDetailBottomPlate.viewportID })
        // Exact 6-row grid parity with `HistoryTopProcessPlate` (`slot 0..5`).
        for (i, zone) in HistoryTopProcessPlate.zones.enumerated() {
            #expect(HistoryDetailBottomPlate.slotRect(i) == HistoryTopProcessPlate.cellRect(for: zone))
        }
    }

    @Test func stillBoardEmitsZeroAnimatedBayLayersOrPrimitives() async throws {
        for options in [DisplayOptions(reduceMotion: true), DisplayOptions(lowPower: true)] {
            let s = try bayState(zone: .cpu, options: options)
            let built = await scene(s)
            #expect(!built.spatialLayers.contains { $0.id.hasPrefix(HistoryDetailBottomPlate.rowLayerPrefix) })
            #expect(!built.spatialLayers.contains { $0.id.hasPrefix(HistoryProcessBayLayer.prefix) })
            #expect(!built.primitives.contains { $0.motion.isAnimated })
        }
    }

    @Test func ssdCrossbarEngagesReadReedsIndependentlyWhenWriteExceedsRead() {
        let writeHeavy = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.82, writeLevel: 0.91)
        #expect(writeHeavy.read == 8 && writeHeavy.write == 9, "top read reeds must engage independently even when write > read")
        let readHeavy = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.91, writeLevel: 0.82)
        #expect(readHeavy.read == 9 && readHeavy.write == 8)
        let readOnly = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.65, writeLevel: 0)
        #expect(readOnly.read == 7 && readOnly.write == 0)
        let writeOnly = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0, writeLevel: 0.55)
        #expect(writeOnly.read == 0 && writeOnly.write == 6)
        let zeroes = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0, writeLevel: 0)
        #expect(zeroes.read == 0 && zeroes.write == 0)
        let ones = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 1, writeLevel: 1)
        #expect(ones.read == 10 && ones.write == 10)
        let nonFinite = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: .nan, writeLevel: 1.25)
        #expect(nonFinite.read == 0 && nonFinite.write == 10)
        let infinities = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: .infinity, writeLevel: -.infinity)
        #expect(infinities.read == 0 && infinities.write == 0)
        let idle = HistoryProcessBayMechanisms.ssdEngagedReeds(readLevel: 0.9, writeLevel: 0.9, active: false)
        #expect(idle.read == 0 && idle.write == 0)
    }

    @Test(arguments: [1, 3, 5])
    func netSocketFallbackRendersFivePlugboardsAndZeroPneumaticInstruments(rowCount: Int) async throws {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let socketRows = (0..<rowCount).map { i in
            ZoneProcessRow(pid: Int32(4600 + i), name: "daemon\(i)", fraction: max(0.15, 1.0 - Double(i) * 0.2),
                           primaryValue: Double(100 - i * 15), isSocketFallback: true)
        }
        screen.zoneProcesses = ZoneProcessSnapshot(observedAt: Date(), rows: [.network: socketRows], isPrimed: true, networkSocketFallback: true)
        var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: .init()),
                                      size: CGSize(width: 360, height: HistoryProcessBayGeometry.expandedPanelHeight),
                                      pinnedPhase: 0, language: .ko)
        state.historyBay = HistoryBayState(zone: .network, phase: .open, generation: 1)
        let bayView = HistoryProcessBayView(
            bay: try #require(state.historyBay), board: HistoryBoard(screen.sample), readings: state.readings,
            snapshot: screen.zoneProcesses, pressure: nil, options: state.theme.options,
            focusedID: nil, language: .ko, onClose: {}
        )
        let built = await SwiftalEngine(root: bayView, viewport: HistoryProcessBayGeometry.expandedStageSize, scale: 2, clearColor: .clear).buildScene()
        // Zero pneumatic arrows (`↓` / `↑`) anywhere in the full-caliber NET machine.
        let bayArrows = built.textRuns.filter { $0.text == "↓" || $0.text == "↑" }
        #expect(bayArrows.isEmpty, "P2-M1: socket fallback must not emit pneumatic direction arrows for nil rows (rowCount=\(rowCount))")
        // All 5 rows render 10-jack plugboards (`50` dark outer jack circles with diameter 6.2).
        let jackBezels = built.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 6.2) < 0.15
        }
        #expect(jackBezels.count == 50, "P2-M1: expected 50 socket jack bezels across all 5 rows, got \(jackBezels.count)")
        // Placeholder (nil) rows must emit zero lit jack cores (`diameter 2.6`, steamBright).
        let tankY = HistoryCaliberMachines.frame.y + 37.0 + 4.0
        let slotH = (HistoryCaliberMachines.frame.height - 49.0 - 8.0) / 5.0
        for idx in rowCount..<HistoryProcessBayGeometry.rowCount {
            let rowY0 = tankY + Float(idx) * slotH
            let rowY1 = rowY0 + slotH
            let litInPlaceholder = built.primitives.filter {
                $0.kind == .circle && abs($0.frame.width - 2.6) < 0.15 && $0.fill == HistoryFoundry.steamBright
                    && $0.frame.midY >= rowY0 && $0.frame.midY <= rowY1
            }
            #expect(litInPlaceholder.isEmpty, "P2-M1: placeholder row \(idx) emitted lit jacks")
        }
    }

    @Test func netEmptyPrimedSocketFallbackAndUnprimedTrafficUseDistinctInstruments() async throws {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem

        func bayOnlyScene(_ snap: ZoneProcessSnapshot) async throws -> RenderScene {
            var s = screen
            s.zoneProcesses = snap
            let data = PanelData(s)
            let state = SwiftalPanelState(data: data, theme: Theme(options: .init()),
                                          size: CGSize(width: 360, height: HistoryProcessBayGeometry.expandedPanelHeight),
                                          pinnedPhase: 0, language: .ko)
            let view = HistoryProcessBayView(
                bay: HistoryBayState(zone: .network, phase: .open, generation: 1),
                board: HistoryBoard(s.sample), readings: state.readings, snapshot: snap, pressure: nil,
                options: state.theme.options, focusedID: nil, language: .ko, onClose: {}
            )
            return await SwiftalEngine(root: view, viewport: HistoryProcessBayGeometry.expandedStageSize, scale: 2, clearColor: .clear).buildScene()
        }

        // 1. Primed-empty socket fallback (`rows: []`, `networkSocketFallback: true`) -> 50 unlit jack bezels, 0 lit jacks, 0 arrows.
        let fbScene = try await bayOnlyScene(ZoneProcessSnapshot(observedAt: Date(), rows: [.network: []], isPrimed: true, networkSocketFallback: true))
        let fbArrows = fbScene.textRuns.filter { $0.text == "↓" || $0.text == "↑" }
        let fbBezels = fbScene.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 6.2) < 0.15
        }
        let fbLit = fbScene.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 2.6) < 0.15 && $0.fill == HistoryFoundry.steamBright
        }
        #expect(fbArrows.isEmpty && fbBezels.count == 50 && fbLit.isEmpty,
                "P2-M1: 0-hit primed socket fallback must render 50 unlit jack bezels and 0 arrows (arrows=\(fbArrows.count), bezels=\(fbBezels.count), lit=\(fbLit.count))")

        // 2. Unprimed/non-fallback empty (`rows: []`, `networkSocketFallback: false`) -> pneumatic tubes (0 jack bezels, 10 arrows).
        let trScene = try await bayOnlyScene(ZoneProcessSnapshot(observedAt: Date(), rows: [.network: []], isPrimed: false, networkSocketFallback: false))
        let trArrows = trScene.textRuns.filter { $0.text == "↓" || $0.text == "↑" }
        let trBezels = trScene.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 6.2) < 0.15
        }
        #expect(trBezels.isEmpty && trArrows.count == 10,
                "non-fallback empty NET must stay on pneumatic path (bezels=\(trBezels.count), arrows=\(trArrows.count))")
    }

    @Test func positiveSocketCountLightsAtLeastOneJackWhileNilRowLightsZero() {
        let rect = Rect2D(x: 0, y: 0, width: 100, height: 31)
        // Populated row with 1 / 200 sockets (`fraction = 0.005`) must light >= 1 jack core (`diameter 2.6`).
        var populated = PrimitiveEmitter(bounds: rect)
        HistoryProcessBayMechanisms.drawRowCenter(&populated, rect: rect, zone: .network, rank: 0,
                                                  row: ZoneProcessRow(pid: 99, name: "tiny", fraction: 0.005, primaryValue: 1, isSocketFallback: true),
                                                  hasBattery: true, memoryPressure: nil, still: false, contrast: false,
                                                  lowPower: false, socketsFallback: true)
        let litPopulated = populated.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 2.6) < 0.15 && $0.fill == HistoryFoundry.steamBright
        }
        #expect(litPopulated.count == 1, "positive 1/200 socket count must light at least 1 jack, got \(litPopulated.count)")

        // Nil placeholder row in socket fallback mode must light 0 jack cores.
        var empty = PrimitiveEmitter(bounds: rect)
        HistoryProcessBayMechanisms.drawRowCenter(&empty, rect: rect, zone: .network, rank: 4, row: nil,
                                                  hasBattery: true, memoryPressure: nil, still: false, contrast: false,
                                                  lowPower: false, socketsFallback: true)
        let litEmpty = empty.primitives.filter {
            $0.kind == .circle && abs($0.frame.width - 2.6) < 0.15 && $0.fill == HistoryFoundry.steamBright
        }
        #expect(litEmpty.isEmpty, "nil socket placeholder must light 0 jacks")
    }

    @Test func b2RecessInstrumentsRespectHoodRimAndMotionClearances() {
        let rect = Rect2D(x: 0, y: 0, width: 100, height: 31)
        let bay = Rect2D(x: 3.5, y: 3.0, width: 93.0, height: 25.0)
        func emit(_ zone: MetricID, row: ZoneProcessRow?, hasBattery: Bool = true, still: Bool = false) -> PrimitiveEmitter {
            var out = PrimitiveEmitter(bounds: rect)
            HistoryProcessBayMechanisms.drawRowCenter(&out, rect: rect, zone: zone, rank: 0, row: row,
                                                      hasBattery: hasBattery, memoryPressure: 0.6,
                                                      still: still, contrast: false, lowPower: false)
            return out
        }

        // P2-M3 (GPU): at fraction == 0.5 (straight up), pointer outline & top tick stay strictly >= bay.y + 1.80 (clearing 1.36 hood).
        // Note: `Canvas.line` already expands `frame` by `width * 0.5`.
        let gpuOut = emit(.gpu, row: ZoneProcessRow(pid: 1, name: "gpu", fraction: 0.5, primaryValue: 50))
        let gpuLines = gpuOut.primitives.filter { $0.kind == .lineSegment && $0.frame.x >= bay.x && $0.frame.maxX <= bay.maxX }
        #expect(!gpuLines.isEmpty)
        for line in gpuLines {
            #expect(line.frame.y >= bay.y + 1.80, "P2-M3 GPU: line top \(line.frame.y - bay.y) enters projected 1.36 hood")
        }

        // P2-M3 (CPU): full-scale spark stays inside recess; mini-gear clears inner rim.
        let cpuOut = emit(.cpu, row: ZoneProcessRow(pid: 2, name: "cpu", fraction: 1.0, primaryValue: 200))
        let cpuFlows = cpuOut.primitives.filter { $0.isFlowPoint }
        #expect(cpuFlows.count == 1)
        if let spark = cpuFlows.first {
            let anchorX = spark.motion.pivot.x, radius = spark.borderWidth / 2
            let travelX = spark.borderColor.r, trail = spark.cornerRadius
            let rightReach = anchorX + 0.5 * travelX + radius
            let leftReach = anchorX - (0.5 + trail) * travelX - radius
            #expect(rightReach <= bay.maxX - 1.0, "P2-M3 CPU: spark right reach \(rightReach - bay.x) escapes recess")
            #expect(leftReach >= bay.x + 10.0, "P2-M3 CPU: spark left reach \(leftReach - bay.x) crosses bearing")
        }

        // P2-M3 (PWR): at fraction == 1.0, right flyball clears Watt scale ticks by >= 0.8 pt.
        let pwrOut = emit(.battery, row: ZoneProcessRow(pid: 3, name: "pwr", fraction: 1.0, primaryValue: 15), hasBattery: false)
        let flyballs = pwrOut.primitives.filter { $0.kind == .circle && abs($0.frame.width - 4.6) < 0.15 }
        let rightBallMaxX = flyballs.map(\.frame.maxX).max() ?? 0
        #expect(rightBallMaxX > 0 && rightBallMaxX <= bay.maxX - 7.0, "P2-M3 PWR: right flyball \(rightBallMaxX - bay.x) crowds Watt ticks")

        // P2-M3 (SSD): flowPoints clear left R/W stamps (`bay.x + 10.0`) and right solenoid coils (`bay.maxX - 8.4`).
        let ssdOut = emit(.disk, row: ZoneProcessRow(pid: 4, name: "ssd", fraction: 0.9, secondaryFraction: 0.9, primaryValue: 100))
        let ssdFlows = ssdOut.primitives.filter { $0.isFlowPoint }
        #expect(ssdFlows.count == 2)
        for fp in ssdFlows {
            let cx = fp.motion.pivot.x, r = fp.borderWidth / 2, tr = fp.borderColor.r, tail = fp.cornerRadius
            let lo = min(cx - (0.5 + tail) * tr, cx + 0.5 * tr, cx - 0.5 * tr, cx + (0.5 + tail) * tr) - r
            let hi = max(cx - (0.5 + tail) * tr, cx + 0.5 * tr, cx - 0.5 * tr, cx + (0.5 + tail) * tr) + r
            #expect(lo >= bay.x + 10.5 && hi <= bay.maxX - 8.8, "P2-M3 SSD: flow [\(lo - bay.x), \(hi - bay.x)] enters stamp/coil")
        }

        // P2-M3 (NET): equal RX/TX pips do not overlap vertically; still mode emits staggered static capsules.
        let netLive = emit(.network, row: ZoneProcessRow(pid: 5, name: "net", fraction: 0.8, secondaryFraction: 0.8, primaryValue: 1000))
        let pips = netLive.primitives.filter {
            $0.kind == .roundedRect && abs($0.frame.width - 2.4) < 0.1 && abs($0.frame.height - 2.2) < 0.1
        }.sorted { $0.frame.y < $1.frame.y }
        #expect(pips.count == 2, "expected 2 split RX/TX ruler pips")
        if pips.count == 2 {
            // Account for 0.35 dark outline expansion on each pip.
            #expect((pips[1].frame.y - 0.35) - (pips[0].frame.maxY + 0.35) >= 1.0, "P2-M3 NET: RX/TX pips overlap when rx == tx")
        }
        let netStill = emit(.network, row: ZoneProcessRow(pid: 5, name: "net", fraction: 0.8, secondaryFraction: 0.8, primaryValue: 1000), still: true)
        #expect(!netStill.primitives.contains { $0.isFlowPoint })
        let staticCapsules = netStill.primitives.filter { $0.kind == .circle && abs($0.frame.width - 3.8) < 0.15 }
        #expect(Set(staticCapsules.map { Int($0.frame.midX.rounded()) }).count >= 3, "P2-M3 NET: still capsules must stagger horizontally")
    }

    @Test func lowPowerAndIncreaseContrastEmitZeroShadowsOrGlowAcrossAllSevenBays() async throws {
        let zones: [(String, MetricID, MacFormFactor)] = MetricID.allCases.map { ($0.rawValue, $0, .macBookPro) }
            + [("pwr", .battery, .macMini)]
        let modes: [(String, DisplayOptions)] = [
            ("lowPower", .init(lowPower: true)),
            ("increaseContrast", .init(increaseContrast: true)),
            ("lowPower+IC", .init(increaseContrast: true, lowPower: true))
        ]
        #expect(HistoryProcessBayGeometry.bayTop == 24.0, "in-place plinth top sits cleanly centered inside 248 pt watch stage")
        for (modeName, options) in modes {
            for (label, zone, ff) in zones {
                let s = try bayState(zone: zone, formFactor: ff, options: options, language: .ko, width: 380)
                // M8: Inspect HistoryProcessBayView directly across its FULL stage (including upper crown & clamps!).
                let bay = try #require(s.historyBay)
                let view = HistoryProcessBayView(
                    bay: bay,
                    board: HistoryBoard(s.data.screen.sample),
                    readings: s.readings,
                    snapshot: s.data.screen.zoneProcesses,
                    pressure: s.data.screen.sample?.memory.pressure == "critical" ? 0.9 : 0.4,
                    options: s.theme.options,
                    focusedID: s.focusedID,
                    language: s.language,
                    onClose: {}
                )
                let stage = HistoryProcessBayGeometry.expandedStageSize
                let built = await SwiftalEngine(root: view, viewport: stage, scale: 2, clearColor: .clear).buildScene()
                #expect(!built.primitives.isEmpty, "\(modeName) \(label) emitted no bay primitives")
                let upperCrown = built.primitives.filter { $0.frame.y < HistoryProcessBayGeometry.bayTop }
                #expect(!upperCrown.isEmpty, "M8: \(modeName) \(label) must also validate upper crown & chassis primitives")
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
            for run in built.textRuns where run.frame.y >= HistoryDetailBottomPlate.dockTop - 1 {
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
        #expect(openFrame.height == S.fit(CGSize(width: S.panelWidth, height: HistoryProcessBayGeometry.expandedPanelHeight), on: screen).height)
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
            let bottomPrims = built.primitives.filter { $0.frame.y >= HistoryDetailBottomPlate.dockTop - 3 }
            #expect(!bottomPrims.isEmpty, "\(zone): bottom detail plate must render in y >= 265")
            #expect(!bottomPrims.contains { $0.kind == .shadow || $0.glowRadius > 0 }, "\(zone): zero shadow/glow in lowPower")
            let stow = try #require(built.accessibilityNodes.first { $0.identifier == "history.bay.bottom.stow" })
            #expect(stow.frame.y >= HistoryDetailBottomPlate.dockTop && stow.frame.maxY <= Float(HistoryBoard.panelHeight))
            for i in 0..<HistoryDetailBottomPlate.rowCount {
                let row = try #require(built.accessibilityNodes.first { $0.identifier == "history.bay.bottom.row.\(i)" })
                #expect(row.frame.y >= HistoryDetailBottomPlate.dockTop && row.frame.maxY <= Float(HistoryBoard.panelHeight))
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
            let root = SwiftalMainPanelView(state: state, streams: streams)
            let vp = Size2D(width: Float(state.size.width), height: Float(state.size.height))
            var overrides: [String: Transform3D] = [:]
            if let time {
                let built = await SwiftalEngine(root: root, viewport: vp, scale: 2, clearColor: .clear).buildScene()
                let flights = HistoryProcessBayDrive().advance(built, at: 0)
                for f in flights { overrides[f.id] = f.transform(at: time) }
            }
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

        // 2. 4-stage Transformer unfolding sequence from MEM (left tile) and CPU (center tile)!
        for (tag, t) in [("s1-hatch", 0.16), ("s2-drop-slide", 0.36), ("s3-cascade-wings", 0.68), ("s4-open", 1.08)] {
            try await render(try bayState(zone: .memory, formFactor: .macBookPro, language: .ko), time: t, to: "xf-mem-\(tag).png")
            try await render(try bayState(zone: .cpu, formFactor: .macBookPro, language: .ko), time: t, to: "xf-cpu-\(tag).png")
        }
    }
}
