import AppKit
import Combine
import CydeckCore
import Foundation
import os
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

@MainActor
private func waitUntil(seconds: Double = 20, sourceLocation: SourceLocation = #_sourceLocation,
                       _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(condition(), sourceLocation: sourceLocation)
}

/// Verification suite for `docs/design/LOW_LOAD_VISUAL_LANGUAGE.md` (v1.1).
@MainActor
struct LowLoadVisualLanguageTests {
    /// Fixture screen with a chosen fan speed and CPU / GPU use. Memory stays at the fixture's 61 %.
    private func screen(_ appearance: PanelAppearance, style: OverlayStyle = .xray, fanRPM: Double? = nil,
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

    private func hudState(_ appearance: PanelAppearance, _ options: DisplayOptions, style: OverlayStyle = .xray,
                          fanRPM: Double? = nil) throws -> SwiftalOverlayState {
        let screen = try screen(appearance, style: style, fanRPM: fanRPM)
        let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false, options: options)
        var bank = FanRotorBank()
        let fans = presentation.historyBoard?.fanCount ?? MacAnatomyLayout(presentation.formFactor).fans.count
        bank.update(fanCount: fans, readings: presentation.cutaway, allowMotion: options.loops, at: 0)
        return SwiftalOverlayState(presentation: presentation, theme: Theme(options: options), fanRotors: bank.rotors)
    }

    private func hudScene(_ appearance: PanelAppearance, _ options: DisplayOptions, style: OverlayStyle = .xray,
                          fanRPM: Double? = nil) throws -> RenderScene {
        let state = try hudState(appearance, options, style: style, fanRPM: fanRPM)
        return SwiftalEngine(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport, scale: 2,
                             clearColor: .clear).buildSceneSync()
    }

    /// The renderer's own rule for a scene that never lets the display link rest.
    private func endless(_ scene: RenderScene) -> Bool {
        scene.primitives.contains { item in
            item.motion.isAnimated || (item.effect.map { $0.duration <= 0 && $0.speed != 0 } ?? false)
        }
    }

