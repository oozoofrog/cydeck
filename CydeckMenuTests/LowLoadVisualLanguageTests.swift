import AppKit
import Combine
import CydeckCore
import Foundation
import simd
import Swiftal
import Testing
@testable import CydeckMenu

/// HUD window that always reports itself exposed, as a visible HUD does.
private final class ExposedHUDPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

/// Clock shared by a host and the assertions.
@MainActor
private final class PaceClock {
    var now = GPUMotionClock.now()
}

/// Verification suite for `docs/design/LOW_LOAD_VISUAL_LANGUAGE.md` (v1.1).
@MainActor
struct LowLoadVisualLanguageTests {
    /// Fixture screen with a chosen fan speed and CPU / GPU use. Memory stays at the fixture's 61 %.
    private func screen(_ appearance: PanelAppearance = .cydeck, style: OverlayStyle = .xray, fanRPM: Double? = nil,
                        cpu: Double? = nil, gpu: Double? = nil) throws -> ScreenSnapshot {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = appearance
        screen.overlayOptions.style = style
        if var sample = screen.sample {
            if let fanRPM, var sensors = sample.sensors {
                for i in sensors.fans.indices { sensors.fans[i].rpm = fanRPM }
                sample.sensors = sensors
            }
            if let cpu { sample.cpu.usagePercent = cpu }
            if let gpu { sample.gpu?.usagePercent = gpu }
            screen.sample = sample
        }
        return screen
    }

    private func options(_ load: LoadTier, pace: Int = LoadPace.nominal) -> DisplayOptions {
        var options = DisplayOptions()
        options.load = load
        options.pace = pace
        return options
    }

