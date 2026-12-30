import AppKit
@_spi(Fixtures) import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor
struct ThemeHostFixture {
    private let suite = "cydeck.test.\(UUID().uuidString)"
    private let defaults: UserDefaults
    let directory: URL
    let model: AppModel

    init(_ appearance: PanelAppearance, hud: Bool = false, registration: AppModel.RegistrationOperations? = nil,
         launchAtLogin: LaunchAtLoginOperations = .init(status: { .notRegistered }, setEnabled: { _ in }, openSettings: {}),
         ticks: Bool = false) throws {
        _ = NSApplication.shared
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)
        defaults.set(appearance.rawValue, forKey: "panelAppearance")
        OverlayHUDOptions(isEnabled: hud, style: .xray).save(to: defaults)
        let sample = try #require(try PanelFixtures.screen().sample)
        let devices = PanelFixtures.fixtureExternalDevices(at: sample.timestamp)
        model = AppModel(directory: directory,
                         registration: registration ?? fixtureRegistration(directory),
                         launchAtLogin: launchAtLogin,
                         defaults: defaults,
                         lanes: .init(fast: { sample }, processes: { _ in .init() }, externalDevices: { devices }),
                         activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in }),
                         ticks: ticks)
    }

    func tearDown() {
        model.shutdown()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class ExposedCRTPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

struct CRTTransitionTests {
    @Test func overlayGlitchUsesGPUClockAndHonorsReduceMotion() {
        let launch = CRTScreenEffect.overlay(options: .init(), launching: true, overdrive: false)
        #expect(launch.clockDriven && launch.glitchIntensity == 1)
        let steady = CRTScreenEffect.overlay(options: .init(), launching: false, overdrive: true)
        #expect(steady.clockDriven && steady.glitchIntensity == 0.22)
        let reduced = CRTScreenEffect.overlay(options: .init(reduceMotion: true), launching: true, overdrive: true)
        #expect(!reduced.clockDriven && reduced.glitchIntensity == 0)
        let duration = CRTMath.transition(.powerOn).timeline.duration
        #expect(duration == Float(CRTMath.launchDuration))
        #expect(CRTMath.transition(.powerOff).timeline.duration == Float(CRTMath.turnOffDuration))
    }

    @Test func launchLosesSyncThreeTimesThenSettles() {
        let curve = CRTMath.launchGlitch(progress:)
        #expect(curve(0) == 1)
        #expect(curve(1.0 / 3) > curve(1.0 / 6))
        #expect(curve(2.0 / 3) > curve(0.5))
        #expect(curve(1.0 / 3) > curve(2.0 / 3))
        #expect(curve(0.99) < 0.001)
        #expect(curve(1) == 0 && curve(2) == 0)
    }

    @Test func panelBurstUsesTheGPUClockOnlyWhileNeeded() {
        let launch = CRTScreenEffect.panel(options: .init(), launching: true, overdrive: false)
        #expect(launch.clockDriven && launch.glitchIntensity == 1 && launch.curvature > 0)
        let reduced = CRTScreenEffect.panel(options: .init(reduceMotion: true), launching: true, overdrive: true)
        #expect(reduced.enabled && !reduced.clockDriven && reduced.glitchIntensity == 0)
        let steady = CRTScreenEffect.panel(options: .init(), launching: false, overdrive: false)
        #expect(!steady.clockDriven && steady.glitchIntensity == 0)
        let overdrive = CRTScreenEffect.panel(options: .init(), launching: false, overdrive: true)
        #expect(overdrive.clockDriven && overdrive.glitchIntensity == 0.22)
    }

    @MainActor @Test func panelBurstKeepsOneMetalHost() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults(suiteName: "cydeck.test.\(UUID().uuidString)")!
        let model = AppModel(directory: directory, defaults: defaults)
        let panel = PanelHost(id: "window", model: model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        panel.attachExposedContent()
        defer { panel.close() }
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        #expect(panel.controller.view.subviews == [host])
        #expect(host.metalView.renderer.context === (try SwiftalMetalContext.shared()))
        #expect(host.allowsKeyboardFocus)
        panel.requestClose { Issue.record("stale close after reopen") }
        panel.open(on: nil)
        panel.settings(Theme(options: .init(reduceMotion: true)))
        #expect(panel.swiftalHostView === host && host.animationSuspended)
        #expect(panel.crt.phase == .on)
    }

    @MainActor @Test func demPanelNeverAppliesCRTOrPowerTransitions() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "dem", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        try #require(panel.appliedData?.screen.crtEffectEnabled == true)
        #expect(panel.crt.phase == .on && panel.activeCRT == nil && panel.motionSnapshot().boot == nil)
        await host.engine.waitUntilIdle()
        let point = Point2D(x: 12, y: 12)
        #expect(host.metalView.renderer.scenePoint(fromDisplay: point) == point)
        var calls = 0
        panel.requestClose { calls += 1 }
        #expect(calls == 1 && panel.crt.phase == .off && panel.activeCRT == nil)
        panel.close()
        #expect(calls == 1 && panel.swiftalHostView == nil)
    }

    @MainActor @Test func switchingAppearanceCancelsActiveCRTAndInvalidatesCallbacks() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        let crt = CRTController(now: { 0 })
        let panel = PanelHost(id: "switch", model: fixture.model, theme: Theme(), crt: crt, confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        try #require(panel.activeCRT?.kind == .powerOn)
        fixture.model.setPanelAppearance(.dem)
        #expect(panel.activeCRT == nil && crt.phase == .on)
        await host.engine.waitUntilIdle()
        let point = Point2D(x: 12, y: 12)
        let renderer = host.metalView.renderer
        #expect(renderer.scenePoint(fromDisplay: point) == point)
        fixture.model.setPanelAppearance(.cydeck)
        #expect(fixture.model.crtEffectEnabled && renderer.scenePoint(fromDisplay: point) != point)
        var calls = 0
        panel.requestClose { calls += 1 }
        try #require(panel.activeCRT?.kind == .powerOff && calls == 0)
        fixture.model.setPanelAppearance(.dem)
        #expect(calls == 1 && !crt.isClosing && panel.activeCRT == nil)
        #expect(renderer.scenePoint(fromDisplay: point) == point)
        crt.tick(10)
        #expect(calls == 1 && panel.swiftalHostView === host)
    }

    @MainActor @Test func demRestoreRejectsSavedCRTTransitions() throws {
        let fixture = try ThemeHostFixture(.dem, hud: true)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "restore", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        let now = GPUMotionClock.now()
        var saved = panel.motionSnapshot()
        saved.boot = now
        saved.tier = now
        saved.values.empEpoch = now
        saved.values.sandevistan = 1
        saved.values.tierScramble = 0
        let admitted = saved.impact.admit(escalating: true, at: now)
        try #require(admitted)
        for channel in [PanelTransitionChannel.tierScramble, .overload, .processTab] {
            saved.channels.start(channel, from: 0, to: 1, at: now)
        }
        panel.restoreMotion(saved, at: now + 0.05, expanded: true)
        let restored = panel.motionSnapshot()
        #expect(restored.boot == nil && restored.tier == nil && restored.impact.lastFire == nil)
        #expect(restored.values.empEpoch == nil && restored.values.tierScramble == 1)
        #expect(restored.channels.tracks.count == 1 && restored.channels.tracks[.processTab] != nil)
        #expect(restored.values.sandevistan == 0 && restored.channels.sandevistan(at: now + 0.05) > 0)
        panel.open(on: nil, suppressCRTTransition: true)
        panel.attachExposedContent()
        try #require(panel.isExposed && panel.swiftalHostView != nil)
        var calls = 0
        panel.resumeCRT(CRTMath.transition(.powerOn))
        #expect(panel.activeCRT == nil)
        panel.resumeCRT(CRTMath.transition(.powerOff)) { calls += 1 }
        #expect(calls == 1 && panel.activeCRT == nil && !panel.isClosingCRT)
        panel.close()

        let storage = UpdateStorage(root: fixture.directory)
        let deck = DeckHost(model: fixture.model, theme: Theme(), window: ExposedCRTPanel())
        defer { deck.enableContinuity(nil); deck.hide() }
        deck.enableContinuity(storage)
        let motion = DeckMotion(mode: .compact, frame: .zero, flightStart: nil, flightScale: 1,
                                bloom: nil, resize: nil, crt: CRTMath.transition(.powerOn), panel: saved)
        let journal = MotionJournal(storage)
        journal.save(motion)
        try #require(journal.load()?.activeCRT(at: GPUMotionClock.now())?.kind == .powerOn)
        deck.restore()
        #expect(deck.mode == .hidden && deck.hostingView == nil && deck.transition == nil)
        deck.flushMotion()
    }

    @MainActor @Test func fullPanelShaderChangesHeaderBodyAndFooter() async throws {
        let state = SwiftalPanelState(data: PanelData(try PanelFixtures.screen()),
                                      size: CGSize(width: S.panelWidth, height: S.panelHeight), pinnedPhase: 0)
        func render(_ effect: CRTScreenEffect) async throws -> NSBitmapImageRep {
            NSBitmapImageRep(cgImage: try await PanelFixtures.renderPanel(state, effect: effect))
        }
        let plain = try await render(.off)
        let steady = try await render(.screen(glitch: 0, time: 0, options: .init()))
        let burst = try await render(.screen(glitch: CRTMath.launchGlitch(progress: 1.0 / 3),
                                       time: Float(CRTMath.launchDuration / 3), options: .init()))
        for image in [plain, steady, burst] {
            var yellow = 0
            for x in stride(from: 60, to: 400, by: 4) {
                let pixel = try #require(image.colorAt(x: x, y: 60))
                if pixel.redComponent > 0.5 && pixel.greenComponent > 0.5 && pixel.blueComponent < 0.3 {
                    yellow += 1
                }
            }
            #expect(yellow > 20)
        }
        // Track the same six bands as the panel gets denser, including the pinned footer.
        let height = plain.pixelsHigh
        for band in [32..<100, 200..<590, 620..<880, 895..<990, 1070..<1300, 1420..<1500] {
            let rows = (band.lowerBound * height / 1520)..<(band.upperBound * height / 1520)
            var scanned = 0
            var torn = 0
            for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 3) {
                for x in stride(from: 50, to: plain.pixelsWide - 50, by: 4) {
                    let original = try #require(plain.colorAt(x: x, y: y))
                    guard original.redComponent > 0.6 || original.greenComponent > 0.6 else { continue }
                    let crt = try #require(steady.colorAt(x: x, y: y))
                    let glitch = try #require(burst.colorAt(x: x, y: y))
                    if abs(original.greenComponent - crt.greenComponent) > 0.04 { scanned += 1 }
                    if abs(crt.redComponent - glitch.redComponent) > 0.15 { torn += 1 }
                }
            }
            #expect(scanned > 10, "Missing CRT in rows \(rows)")
            #expect(torn > 10, "Missing glitch in rows \(rows)")
        }
    }

    @Test func ignitionAndRasterExpansion() {
        check(.turningOn(progress: 0), x: 0.12, y: 0.012, content: 0, flash: 0.2,
              width: 0.04, beam: 0.85, dot: 1, lines: 0)
        check(.turningOn(progress: 0.14), x: 0.56, y: 0.012, content: 0.175, flash: 0.325,
              width: 0.52, beam: 0.925, dot: 0.5, lines: 0.175)
        check(.turningOn(progress: 0.28), x: 1, y: 0.012, content: 0.35, flash: 0.45,
              width: 1, beam: 0.9, dot: 0, lines: 0.35)
        check(.turningOn(progress: 0.55), x: 1, y: 0.8765, content: 0.675, flash: 0.265,
              width: 1, beam: 0.45, dot: 0, lines: 0.235)
        check(.turningOn(progress: 0.82), x: 1, y: 1, content: 1, flash: 0.08,
              width: 1, beam: 0, dot: 0, lines: 0.12)
        check(.turningOn(progress: 0.88), x: 1, y: 1, content: 1, flash: 0.08 * 2 / 3,
              width: 1, beam: 0, dot: 0, lines: 0.08)
        #expect(CRTMath.frame(for: .turningOn(progress: 1)) == .identity)
        #expect(CRTMath.frame(for: .on).isIdentity)
        #expect(!CRTMath.frame(for: .turningOn(progress: 0.99)).isIdentity)
    }

    @Test func collapsePinchAndAfterglow() {
        #expect(CRTMath.frame(for: .turningOff(progress: 0)) == .identity)
        check(.turningOff(progress: 0.14), x: 1, y: 0.840542293013, content: 0.86, flash: 0.14,
              width: 1, beam: 14.0 / 55, dot: 2.8 / 55, lines: 4.48 / 55)
        check(.turningOff(progress: 0.275), x: 1, y: 0.506, content: 0.725, flash: 0.275,
              width: 1, beam: 0.5, dot: 0.1, lines: 0.16)
        check(.turningOff(progress: 0.28), x: 1, y: 0.492528757325, content: 0.72, flash: 0.28,
              width: 1, beam: 28.0 / 55, dot: 5.6 / 55, lines: 8.96 / 55)
        check(.turningOff(progress: 0.55), x: 1, y: 0.012, content: 0.45, flash: 0.55,
              width: 1, beam: 1, dot: 0.2, lines: 0.32)
        check(.turningOff(progress: 0.715), x: 0.515, y: 0.012, content: 0.225, flash: 0.4,
              width: 0.52, beam: 0.6, dot: 0.6, lines: 0.16)
        check(.turningOff(progress: 0.88), x: 0.03, y: 0.012, content: 0, flash: 0.25,
              width: 0.04, beam: 0, dot: 1, lines: 0)
        check(.turningOff(progress: 0.94), x: 0.03, y: 0.012, content: 0, flash: 0.125,
              width: 0.04, beam: 0, dot: 0.5, lines: 0)
        #expect(CRTMath.frame(for: .turningOff(progress: 1)) == .dark)
        #expect(CRTMath.frame(for: .off) == .dark)
        #expect(!CRTFrame.dark.isIdentity)
    }

    private func check(_ phase: CRTPhase, x: Double, y: Double, content: Double, flash: Double,
                       width: Double, beam: Double, dot: Double, lines: Double,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        let frame = CRTMath.frame(for: phase)
        let actual = [frame.scaleX, frame.scaleY, frame.contentOpacity, frame.flashOpacity,
                      frame.beamWidthFraction, frame.beamOpacity, frame.dotOpacity, frame.scanlineOpacity]
        let expected = [x, y, content, flash, width, beam, dot, lines]
        for (value, target) in zip(actual, expected) {
            #expect(abs(value - target) < 1e-10, "Expected \(target) at \(phase)", sourceLocation: sourceLocation)
        }
    }

    @Test func boundedCurvesAndClampedEndpoints() {
        for i in 0...100 {
            let p = Double(i) / 100
            for phase in [CRTPhase.turningOn(progress: p), .turningOff(progress: p)] {
                let frame = CRTMath.frame(for: phase)
                #expect((0.02...1).contains(frame.scaleX))
                #expect((0.008...1).contains(frame.scaleY))
                #expect((2...6).contains(frame.beamHeight))
                for value in [frame.contentOpacity, frame.flashOpacity, frame.beamWidthFraction,
                              frame.beamOpacity, frame.dotOpacity, frame.scanlineOpacity] {
                    #expect((0...1).contains(value))
                }
            }
        }
        #expect(CRTMath.frame(for: .turningOn(progress: -1)) == CRTMath.frame(for: .turningOn(progress: 0)))
        #expect(CRTMath.frame(for: .turningOn(progress: 2)) == .identity)
        #expect(CRTMath.frame(for: .turningOff(progress: -1)) == .identity)
        #expect(CRTMath.frame(for: .turningOff(progress: 2)) == .dark)
    }

    @Test func reducedFramesOnlyChangeOpacity() {
        func verify(_ phase: CRTPhase, opacity: Double) {
            let frame = CRTMath.frame(for: phase, reduceMotion: true)
            #expect(frame.scaleX == 1)
            #expect(frame.scaleY == 1)
            #expect(frame.contentOpacity == opacity)
            #expect(frame.flashOpacity == 0)
            #expect(frame.beamOpacity == 0)
            #expect(frame.dotOpacity == 0)
            #expect(frame.scanlineOpacity == 0)
        }
        verify(.off, opacity: 0)
        verify(.on, opacity: 1)
        for p in [-1.0, 0, 0.14, 0.28, 0.55, 0.88, 1, 2] {
            let opacity = min(1, max(0, p))
            verify(.turningOn(progress: p), opacity: opacity)
            verify(.turningOff(progress: p), opacity: 1 - opacity)
        }
    }

    @Test @MainActor func duplicateClosesKeepOriginalDeadlineAndDrainOnce() {
        #expect(CRTMath.fps == 120)
        #expect(Motion.oneShotFPS == 120)
        #expect(CRTMath.turnOffDuration == 0.44)
        #expect(CRTMath.turnOnDuration == 0.64)
        var now = 100.0
        let controller = CRTController(now: { now }, automaticallySchedules: false)
        #expect(controller.phase == .on)
        #expect(controller.frame.isIdentity)
        var calls: [Int] = []
        controller.playTurnOff {
            #expect(controller.phase == .off)
            calls.append(1)
        }
        #expect(controller.isClosing)
        #expect(controller.phase == .turningOff(progress: 0))
        now += CRTMath.turnOffDuration / 2
        controller.tick(now)
        let halfway = controller.phase
        guard case .turningOff(let progress) = halfway else {
            Issue.record("Close settled before its deadline")
            return
        }
        #expect(abs(progress - 0.5) < 1e-10)
        controller.playTurnOff { calls.append(2) }
        #expect(controller.phase == halfway)
        controller.tick(100 + CRTMath.turnOffDuration - 0.00001)
        #expect(calls.isEmpty)
        controller.tick(100 + CRTMath.turnOffDuration)
        #expect(calls == [1, 2])
        #expect(!controller.isClosing)
        #expect(controller.frame == .dark)
        controller.tick(101)
        controller.playTurnOff { calls.append(3) }
        #expect(calls == [1, 2, 3])
    }

    @Test @MainActor func reopeningDropsEveryStaleClose() {
        var now = 0.0
        let controller = CRTController(now: { now })
        var calls = 0
        controller.playTurnOff { calls += 1 }
        controller.playTurnOff { calls += 1 }
        now = CRTMath.turnOffDuration / 2
        controller.tick(now)
        #expect(controller.phase == .turningOff(progress: 0.5))
        controller.playTurnOn()
        #expect(controller.phase == .turningOn(progress: 0))
        #expect(!controller.isClosing)
        controller.tick(now + CRTMath.turnOnDuration / 2)
        guard case .turningOn(let progress) = controller.phase else {
            Issue.record("Reopening finished before its deadline")
            return
        }
        #expect(abs(progress - 0.5) < 1e-10)
        controller.tick(now + CRTMath.turnOnDuration)
        #expect(controller.phase == .on)
        #expect(calls == 0)
        controller.playTurnOff { calls += 1 }
        controller.tick(2)
        controller.tick(3)
        #expect(calls == 1)
    }

    @Test @MainActor func reducedMotionSettlesBothDirectionsSynchronously() {
        let controller = CRTController(now: { 0 })
        var calls = 0
        controller.playTurnOn()
        controller.tick(CRTMath.turnOnDuration / 2)
        #expect(controller.phase == .turningOn(progress: 0.5))
        controller.reduceMotion = true
        #expect(controller.phase == .on)
        controller.playTurnOff { calls += 1 }
        #expect(controller.phase == .off)
        #expect(calls == 1)
        controller.playTurnOn()
        #expect(controller.phase == .on)
        controller.reduceMotion = false
        controller.playTurnOff { calls += 1 }
        controller.tick(0.1)
        controller.playTurnOff { calls += 1 }
        #expect(controller.isClosing)
        #expect(calls == 1)
        controller.reduceMotion = true
        #expect(controller.phase == .off)
        #expect(calls == 3)
        controller.tick(1)
        #expect(calls == 3)
    }

    @Test @MainActor func snapsIsolateReentrantCompletions() {
        let controller = CRTController(now: { 0 })
        var calls: [Int] = []
        controller.playTurnOff { calls.append(0) }
        controller.snapOpen()
        #expect(controller.phase == .on)
        controller.playTurnOff {
            calls.append(1)
            controller.playTurnOn()
            controller.playTurnOff { calls.append(3) }
        }
        controller.playTurnOff { calls.append(2) }
        controller.snapClosed()
        #expect(calls == [1, 2])
        #expect(controller.isClosing)
        controller.snapClosed()
        controller.snapClosed()
        #expect(controller.phase == .off)
        #expect(calls == [1, 2, 3])
    }

    @Test @MainActor func controllerStageRendersIsolatedDotBeforeGoingDark() async throws {
        let controller = CRTController(now: { 0 })
        func sample(_ x: Int) async throws -> NSColor {
            let root = Swiftal.Canvas { f, out in out.roundedRect(f, fill: Ink.yellow.rgba) }.frame(width: 100, height: 80)
            let image = try await SwiftalSnapshot.render(root: root, viewport: .init(width: 100, height: 80), scale: 1,
                                                  clearColor: Ink.ground.rgba, crtEnvelope: controller.frame.envelope).image
            let pixels = NSBitmapImageRep(cgImage: image)
            return try #require(pixels.colorAt(x: x, y: 40)?.usingColorSpace(.sRGB))
        }
        let open = try await sample(50)
        #expect(open.redComponent > 0.9)
        #expect(open.blueComponent < 0.1)
        controller.playTurnOff {}
        controller.tick(0.88 * CRTMath.turnOffDuration)
        let center = try await sample(50)
        let side = try await sample(20)
        #expect(center.blueComponent > 0.9)
        #expect(side.blueComponent < 0.15)
        controller.tick(CRTMath.turnOffDuration)
        let dark = try await sample(50)
        #expect(dark == side)
    }

    @Test @MainActor func staticFramesRenderBeamAndTransformedContent() async throws {
        for phase in [CRTPhase.turningOn(progress: 0.4), .turningOff(progress: 0.6)] {
            let root = Swiftal.Canvas { f, out in out.roundedRect(f, fill: Ink.magenta.rgba) }.frame(width: 160, height: 120)
            let image = try await SwiftalSnapshot.render(root: root, viewport: .init(width: 160, height: 120), scale: 1,
                                                  clearColor: Ink.ground.rgba, crtEnvelope: CRTMath.frame(for: phase).envelope).image
            #expect(image.width == 160)
            #expect(image.height == 120)
            let pixels = NSBitmapImageRep(cgImage: image)
            func sample(_ x: Int, _ y: Int) throws -> NSColor {
                try #require(pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            }
            let housing = try sample(4, 4)
            let beam = try sample(50, 60)
            let raster = try sample(80, 44)
            // Compare at the same position under identical phosphor bloom and scanlines.
            let blank = Swiftal.Canvas { f, out in out.roundedRect(f, fill: Ink.ground.rgba) }.frame(width: 160, height: 120)
            let reference = try await SwiftalSnapshot.render(root: blank, viewport: .init(width: 160, height: 120), scale: 1,
                                                       clearColor: Ink.ground.rgba, crtEnvelope: CRTMath.frame(for: phase).envelope)
            let background = try #require(NSBitmapImageRep(cgImage: reference.image).colorAt(x: 80, y: 44)?.usingColorSpace(.sRGB))
            #expect(housing.alphaComponent > 0.99)
            #expect(housing.blueComponent < 0.15)
            #expect(beam.greenComponent > 0.6)
            #expect(beam.blueComponent > 0.7)
            if case .turningOn = phase {
                #expect(raster.redComponent > background.redComponent + 0.15)
            } else {
                #expect(raster == background)
            }
        }
    }

    @Test func panelAppearanceAllowsCRTOnlyOnCydeck() {
        #expect(PanelAppearance.cydeck.allowsCRT)
        #expect(!PanelAppearance.dem.allowsCRT)
    }

    @MainActor @Test(KoreanUI()) func cydeckInPanelCRTTogglePersistsAndIsAbsentInDEMAndLowPower() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        let initialSound = fixture.model.soundEnabled
        let panel = PanelHost(id: "crt-toggle", model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), confirm: { _, _ in })
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent()
        defer { panel.close() }
        let host = try #require(panel.swiftalHostView)
        try await waitUntil { panel.appliedData != nil }
        await host.engine.waitUntilIdle()

        func crtNode() throws -> AccessibilityNode {
            let scene = try #require(host.engine.latestScene)
            return try #require(scene.accessibilityNodes.first { $0.identifier == SwiftalMainPanelView.crtControlID })
        }

        func axToggleElement() throws -> NSAccessibilityElement {
            let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            return try #require(children.first { $0.accessibilityIdentifier() == SwiftalMainPanelView.crtControlID })
        }

        // Initially ON on CYDECK: native checkbox semantics in Korean locale without hardcoded English ON/OFF value.
        let initial = try crtNode()
        #expect(initial.role == .checkBox)
        #expect(initial.label == L10n.text("settings.crt"))
        #expect(initial.isSelected && initial.value == nil)
        #expect(panel.screenEffect.enabled)
        let axInitial = try axToggleElement()
        #expect(axInitial.accessibilityRole() == .checkBox && axInitial.isAccessibilitySelected())
        #expect((axInitial.accessibilityValue() as? String) != "ON")

        // Pressing the AX control toggles CRT OFF immediately, persists it, and leaves sound unchanged.
        try #require(axInitial.accessibilityPerformPress())
        try await waitUntil { !fixture.model.crtEffectEnabled && !panel.screenEffect.enabled }
        #expect(fixture.model.soundEnabled == initialSound)
        await host.engine.waitUntilIdle()
        let off = try crtNode()
        #expect(!off.isSelected && off.value == nil)
        let axOff = try axToggleElement()
        #expect(axOff.accessibilityRole() == .checkBox && !axOff.isAccessibilitySelected())
        #expect((axOff.accessibilityValue() as? String) != "OFF")

        // Pressing again toggles CRT back ON and leaves sound unchanged.
        try #require(axOff.accessibilityPerformPress())
        try await waitUntil { fixture.model.crtEffectEnabled && panel.screenEffect.enabled }
        #expect(fixture.model.soundEnabled == initialSound)
        await host.engine.waitUntilIdle()
        let onAgain = try crtNode()
        #expect(onAgain.isSelected && onAgain.value == nil)
        let axOnAgain = try axToggleElement()
        #expect(axOnAgain.accessibilityRole() == .checkBox && axOnAgain.isAccessibilitySelected())

        // Low Power Mode hides the in-panel CRT toggle and ignores toggleCRT().
        panel.lowPower = true
        await host.engine.waitUntilIdle()
        let lowScene = try #require(host.engine.latestScene)
        #expect(!lowScene.accessibilityNodes.contains { $0.identifier == SwiftalMainPanelView.crtControlID })
        #expect(!panel.screenEffect.enabled)
        panel.toggleCRT()
        #expect(fixture.model.crtEffectEnabled && fixture.model.soundEnabled == initialSound)
        panel.lowPower = false
        await host.engine.waitUntilIdle()
        #expect(panel.screenEffect.enabled)

        // DEM never exposes the in-panel CRT toggle and ignores toggleCRT().
        fixture.model.setPanelAppearance(.dem)
        await host.engine.waitUntilIdle()
        let demScene = try #require(host.engine.latestScene)
        #expect(!demScene.accessibilityNodes.contains { $0.identifier == SwiftalMainPanelView.crtControlID })
        #expect(!panel.screenEffect.enabled)
        panel.toggleCRT()
        #expect(fixture.model.crtEffectEnabled && fixture.model.soundEnabled == initialSound)
    }

    @MainActor @Test func crtToggleFocusDiffersUnderIncreaseContrast() async throws {
        var screen = try PanelFixtures.processScreen()
        let theme = Theme(options: DisplayOptions(increaseContrast: true))
        let size = CGSize(width: 320, height: S.panelHeight)
        let vp = Size2D(width: Float(size.width), height: Float(size.height))
        for crtOn in [true, false] {
            screen.crtEffectEnabled = crtOn
            let base = SwiftalPanelState(data: PanelData(screen), theme: theme, size: size,
                                         focusedID: nil, pinnedPhase: 0)
            let focused = SwiftalPanelState(data: PanelData(screen), theme: theme, size: size,
                                            focusedID: SwiftalMainPanelView.crtControlID, pinnedPhase: 0)
            let baseScene = await SwiftalEngine(root: SwiftalMainPanelView(state: base, streams: .init(screen)), viewport: vp).buildScene()
            let focusScene = await SwiftalEngine(root: SwiftalMainPanelView(state: focused, streams: .init(screen)), viewport: vp).buildScene()
            let crtNode = try #require(focusScene.accessibilityNodes.first { $0.identifier == SwiftalMainPanelView.crtControlID })
            func inCRT(_ p: RenderPrimitive) -> Bool {
                p.frame.minX >= crtNode.frame.minX - 1 && p.frame.maxX <= crtNode.frame.maxX + 1
                    && p.frame.minY >= crtNode.frame.minY - 1 && p.frame.maxY <= crtNode.frame.maxY + 1
            }
            let basePrims = baseScene.primitives.filter(inCRT)
            let focusPrims = focusScene.primitives.filter(inCRT)
            // Focus adds contrasting inner separator, 2.5 pt outer focus ring, and 4 corner bracket lines.
            #expect(focusPrims.count >= basePrims.count + 6, "crtOn=\(crtOn)")
            #expect(focusPrims.contains { $0.kind == .chamferRect && $0.borderColor == Ink.focus.rgba && $0.borderWidth == 2.5 },
                    "crtOn=\(crtOn): missing 2.5 pt outer focus ring")
            let expectedSeparator = crtOn ? Ink.ground.rgba : Ink.cyan.rgba
            #expect(focusPrims.contains { $0.kind == .chamferRect && $0.borderColor == expectedSeparator && abs($0.borderWidth - 1.4) < 0.01 },
                    "crtOn=\(crtOn): missing inner focus separator")
            let baseLines = basePrims.filter { $0.kind == .lineSegment }.count
            let focusLines = focusPrims.filter { $0.kind == .lineSegment }.count
            #expect(focusLines - baseLines == 4, "crtOn=\(crtOn): expected 4 corner bracket lines")
        }
    }

    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_CRT_PREVIEW_DIR"] != nil))
    func renderCRTPanelPreviews() async throws {
        let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_CRT_PREVIEW_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for lang in [L10n.Language.en, .ko] {
            try await L10n.withLocale(lang.rawValue) {
                for width: CGFloat in [320, 380] {
                    for crtOn in [true, false] {
                        var screen = try PanelFixtures.processScreen()
                        screen.crtEffectEnabled = crtOn
                        let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: width, height: S.panelHeight),
                                                      stratum: .system, pinnedPhase: 0, standalone: true, language: lang)
                        let effect: CRTScreenEffect = crtOn ? .screen(glitch: 0, time: 0, options: .init()) : .off
                        let image = try await PanelFixtures.renderPanel(state, effect: effect, scale: 2)
                        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                        let name = "cydeck_\(lang.rawValue)_\(Int(width))_crt_\(crtOn ? "on" : "off").png"
                        try png.write(to: dir.appendingPathComponent(name), options: .atomic)
                        print(dir.appendingPathComponent(name).path)
                    }
                }
            }
        }
        // Crowded 320 pt preview: Back ON + culprit dot + 15 orphans (`▲15`) + CRT ON/OFF.
        try await L10n.withLocale("en") {
            let now = Date(timeIntervalSince1970: 650_000_000)
            let ended = LineageIdentity(pid: 90, startToken: "649990000")
            let mib: UInt64 = 1_048_576
            var orphanRows: [OrphanReport.Row] = []
            for i in 0..<15 {
                let pid = Int32(7300 + i)
                let token = String(649_995_000 + i)
                let memory = UInt64(100 + i) * mib
                orphanRows.append(OrphanReport.Row(pid: pid, startToken: token, name: "orphaned-node-\(i)",
                                                   memoryBytes: memory, cpuSeconds: Double(i) * 3.1,
                                                   startedAt: now.addingTimeInterval(-5000), session: "claude-7f3a",
                                                   endedAt: now.addingTimeInterval(-240), endedAfter: nil, agent: ended))
            }
            for crtOn in [true, false] {
                var screen = try PanelFixtures.processScreen()
                screen.orphans = OrphanReport(observedAt: now, coverageSince: now.addingTimeInterval(-2 * 86400),
                                              coverageGaps: 1, processes: orphanRows)
                screen.crtEffectEnabled = crtOn
                let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: 320, height: S.panelHeight),
                                              stratum: .system, canGoBack: true, pinnedPhase: 0, standalone: true, language: .en)
                let effect: CRTScreenEffect = crtOn ? .screen(glitch: 0, time: 0, options: .init()) : .off
                let image = try await PanelFixtures.renderPanel(state, effect: effect, scale: 2)
                let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                let name = "cydeck_en_320_crowded_back_crt_\(crtOn ? "on" : "off").png"
                try png.write(to: dir.appendingPathComponent(name), options: .atomic)
                print(dir.appendingPathComponent(name).path)
            }
        }
    }
}
