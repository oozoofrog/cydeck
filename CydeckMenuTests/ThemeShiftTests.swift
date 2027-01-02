import AppKit
import CydeckCore
import Foundation
import Swiftal
import Testing
@testable import CydeckMenu

private final class ExposedShiftPanel: CydeckDeckPanel {
    var covered = false
    override var occlusionState: NSWindow.OcclusionState { covered ? [] : .visible }
}

/// A theme change on an open panel: the old screen leaves to one point, the window changes its size there, and the new
/// screen comes out of the point.
@MainActor
struct ThemeShiftTests {
    @MainActor private struct Deck {
        let fixture: ThemeHostFixture
        let window = ExposedShiftPanel()
        let host: DeckHost
        var panel: PanelHost { host.panel }
        var engine: SwiftalEngine? { panel.swiftalHostView?.engine }

        init(_ appearance: PanelAppearance, hud: Bool = false, reduceMotion: Bool = false, open: Bool = true) async throws {
            fixture = try ThemeHostFixture(appearance, hud: hud)
            let model = fixture.model
            try await waitUntil { model.screen.sample != nil }
            host = DeckHost(model: model, theme: Theme(options: .init(reduceMotion: reduceMotion)), window: window)
            host.currentPointer = { CGPoint(x: -8000, y: -8000) }
            guard open else {
                host.restore()
                return
            }
            self.open()
            try #require(host.mode == .expanded && panel.isExposed)
        }

        func open() {
            let screen = NSScreen.main, top = screen?.visibleFrame.maxY ?? 900
            host.open(statusItemFrame: CGRect(x: screen?.visibleFrame.midX ?? 600, y: top, width: 24, height: 24), screen: screen)
        }

        func close() {
            host.hide()
            window.orderOut(nil)
            fixture.tearDown()
        }

        func arrives(_ appearance: PanelAppearance) async throws {
            try await waitUntil { panel.shift == nil && panel.appearance == appearance }
            await engine?.waitUntilIdle()
        }

        /// The panel has opened, and its opening effects have ended.
        func rests() async throws {
            var last = -1
            try await waitUntil {
                await engine?.waitUntilIdle()
                let count = engine?.layoutPassCount ?? 0
                defer { last = count }
                try? await Task.sleep(for: .milliseconds(250))
                return last == count
            }
        }

        var hasPieces: Bool { engine?.latestScene?.spatialLayers.contains { $0.id.hasPrefix(HistoryAssembly.prefix) } == true }
        var height: CGFloat { window.frame.height }
    }

    @Test(arguments: PanelAppearance.allCases)
    func theOldScreenLeavesBeforeTheWindowChangesItsSize(_ old: PanelAppearance) async throws {
        let deck = try await Deck(old)
        defer { deck.close() }
        let next: PanelAppearance = old == .dem ? .cydeck : .dem, before = deck.window.frame
        deck.panel.chooseAppearance(next)
        #expect(deck.panel.shift?.phase == .leaving && deck.panel.appearance == old)
        #expect(deck.panel.chosenAppearance == next && deck.fixture.model.screen.panelAppearance == next)
        #expect(deck.window.frame == before && !deck.window.hasShadow)
        await deck.engine?.waitUntilIdle()
        #expect(deck.hasPieces == (old == .dem), "the readings have not changed, but the board is in pieces")
        #expect(AppSettings(model: deck.fixture.model, panel: deck.panel).appearance == next, "the settings show the choice at once")

        try await waitUntil { deck.panel.shift?.phase == .entering }
        #expect(deck.panel.appearance == next)
        #expect(deck.window.frame.minX == before.minX && abs(deck.window.frame.maxY - before.maxY) < 0.5)
        #expect(deck.window.frame.size == deck.panel.size && deck.height != before.height)
        // The point stands on the shaft of the machine, 76 pt below the top edge, while the pictures change places.
        let host = try #require(deck.panel.swiftalHostView), point = try #require(ThemeShift.HotPoint.layer(on: host))
        #expect(abs(host.bounds.height - point.position.y - 76) < 1 && host.bounds.height == deck.height)

        try await deck.arrives(next)
        #expect(!deck.hasPieces && deck.window.hasShadow)
        let view = try #require(deck.panel.swiftalHostView)
        #expect(view.metalView.layer?.animation(forKey: ThemeShift.Tube.slideKey) == nil)
        #expect(ThemeShift.HotPoint.layer(on: view) == nil && view.metalView.layer?.opacity == 1)
    }