    private func hudState(_ options: DisplayOptions, style: OverlayStyle = .xray,
                          fanRPM: Double? = nil) throws -> SwiftalOverlayState {
        let screen = try screen(style: style, fanRPM: fanRPM)
        let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false, options: options)
        var bank = FanRotorBank()
        let fans = MacAnatomyLayout(presentation.formFactor).fans.count
        bank.update(fanCount: fans, readings: presentation.cutaway, allowMotion: options.loops, at: 0)
        return SwiftalOverlayState(presentation: presentation, theme: Theme(options: options), fanRotors: bank.rotors)
    }

    private func hudScene(_ options: DisplayOptions, style: OverlayStyle = .xray,
                          fanRPM: Double? = nil) async throws -> RenderScene {
        let state = try hudState(options, style: style, fanRPM: fanRPM)
        return await SwiftalEngine(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport, scale: 2,
                             clearColor: .clear).buildScene()
    }

    /// The renderer's own rule for a scene that never lets the display link rest.
    private func endless(_ scene: RenderScene) -> Bool {
        scene.primitives.contains { item in
            item.motion.isAnimated || (item.effect.map { $0.duration <= 0 && $0.speed != 0 } ?? false)
        }
    }

    // MARK: - Pace

    @Test func paceMapsLoadToSpeedAndNeverBelowIdle() {
        #expect(LoadPace.target(score: 0) == 0 && LoadPace.target(score: LoadPace.idleScore) == 0)
        #expect(LoadPace.target(score: LoadPace.nominalScore) == LoadPace.nominal)
        // Load at and beyond the elevated band never slows the works.
        #expect(LoadPace.target(score: 100) == LoadPace.nominal)
        #expect(abs(LoadPace.rate(level: 0) - LoadPace.idleRate) < 1e-6 && LoadPace.rate(level: LoadPace.nominal) == 1)
        let rates = (0...LoadPace.nominal).map(LoadPace.rate(level:))
        #expect(zip(rates, rates.dropFirst()).allSatisfy { $0 < $1 })
        // Every level is the same relative change of speed.
        let steps = zip(rates, rates.dropFirst()).map { $1 / $0 }
        #expect(steps.allSatisfy { abs($0 - steps[0]) < 1e-4 })
    }

    @Test func paceCoastsDownOneLevelAtATimeAndAnswersASpikeFaster() {
        var pace = LoadPace()
        #expect(pace.update(score: 100, at: 0) == LoadPace.nominal)
        // A second evaluation inside the slew window changes nothing.
        #expect(pace.update(score: 0, at: 0.2) == LoadPace.nominal)
        var levels: [Int] = []
        for second in 1...10 { levels.append(pace.update(score: 0, at: Double(second))) }
        #expect(levels == [7, 6, 5, 4, 3, 2, 1, 0, 0, 0])
        levels = []
        for second in 11...14 { levels.append(pace.update(score: 100, at: Double(second))) }
        #expect(levels == [3, 6, 8, 8])
    }

    @Test func tiersGateLoopsAndStillness() {
        #expect(options(.active).loops && !options(.active).still)
        #expect(!options(.stasis).loops && options(.stasis).still)
        var reduced = options(.active, pace: 2)
        reduced.reduceMotion = true
        #expect(!reduced.loops && reduced.still)
    }

    @Test(arguments: OverlayStyle.allCases)
    func lowLoadKeepsTheLoopAndOnlyStasisLocksIt(style: OverlayStyle) async throws {
        if style == .xray {
            // The fan keeps its full-rate loop at every pace. Lower load is never fewer frames.
            for pace in [0, 4, LoadPace.nominal] {
                let activeScene = try await hudScene(options(.active, pace: pace), style: style, fanRPM: 1100)
                #expect(endless(activeScene))
            }
        }
        let stasisScene = try await hudScene(options(.stasis), style: style, fanRPM: 1800)
        #expect(!endless(stasisScene))
    }

    // MARK: - Hosts

    @Test func hudKeepsTheFullLoopRateAndOnlyRepacesItsWorks() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)
        OverlayHUDOptions(isEnabled: true, style: .xray).save(to: defaults)
        // Mean of CPU, GPU and memory (61 %): 24 at rest, 59 when busy.
        let idle = try #require(try screen(fanRPM: 0, cpu: 6, gpu: 5).sample)
        let busy = try #require(try screen(fanRPM: 0, cpu: 62, gpu: 54).sample)
        let current = Box(busy)
        let model = AppModel(directory: directory, defaults: defaults,
                             lanes: .init(fast: { await current.value }, processes: { _ in .init() }),
                             activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in }))
        try await waitUntil(seconds: 20) { model.screen.sample != nil }
        let window = ExposedHUDPanel()
        let deck = DeckHost(model: model, theme: Theme(), window: window)
        let clock = PaceClock()
        deck.loadClock = { clock.now }
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { window.orderOut(nil); deck.hide() }
        deck.restore()
        try await waitUntil(seconds: 20) { window.isVisible && deck.hostingView != nil }
        let host = try #require(deck.hostingView)
        #expect(deck.loadTier == .active && deck.paceLevel == LoadPace.nominal)

        func sample(until condition: () -> Bool) async throws {
            // Generous: heavy suites running in parallel can hold the main actor for seconds.
            let deadline = ContinuousClock.now + .seconds(30)
            while !condition(), ContinuousClock.now < deadline {
                clock.now += 1
                model.refresh()
                try await Task.sleep(for: .milliseconds(60))
            }
            try #require(condition())
        }
        // The load falls: the pace coasts down to idle. The tier and the loop rate never change.
        await current.set(idle)
        var seen: Set<Int> = []
        try await sample {
            seen.insert(deck.paceLevel)
            return deck.paceLevel == 0
        }
        #expect(seen.isSuperset(of: Set(0..<LoadPace.nominal)))
        #expect(deck.loadTier == .active && host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
        await current.set(busy)
        try await sample { deck.paceLevel == LoadPace.nominal }
        #expect(deck.loadTier == .active && host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
    }

    @Test func reduceMotionHoldsTheHUDInStasisOnDemand() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)
        OverlayHUDOptions(isEnabled: true, style: .xray).save(to: defaults)
        let sample = try #require(try screen(.cydeck, fanRPM: 1800).sample)
        let model = AppModel(directory: directory, defaults: defaults,
                             lanes: .init(fast: { sample }, processes: { _ in .init() }),
                             activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in }))
        try await waitUntil(seconds: 20) { model.screen.sample != nil }
        let window = ExposedHUDPanel()
        let deck = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { window.orderOut(nil); deck.hide() }
        deck.restore()
        try await waitUntil(seconds: 20) { window.isVisible && deck.hostingView != nil }
        let host = try #require(deck.hostingView)
        #expect(deck.loadTier == .stasis && host.frameRatePolicy == .onDemand)
        await host.engine.waitUntilIdle()
        #expect(!endless(try #require(host.engine.latestScene)))
    }

    @Test func panelCadenceAndOverrideRange() {
        #expect(Motion.openPanelFPS == 30)
        #expect(Motion.transitionFPS == 30)
        #expect(Motion.loopFPS == 60)
        #expect(PanelHost.configuredPanelFPS(from: ["CYDECK_OVERLAY_FPS": "45"]) == nil)
        for fps in [1, 30, 45, 60, 120] {
            #expect(PanelHost.configuredPanelFPS(from: ["CYDECK_PANEL_FPS": String(fps)]) == fps)
        }
        for raw in ["", "abc", "30.5", "-1", "0", "121"] {
            #expect(PanelHost.configuredPanelFPS(from: ["CYDECK_PANEL_FPS": raw]) == nil)
        }
    }

    @Test(arguments: [nil, "invalid", "0", "121"] as [String?])
    func cydeckPowerOnReturnsToTheDefaultPanelRate(_ raw: String?) async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "power-on", model: fixture.model, theme: Theme(),
                              environment: raw.map { ["CYDECK_PANEL_FPS": $0] } ?? [:], confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen())
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        try #require(panel.activeCRT?.kind == .powerOn && panel.shift == nil)
        #expect(host.frameRatePolicy == .capped(60))
        try await waitUntil { panel.activeCRT == nil }
        #expect(host.frameRatePolicy == .capped(30))
    }

    @Test func cydeckThemeShiftKeepsFullRateUntilTheTubeSettles() async throws {
        let fixture = try ThemeHostFixture(.cydeck)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let panel = PanelHost(id: "shift", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.allowsThemeShift = { true }
        panel.open(on: nil, suppressCRTTransition: true)
        defer { panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        #expect(host.frameRatePolicy == .capped(30))
        panel.chooseAppearance(.dem)
        try #require(panel.shift?.phase == .leaving && panel.appearance == .cydeck && panel.activeCRT == nil)
        #expect(host.frameRatePolicy == .capped(60))
        // Reverse before the board takes over to exercise both halves of the CYDECK slide.
        panel.chooseAppearance(.cydeck)
        try #require(panel.shift?.phase == .entering && panel.appearance == .cydeck)
        #expect(host.frameRatePolicy == .capped(60))
        try await waitUntil { panel.shift == nil }
        #expect(host.frameRatePolicy == .capped(30))
    }

    @Test(arguments: PanelAppearance.allCases)
    func panelOverrideYieldsToFlightAndSuspension(_ appearance: PanelAppearance) async throws {
        let fixture = try ThemeHostFixture(appearance)
        defer { fixture.tearDown() }
        let panel = PanelHost(id: "fps", model: fixture.model, theme: Theme(),
                              environment: ["CYDECK_PANEL_FPS": "45"], confirm: { _, _ in })
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen(appearance))
        panel.open(on: nil)
        defer { panel.close() }
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        #expect(host.frameRatePolicy == .capped(45))
        if appearance == .cydeck {
            panel.setDeck(SwiftalDeckLayer(expansion: 0.5, hud: try hudState(options(.active)),
                                           targets: await panel.extractMorphTargets()))
            #expect(host.frameRatePolicy == .capped(120))
            panel.setDeck(SwiftalDeckLayer())
            #expect(host.frameRatePolicy == .capped(45))
        } else {
            var busy = try screen(.dem, cpu: 95, gpu: 95)
            source.send(busy)
            #expect(host.frameRatePolicy == .capped(45))
            busy.sample?.cpu.pCorePercent = 100
            source.send(busy)
            panel.lowPower = true
            #expect(!host.animationSuspended && host.frameRatePolicy == .capped(45))
            source.send(try screen(.dem))
        }
        panel.lowPower = true
        #expect(host.frameRatePolicy == .onDemand)
        panel.lowPower = false
        panel.settings(Theme(options: .init(reduceMotion: true)))
        #expect(host.frameRatePolicy == .onDemand)
    }

    @Test(arguments: PanelAppearance.allCases)
    func mainPanelFollowsTheSamePaceAndLocksOnlyInLowPower(_ appearance: PanelAppearance) async throws {
        let fixture = try ThemeHostFixture(appearance)
        defer { fixture.tearDown() }
        let clock = PaceClock()
        let panel = PanelHost(id: "low-load", model: fixture.model, theme: Theme(),
                              clock: { clock.now }, environment: [:], confirm: { _, _ in })
        var revision: UInt64 = 0
        let source = CurrentValueSubject<ScreenSnapshot, Never>(try screen(appearance, cpu: 62, gpu: 54))
        panel.open(on: nil)
        panel.crt.snapOpen()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        defer { panel.close() }
        func sample(cpu: Double, gpu: Double) async throws {
            clock.now += 1
            revision += 1
            var snapshot = try screen(appearance, cpu: cpu, gpu: gpu)
            snapshot.revision = revision
            source.send(snapshot)
            let sent = revision
            try await waitUntil(seconds: 20) { panel.appliedData?.screen.revision == sent }
        }
        try await sample(cpu: 62, gpu: 54)
        let host = try #require(panel.swiftalHostView)
        #expect(panel.loadTier == .active && panel.paceLevel == LoadPace.nominal)

        // The load falls one level per sample down to idle, and the loops stay on.
        var levels: [Int] = []
        for _ in 0..<9 {
            try await sample(cpu: 6, gpu: 5)
            levels.append(panel.paceLevel)
        }
        #expect(levels == [7, 6, 5, 4, 3, 2, 1, 0, 0])
        #expect(panel.loadTier == .active)
        try await waitUntil { host.frameRatePolicy == .capped(30) }
        await host.engine.waitUntilIdle()
        #expect(endless(try #require(host.engine.latestScene)))

        // A spike is answered faster than the coast-down.
        try await sample(cpu: 100, gpu: 100)
        #expect(panel.paceLevel == 3)
        try await sample(cpu: 100, gpu: 100)
        try await sample(cpu: 100, gpu: 100)
        #expect(panel.paceLevel == LoadPace.nominal)
        // A spike can start a brief CRT impact / spike quicken burst. Check the sustained rate after it ends.
        try await waitUntil { panel.activeCRT == nil && host.frameRatePolicy == .capped(appearance == .dem ? 60 : 30) }
        #expect(host.frameRatePolicy == .capped(appearance == .dem ? 60 : 30))

        // Low Power Mode locks the panel at once, and lifts back to the active tier.
        panel.lowPower = true
        #expect(panel.loadTier == .stasis)
        await host.engine.waitUntilIdle()
        #expect(!endless(try #require(host.engine.latestScene)))
        panel.lowPower = false
        #expect(panel.loadTier == .active)
    }

    // MARK: - Evidence

    /// Optional 18-second film of the HUD (`CYDECK_LOW_LOAD_FILM=<directory>`), as PNG frames at
    /// 60 fps: a busy Mac comes to rest and its fan and works slow down, a spike speeds them up, then stasis.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_LOW_LOAD_FILM"] != nil))
    func filmLoadFallingAndRising() async throws {
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_LOW_LOAD_FILM"]))
        let renderer = try MetalBackgroundRenderer()
        // One telemetry sample per second: CPU %, GPU %, fan RPM.
        let samples: [(cpu: Double, gpu: Double, rpm: Double)] = [
            (62, 54, 4200), (62, 54, 4200), (6, 5, 3600), (6, 5, 3000), (6, 5, 2500), (6, 5, 2100),
            (6, 5, 1700), (6, 5, 1400), (6, 5, 1200), (6, 5, 1050), (6, 5, 1000), (6, 5, 1000),
            (62, 54, 1800), (62, 54, 3000), (62, 54, 4200), (62, 54, 4200), (62, 54, 4200), (62, 54, 4200),
        ]
        let stasisFrom = 16
        let directory = root.appendingPathComponent("cydeck")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var bank = FanRotorBank()
        var pace = LoadPace()
        var second = -1
        var scene: RenderScene?
        for frame in 0..<(samples.count * 60) {
            let time = Double(frame) / 60
            while second + 1 <= Int(time) {
                second += 1
                let now = samples[second]
                let snapshot = try screen(fanRPM: now.rpm, cpu: now.cpu, gpu: now.gpu)
                var tier = options(second >= stasisFrom ? .stasis : .active)
                let probe = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: tier)
                tier.pace = pace.update(score: probe.strain.score, at: Double(second))
                let presentation = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: tier)
                let fans = MacAnatomyLayout(presentation.formFactor).fans.count
                bank.update(fanCount: fans, readings: presentation.cutaway, allowMotion: tier.loops,
                            blades: SwiftalMacSchematic.bladeCount,
                            at: Double(second))
                let state = SwiftalOverlayState(presentation: presentation, theme: Theme(options: tier),
                                                fanRotors: bank.rotors)
                scene = await SwiftalEngine(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport, scale: 3,
                                         clearColor: RGB(hex: 0x10131A).rgba).buildScene()
            }
            let image = try await renderer.renderOffscreen(scene: try #require(scene), animationClock: time)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent(String(format: "frame-%04d.png", frame)))
        }
    }
}