    private func turn(_ a: Float, _ b: Float) -> Float { abs(remainder(a - b, 2 * .pi)) }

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
        #expect(!reduced.loops && reduced.still && reduced.restPose == .brake)
        // A locked train carries no pace. A running one keeps the level of its surface.
        #expect(reduced.historyPace == LoadPace.nominal && options(.active, pace: 2).historyPace == 2)
        #expect(options(.active).restPose == .lifted && options(.stasis).restPose == .brake)
    }

    @Test(arguments: PanelAppearance.allCases, OverlayStyle.allCases)
    func lowLoadKeepsTheLoopAndOnlyStasisLocksIt(_ appearance: PanelAppearance, style: OverlayStyle) throws {
        if appearance == .his || style == .xray {
            // The fan keeps its full-rate loop at every pace. Lower load is never fewer frames.
            for pace in [0, 4, LoadPace.nominal] {
                #expect(endless(try hudScene(appearance, options(.active, pace: pace), style: style, fanRPM: 1100)))
            }
        }
        #expect(!endless(try hudScene(appearance, options(.stasis), style: style, fanRPM: 1800)))
    }

    // MARK: - Deus Ex

    @Test func deusExTrainSlowsWithLoadWithoutSteppingOrLosingItsTooth() throws {
        var drive = HistoryDrive()
        let wheel = "his.train.drive"
        let nominal = try hudScene(.his, options(.active))
        #expect(nominal.spatialLayers.contains { $0.id == "his.train.shafts" })
        _ = drive.advance(nominal, at: 0)
        let period = 36 * HistoryDrive.secondsPerTooth
        var flight = try #require(drive.flights[wheel])
        #expect(flight.timeline.repeats && flight.timeline.curve == .linear && abs(flight.timeline.duration - period) < 1e-4)
        let open = try #require(drive.flights[HistoryRestPawl.upID])
        #expect(abs(open.to.rotationEuler.z - HistoryRestPawl.liftRadians) < 0.0001)

        // Each new pace re-times the same endless turn from the angle the wheel shows at that instant.
        var now = 0.0
        for level in [6, 3, 0, 5, LoadPace.nominal] {
            now += 1.37
            let scene = try hudScene(.his, options(.active, pace: level))
            let id = level == LoadPace.nominal ? "his.train.shafts" : "his.train.shafts.pace.\(level)"
            #expect(scene.spatialLayers.contains { $0.id == id })
            let shown = flight.transform(at: now).rotationEuler.z
            let commands = drive.advance(scene, at: now)
            #expect(!commands.isEmpty && commands.allSatisfy { $0.timeline.repeats && $0.timeline.curve == .linear })
            let next = try #require(drive.flights[wheel])
            #expect(turn(next.from.rotationEuler.z, shown) < 0.001, "level \(level)")
            #expect(abs(next.timeline.duration - period / LoadPace.rate(level: level)) < 1e-3)
            #expect(abs(abs(next.to.rotationEuler.z - next.from.rotationEuler.z) - 2 * .pi) < 1e-4)
            // The pawl stays clear of the teeth: the train never stops for a lower load.
            #expect(drive.flights[HistoryRestPawl.upID] == open)
            // The same pace redraws without restarting anything.
            #expect(drive.advance(scene, at: now + 0.5).isEmpty)
            flight = next
        }
        // The slowest pace is the idle rate, still a continuous turn.
        #expect(abs(period / LoadPace.rate(level: 0) - period / LoadPace.idleRate) < 1e-3)
    }

    @Test func deusExMainPanelCaseAndBoardShareThePace() throws {
        let snapshot = try screen(.his)
        let state = SwiftalPanelState(data: PanelData(snapshot), theme: Theme(options: options(.active, pace: 2)),
                                      size: CGSize(width: 320, height: 760))
        let scene = SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(snapshot)),
                                  viewport: Size2D(width: 320, height: 760), scale: 2).buildSceneSync()
        #expect(scene.spatialLayers.contains { $0.id == "his.case.live.pace.2" })
        #expect(scene.spatialLayers.contains { $0.id == "his.train.shafts.pace.2" })
        var drive = HistoryDrive()
        _ = drive.advance(scene, at: 0)
        let rate = LoadPace.rate(level: 2)
        let wheel = try #require(drive.flights["his.train.drive"])
        #expect(abs(wheel.timeline.duration - 36 * HistoryDrive.secondsPerTooth / rate) < 1e-3)
        // Every continuous part of the case turns at the same pace as the board.
        let endless = drive.flights.values.filter { $0.timeline.repeats }
        #expect(endless.count > 4 && endless.contains { $0.id.hasPrefix("his.case.") })
        let nominal = SwiftalEngine(
            root: SwiftalMainPanelView(state: SwiftalPanelState(data: PanelData(snapshot), theme: Theme(),
                                                                size: CGSize(width: 320, height: 760)),
                                       streams: .init(snapshot)),
            viewport: Size2D(width: 320, height: 760), scale: 2).buildSceneSync()
        var reference = HistoryDrive()
        _ = reference.advance(nominal, at: 0)
        for flight in endless {
            let base = try #require(reference.flights[flight.id])
            #expect(abs(flight.timeline.duration - base.timeline.duration / rate) < 1e-3, "\(flight.id)")
        }
    }

    @Test func deusExStasisLocksTheTrainUnderASeatedBrakeAndWakesByLiftingIt() throws {
        var drive = HistoryDrive()
        _ = drive.advance(try hudScene(.his, options(.active, pace: 2)), at: 0)
        let scene = try hudScene(.his, options(.stasis, pace: 2))
        #expect(scene.spatialLayers.contains { $0.id == "his.train.still" })
        _ = drive.advance(scene, at: 5)
        #expect(drive.flights.values.allSatisfy { !$0.timeline.repeats && $0.timeline.duration == 0 })
        #expect(drive.flights[HistoryRestPawl.upID]?.to.rotationEuler.z == 0)
        let locked = try #require(drive.flights["his.train.drive"]).to.rotationEuler.z

        let wake = drive.advance(try hudScene(.his, options(.active, pace: 2)), at: 9)
        let resumed = try #require(drive.flights["his.train.drive"])
        #expect(resumed.timeline.repeats && turn(resumed.from.rotationEuler.z, locked) < 0.001)
        let lift = try #require(wake.first { $0.id == HistoryRestPawl.upID })
        #expect(lift.from.rotationEuler.z == 0 && abs(lift.to.rotationEuler.z - HistoryRestPawl.liftRadians) < 0.0001)
        #expect(lift.timeline.duration > 0 && !lift.timeline.repeats)
    }

    // MARK: - Hosts

    @Test(arguments: PanelAppearance.allCases)
    func hudKeepsTheFullLoopRateAndOnlyRepacesItsWorks(_ appearance: PanelAppearance) async throws {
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
        let idle = try #require(try screen(appearance, fanRPM: 0, cpu: 6, gpu: 5).sample)
        let busy = try #require(try screen(appearance, fanRPM: 0, cpu: 62, gpu: 54).sample)
        let current = OSAllocatedUnfairLock(initialState: busy)
        let model = AppModel(directory: directory, defaults: defaults,
                             lanes: .init(fast: { current.withLock { $0 } }, processes: { _ in .init() }),
                             activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in }))
        model.setPanelAppearance(appearance)
        try await waitUntil { model.screen.sample != nil }
        let window = ExposedHUDPanel()
        let deck = DeckHost(model: model, theme: Theme(), window: window)
        let clock = PaceClock()
        deck.loadClock = { clock.now }
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { window.orderOut(nil); deck.hide() }
        deck.restore()
        try await waitUntil { window.isVisible && deck.hostingView != nil }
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
        current.withLock { $0 = idle }
        var seen: Set<Int> = []
        try await sample {
            seen.insert(deck.paceLevel)
            return deck.paceLevel == 0
        }
        #expect(seen.isSuperset(of: Set(0..<LoadPace.nominal)))
        #expect(deck.loadTier == .active && host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
        await host.engine.waitUntilIdle()
        let resting = try #require(host.engine.latestScene)
        if appearance == .his {
            // The fan is at 0 RPM and the load is at rest, and the works still turn at the full loop rate.
            #expect(resting.spatialLayers.contains { $0.id == "his.train.shafts.pace.0" })
            try await Task.sleep(for: .milliseconds(400))
            #expect(host.metalView.renderer.isAnimating)
        }
        current.withLock { $0 = busy }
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
        try await waitUntil { model.screen.sample != nil }
        let window = ExposedHUDPanel()
        let deck = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { window.orderOut(nil); deck.hide() }
        deck.restore()
        try await waitUntil { window.isVisible && deck.hostingView != nil }
        let host = try #require(deck.hostingView)
        #expect(deck.loadTier == .stasis && host.frameRatePolicy == .onDemand)
        await host.engine.waitUntilIdle()
        #expect(!endless(try #require(host.engine.latestScene)))
    }

    @Test(arguments: PanelAppearance.allCases)
    func mainPanelFollowsTheSamePaceAndLocksOnlyInLowPower(_ appearance: PanelAppearance) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = PaceClock()
        let panel = PanelHost(id: "low-load", model: AppModel(directory: directory), theme: Theme(),
                              clock: { clock.now }, confirm: { _, _ in })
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
            try await waitUntil { panel.appliedData?.screen.revision == sent }
        }
        try await sample(cpu: 62, gpu: 54)
        let host = try #require(panel.swiftalHostView)
        #expect(panel.loadTier == .active && panel.paceLevel == LoadPace.nominal)

        // The load falls: one level per sample down to idle, at the same loop rate, and the loops stay on.
        var levels: [Int] = []
        for _ in 0..<9 {
            try await sample(cpu: 6, gpu: 5)
            levels.append(panel.paceLevel)
        }
        #expect(levels == [7, 6, 5, 4, 3, 2, 1, 0, 0])
        #expect(panel.loadTier == .active && host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
        await host.engine.waitUntilIdle()
        #expect(endless(try #require(host.engine.latestScene)))

        // A spike is answered faster than the coast-down.
        try await sample(cpu: 100, gpu: 100)
        #expect(panel.paceLevel == 3)
        try await sample(cpu: 100, gpu: 100)
        try await sample(cpu: 100, gpu: 100)
        #expect(panel.paceLevel == LoadPace.nominal)

        // Low Power Mode locks the panel at once, and lifts back to the active tier.
        panel.lowPower = true
        #expect(panel.loadTier == .stasis)
        await host.engine.waitUntilIdle()
        #expect(!endless(try #require(host.engine.latestScene)))
        panel.lowPower = false
        #expect(panel.loadTier == .active)
    }

    // MARK: - Evidence

    /// Optional 18-second film of each theme's HUD (`CYDECK_LOW_LOAD_FILM=<directory>`), as PNG frames at
    /// 60 fps: a busy Mac comes to rest and its fan and works slow down, a spike speeds them up, then stasis.
    /// `CYDECK_HIS_SEED` pins the Deus Ex works.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_LOW_LOAD_FILM"] != nil))
    func filmLoadFallingAndRising() throws {
        let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CYDECK_LOW_LOAD_FILM"]))
        let renderer = try MetalBackgroundRenderer()
        // One telemetry sample per second: CPU %, GPU %, fan RPM.
        let samples: [(cpu: Double, gpu: Double, rpm: Double)] = [
            (62, 54, 4200), (62, 54, 4200), (6, 5, 3600), (6, 5, 3000), (6, 5, 2500), (6, 5, 2100),
            (6, 5, 1700), (6, 5, 1400), (6, 5, 1200), (6, 5, 1050), (6, 5, 1000), (6, 5, 1000),
            (62, 54, 1800), (62, 54, 3000), (62, 54, 4200), (62, 54, 4200), (62, 54, 4200), (62, 54, 4200),
        ]
        let stasisFrom = 16
        for appearance in PanelAppearance.allCases {
            let directory = root.appendingPathComponent("\(appearance)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var bank = FanRotorBank()
            var drive = HistoryDrive()
            var pace = LoadPace()
            var second = -1
            var scene: RenderScene?
            for frame in 0..<(samples.count * 60) {
                let time = Double(frame) / 60
                while second + 1 <= Int(time) {
                    second += 1
                    let now = samples[second]
                    let snapshot = try screen(appearance, fanRPM: now.rpm, cpu: now.cpu, gpu: now.gpu)
                    var tier = options(second >= stasisFrom ? .stasis : .active)
                    let probe = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: tier)
                    tier.pace = pace.update(score: probe.strain.score, at: Double(second))
                    let presentation = OverlayPresentation(screen: snapshot, agentActiveRecently: false, options: tier)
                    let fans = presentation.historyBoard?.fanCount ?? MacAnatomyLayout(presentation.formFactor).fans.count
                    bank.update(fanCount: fans, readings: presentation.cutaway, allowMotion: tier.loops,
                                blades: SwiftalMacSchematic.bladeCount(onBoard: presentation.historyBoard != nil),
                                at: Double(second))
                    let state = SwiftalOverlayState(presentation: presentation, theme: Theme(options: tier),
                                                    fanRotors: bank.rotors)
                    let next = SwiftalEngine(root: SwiftalOverlayHUDView(state: state), viewport: state.viewport, scale: 3,
                                             clearColor: RGB(hex: 0x10131A).rgba).buildSceneSync()
                    _ = drive.advance(next, at: Double(second))
                    scene = next
                }
                let image = try renderer.renderOffscreen(scene: try #require(scene), animationClock: time,
                                                         spatialTransitions: Array(drive.flights.values))
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try data.write(to: directory.appendingPathComponent(String(format: "frame-%04d.png", frame)))
            }
        }
    }
}