    /// The motion starts after the renderer has drawn the new screen once. Until then only the point shows.
    @Test(arguments: PanelAppearance.allCases)
    func thePointWaitsForTheFirstPictureOfTheNewScreen(_ old: PanelAppearance) async throws {
        let deck = try await Deck(old)
        defer { deck.close() }
        let next: PanelAppearance = old == .dem ? .cydeck : .dem
        try await deck.rests()
        let view = try #require(deck.panel.swiftalHostView).metalView
        var pictures: UInt64?
        deck.panel.onThemeChange = { [change = deck.panel.onThemeChange, panel = deck.panel] in
            change?()
            if panel.shift?.isWaiting == true {
                Task { @MainActor in pictures = await view.renderer.metrics.layoutDrivenFrames }
            }
        }
        deck.panel.chooseAppearance(next)
        try await waitUntil { pictures != nil }
        #expect(deck.panel.shift?.isWaiting != true || view.layer?.opacity == 0)
        try await waitUntil { deck.panel.shift?.isWaiting == false }
        let before = try #require(pictures)
        let after = await view.renderer.metrics.layoutDrivenFrames
        #expect(view.layer?.opacity == 1 && after > before)
        try await deck.arrives(next)
    }

    /// Metal shows a picture up to three frames after Core Animation. A slide ahead of the picture cuts off its top.
    @Test func theClosingPictureStaysInsideTheWindow() {
        func step(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
        let tube = ThemeShift.Tube.self, middle = 345.0, rise = middle - 76
        for latency in [0, 0.017, 0.033, 0.05] {
            for time in stride(from: 0, through: tube.off, by: 0.002) {
                let picture = step(0.3, 0.8, 1 - max(0, time - latency) / tube.off)
                let slide = step(1 - tube.sliding.upperBound, 1 - tube.sliding.lowerBound, time / tube.off)
                #expect(middle - rise * slide - middle * picture > -1, "\(latency) s late at \(time) s")
            }
        }
    }

    /// The motion needs a pass for the pieces, one for the new screen and one for the board at rest, but none per frame.
    @Test func theMotionNeedsNoLayoutPass() async throws {
        let deck = try await Deck(.cydeck)
        defer { deck.close() }
        let engine = try #require(deck.engine)
        try await deck.rests()
        deck.panel.chooseAppearance(.dem)
        await engine.waitUntilIdle()
        let leaving = engine.layoutPassCount
        try await Task.sleep(for: .milliseconds(150))
        #expect(deck.panel.shift?.phase == .leaving && engine.layoutPassCount == leaving)
        try await waitUntil { deck.panel.shift?.phase == .entering }
        try await waitUntil { deck.panel.shift?.isWaiting == false }
        await engine.waitUntilIdle()
        let entering = engine.layoutPassCount
        #expect(entering - leaving <= 2, "the new theme and the new size of the window share a pass")
        try await Task.sleep(for: .milliseconds(250))
        #expect(deck.panel.shift?.phase == .entering && engine.layoutPassCount == entering)
    }

    /// A theme change from DEM with an open zone plate folds the board (including per-section shadows) without per-frame layouts.
    @Test func theOpenPlateThemeChangeNeedsNoPerFrameLayoutPass() async throws {
        let deck = try await Deck(.dem)
        defer { deck.close() }
        let engine = try #require(deck.engine)
        deck.panel.toggleHistoryZone(.cpu)
        #expect(deck.panel.activeHistoryZone == .cpu)
        try await deck.rests()

        deck.panel.chooseAppearance(.cydeck)
        await engine.waitUntilIdle()
        let leaving = engine.layoutPassCount
        try await Task.sleep(for: .milliseconds(250))
        #expect(deck.panel.shift?.phase == .leaving && engine.layoutPassCount == leaving)

        try await waitUntil { deck.panel.shift?.phase == .entering }
        try await waitUntil { deck.panel.shift?.isWaiting == false }
        await engine.waitUntilIdle()
        let entering = engine.layoutPassCount
        #expect(entering - leaving <= 2, "the new theme and the new size of the window share a pass")
        try await Task.sleep(for: .milliseconds(120))
        #expect(deck.panel.shift?.phase == .entering && engine.layoutPassCount == entering)
        try await deck.arrives(.cydeck)
    }

    @Test(arguments: PanelAppearance.allCases)
    func anotherChoiceTurnsTheScreenRound(_ old: PanelAppearance) async throws {
        let deck = try await Deck(old)
        defer { deck.close() }
        let next: PanelAppearance = old == .dem ? .cydeck : .dem, before = deck.window.frame
        deck.panel.chooseAppearance(next)
        try await Task.sleep(for: .milliseconds(80))
        deck.panel.chooseAppearance(old)
        #expect(deck.panel.shift?.phase == .entering && deck.panel.appearance == old)
        try await deck.arrives(old)
        #expect(deck.window.frame == before && !deck.hasPieces)

        // Also while the new screen comes.
        deck.panel.chooseAppearance(next)
        try await waitUntil { deck.panel.shift?.phase == .entering && deck.panel.shift?.isWaiting == false }
        deck.panel.chooseAppearance(old)
        #expect(deck.panel.shift?.phase == .leaving && deck.panel.appearance == next)
        try await deck.arrives(old)
        #expect(deck.window.frame.size == before.size && !deck.hasPieces)
    }

    /// Nothing but the point shows while the scene of the new theme is not ready, so the old theme just comes back.
    @Test(arguments: PanelAppearance.allCases)
    func aChoiceBeforeTheNewScreenIsReadyBringsTheOldOneBack(_ old: PanelAppearance) async throws {
        let deck = try await Deck(old)
        defer { deck.close() }
        let next: PanelAppearance = old == .dem ? .cydeck : .dem, before = deck.window.frame
        var turned: (waiting: Bool?, shown: PanelAppearance, frame: CGRect)?
        deck.panel.onThemeChange = { [change = deck.panel.onThemeChange, panel = deck.panel, window = deck.window] in
            change?()
            guard panel.appearance == next else { return }
            // The first moment of the wait.
            Task {
                let waiting = panel.shift?.isWaiting
                panel.chooseAppearance(old)
                turned = (waiting, panel.appearance, window.frame)
            }
        }
        deck.panel.chooseAppearance(next)
        try await waitUntil { turned != nil }
        #expect(turned?.waiting == true && turned?.shown == old && turned?.frame == before)
        try await deck.arrives(old)
        #expect(deck.window.frame == before && !deck.hasPieces && deck.window.hasShadow)
    }

    @Test(arguments: PanelAppearance.allCases)
    func reduceMotionAndLowPowerChangeAtOnce(_ old: PanelAppearance) async throws {
        let next: PanelAppearance = old == .dem ? .cydeck : .dem
        let still = try await Deck(old, reduceMotion: true)
        still.panel.chooseAppearance(next)
        #expect(still.panel.shift == nil && still.panel.appearance == next && still.window.frame.size == still.panel.size)
        still.close()

        // Low Power Mode starts during the change.
        let deck = try await Deck(old)
        defer { deck.close() }
        deck.panel.chooseAppearance(next)
        try #require(deck.panel.shift != nil)
        deck.panel.lowPower = true
        #expect(deck.panel.shift == nil && deck.panel.appearance == next && deck.window.frame.size == deck.panel.size)
        #expect(deck.window.hasShadow)
    }

    @Test func aCoveredOrClosedPanelTakesTheChoice() async throws {
        let deck = try await Deck(.cydeck)
        defer { deck.close() }
        deck.panel.chooseAppearance(.dem)
        try #require(deck.panel.shift != nil)
        deck.window.covered = true
        deck.panel.reconcile()
        #expect(deck.panel.shift == nil && deck.panel.appearance == .dem && !deck.panel.isExposed)
        #expect(deck.height == HistoryBoard.panelHeight)
        deck.window.covered = false
        deck.panel.reconcile()
        #expect(deck.panel.isExposed && deck.panel.shift == nil && !deck.hasPieces)

        deck.panel.chooseAppearance(.cydeck)
        try #require(deck.panel.shift != nil)
        deck.host.hide()
        try await waitUntil { deck.host.mode == .hidden }
        #expect(deck.panel.shift == nil && deck.panel.appearance == .cydeck && deck.panel.swiftalHostView == nil)
    }

    /// The status menu changes the theme mostly while the panel is closed. The machine then rises as it opens, once.
    @Test(arguments: [true, false]) func theMachineRisesWhenAClosedPanelOpensOnIt(_ hud: Bool) async throws {
        let deck = try await Deck(.cydeck, hud: hud, open: false)
        defer { deck.close() }
        try await waitUntil { deck.host.mode == (hud ? .compact : .hidden) }
        deck.panel.chooseAppearance(.dem)
        #expect(deck.panel.shift == nil && deck.panel.appearance == .dem)
        deck.open()
        try #require(deck.host.mode == .expanded)
        #expect(deck.panel.shift?.phase == .entering)
        await deck.engine?.waitUntilIdle()
        #expect(deck.hasPieces)
        let opened = GPUMotionClock.now()
        try await waitUntil { deck.panel.shift?.isWaiting != true }
        #expect(GPUMotionClock.now() - opened < ThemeShift.patience / 2, "the first picture ends the wait")
        try await deck.arrives(.dem)
        #expect(!deck.hasPieces && deck.window.hasShadow)
        deck.host.hide()
        try await waitUntil { deck.host.mode == .hidden }
        deck.open()
        await deck.engine?.waitUntilIdle()
        #expect(deck.panel.isExposed && deck.panel.shift == nil && deck.engine?.latestScene != nil && !deck.hasPieces)
    }

    /// A window at the bottom of the display has no room to grow down. It moves up, but the point stays on the display.
    @Test func thePointKeepsItsPlaceOnTheDisplay() async throws {
        let deck = try await Deck(.dem)
        defer { deck.close() }
        let visible = try #require(deck.window.screen ?? NSScreen.main).visibleFrame
        try #require(visible.height > S.panelHeight + 40)
        deck.window.setFrameOrigin(CGPoint(x: deck.window.frame.minX, y: visible.minY + 10))
        let before = deck.window.frame
        func point() throws -> CGFloat {
            let host = try #require(deck.panel.swiftalHostView)
            return deck.window.frame.minY + (try #require(ThemeShift.HotPoint.layer(on: host))).position.y
        }
        deck.panel.chooseAppearance(.cydeck)
        let first = try point()
        #expect(abs(first - (before.maxY - 76)) < 1)
        try await waitUntil { deck.panel.shift?.phase == .entering }
        #expect(deck.window.frame.minY == visible.minY && deck.window.frame.maxY > before.maxY + 100)
        #expect(abs(try point() - first) < 1)
        // Turned back, the machine returns to where it was.
        deck.panel.chooseAppearance(.dem)
        #expect(abs(try point() - first) < 1)
        try await waitUntil { deck.panel.appearance == .dem }
        #expect(abs(try point() - first) < 1 && deck.window.frame == before)
        try await deck.arrives(.dem)
        #expect(deck.window.frame == before)

        // Also when something ends the change while it turns back.
        deck.panel.chooseAppearance(.cydeck)
        try await waitUntil { deck.panel.shift?.phase == .entering && deck.panel.shift?.isWaiting == false }
        deck.panel.chooseAppearance(.dem)
        try #require(deck.panel.shift?.phase == .leaving)
        deck.panel.lowPower = true
        #expect(deck.panel.shift == nil && deck.panel.appearance == .dem && deck.window.frame == before)
    }

    /// The buttons of a moving or invisible screen are not where the layout has them. One of them quits Cydeck.
    @Test(arguments: PanelAppearance.allCases)
    func aMovingScreenTakesNoClicks(_ old: PanelAppearance) async throws {
        let deck = try await Deck(old)
        defer { deck.close() }
        let next: PanelAppearance = old == .dem ? .cydeck : .dem
        func isSwallowed() throws -> Bool {
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 180, y: 40), modifierFlags: [], timestamp: 0,
                windowNumber: deck.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            return deck.window.pointerHandler?(event) == true
        }
        #expect(try !isSwallowed())
        var waiting: Bool?
        deck.panel.onThemeChange = { [change = deck.panel.onThemeChange] in
            change?()
            waiting = try? isSwallowed()
        }
        deck.panel.chooseAppearance(next)
        #expect(try isSwallowed())
        try await waitUntil { deck.panel.shift?.isWaiting == false && deck.panel.shift?.phase == .entering }
        #expect(waiting == true)
        #expect(try isSwallowed() == (next == .cydeck), "a click on the rising machine ends the rise")
        try await deck.arrives(next)
        #expect(try !isSwallowed())
    }

    /// Swiftal has another way to close the tube when the screen effect is on. It does not end on the shaft.
    @Test(arguments: [true, false]) func theScreenEffectDoesNotChangeTheMotion(_ enabled: Bool) async throws {
        let deck = try await Deck(.cydeck)
        defer { deck.close() }
        deck.fixture.model.setCRTEffectEnabled(enabled)
        try await deck.rests()
        #expect(deck.panel.screenEffect.enabled == enabled && !deck.panel.screenEffect.reduceMotion)
        deck.panel.chooseAppearance(.dem)
        #expect(deck.panel.screenEffect.enabled == enabled && deck.panel.screenEffect.reduceMotion)
        deck.panel.chooseAppearance(.cydeck)
        try await deck.arrives(.cydeck)
        #expect(deck.panel.screenEffect.enabled == enabled && !deck.panel.screenEffect.reduceMotion)
    }

    /// A panel that was only covered did not open again, so its machine stands at once.
    @Test func aChoiceBehindOtherWindowsHasNoMotion() async throws {
        let deck = try await Deck(.cydeck)
        defer { deck.close() }
        deck.window.covered = true
        deck.panel.reconcile()
        deck.panel.chooseAppearance(.dem)
        #expect(deck.panel.shift == nil && deck.panel.appearance == .dem)
        deck.window.covered = false
        deck.panel.reconcile()
        #expect(deck.panel.isExposed && deck.panel.shift == nil && deck.height == HistoryBoard.panelHeight)
    }

    /// Escape and the status item follow the chosen theme, also while the old one is still on the screen.
    @Test(arguments: [true, false]) func closingDuringTheChangeFoldsIntoTheHUDOfTheChosenTheme(_ escape: Bool) async throws {
        let deck = try await Deck(.dem, hud: true)
        defer { deck.close() }
        deck.panel.chooseAppearance(.cydeck)
        try #require(deck.panel.shift?.phase == .leaving)
        if escape { deck.host.dismiss() } else { deck.host.toggle(statusItemFrame: nil, screen: NSScreen.main) }
        #expect(deck.panel.shift == nil && deck.panel.appearance == .cydeck)
        try await waitUntil { deck.host.mode == .compact }
    }

    /// A zone has the height of the closed panel. The size for a screen that is gone again must not come late.
    @Test(arguments: [0, 1, 2, 4, 8, 16]) func aZoneRightAfterAScreenLeavesNoTallWindow(_ yields: Int) async throws {
        let deck = try await Deck(.dem)
        defer { deck.close() }
        deck.panel.togglePlinth(.alerts)
        for _ in 0..<yields { await Task.yield() }
        deck.panel.toggleHistoryZone(.cpu)
        try await Task.sleep(for: .milliseconds(150))
        #expect(deck.panel.size.height == HistoryBoard.panelHeight && deck.height == HistoryBoard.panelHeight)
    }

    /// While an update loads, a person can open a zone. The next step of the update takes its place again, at its full height.
    @Test func anUpdateThatTakesThePlaceOfAZoneHasItsHeight() async throws {
        let deck = try await Deck(.dem)
        defer { deck.panel.softwareUpdate = nil; deck.close() }
        deck.panel.softwareUpdate = UpdateNotice(phase: .downloading(30), release: nil)
        try await waitUntil { deck.height == HistoryUpdateBay.panelHeight }
        deck.panel.toggleHistoryZone(.cpu)
        try await waitUntil { deck.height == HistoryBoard.panelHeight }
        deck.panel.softwareUpdate = UpdateNotice(phase: .downloading(31), release: nil)
        #expect(deck.panel.activeHistoryZone == nil)
        try await waitUntil { deck.height == HistoryUpdateBay.panelHeight }
    }

    @Test func aScreenThatWasClosingBehindOtherWindowsLeavesNoTallWindow() async throws {
        let deck = try await Deck(.dem)
        defer { deck.close() }
        deck.panel.togglePlinth(.alerts)
        try #require(deck.panel.activeHistoryPlinth?.phase == .open)
        try await waitUntil { deck.height > HistoryBoard.panelHeight }
        deck.panel.togglePlinth(.alerts)
        try #require(deck.panel.activeHistoryPlinth?.phase == .closing)
        deck.window.covered = true
        deck.panel.reconcile()
        deck.window.covered = false
        deck.panel.reconcile()
        #expect(deck.panel.activeHistoryPlinth == nil && deck.height == HistoryBoard.panelHeight)
    }

    @Test func aClickOnATileEndsTheRise() async throws {
        let deck = try await Deck(.cydeck)
        defer { deck.close() }
        deck.panel.chooseAppearance(.dem)
        try await waitUntil { deck.panel.shift?.phase == .entering && deck.panel.takesInput }
        deck.panel.toggleHistoryZone(.cpu)
        #expect(deck.panel.shift == nil && deck.panel.activeHistoryZone == .cpu)
        try await waitUntil { deck.height == HistoryBoard.panelHeight }
        // The open bay folds with the machine.
        deck.panel.chooseAppearance(.cydeck)
        #expect(deck.panel.shift?.phase == .leaving && deck.panel.activeHistoryZone == .cpu)
        try await deck.arrives(.cydeck)
        #expect(deck.panel.activeHistoryZone == nil && deck.window.frame.size == deck.panel.size)
    }

    // MARK: - Pieces

    private static func boards() throws -> [(name: String, screen: ScreenSnapshot)] {
        let screen = try PanelFixtures.screen(), sample = try #require(screen.sample)
        return try [0, 1, 2].map { fans in
            var next = screen, object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(sample)) as? [String: Any])
            var sensors = object["sensors"] as? [String: Any] ?? [:]
            let fan = (sensors["fans"] as? [Any])?.first
            sensors["fans"] = fan.map { Array(repeating: $0, count: fans) } ?? []
            object["sensors"] = sensors
            next.sample = try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: object))
            next.panelAppearance = .dem
            return ("fans\(fans)", next)
        }
    }

    private static func scene(_ screen: ScreenSnapshot, _ assembly: HistoryAssembly?) async -> RenderScene {
        var state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: S.panelWidth, height: HistoryBoard.panelHeight))
        state.assembly = assembly
        state.pinnedPhase = 0
        return await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                             viewport: Size2D(width: Float(S.panelWidth), height: Float(HistoryBoard.panelHeight))).buildScene()
    }

    /// Every part of the board belongs to exactly one section, so the last frame of the rise is the board at rest.
    @Test func thePiecesHoldTheWholeBoardOnce() async throws {
        for (name, screen) in try Self.boards() {
            let whole = await Self.scene(screen, nil), pieces = await Self.scene(screen, HistoryAssembly(stands: true))
            let own = pieces.spatialLayers.filter { !$0.id.hasPrefix(HistoryAssembly.prefix) }.map(\.id)
            #expect(Set(own).count == own.count, "\(name)")
            func spoken(_ scene: RenderScene) -> [String] { scene.accessibilityNodes.compactMap(\.identifier).sorted() }
            #expect(spoken(whole) == spoken(pieces), "\(name)")
            func corners(_ scene: RenderScene) -> Int { scene.meshes3D.reduce(0) { $0 + $1.mesh.vertices.count } }
            #expect(corners(whole) == corners(pieces), "\(name)")
            #expect(whole.shownRuns.map(\.text).sorted() == pieces.textRuns.map(\.text).sorted(), "\(name)")
        }
    }

    /// Swiftal keeps each flight until another one replaces it.
    @Test func aRiseThatTurnsBackReplacesEveryFlight() throws {
        for (name, screen) in try Self.boards() {
            let board = HistoryBoard(screen.sample)
            let rise = HistoryAssembly.flights(rising: true, board: board, bay: false, at: 100)
            let back = HistoryAssembly.flights(rising: false, board: board, bay: false, at: 100.3, pace: 0.5, turning: true)
            #expect(Set(rise.map(\.id)) == Set(back.map(\.id)) && Set(back.map(\.id)).count == back.count, "\(name)")
            // Sparks that have not begun do not begin now.
            let places = Dictionary(uniqueKeysWithValues: rise.map { ($0.id, $0.transform(at: 100.3)) })
            for flight in HistoryAssembly.flights(rising: false, board: board, bay: false, at: 100.3, pace: 0.5, turning: true, current: { places[$0] })
            where flight.id.contains("sparks") {
                #expect(flight.to.scale == flight.from.scale && flight.to.opacity == 0, "\(name) \(flight.id)")
            }
        }
    }

    @Test func everyFlightEndsInTimeAndOnTheStandingBoard() async throws {
        for (name, screen) in try Self.boards() {
            let board = HistoryBoard(screen.sample)
            for rising in [true, false] {
                let flights = HistoryAssembly.flights(rising: rising, board: board, bay: false, at: 100)
                let scene = await Self.scene(screen, HistoryAssembly(stands: !rising))
                #expect(Set(flights.map(\.id)).count == flights.count)
                let length = rising ? HistoryAssembly.riseDuration : HistoryAssembly.foldDuration
                let ends = flights.map { $0.timeline.startTime + Double($0.timeline.duration) }
                #expect(flights.allSatisfy { $0.timeline.startTime >= 100 } && ends.allSatisfy { $0 <= 100 + length + 0.001 }, "\(name)")
                for flight in flights {
                    let declared = try #require(scene.spatialLayers.first { $0.id == flight.id }?.declared, "\(name) \(flight.id)")
                    #expect(flight.from == declared, "\(name) \(flight.id) starts where the scene puts it")
                    #expect(flight.to.anchor == flight.from.anchor)
                }
                guard rising else { continue }
                for flight in flights where ![HistoryAssembly.ember, HistoryAssembly.spark].contains(flight.id) && !flight.id.contains("sparks") {
                    #expect(flight.to == Transform3D(anchor: flight.to.anchor), "\(name) \(flight.id)")
                }
            }
        }
    }
}
