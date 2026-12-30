import AppKit
import Swiftal
import Testing

@_spi(Fixtures) @testable import CydeckCore
@testable import CydeckMenu

private final class TestDeckPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

/// 6 o'Clock PTO Mechanical Update Service Bay for Deus Ex Machina (`240 × 126 pt`).
@MainActor
struct HistoryUpdateBayTests {
    private static let sampleRelease = UpdateRelease(version: "1.23.0", bytes: 18_400_000, digest: "abcdef0123456789")

    private static func state(_ notice: UpdateNotice,
                              options: DisplayOptions = .init(),
                              language: L10n.Language = .en,
                              width: CGFloat = 360) throws -> SwiftalPanelState {
        var data = try PanelFixtures.screen()
        data.panelAppearance = .dem
        let panelData = PanelData(data)
        var state = SwiftalPanelState(data: panelData, theme: Theme(options: options),
                                      size: CGSize(width: width, height: HistoryUpdateBay.panelHeight),
                                      pinnedPhase: 0, language: language)
        state.softwareUpdate = notice
        return state
    }

    private static func scene(_ state: SwiftalPanelState) async -> RenderScene {
        let streams = SwiftalPanelChartStreams(state.data.screen)
        let view = SwiftalMainPanelView(state: state, streams: streams)
        return await SwiftalEngine(root: view,
                             viewport: Size2D(width: Float(state.size.width), height: Float(state.size.height)),
                             scale: 2, clearColor: .clear).buildScene()
    }

