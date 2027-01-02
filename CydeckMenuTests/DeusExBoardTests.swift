import AppKit
import Combine
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

private final class ExposedDeckPanel: CydeckDeckPanel {
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

/// The closed DEM panel shows `B1`, `B2` and the three keys of its screens. It has no HUD, no strata and no update art.
@MainActor
struct DeusExBoardTests {
    /// `B1`, the six `B2` tiles, the three outer keys, and the six top-process index plaques beneath the 6 o'clock PTO boss.
    nonisolated static let identifiers = ["history.b1"] + MetricID.allCases.map { "history.b2." + $0.rawValue }
        + HistoryPlinthScreen.allCases.map { "history.key." + $0.rawValue }
        + HistoryTopProcessPlate.zones.map(HistoryTopProcessPlate.accessibilityID(for:))
    nonisolated static let meshes = ["history.b1", "history.b2"]

    private func key(_ characters: String, keyCode: UInt16 = 0, _ flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: characters, charactersIgnoringModifiers: "ᅵ", // a Korean input source
                                      isARepeat: false, keyCode: keyCode))
    }

    private func state(width: CGFloat, language: L10n.Language, zones: Bool = false,
                       options: DisplayOptions = .init(), formFactor: MacFormFactor = .macBookPro) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen(formFactor: formFactor)
        screen.panelAppearance = .dem
        screen.overlayOptions.isEnabled = true
        screen.debugZoneLabelsEnabled = zones
        return SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                 size: CGSize(width: width, height: HistoryBoard.panelHeight),
                                 pinnedPhase: 0, language: language)
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildScene()
    }

    private func identifiers(_ scene: RenderScene) -> [String] { scene.accessibilityNodes.compactMap(\.identifier) }

    private func expectUntruncated(_ scene: RenderScene, width: CGFloat) {
        for run in scene.textRuns {
            #expect(!run.text.hasSuffix("…"), "\(run.text)")
            let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
            #expect(measured <= run.frame.width + 0.5, "\(run.text) \(measured) in \(run.frame.width)")
        }
    }

    // MARK: - What DEM draws

    @Test(arguments: [320, 360, 380], [L10n.Language.ko, .en])
    func closedPanelHoldsOnlyTheBoardAndItsKeys(width: CGFloat, language: L10n.Language) async throws {
        let state = try state(width: width, language: language)
        let scene = await scene(state)
        #expect(identifiers(scene) == Self.identifiers)
        #expect(scene.meshes3D.map(\.id) == Self.meshes)
        #expect(scene.hitRegions.count == MetricID.allCases.count * 2 + HistoryPlinthScreen.allCases.count && scene.scrollRegions.isEmpty)
        #expect(!scene.primitives.isEmpty && scene.textRuns.contains { $0.text.contains("RPM") })
        expectUntruncated(scene, width: width)
    }

    @Test(arguments: PanelAppearance.allCases)
    func fansAdvanceCounterclockwise(_ appearance: PanelAppearance) async throws {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = appearance
        screen.overlayOptions.style = .xray
        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = [fan, fan]
        var panel = SwiftalPanelState(data: PanelData(screen), size: .init(width: 380, height: 760))
        var bank = FanRotorBank()
        bank.update(fanCount: 2, readings: panel.readings, allowMotion: true, at: 0)
        panel.fanRotors = bank.rotors
        var scenes = [await SwiftalEngine(root: SwiftalMainPanelView(state: panel, streams: .init(screen)),
                                    viewport: .init(width: 380, height: 760)).buildScene()]
        if appearance.allowsHUD {
            let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false, options: .init())
            let hud = SwiftalOverlayState(presentation: presentation, theme: Theme(), fanRotors: bank.rotors)
            scenes.append(await SwiftalEngine(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport).buildScene())
        }
        // The balance wheels of the DEM cores turn too, at their own rate.
        let speeds = Set(bank.rotors.map { abs($0.rate) })
        for scene in scenes {
            let blades = scene.primitives.filter { !$0.isFlowPoint && !$0.isSpinningPoint }
                .map(\.motion).filter { $0.isAnimated && speeds.contains(abs($0.rate)) }
            #expect(Set(blades.map(\.pivot)).count == 2)
            #expect(blades.allSatisfy { $0.rate < 0 })
        }
        bank.update(fanCount: 2, readings: panel.readings, allowMotion: false, at: 0.25)
        #expect(!bank.isSpinning)
    }

    @Test(arguments: [320, 360, 380], [L10n.Language.ko, .en])
    func debugZoneLabelsNameTheBoard(width: CGFloat, language: L10n.Language) async throws {
        let off = await scene(try state(width: width, language: language))
        let onState = try state(width: width, language: language, zones: true)
        let on = await scene(onState)
        let zones = HistoryZoneDebugOverlay.zones(for: onState)
        #expect(zones.count == 2)
        var badges: [Rect2D] = []
        for zone in zones {
            #expect(!off.textRuns.contains { $0.text == zone.title })
            let run = try #require(on.textRuns.first { $0.text == zone.title }, "missing \(zone.title)")
            #expect(run.frame.x >= 0 && run.frame.y >= 0 && run.frame.maxX <= Float(width)
                && run.frame.maxY <= Float(onState.size.height), "\(zone.title) \(run.frame)")
            // The solids cover flat text, so a title over a tile or rotor would vanish.
            let board = HistoryBoard(onState.data.screen.sample)
            let origin = Point2D(x: (Float(width) - HistoryBoard.size.width) / 2,
                                 y: HistoryPlinth.boardTop)
            for part in board.rotors + board.clusters + Array(board.packages.values) {
                var solid = Rect2D(part)
                solid.x += origin.x
                solid.y += origin.y
                let covered = run.frame.intersected(with: solid)
                #expect(covered.width <= 0 || covered.height <= 0, "\(zone.title)")
            }
            for other in badges {
                let overlap = run.frame.intersected(with: other)
                #expect(overlap.width <= 0 || overlap.height <= 0, "\(zone.title)")
            }
            badges.append(run.frame)
        }
        #expect(on.accessibilityNodes.count == off.accessibilityNodes.count)
        #expect(on.primitives.filter(\.motion.isAnimated).count == off.primitives.filter(\.motion.isAnimated).count)
    }

    @Test(arguments: [1, 5, 10])
    func narrowBanksKeepEachFansOwnReading(_ count: Int) async throws {
        var state = try state(width: 320, language: .en)
        var screen = state.data.screen
        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = (0..<count).map { i in
            var entry = fan
            entry.rpm = i == 0 ? 0 : 10000 + Double(i)
            return entry
        }
        state.data = PanelData(screen)
        let board = HistoryBoard(screen.sample)
        let runs = await scene(state).textRuns
        let rpmRuns = runs.filter { $0.text == "RPM" }
        #expect(rpmRuns.count == count)
        let originX = (320 - HistoryBoard.size.width) / 2
        let originY = HistoryPlinth.boardTop
        var fanFrames: [Rect2D] = []
        for (i, slot) in board.rotors.enumerated() {
            let tacho = HistoryTachometer(index: i, fan: state.readings.fans[i], slot: slot, turn: nil, contrast: false)
            let expected = String(i == 0 ? 0 : 10000 + i)
            let shifted = Rect2D(x: tacho.register.frame.x + originX - 1, y: tacho.register.frame.y + originY - 1,
                                 width: tacho.register.frame.width + 2, height: tacho.register.frame.height + 2)
            let digits = runs.filter { shifted.contains(Point2D(x: $0.frame.midX, y: $0.frame.midY)) }
                .sorted { $0.frame.x < $1.frame.x }
            #expect(digits.map(\.text).joined() == expected)
            for run in digits {
                #expect(CoreTextMeasurer.shared.measure(run.text, font: run.font).width <= run.frame.width + 0.1)
            }
            for other in fanFrames {
                let common = tacho.register.frame.intersected(with: other)
                #expect(common.width <= 0.01 || common.height <= 0.01, "fan \(i)")
            }
            fanFrames.append(tacho.register.frame)
        }
    }

    // MARK: - The live panel

    @Test func shortcutsReachSettingsAndZoneLabelsButNoChain() throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        let model = fixture.model
        var settingsOpened = 0
        let panel = PanelHost(id: "dem-keys", model: model, theme: Theme(options: .init(reduceMotion: true)),
                              openSettings: { settingsOpened += 1 }, confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.crt.snapOpen()
        panel.attachExposedContent()
        #expect(!model.debugZoneLabelsEnabled)
        #expect(panel.handleShortcut(try key("d")) && model.debugZoneLabelsEnabled)
        #expect(panel.handleShortcut(try key("D", [.command, .shift])) && !model.debugZoneLabelsEnabled)
        // `HistoryPlinthTests` follows 1 to 4 to the DEM screens. There is no chain to walk back.
        #expect(!panel.handleShortcut(try key("[")))
        #expect(!panel.handleShortcut(try key("\t", keyCode: 48, .control)))
        #expect(panel.handleShortcut(try key(",")) && settingsOpened == 1 && panel.isExposed)
    }

    @Test func lowPowerHoldsTheBoardStillWhileItsReadingsKeepUpdating() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-low", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        panel.lowPower = true
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        let still = try #require(host.engine.latestScene)
        #expect(identifiers(still) == Self.identifiers)
        #expect(!still.spatialLayers.contains { $0.id.hasPrefix(HistoryGlideDrive.prefix) })
        #expect(!still.primitives.contains { $0.motion.isAnimated })
        #expect(host.frameRatePolicy == .onDemand)

        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = [fan].map { var next = $0; next.rpm = 3210; return next }
        source.send(screen)
        try await waitUntil {
            guard let runs = host.engine.latestScene?.textRuns else { return false }
            let joined = runs.filter { $0.frame.y < 110 && $0.text.count == 1 && $0.text.first?.isNumber == true }
                .sorted { $0.frame.x < $1.frame.x }.map(\.text).joined()
            return joined == "3210"
        }
        #expect(host.engine.latestScene?.primitives.contains { $0.motion.isAnimated } == false)

        // A locked ring cannot say 100 %, so a full core runs away here too, until its load falls.
        screen.sample?.cpu.pCorePercent = 100
        source.send(screen)
        try await waitUntil { host.frameRatePolicy == .capped(Int(Motion.loopFPS)) }
        try await waitUntil { host.engine.latestScene?.spatialLayers.contains { $0.id.hasSuffix(HistoryMovementDrive.run) } == true }
        screen.sample?.cpu.pCorePercent = 40
        source.send(screen)
        try await waitUntil { host.frameRatePolicy == .onDemand }
        await host.engine.waitUntilIdle()
        #expect(host.engine.latestScene?.primitives.contains { $0.motion.isAnimated } == false)
    }

    /// PERF-005. A calm board draws half the frames, and all of them while a part or a figure moves.
    @Test func aCalmBoardDrawsHalfTheFramesUntilSomethingMoves() async throws {
        let calm = FrameRatePolicy.capped(30), full = FrameRatePolicy.capped(60)
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        func load(_ cpu: Double) {
            screen.sample?.cpu.usagePercent = cpu
            screen.sample?.cpu.pCorePercent = cpu
            screen.sample?.cpu.eCorePercent = cpu
        }
        load(12)
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-cadence", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        await host.engine.waitUntilIdle()
        try await waitUntil { host.frameRatePolicy == calm }

        load(34)
        source.send(screen)
        try await waitUntil { host.frameRatePolicy == full }
        try await waitUntil { host.frameRatePolicy == calm }

        for cpu in [80.0, 100] {
            load(cpu)
            source.send(screen)
            #expect(host.frameRatePolicy == full)
            try await Task.sleep(for: .seconds(1))
            #expect(host.frameRatePolicy == full, "\(cpu) % is no calm board")
        }
        load(12)
        source.send(screen)
        try await waitUntil { host.frameRatePolicy == calm }

        // A flight started while the board is busy still holds 60 fps if the board becomes calm mid-flight.
        screen.sample?.cpu.usagePercent = 75
        screen.sample?.cpu.pCorePercent = 78
        screen.sample?.cpu.eCorePercent = 12
        source.send(screen)
        try await waitUntil { host.frameRatePolicy == full }
        await host.engine.waitUntilIdle()
        screen.sample?.cpu.pCorePercent = 82
        source.send(screen)
        await host.engine.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(50))
        load(12)
        source.send(screen)
        // Checked synchronously before the new calm scene publishes, so only the busy-board carry deadline holds 60 fps.
        #expect(host.frameRatePolicy == full, "carry flight still running right after busy -> calm")
        try await waitUntil { host.frameRatePolicy == calm }
    }

    /// No part of a calm board needs more than 30 frames per second.
    @Test func everyToothOfACalmBoardGetsThreeFrames() {
        let frames = HistoryCadence.calmFPS / HistoryCadence.framesPerTooth
        func isCalm(cpu: Double, core: Double = 20, level: Int = 0) -> Bool {
            HistoryCadence.isCalm(HistoryPace(p: core, e: 5, options: .init()), cpu: cpu, level: level)
        }
        #expect(isCalm(cpu: 0.6) && !isCalm(cpu: 0.7) && !isCalm(cpu: 0, level: LoadPace.nominal))
        // One busy core is enough.
        #expect(isCalm(cpu: 0.2, core: 85) && !isCalm(cpu: 0.2, core: 90))
        #expect(HistoryTrains.calm <= frames)
        #expect(HistoryEngine.speed(1) * 6 <= frames)
        #expect(CutawayReadings.fanTurnsPerSecond(rpm: 6000, fraction: 1) * Double(HistoryBoard.bladeCount) <= frames)
    }

    /// ANI-008. The gear train stops where the panel covered it and goes on from there.
    @Test func aCoveredBoardResumesItsTrain() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-cover", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        // The quickest wheel of the slow trains and the counter-rotation of a balance.
        func wheels() async throws -> [PrimitiveMotion] {
            let host = try #require(panel.swiftalHostView)
            await host.engine.waitUntilIdle()
            let all = try #require(host.engine.latestScene).primitives.map(\.motion), motions = all.filter { $0.rate > 0 && $0.rate < 0.2 }
            let top = try #require(motions.map(\.rate).max())
            return [try #require(motions.first { $0.rate == top }), try #require(all.first { $0.rate == HistoryTrains().balance.rate })]
        }
        func turn(_ motion: PrimitiveMotion, _ time: Double) -> Double { GPURotor(rate: motion.rate, phase: motion.phase).cycles(at: time) }

        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let before = try await wheels(), covered = GPUMotionClock.now()
        panel.setApplicationHidden(true)
        try await Task.sleep(for: .milliseconds(600))
        let shown = GPUMotionClock.now()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let after = try await wheels()
        for (old, new) in zip(before, after) {
            #expect(old.pivot == new.pivot && old.rate == new.rate)
            // The clock is read just outside the panel, which may cost up to 60 ms.
            let gone = turn(new, shown) - turn(old, covered)
            #expect(abs(gone.remainder(dividingBy: 1)) < abs(Double(old.rate)) * 0.06)
        }
    }

    /// ANI-008. Runaway core rings keep their phase across occlusion instead of jumping back to 00.
    @Test func aCoveredBoardResumesARunawayCoreWhereItStopped() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        screen.sample?.cpu.pCorePercent = 100
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-runaway-cover", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        let ids = [HistoryMovementDrive.prefix + "P.tens" + HistoryMovementDrive.run,
                   HistoryMovementDrive.prefix + "P.units" + HistoryMovementDrive.run]
        func angles() async throws -> [Float] {
            let host = try #require(panel.swiftalHostView)
            await host.engine.waitUntilIdle()
            return try ids.map { try #require(host.spatialTransform(forLayer: $0)).rotationEuler.z }
        }

        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        try await Task.sleep(for: .milliseconds(270))
        let before = try await angles()
        #expect(abs(before[0].remainder(dividingBy: 2 * .pi)) > 0.3, "tens ring moved away from 00")
        panel.setApplicationHidden(true)
        try await Task.sleep(for: .milliseconds(200))
        // Covering again before the fresh surface publishes a real board must keep the saved angles intact.
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        panel.setApplicationHidden(true)
        try await Task.sleep(for: .milliseconds(170))
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let after = try await angles()
        for (rate, (old, new)) in zip([HistoryCoreDial.freeRunTens, HistoryCoreDial.freeRunUnits], zip(before, after)) {
            let diff = abs((new - old).remainder(dividingBy: 2 * .pi))
            // Covering and resuming wait on layout idle, allowing up to ~120 ms of travel around the hide boundary.
            #expect(diff < Float(rate * 2 * .pi * 0.12), "jumped from \(old) to \(new)")
        }
    }

    /// One sample is one layout pass. The parts, the heat and the wheels then move on the GPU. The board draws 60 frames
    /// per second only while a part glides, and slow heat alone keeps the rate of a calm board.
    @Test func aLoadChangeEasesWithoutAnotherLayoutPass() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        func set(_ load: Double) {
            screen.sample?.cpu.usagePercent = load
            // The number rings of a core need seconds for a long way.
            screen.sample?.cpu.pCorePercent = load / 8
            screen.sample?.cpu.eCorePercent = load / 8
            screen.sample?.gpu?.usagePercent = load
        }
        set(10)
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-load-ease", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        try await Task.sleep(for: .milliseconds(100))
        await host.engine.waitUntilIdle()
        let pinion = HistoryGlideDrive.prefix + "cpu.pinion", heat = HistoryChange.fade.layer("board-0")
        for load in [88.0, 12] {
            let passes = host.engine.layoutPassCount
            set(load)
            source.send(screen)
            try await waitUntil { host.engine.layoutPassCount > passes }
            await host.engine.waitUntilIdle()
            // The pinion is on its way, and so are the old colors and the reels.
            let rest = try #require(host.engine.latestScene?.spatialLayers.first { $0.id == pinion }).declared.translation.x
            let shown = try #require(host.spatialTransform(forLayer: pinion)).translation.x
            #expect(abs(shown - rest) > 0.5, "\(load)")
            let spin = try #require(host.engine.latestScene?.spatialLayers.first { $0.id.hasPrefix(HistoryChange.spin.layer("gpu.reels")) }).id
            let angle = try #require(host.spatialTransform(forLayer: spin)).rotationEuler.z, light = try #require(host.spatialTransform(forLayer: heat)).opacity
            try await Task.sleep(for: .milliseconds(200))
            #expect(host.frameRatePolicy == .capped(Int(Motion.loopFPS)), "\(load)")
            #expect(try #require(host.spatialTransform(forLayer: spin)).rotationEuler.z != angle, "\(load)")
            #expect(try #require(host.spatialTransform(forLayer: heat)).opacity < light, "\(load)")
            try await Task.sleep(for: .milliseconds(400))
            #expect(try abs(#require(host.spatialTransform(forLayer: pinion)).translation.x - rest) < 1e-3)
            #expect(host.frameRatePolicy == .capped(Int(load == 12 ? HistoryCadence.calmFPS : Motion.loopFPS)), "\(load)")
            #expect(host.engine.layoutPassCount == passes + 1)
        }
    }

    /// The parted board draws the fan blades and the wheels in layers of its own. They must stand where they stood, also when
    /// the bay opens while they take up a new speed.
    @Test func aBayOpensAndClosesWithoutAJumpOfAWheel() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        func set(_ load: Double) {
            screen.sample?.cpu.pCorePercent = load
            screen.sample?.sensors?.fans = [.init(rpm: 1200 + load * 45, minRPM: 1200, maxRPM: 5777)]
        }
        set(10)
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-bay-wheels", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView)
        try await Task.sleep(for: .milliseconds(100))
        await host.engine.waitUntilIdle()
        let origin = try #require(host.engine.latestScene?.spatialLayers.first { $0.id == "history.height.registers.still" }).frame.origin
        let small = HistoryCaliber(HistoryBoard(screen.sample)).wheels.filter { !$0.isLarge }.map { Point2D(x: origin.x + $0.center.x, y: origin.y + $0.center.y) }
        /// Angle in turns of everything that turns, with the layer that eases its speed. A `point` is a glint or a tooth of the drum.
        func angles(_ scene: RenderScene, at now: Double) -> [(axle: Point2D, rate: Float, point: Bool, turns: Double)] {
            let leads = Dictionary(uniqueKeysWithValues: HistoryChange.flights(scene, at: now).filter { $0.id.hasPrefix(HistoryChange.spin.layer("")) }.map { flight in
                (flight.id, Double(flight.transform(at: now).rotationEuler.z) / (2 * .pi))
            })
            return [false, true].flatMap { point in
                let wheels = Dictionary(scene.primitives.filter { $0.motion.isAnimated && $0.kind == .lineSegment && $0.isSpinningPoint == point }.map { ($0.motion, $0.scrollGroup) }) { a, _ in a }
                return wheels.sorted { ($0.key.pivot.x, $0.key.pivot.y, $0.key.phase) < ($1.key.pivot.x, $1.key.pivot.y, $1.key.phase) }.map { motion, group in
                    var turns = GPURotor(rate: motion.rate, phase: motion.phase).cycles(at: now), layer = scene.spatialLayers.first { UInt32($0.groupId) == group }
                    while let at = layer {
                        turns += leads[at.id] ?? 0
                        layer = scene.spatialLayers.first { $0.groupId == at.parentGroup }
                    }
                    return (motion.pivot, motion.rate, point, turns)
                }
            }
        }
        // The blades and the wheels of the P core are on their way to a new speed when the bay opens.
        let passes = host.engine.layoutPassCount
        set(90)
        source.send(screen)
        try await waitUntil { host.engine.layoutPassCount > passes }
        await host.engine.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(150))
        #expect(try #require(host.engine.latestScene).spatialLayers.contains { $0.id.hasPrefix(HistoryChange.spin.layer("board")) })
        for change in ["open", "close"] {
            let last = try #require(host.engine.latestScene), passes = host.engine.layoutPassCount, start = GPUMotionClock.now()
            if change == "open" { panel.toggleHistoryZone(.cpu) } else { panel.closeHistoryBay() }
            let end = GPUMotionClock.now()
            try await waitUntil { host.engine.layoutPassCount > passes }
            await host.engine.waitUntilIdle()
            let next = try #require(host.engine.latestScene)
            #expect(next.spatialLayers.allSatisfy { !$0.id.hasPrefix(HistoryChange.prefix) })
            // The new scene takes over the angles at a moment between `start` and `end`.
            let moments = (0...10).map { start + (end - start) * Double($0) / 10 }.map { (angles(last, at: $0), angles(next, at: $0)) }
            // The wheels that the board and the parted board both show: the fan, those of the cores and the small ones behind.
            var speeds: Set<Float> = [], axles: [Point2D] = []
            for (i, wheel) in moments[0].1.enumerated() {
                let olds = moments[0].0.indices.filter { k in
                    let old = moments[0].0[k]
                    return old.rate == wheel.rate && old.point == wheel.point && hypot(old.axle.x - wheel.axle.x, old.axle.y - wheel.axle.y) < 0.1
                }
                guard !olds.isEmpty else { continue }
                let off = olds.flatMap { k in moments.map { abs(($0.0[k].turns - $0.1[i].turns).remainder(dividingBy: 1)) } }.min() ?? 1
                #expect(off < 0.005, "\(change): a wheel at \(wheel.axle) with \(wheel.rate) turns per second jumps by \(off) turns")
                speeds.insert(wheel.rate)
                axles.append(wheel.axle)
            }
            let fan = try #require(panel.currentFanRotors.first).rate
            #expect(speeds.contains(fan) && speeds.count > 5, "\(change) \(speeds)")
            #expect(!small.isEmpty && small.allSatisfy { axle in axles.contains { hypot($0.x - axle.x, $0.y - axle.y) < 0.1 } }, "\(change): a wheel behind the board stands or has another speed")
            if change == "open" { try await Task.sleep(for: .milliseconds(1200)) }
        }
    }

    /// DEM keeps exact zero pointer tilt (`0°` / `0 pt`) across both normal and Low Power modes even when a full core
    /// keeps GPU frames running, so clicking tiles and pods never drifts under the cursor.
    @Test func aRunawayInLowPowerModeDoesNotLetThePointerTiltTheBoard() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        screen.sample?.cpu.pCorePercent = 100
        let panel = PanelHost(id: "dem-low-tilt", model: fixture.model, theme: Theme(), environment: [:], confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        panel.attachExposedContent(from: Just(screen).eraseToAnyPublisher())
        let host = try #require(panel.swiftalHostView), id = PanelSpatial.coreLayer
        await host.engine.waitUntilIdle()
        let rest = try #require(await host.engine.buildScene().spatialLayers.first { $0.id == id }).declared
        let edge = CGPoint(x: 330, y: 40)
        // Normal mode: DEM stays completely rock-solid under pointer hover (0° tilt, 0 pt pull).
        panel.pointerMoved(edge)
        try await Task.sleep(for: .milliseconds(120))
        #expect(host.spatialTransform(forLayer: id) == rest)
        // Low Power Mode: still locked at rest with capped loop FPS.
        panel.lowPower = true
        #expect(host.frameRatePolicy == .capped(Int(Motion.loopFPS)))
        #expect(host.spatialTransform(forLayer: id) == rest)
        panel.pointerMoved(edge)
        try await Task.sleep(for: .milliseconds(200))
        #expect(host.spatialTransform(forLayer: id) == rest)
        panel.pointerMoved(nil)
        #expect(host.spatialTransform(forLayer: id) == rest)
    }

    /// ANI-005, ANI-008. Pneumatic capsules and crossbar signals go on from the place on the screen.
    @Test func capsulesAndSignalsNeverJump() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        screen.sample?.disk?.readBytesPerSecond = 9_000_000
        func traffic(_ received: Double, _ sent: Double) {
            screen.sample?.network.receivedBytesPerSecond = received
            screen.sample?.network.sentBytesPerSecond = sent
        }
        traffic(2_000, 90_000)
        let source = CurrentValueSubject<ScreenSnapshot, Never>(screen)
        let panel = PanelHost(id: "dem-post", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.close() }
        let board = HistoryBoard(screen.sample)
        let post = HistoryPost(frame: Rect2D(try #require(board.packages[.network])), inlet: nil, outlet: nil, still: false, belts: [.init(), .init()])
        let tubeSpan = post.run.to - post.run.from
        let crossbar = HistoryCrossbar(frame: Rect2D(try #require(board.packages[.disk])), level: 0.5, hot: false)
        let barSpan = crossbar.well.width - 4
        /// The flowing points of the tubes and of the crossbar read signals, by the direction of their way.
        func flows() async throws -> [[GPURotor]] {
            let host = try #require(panel.swiftalHostView)
            await host.engine.waitUntilIdle()
            let points = try #require(host.engine.latestScene).primitives.filter(\.isFlowPoint)
            func loops(_ x: Float, _ y: Float) -> [GPURotor] {
                points.filter { abs($0.borderColor.r - x) < 0.05 && abs($0.borderColor.g - y) < 0.05 }.map { GPURotor(rate: $0.motion.rate, phase: $0.motion.phase) }
            }
            return [loops(tubeSpan, 0), loops(-tubeSpan, 0), loops(barSpan, 0)]
        }
        func expectSamePlaces(_ old: [[GPURotor]], _ before: Double, _ new: [[GPURotor]], _ after: Double, _ step: String) {
            for (old, new) in zip(old, new) {
                #expect(!old.isEmpty && new.count >= old.count, "\(step)")
                for point in old {
                    let gap = new.map { abs(($0.cycles(at: after) - point.cycles(at: before)).remainder(dividingBy: 1)) }.min() ?? 1
                    // The clock is read just outside the panel, which may cost up to 60 ms.
                    #expect(gap < 0.06 * 1.2, "\(step): \(gap)")
                }
            }
        }

        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        var shown = try await flows()
        // Uneven waits, so that a loop without memory cannot meet its old phase by chance at each step.
        for (received, sent, wait) in [(20_000.0, 900_000.0, 310), (400_000, 9_000_000, 470), (40_000_000, 60_000_000, 230)] {
            try await Task.sleep(for: .milliseconds(wait))
            traffic(received, sent)
            let now = GPUMotionClock.now()
            source.send(screen)
            let next = try await flows()
            #expect(next[0][0].rate > shown[0][0].rate)
            expectSamePlaces(shown, now, next, now, "\(received) B/s")
            shown = next
        }
        #expect(shown[0].count >= 15 && shown[1].count >= 15, "five or six capsules of three points in each tube")
        let covered = GPUMotionClock.now()
        panel.setApplicationHidden(true)
        try await Task.sleep(for: .milliseconds(430))
        let resumed = GPUMotionClock.now()
        panel.attachExposedContent(from: source.eraseToAnyPublisher())
        expectSamePlaces(shown, covered, try await flows(), resumed, "resume")
    }

    // MARK: - The window

    /// AppKit can call the window visible while the display sleeps or another session is in front.
    @Test(arguments: [false, true])
    func theOpenBoardRestsWhileTheDisplaySleepsOrTheSessionIsAway(session: Bool) async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let workspace = NotificationCenter(), window = ExposedDeckPanel()
        // The session is still away when the display wakes.
        let panel = PanelHost(id: "deck", model: fixture.model, theme: Theme(), standalone: true,
                              environment: [:], confirm: { _, _ in })
        let deck = DeckHost(model: fixture.model, theme: Theme(), panel: panel, window: window,
                            workspace: workspace, sessionActive: { !session })
        defer { deck.hide(); window.orderOut(nil) }
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        try #require(deck.mode == .expanded && deck.panel.isExposed && deck.hostingView != nil)
        let frame = window.frame

        if session { workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil) }
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        try await waitUntil { !deck.panel.isExposed }
        #expect(deck.hostingView == nil && window.occlusionState.contains(.visible))
        // An occlusion event does not wake it.
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(!deck.panel.isExposed)

        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        if session {
            try await Task.sleep(for: .milliseconds(100))
            #expect(!deck.panel.isExposed && deck.hostingView == nil)
            workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        }
        try await waitUntil { deck.panel.isExposed }
        let host = try #require(deck.hostingView)
        #expect(deck.mode == .expanded && window.frame == frame)
        #expect([FrameRatePolicy.capped(Int(HistoryCadence.calmFPS)), .capped(Int(Motion.loopFPS))].contains(host.frameRatePolicy) && !host.animationSuspended)
        #expect(identifiers(await host.engine.buildScene()) == Self.identifiers)
    }

    @Test(arguments: [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification])
    func aFlightLandsWhenTheDisplaySleepsOrTheSessionLeaves(_ away: Notification.Name) async throws {
        let fixture = try ThemeHostFixture(.cydeck, hud: true)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let workspace = NotificationCenter(), window = ExposedDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(), window: window, workspace: workspace, sessionActive: { true })
        defer { deck.hide(); window.orderOut(nil) }
        deck.restore()
        try #require(deck.mode == .compact)
        deck.expand()
        try #require(deck.mode == .expanding && deck.isFlightRunning)
        workspace.post(name: away, object: nil)
        try await waitUntil { !deck.isFlightRunning && !deck.panel.isExposed }
        #expect(deck.mode == .expanded && deck.hostingView == nil)
        workspace.post(name: away == NSWorkspace.screensDidSleepNotification ? NSWorkspace.screensDidWakeNotification
            : NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        try await waitUntil { deck.panel.isExposed }

        // The way back lands on the HUD, which keeps still until the display wakes.
        deck.collapse()
        try await waitUntil { deck.isFlightRunning }
        workspace.post(name: away, object: nil)
        try await waitUntil { deck.mode == .compact && !deck.isFlightRunning }
        #expect(!deck.panel.isExposed && !deck.isMotionRunning)
    }

    @Test func demNeverShowsTheHUDAndKeepsItsSavedOptions() async throws {
        let fixture = try ThemeHostFixture(.dem, hud: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        try await waitUntil { model.screen.sample != nil }
        let saved = model.overlayOptions
        #expect(saved.isEnabled)
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        defer { deck.hide(); window.orderOut(nil) }
        deck.restore()
        #expect(deck.mode == .hidden && deck.hostingView == nil)

        deck.toggle(statusItemFrame: CGRect(x: 400, y: 800, width: 24, height: 24), screen: NSScreen.main)
        #expect(deck.mode == .expanded && deck.origin == .menuBar)
        #expect(window.frame.height == HistoryBoard.panelHeight)
        deck.dismiss()
        #expect(deck.mode == .hidden)
        #expect(model.overlayOptions == saved)

        // CYDECK brings the saved HUD back, and DEM takes it away again.
        model.setPanelAppearance(.cydeck)
        try await waitUntil { deck.mode == .compact }
        #expect(model.overlayOptions == saved)
        model.setPanelAppearance(.dem)
        try await waitUntil { deck.mode == .hidden }
        #expect(model.overlayOptions == saved)
    }

    @Test func aThemeResizesTheWindowFromItsTopLeftCorner() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let screen = try #require(NSScreen.main)
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        defer { deck.hide(); window.orderOut(nil) }
        let top = screen.visibleFrame.maxY
        deck.open(statusItemFrame: CGRect(x: screen.visibleFrame.midX, y: top, width: 24, height: 24), screen: screen)
        try #require(deck.mode == .expanded)
        let board = window.frame
        #expect(board.size == CGSize(width: S.panelWidth, height: HistoryBoard.panelHeight))

        deck.panel.chooseAppearance(.cydeck)
        let full = window.frame
        #expect(full.size == S.fit(CGSize(width: S.panelWidth, height: S.panelHeight), on: screen))
        #expect(full.minX == board.minX && abs(full.maxY - board.maxY) < 0.5)
        deck.panel.chooseAppearance(.dem)
        #expect(window.frame == board)
    }

    /// Work in another window leaves the board on top. CYDECK still closes like a menu.
    @Test(arguments: PanelAppearance.allCases)
    func onlyTheBoardStaysOpenAfterAnOutsideClick(_ appearance: PanelAppearance) async throws {
        let fixture = try ThemeHostFixture(appearance)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        defer { deck.hide(); window.orderOut(nil) }
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        try #require(deck.mode == .expanded && deck.origin == .menuBar)
        #expect(window.level == .floating && !window.hidesOnDeactivate)
        let outside = CGPoint(x: window.frame.minX - 40, y: window.frame.minY - 40)

        deck.outsideClick(at: outside, window: nil)
        #expect(deck.mode == (appearance == .dem ? .expanded : .hidden))
        guard appearance == .dem else { return }

        // The click rule follows the theme of the open panel.
        fixture.model.setPanelAppearance(.cydeck)
        try await waitUntil { deck.panel.appearance == .cydeck }
        deck.outsideClick(at: CGPoint(x: window.frame.minX - 40, y: window.frame.minY - 40), window: nil)
        #expect(deck.mode == .hidden)

        // The user can still close the board.
        fixture.model.setPanelAppearance(.dem)
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        try #require(deck.mode == .expanded)
        window.performClose(nil)
        #expect(deck.mode == .hidden)
    }

    /// The theme and the HUD switch can change while the panel is open. The way it closes follows them.
    @Test func anOpenPanelFollowsTheHUDSetting() async throws {
        let fixture = try ThemeHostFixture(.dem, hud: true)
        defer { fixture.tearDown() }
        try await waitUntil { fixture.model.screen.sample != nil }
        var options = fixture.model.overlayOptions
        options.surfaceLock = .panel
        fixture.model.setOverlayOptions(options)
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(options: .init(reduceMotion: true)), window: window)
        deck.currentPointer = { CGPoint(x: -8000, y: -8000) }
        defer { deck.hide(); window.orderOut(nil) }
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        try #require(deck.mode == .expanded && deck.origin == .menuBar)
        func clickOutside() {
            deck.outsideClick(at: CGPoint(x: window.frame.minX - 40, y: window.frame.minY - 40), window: nil)
        }

        deck.panel.chooseAppearance(.cydeck)
        clickOutside()
        #expect(deck.mode == .expanded && deck.origin == .hud, "Surface Lock keeps the panel open")

        options.isEnabled = false
        fixture.model.setOverlayOptions(options)
        try await waitUntil { deck.origin == .menuBar }
        clickOutside()
        #expect(deck.mode == .hidden, "a panel without a HUD closes like a menu")
    }

    // MARK: - Updates

    @Test func updatesRenderInMechanicalServiceBayAndReachTheStatusMenu() async throws {
        let fixture = try ThemeHostFixture(.dem)
        defer { fixture.tearDown() }
        // The board appears with the first sample.
        try await waitUntil { fixture.model.screen.sample != nil }
        let panel = PanelHost(id: "dem-update", model: fixture.model, theme: Theme(), confirm: { _, _ in })
        panel.open(on: nil)
        defer { panel.softwareUpdate = nil; panel.close() }
        panel.attachExposedContent()
        let host = try #require(panel.swiftalHostView)
        let action = #selector(NSApplication.terminate(_:))
        for phase: UpdatePhase in [.checking, .downloading(45), .verifying, .ready, .offline, .complete] {
            let notice = UpdateNotice(phase: phase, release: nil, attemptID: UUID())
            panel.softwareUpdate = notice
            await host.engine.waitUntilIdle()
            let scene = await host.engine.buildScene()
            // Upper B1+B2 board stays intact and live while the 6 o'Clock PTO Service Bay renders below it.
            let ids = identifiers(scene)
            for boardID in Self.identifiers { #expect(ids.contains(boardID), "\(phase) missing \(boardID)") }
            #expect(HistoryUpdateBay.parseMarker(from: scene) != nil, "\(phase) missing update bay marker")
            #expect(ids.contains("update.install") == notice.canInstall, "\(phase) install target mismatch")
            #expect(ids.contains("update.dismiss") == HistoryUpdateBay.canDismiss(notice), "\(phase) dismiss target mismatch")
            #expect(scene.meshes3D.map(\.id) == Self.meshes, "\(phase)")
            #expect(!panel.updateOwnsInput, "non-installing DEM phases keep upper board interactive")

            let item = AppDelegate.updateItem(notice, target: nil, action: action)
            #expect(item.isEnabled == notice.canInstall && (item.action != nil) == notice.canInstall)
            #expect(item.representedObject as? UpdateNotice == notice)
            #expect(item.title.contains(notice.canInstall ? L10n.text("update.installAction") : phase.title))
        }
        // Only installing/restarting or active handoff transit locks DEM input.
        panel.softwareUpdate = UpdateNotice(phase: .installing, release: nil, attemptID: UUID())
        #expect(panel.updateOwnsInput)
    }

    @Test func switchingThemesKeepsTheOfferAndMovesBetweenAltAndServiceBay() async throws {
        let fixture = try ThemeHostFixture(.cydeck, hud: true)
        defer { fixture.tearDown() }
        let model = fixture.model
        try await waitUntil { model.screen.sample != nil }
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: model, theme: Theme(), window: window)
        defer { deck.panel.softwareUpdate = nil; deck.hide(); window.orderOut(nil) }
        deck.restore()
        try #require(deck.mode == .compact)
        let ready = UpdateNotice(phase: .ready, release: nil, attemptID: UUID())
        deck.panel.softwareUpdate = ready
        #expect(window.updateOwnsInput)

        model.setPanelAppearance(.dem)
        try await waitUntil { deck.mode == .hidden }
        #expect(deck.panel.softwareUpdate == ready && !window.updateOwnsInput)
        // Opening DEM renders the intact board plus the 6 o'Clock PTO Service Bay with its ready brass cartridge.
        deck.open(statusItemFrame: nil, screen: NSScreen.main)
        #expect(deck.mode == .expanded)
        let board = try #require(deck.hostingView)
        let demScene = await board.engine.buildScene()
        let demIDs = identifiers(demScene)
        for boardID in Self.identifiers { #expect(demIDs.contains(boardID)) }
        #expect(HistoryUpdateBay.parseMarker(from: demScene)?.phaseTag == "ready")
        #expect(demIDs.filter { $0 == "update.install" }.count == 1)

        model.setPanelAppearance(.cydeck)
        try await waitUntil { window.updateOwnsInput }
        await board.engine.waitUntilIdle()
        #expect(deck.panel.softwareUpdate == ready)
        #expect(try await #require(deck.hostingView).engine.buildScene()
            .accessibilityNodes.filter { $0.identifier == "update.install" }.count == 1)
    }

    /// Cydeck 1.17 and earlier may still launch this version with the removed board handoff.
    @Test func handoffsFromOlderVersionsOpenWithoutUpdateArt() throws {
        let request = UpdateHandoff(frame: CGRect(x: 20, y: 30, width: 380, height: 760), focus: Point2D(x: 190, y: 210))
        #expect(UpdateHandoff(arguments: request.arguments + ["--cydeck-history-exchange"]) == request)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        json["history"] = true
        #expect(try JSONDecoder().decode(UpdateHandoff.self, from: JSONSerialization.data(withJSONObject: json)) == request)

        let fixture = try ThemeHostFixture(.dem, hud: true)
        defer { fixture.tearDown() }
        let window = ExposedDeckPanel()
        let deck = DeckHost(model: fixture.model, theme: Theme(), window: window)
        defer { deck.hide(); window.orderOut(nil) }
        #expect(deck.restoreUpdate(request) == nil)
        #expect(deck.mode == .hidden && deck.panel.softwareUpdate == nil)
    }
}