    @Test func kinematicsTrackRealObservedProgressAndOfflineBrake() {
        let id = UUID()
        let checking = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .checking, release: nil, attemptID: id), still: false)
        let dl10 = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .downloading(10), release: Self.sampleRelease, attemptID: id), still: false)
        let dl50 = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .downloading(50), release: Self.sampleRelease, attemptID: id), still: false)
        let dl100 = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .downloading(100), release: Self.sampleRelease, attemptID: id), still: false)
        let offline = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .offline, release: Self.sampleRelease, attemptID: id, receivedBytes: 9_200_000), still: false)
        let verifying = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .verifying, release: Self.sampleRelease, attemptID: id), still: false)
        let ready = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .ready, release: Self.sampleRelease, attemptID: id), still: false)
        let departing = HistoryUpdateBay.Kinematics(UpdateNotice(phase: .installing, release: Self.sampleRelease, attemptID: id, transit: .departing(commit: 1, release: nil)), still: false)

        #expect(checking.irisOpening < dl10.irisOpening)
        #expect(dl10.irisOpening < dl50.irisOpening && dl50.irisOpening == 1.0)
        #expect(dl10.cartridgeLift < dl50.cartridgeLift && dl50.cartridgeLift < dl100.cartridgeLift && dl100.cartridgeLift == 1.0)
        #expect(offline.brakeEngaged && offline.gearRate == 0 && offline.screwRate == 0)
        #expect(!ready.brakeEngaged && verifying.lockedPawls == 2 && ready.lockedPawls == 4)
        #expect(departing.sealing && departing.irisOpening == 0 && departing.cartridgeLift == 0)
    }

    @Test func driveMaintainsRigidBodyInvariantsAcrossUnfoldProgressAndDepart() async throws {
        let drive = HistoryUpdateBayDrive()
        let attempt = UUID()

        // 1. Fresh unfold emits staggered rigid-body flights (`scale == .one`, `opacity == 1`).
        let s1 = await Self.scene(try Self.state(UpdateNotice(phase: .downloading(20), release: Self.sampleRelease, attemptID: attempt)))
        let f1 = drive.advance(s1, at: 10.0)
        #expect(f1.count == HistoryUpdateBayLayer.allCases.count)
        for flight in f1 {
            #expect(flight.from.scale == SIMD3<Float>.one && flight.to.scale == SIMD3<Float>.one)
            #expect(flight.from.opacity == 1 && flight.to.opacity == 1)
        }
        // Identical scene produces zero redundant flights.
        #expect(drive.advance(s1, at: 10.1).isEmpty)

        // 2. Real download progress advances only mechanical parts (cartridge lift).
        let s2 = await Self.scene(try Self.state(UpdateNotice(phase: .downloading(80), release: Self.sampleRelease, attemptID: attempt)))
        let f2 = drive.advance(s2, at: 11.0)
        #expect(f2.contains { $0.id == HistoryUpdateBayLayer.cartridge.id })
        #expect(!f2.contains { $0.id == HistoryUpdateBayLayer.body.id })

        // 3. Offline swings emergency ratchet brake 14° into the 36T gear.
        let s3 = await Self.scene(try Self.state(UpdateNotice(phase: .offline, release: Self.sampleRelease, attemptID: attempt, receivedBytes: 12_000_000)))
        let f3 = drive.advance(s3, at: 12.0)
        let brake = try #require(f3.first { $0.id == HistoryUpdateBayLayer.brake.id })
        #expect(brake.to.rotationEuler.z < 0 && brake.to.scale == SIMD3<Float>.one)

        // 4. Departing transit clamps pawls, seats cartridge, folds wings, and stows body behind 6 o'clock sole bridge.
        let s4 = await Self.scene(try Self.state(UpdateNotice(phase: .installing, release: Self.sampleRelease, attemptID: attempt,
                                                        transit: .departing(commit: 13.0, release: nil))))
        let f4 = drive.advance(s4, at: 13.0)
        let body = try #require(f4.first { $0.id == HistoryUpdateBayLayer.body.id })
        #expect(body.to.translation.y == HistoryUpdateBay.stowedDropY)
        #expect(body.to.rotationEuler.x == HistoryPlinth.folded)
        for flight in f4 {
            #expect(flight.to.scale == SIMD3<Float>.one && flight.to.opacity == 1)
        }
    }

    @Test func stillLowPowerAndContrastRespectZeroMotionAndZeroShadowInvariants() async throws {
        let notice = UpdateNotice(phase: .downloading(60), release: Self.sampleRelease, attemptID: UUID())

        // Reduce Motion (`still == true`): zero `history.upd.*` animated spatial layers and zero spinning rotors/flow.
        let stillScene = await Self.scene(try Self.state(notice, options: .init(reduceMotion: true)))
        #expect(stillScene.spatialLayers.filter { $0.id.hasPrefix(HistoryUpdateBayLayer.prefix) }.isEmpty)
        let drive = HistoryUpdateBayDrive()
        #expect(drive.advance(stillScene, at: 1.0).isEmpty)

        // Low Power & Increase Contrast: zero shadows or glow inside the rendered scene.
        for opts in [DisplayOptions(lowPower: true), DisplayOptions(increaseContrast: true)] {
            let scene = await Self.scene(try Self.state(UpdateNotice(phase: .ready, release: Self.sampleRelease, attemptID: UUID()), options: opts))
            let bayVP = try #require(scene.viewports3D.first { $0.id == HistoryUpdateBay.viewportID })
            #expect(bayVP.frame.width > 0 && bayVP.frame.height > 0)
            let bayPrims = scene.primitives.filter { $0.frame.y >= HistoryUpdateBay.dockTop - 1 }
            #expect(!bayPrims.isEmpty)
            #expect(bayPrims.allSatisfy { prim in
                prim.kind != .shadow && prim.glowRadius == 0
            })
        }
    }

    @Test func escapeDismissesInformationalBayBeforeClosingPanel() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        var dismissedUpdate = false
        var collapsedPanel = false
        let panel = PanelHost(id: "dem-esc", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)),
                              embedded: .init(collapse: { collapsedPanel = true }, unavailable: {}),
                              confirm: { _, _ in })
        panel.onDismissUpdate = { dismissedUpdate = true; panel.softwareUpdate = nil }
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()

        // Complete notice is dismissible via Esc without closing the panel.
        panel.softwareUpdate = UpdateNotice(phase: .complete, release: Self.sampleRelease, attemptID: UUID())
        panel.handleEscape()
        #expect(dismissedUpdate && !collapsedPanel && panel.softwareUpdate == nil)

        // Second Esc (with bay gone) closes the panel.
        panel.handleEscape()
        #expect(collapsedPanel)
    }

    @Test func failedDepartRestoresStandingBoardAndRestoreUpdateSizesBay() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }

        // 1. Departing sets assembly fold; commit failure (.failed) clears assembly so the watch never stays stuck folded.
        let panel = PanelHost(id: "dem-depart-recover", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.softwareUpdate = nil; panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        panel.softwareUpdate = UpdateNotice(phase: .installing, release: Self.sampleRelease, attemptID: UUID(),
                                            transit: .departing(commit: 10, release: nil))
        await host.engine.waitUntilIdle()
        #expect(await host.engine.buildScene().spatialLayers.contains { $0.id.hasPrefix("history.assembly.") })
        panel.softwareUpdate = UpdateNotice(phase: .failed(.install), release: Self.sampleRelease, attemptID: UUID())
        await host.engine.waitUntilIdle()
        #expect(await !host.engine.buildScene().spatialLayers.contains { $0.id.hasPrefix("history.assembly.") })

        // 2. DEM handoff arrival (`DeckHost.restoreUpdate`) opens at exact Service Bay height and rises via assembly.
        let window = TestDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(), window: window)
        defer { deck.panel.softwareUpdate = nil; deck.hide(); window.orderOut(nil) }
        let request = UpdateHandoff(frame: CGRect(x: 40, y: 40, width: 360, height: HistoryUpdateBay.panelHeight),
                                    focus: Point2D(x: 180, y: HistoryPlinth.top + HistoryUpdateBay.height / 2),
                                    dem: true)
        let focus = deck.restoreUpdate(request)
        #expect(focus != nil && deck.mode == .expanded)
        #expect(abs(deck.panel.size.height - HistoryUpdateBay.panelHeight) < 1)
        deck.panel.finishDEMUpdateArrival()
        deck.panel.softwareUpdate = UpdateNotice(phase: .complete, release: Self.sampleRelease, attemptID: UUID())
        let board = try #require(deck.hostingView)
        await board.engine.waitUntilIdle()
        #expect(await !board.engine.buildScene().spatialLayers.contains { $0.id.hasPrefix("history.assembly.") })
    }

    @Test func textFitsWithoutClippingAcrossLocalesAndWidths() async throws {
        let phases: [UpdatePhase] = [.checking, .downloading(62), .offline, .verifying, .ready, .complete, .failed(.install)]
        for lang in [L10n.Language.ko, .en, .de, .ptBR] {
            for width: CGFloat in [320, 360, 380] {
                for phase in phases {
                    let notice = UpdateNotice(phase: phase, release: Self.sampleRelease, attemptID: UUID(), receivedBytes: 11_408_000)
                    let s = await Self.scene(try Self.state(notice, language: lang, width: width))
                    #expect(HistoryUpdateBay.parseMarker(from: s) != nil, "\(lang.rawValue) \(width) \(phase)")
                    let bayVP = try #require(s.viewports3D.first { $0.id == HistoryUpdateBay.viewportID })
                    #expect(abs(bayVP.frame.width - HistoryUpdateBay.width) < 0.5)
                    #expect(abs(bayVP.frame.height - HistoryUpdateBay.height) < 0.5)
                }
            }
        }
    }

    @Test func renderUpdateBaySnapshots() async throws {
        guard let output = ProcessInfo.processInfo.environment["CYDECK_UPDATE_BAY_SNAPSHOTS"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let cases: [(String, UpdateNotice)] = [
            ("01_downloading_45_ko", UpdateNotice(phase: .downloading(45), release: Self.sampleRelease, attemptID: id, receivedBytes: 8_280_000)),
            ("02_offline_brake_ko", UpdateNotice(phase: .offline, release: Self.sampleRelease, attemptID: id, receivedBytes: 8_280_000)),
            ("03_verifying_ko", UpdateNotice(phase: .verifying, release: Self.sampleRelease, attemptID: id)),
            ("04_ready_ko", UpdateNotice(phase: .ready, release: Self.sampleRelease, attemptID: id)),
            ("05_complete_ko", UpdateNotice(phase: .complete, release: Self.sampleRelease, attemptID: id)),
            ("06_ready_en_320", UpdateNotice(phase: .ready, release: Self.sampleRelease, attemptID: id))
        ]
        for (name, notice) in cases {
            let lang: L10n.Language = name.contains("_en") ? .en : .ko
            let width: CGFloat = name.contains("_320") ? 320 : 360
            let panelState = try Self.state(notice, language: lang, width: width)
            let streams = SwiftalPanelChartStreams(panelState.data.screen)
            let image = try await SwiftalSnapshot.render(
                root: SwiftalMainPanelView(state: panelState, streams: streams),
                viewport: Size2D(width: Float(panelState.size.width), height: Float(panelState.size.height)),
                scale: 2, clearColor: Ink.ground.rgba, streams: [streams.cpu, streams.gpu], animationClock: 0.4
            ).image
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(name + ".png"))
        }
    }
}
