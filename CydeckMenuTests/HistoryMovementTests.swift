import Foundation
import Swiftal
import simd
import Testing

@testable import CydeckCore
@testable import CydeckMenu

/// The watch movement of the DEM board: its trains, its layout, its colors and the flights of its layers.
@MainActor
struct HistoryMovementTests {
    private typealias Part = HistoryMovement.Part

    private func state(p: Double = 74, e: Double = 26, fans: Int = 2, options: DisplayOptions = .init(), at now: Double = 0) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = Array(repeating: fan, count: fans)
        screen.sample?.cpu.pCorePercent = p
        screen.sample?.cpu.eCorePercent = e
        var state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                      size: CGSize(width: 360, height: HistoryBoard.panelHeight), language: .en)
        state.trains.update(HistoryPace(state), level: options.pace, at: now)
        return state
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                      viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight))).buildScene()
    }

    private func layers(_ scene: RenderScene) -> [String] {
        scene.spatialLayers.map(\.id).filter { $0.hasPrefix(HistoryMovementDrive.prefix) }
    }

    private static let low: DisplayOptions = .init(load: .stasis, lowPower: true)
    private static let reduced: DisplayOptions = .init(reduceMotion: true, load: .stasis)

    // MARK: - Gait

    @Test func onlyAFullCoreRunsAwayAndOnlyReduceMotionHoldsIt() {
        func pace(_ p: Double?, _ e: Double?, _ options: DisplayOptions = .init()) -> [HistoryPace.Gait] {
            let pace = HistoryPace(p: p, e: e, options: options)
            return [pace.p, pace.e, pace.rear]
        }
        #expect(pace(99.4, 0) == [.calm, .calm, .calm])
        #expect(pace(99.6, 40) == [.runaway, .calm, .runaway])
        #expect(pace(nil, nil) == [.calm, .calm, .calm])
        #expect(pace(74, 26, Self.low) == [.still, .still, .still])
        #expect(pace(74, 100, Self.low) == [.still, .runaway, .runaway])
        #expect(pace(100, 100, Self.reduced) == [.still, .still, .still])
        #expect(pace(100, 100, .init(reduceMotion: true, load: .stasis, lowPower: true)) == [.still, .still, .still])
    }

    /// A core that the board does not show must not break the stillness of Low Power Mode.
    @Test func aCoreWithoutADialNeverRunsAway() throws {
        #expect(HistoryPace(try state(p: 100, options: Self.low)).rear == .runaway)
        #expect(HistoryPace(try state(p: 100, fans: 3, options: Self.low)).rear == .still)
        var hidden = try state(p: 100, options: Self.low), screen = hidden.data.screen
        screen.sample?.cpu.eCorePercent = nil
        hidden.data = PanelData(screen)
        #expect(HistoryPace(hidden).rear == .still)
        screen.sample?.cpu.eCorePercent = 40
        screen.sample?.unavailable = ["cpu"]
        hidden.data = PanelData(screen)
        #expect(HistoryPace(hidden).rear == .still)
        #expect(HistoryBoardView(state: try state(p: .nan)).cores.isEmpty)
    }

    @Test func aCoveredTrainResumesWhereItStopped() {
        var trains = HistoryTrains()
        let calm = HistoryPace(p: 50, e: 50, options: .init())
        trains.update(calm, level: LoadPace.nominal, at: 3)
        let shown = trains.rotor(.rear, teeth: 24).cycles(at: 8)
        trains.freeze(at: 8)
        trains.update(calm, level: LoadPace.nominal, at: 18.4)
        let rotor = trains.rotor(.rear, teeth: 24)
        #expect(rotor.isSpinning && abs((rotor.cycles(at: 18.4) - shown).remainder(dividingBy: 1)) < 1e-4)
    }

    @Test func aCoreTrainFollowsTheLoadOfItsOwnCore() {
        var trains = HistoryTrains()
        func speeds(_ p: Double, _ e: Double, level: Int = 0) -> [Double] {
            trains.update(HistoryPace(p: p, e: e, options: .init()), level: level, at: 1)
            return HistoryTrains.Train.allCases.map { Double(trains.rotor($0, teeth: 20).rate) * 20 }
        }
        let steps = [0.0, 8, 26, 60, 85, 99].map { speeds($0, 5) }
        for (low, high) in zip(steps, steps.dropFirst()) {
            #expect(high[0] > low[0] * 1.2 && high[1] == low[1] && high[2] == low[2])
        }
        #expect(speeds(10, 60)[1] > speeds(10, 60)[0] * 2)
        // The strain of the system drives only the rear train.
        #expect(speeds(10, 60, level: LoadPace.nominal).prefix(2) == speeds(10, 60).prefix(2))
        // The last speed before 100 % is still far from the runaway.
        #expect(HistoryTrains.speed(1) * 2.5 < HistoryTrains.runaway && HistoryTrains.speed(1) * HistoryCadence.framesPerTooth <= Motion.loopFPS)
    }

    @Test func everyWheelTurnsAtEveryPaceAndNeverJumps() {
        var trains = HistoryTrains()
        var now = 100.0
        let calm = HistoryPace(p: 50, e: 50, options: .init()), full = HistoryPace(p: 100, e: 50, options: .init())
        let still = HistoryPace(p: 50, e: 50, options: Self.low)
        for (pace, level) in [(calm, 0), (calm, 3), (calm, LoadPace.nominal), (full, 8), (calm, 8), (still, 0), (calm, 0)] {
            let before = trains
            trains.update(pace, level: level, at: now)
            for train in HistoryTrains.Train.allCases {
                for teeth in HistoryTrains.teeth {
                    let old = before.rotor(train, teeth: teeth), new = trains.rotor(train, teeth: teeth)
                    let jump = (old.cycles(at: now) - new.cycles(at: now)).remainder(dividingBy: 1)
                    #expect(abs(jump) < 1e-4, "\(train) \(teeth)")
                    // Without a run-up the wheels with a layer turn like all others.
                    #expect(trains.wheel(train, teeth: teeth) == new, "\(train) \(teeth)")
                    #expect(new.isSpinning == (pace[train] != .still), "\(train) \(teeth) at level \(level)")
                    // Below half a tooth space per frame a wheel cannot seem to turn back. A runaway blurs its teeth.
                    if pace[train] == .calm { #expect(Double(new.rate) * Double(teeth) / Motion.loopFPS < 0.5) }
                }
            }
            now += 7.3
        }
        let forward = trains.rotor(.p, teeth: 20), back = trains.rotor(.p, teeth: 20, forward: false)
        #expect(back.rate == -forward.rate && abs((forward.cycles(at: now) + back.cycles(at: now)).remainder(dividingBy: 1)) < 1e-4)
    }

    // MARK: - Layout

    @Test(arguments: 0...2) func theMovementStaysOnTheStageAndClearOfTheTiles(_ fans: Int) throws {
        let view = HistoryBoardView(state: try state(fans: fans)), size = HistoryBoard.size
        #expect(view.cores.count == 2)
        let caliber = HistoryCaliber(view.board)
        for w in caliber.wheels {
            #expect(w.x - w.r >= 0 && w.x + w.r <= size.width && w.y - w.r >= 0 && w.y + w.r <= size.height, "\(w)")
            #expect(HistoryTrains.teeth.contains(w.teeth))
        }
        for id in MetricID.allCases {
            for w in HistoryCaliber.inner(id, Rect2D(try #require(view.board.packages[id]))) { #expect(HistoryTrains.teeth.contains(w.teeth)) }
        }
        let tiles = Float(view.board.tiles.minY)
        for core in view.cores {
            for a in core.wheels {
                #expect(a.x - a.r >= 0 && a.x + a.r <= size.width && a.y - a.r >= 0 && a.y + a.r <= tiles, "\(a)")
                for rotor in view.board.rotors.map(Rect2D.init) { #expect(!rotor.contains(Point2D(x: a.x, y: a.y))) }
            }
            // The pallets reach the teeth of the escape wheel, and the lever reaches the balance.
            let reach = simd_distance(SIMD2(core.fork.x, core.fork.y), SIMD2(core.escape.x, core.escape.y))
            #expect(abs(reach - 9.8) < 0.2)
        }
        // The outer sides mirror each other.
        for (a, b) in zip(view.cores[0].wheels, view.cores[1].wheels) { #expect(abs(a.x + b.x - size.width) < 0.01 && a.y == b.y && a.r == b.r) }
    }

    @Test func aBoardWithoutCoreReadingsKeepsItsTilesAndDrawsNoMovement() async throws {
        var state = try state()
        var screen = state.data.screen
        screen.sample?.cpu.pCorePercent = nil
        state.data = PanelData(screen)
        let bare = await scene(state)
        #expect(HistoryBoardView(state: state).cores.isEmpty && layers(bare).isEmpty)
        for id in MetricID.allCases { #expect(bare.accessibilityNodes.contains { $0.identifier == "history.b2." + id.rawValue }, "\(id)") }
    }

    /// WCAG 2.2, 1.4.3. The open-worked tiles print every reading over dark wheels.
    @Test func readingsStayLegibleOverTheOpenWorkedTiles() {
        func luminance(_ c: ColorRGBA) -> Double {
            func linear(_ v: Float) -> Double { v <= 0.04045 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        }
        let grounds = [HistoryCaliber.deepWarm, HistoryCaliber.deepCool, HistoryCaliber.deepRed, HistoryCaliber.deepStrut,
                       HistoryCaliber.deepEdge, HistoryCaliber.deepJewel, HistoryFoundry.rivetShadow]
        let inks = [HistoryFoundry.ivory, HistoryFoundry.parchment, HistoryFoundry.steamBright, HistoryFoundry.verdigrisBright,
                    HistoryFoundry.amberWarm, HistoryFoundry.amber, HistoryFoundry.rustBright]
        for ground in grounds {
            for ink in inks {
                let ratio = (luminance(ink) + 0.05) / (luminance(ground) + 0.05)
                #expect(ratio >= 4.5, "\(ink) on \(ground): \(ratio)")
            }
        }
    }

    /// The number of lit wheels is the load of the core.
    @Test func theWheelsLightUpOneAfterTheOther() throws {
        for fans in 0...2 {
            for load in [0.0, 8, 26, 60, 100] {
                let core = try #require(HistoryBoardView(state: try state(p: load, fans: fans)).cores.first), lights = core.stations.map(core.light)
                #expect(core.stations.count == core.wheels.count && core.wheels.allSatisfy(core.stations.contains), "\(fans) fans")
                #expect(abs(lights.reduce(0, +) - Float(load / 100) * Float(lights.count)) < 1e-3)
                #expect(lights == lights.sorted(by: >) && lights.count { $0 > 0 && $0 < 1 } <= 1)
            }
        }
    }

    // MARK: - Layers

    @Test func theBoardTurnsItsWheelsOnTheGPU() async throws {
        let live = await scene(try state()), full = await scene(try state(p: 100))
        #expect(layers(live).count == 2 * Part.allCases.count && layers(live).allSatisfy { !$0.hasSuffix(HistoryMovementDrive.run) })
        #expect(layers(full).filter { $0.hasSuffix(HistoryMovementDrive.run) }.allSatisfy { $0.contains(".P.") })
        #expect(layers(full).filter { $0.hasSuffix(HistoryMovementDrive.run) }.count == Part.allCases.count)
        #expect(Set(live.primitives.map(\.motion).filter(\.isAnimated).map(\.pivot)).count > 60)
    }

    @Test func lockedMovementsPrintTheirReadingWithoutLayersOrLoops() async throws {
        for options in [Self.low, Self.reduced] {
            let still = await scene(try state(options: options))
            #expect(layers(still).isEmpty && !still.primitives.contains { $0.motion.isAnimated })
            #expect(HistoryMovementDrive().advance(still, at: 0).isEmpty)
        }
        let full = await scene(try state(p: 100, options: Self.reduced))
        #expect(layers(full).isEmpty && !full.primitives.contains { $0.motion.isAnimated })
        // Its rings rest at zero, so the window needs the printed reading.
        func face(_ p: Double) throws -> Int {
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            try #require(HistoryBoardView(state: try state(p: p, options: Self.reduced)).cores.first).drawFace(&out)
            return out.primitives.count
        }
        #expect(try face(100) > face(99))
        // Low Power Mode releases only the core that stands at 100 %.
        let low = await scene(try state(p: 100, options: Self.low))
        #expect(layers(low).count == Part.allCases.count && layers(low).allSatisfy { $0.contains(".P.") })
    }

    @Test func the100PercentReadingStaysSpoken() async throws {
        for options in [DisplayOptions(), Self.reduced] {
            let label = await scene(try state(p: 100, options: options)).accessibilityNodes.first { $0.identifier == "history.b1" }?.label
            #expect(label?.contains("P 100%") == true)
        }
    }

    // MARK: - Flights

    /// Flights of the layers that the scene really holds.
    private func flights(_ drive: HistoryMovementDrive, _ p: Double, at now: Double, fans: Int = 2, options: DisplayOptions = .init()) async throws -> [Part: SpatialTransition] {
        let scene = await scene(try state(p: p, fans: fans, options: options)), changes = drive.advance(scene, at: now)
        return Dictionary(uniqueKeysWithValues: Part.allCases.compactMap { part in
            let key = HistoryMovementDrive.prefix + "P." + part.rawValue + (p == 100 ? HistoryMovementDrive.run : "")
            guard scene.spatialLayers.contains(where: { $0.id == key }) else { return nil }
            return changes.first { $0.id == key }.map { (part, $0) }
        })
    }

    private func angle(_ flight: SpatialTransition, _ time: Double) -> Float { flight.transform(at: time).rotationEuler.z }

    /// The fork is a lever: it springs back between its pins once a beat. The balance and the escape wheel have no seam.
    @Test func theEscapementRepeatsWithoutASeam() async throws {
        let first = try await flights(HistoryMovementDrive(), 74, at: 10)
        let balance = try #require(first[.balance]), escape = try #require(first[.escape]), fork = try #require(first[.fork])
        #expect([balance, escape, fork].allSatisfy { $0.timeline.repeats && $0.timeline.duration == HistoryMovementDrive.beat })
        let turns = (balance.to.rotationEuler.z - balance.from.rotationEuler.z) / (2 * .pi)
        #expect(abs(turns - turns.rounded()) < 1e-5)
        #expect(abs((escape.to.rotationEuler.z - escape.from.rotationEuler.z) * Float(HistoryMovement.escapeTeeth) - 2 * .pi) < 1e-4)
        // The eased layer less the constant counter-rotation swings the balance to both sides.
        let beat = Double(HistoryMovementDrive.beat)
        let swing = (0...100).map { i in angle(balance, 10 + beat * Double(i) / 100.01) - Float(i) / 100.01 * HistoryMovementDrive.balanceTurns * 2 * .pi }
        #expect(abs(swing.min()! + swing.max()!) < 0.01 && swing.max()! > 1.7 && swing.max()! < 1.9)
        // A steady reading declares nothing again.
        let drive = HistoryMovementDrive()
        _ = try await flights(drive, 74, at: 10)
        let repeated = try await flights(drive, 74, at: 11)
        #expect(repeated.isEmpty)
    }

    @Test func aChangeTurnsTheUnitsFirstAndCarriesTheTens() async throws {
        let drive = HistoryMovementDrive()
        _ = try await flights(drive, 78, at: 0)
        let change = try await flights(drive, 82, at: 5)
        let units = try #require(change[.units]), tens = try #require(change[.tens]), pitch = HistoryCoreDial.pitch
        #expect(change.count == 2 && !units.timeline.repeats && !tens.timeline.repeats)
        #expect(abs(units.from.rotationEuler.z - units.to.rotationEuler.z - 4 * pitch) < 1e-4)
        #expect(abs(tens.from.rotationEuler.z - tens.to.rotationEuler.z - pitch) < 1e-4)
        let startFrac = HistoryMovementDrive.inverseSmoothstep(0.25), endFrac = HistoryMovementDrive.inverseSmoothstep(0.50)
        let expectedStart = 5 + Double(startFrac * HistoryMovementDrive.turnDuration)
        let expectedDuration = (endFrac - startFrac) * HistoryMovementDrive.turnDuration
        #expect(units.timeline.startTime == 5 && abs(tens.timeline.startTime - expectedStart) < 1e-5)
        #expect(abs(tens.timeline.duration - expectedDuration) < 1e-5)
        // Tens carry finishes strictly before or at the instant units stops.
        #expect(tens.timeline.startTime + Double(tens.timeline.duration) <= units.timeline.startTime + Double(units.timeline.duration) + 1e-5)
        // An interrupted turn goes on from the pose on the screen.
        let time = 5.2, shown = (angle(units, time), angle(tens, time))
        let next = try await flights(drive, 61, at: time)
        for (part, pose) in [(Part.units, shown.0), (.tens, shown.1)] {
            let jump = try (angle(#require(next[part]), time) - pose).remainder(dividingBy: 2 * .pi)
            #expect(abs(jump) < 1e-4, "\(part)")
        }

        // Large multi-decade jump (12 -> 72): units completes 6 real revolutions at <= Nyquist speed and tens finishes inside it.
        let multiDrive = HistoryMovementDrive()
        _ = try await flights(multiDrive, 12, at: 0)
        let multi = try await flights(multiDrive, 72, at: 10)
        let mUnits = try #require(multi[.units]), mTens = try #require(multi[.tens])
        #expect(abs(mUnits.from.rotationEuler.z - mUnits.to.rotationEuler.z - 60 * pitch) < 1e-3)
        #expect(abs(mTens.from.rotationEuler.z - mTens.to.rotationEuler.z - 6 * pitch) < 1e-3)
        #expect(mUnits.timeline.duration >= 60 / HistoryMovementDrive.maxUnitsStepsPerSecond - 1e-4)
        #expect(mTens.timeline.startTime + Double(mTens.timeline.duration) <= mUnits.timeline.startTime + Double(mUnits.timeline.duration) + 1e-5)
    }

    @Test func coreWheelsAreRigidAndPawlStandsOutsideTheRotatingTeeth() async throws {
        let live = await scene(try state(p: 42, e: 17))
        // No detached static `.ring` layer: each wheel carries its own solid ivory disc/ring and teeth.
        #expect(!live.spatialLayers.contains { $0.id.hasSuffix(".ring") })
        // Runaway tens ring preserves a blurred tooth band rather than dropping its 40 teeth.
        let fullCore = try #require(HistoryBoardView(state: try state(p: 100)).cores.first)
        var tensOut = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
        fullCore.draw(.tens, &tensOut)
        let hasToothBlur = tensOut.primitives.contains { $0.kind == .circle && abs($0.frame.width - 2 * HistoryCoreDial.toothRadius) < 0.2 }
        #expect(hasToothBlur)
        // Pawl lug and left/right bridge mounting screws lie outside `toothRadius` (`23 pt`), never nailed into the rotating tens ring.
        var faceOut = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
        fullCore.drawFace(&faceOut)
        let outerScrews = faceOut.primitives.filter {
            $0.kind == .circle && $0.frame.width < 5 && hypot($0.frame.midX - fullCore.axle.x, $0.frame.midY - fullCore.axle.y) > HistoryCoreDial.toothRadius
        }
        #expect(outerScrews.count >= 3, "left bridge foot, right bridge foot, and outer pawl lug outside toothRadius")
    }

    @Test func gearMeshSparksAndFlamesEscalateWithLoadAndStopWhenStill() throws {
        // Rear train exposes visible opposing-gear meshing points for 0, 1, and 2 fans.
        for fans in 0...2 {
            let board = HistoryBoard(try state(fans: fans).data.screen.sample)
            let meshes = HistoryCaliber(board).meshPoints(in: board)
            #expect(!meshes.isEmpty, "\(fans) fans should expose visible rear gear meshes")
        }
        func sparkCounts(_ p: Double, _ options: DisplayOptions = .init()) throws -> (flows: Int, embers: Int) {
            let core = try #require(HistoryBoardView(state: try state(p: p, e: 10, options: options)).cores.first)
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            core.drawTrain(&out)
            return (out.primitives.count(where: \.isFlowPoint), out.primitives.count { $0.effect?.kind == .ember })
        }
        let idle = try sparkCounts(10)
        let warm = try sparkCounts(40)
        let heavy = try sparkCounts(75)
        let full = try sparkCounts(100)
        #expect(idle == (0, 0), "calm gears below 22 % emit no sparks or embers")
        #expect(warm.flows > 0 && heavy.flows > warm.flows && full.flows >= heavy.flows)
        #expect(heavy.embers > 0 && full.embers >= heavy.embers)
        // Still modes silence sparks cleanly (except a 100 % runaway core under Low Power Mode).
        #expect(try sparkCounts(85, Self.low) == (0, 0))
        #expect(try sparkCounts(100, Self.reduced) == (0, 0))
        #expect(try sparkCounts(100, Self.low).flows > 0 && sparkCounts(100, Self.low).embers > 0)
    }

    /// Sparks that die out fade with the strength that they had. The rear train sparks for the memory pressure and for
    /// the watts of a Mac with a battery too.
    @Test(arguments: ["core", "pressure", "watts"]) func sparksThatDieOutKeepTheirStrength(_ cause: String) async throws {
        func loaded(_ high: Bool) throws -> SwiftalPanelState {
            var state = try state(p: high && cause == "core" ? 85 : 10, e: 10), screen = state.data.screen
            screen.sample?.cpu.usagePercent = 5
            screen.sample?.gpu?.usagePercent = 5
            screen.sample?.memory.pressure = high && cause == "pressure" ? "critical" : "normal"
            screen.sample?.sensors?.systemWatts = high && cause == "watts" ? 200 : 2
            state.data = PanelData(screen)
            #expect(state.readings.hasBattery)
            return state
        }
        func sparks(_ scene: RenderScene, _ layer: String) -> [RenderPrimitive] {
            let groups = Set(scene.spatialLayers.filter { $0.id == layer }.map { UInt32($0.groupId) })
            return scene.primitives.filter { groups.contains($0.scrollGroup) && ($0.isFlowPoint || $0.effect?.kind == .ember) }
        }
        let board = ShownBoard(), rear = "history.height.rear.small", fading = HistoryChange.fade.layer("rear.small-0"), rising = HistoryChange.rise.layer("rear.small-0")
        await board.show(try loaded(true), at: 10)
        let strong = sparks(board.scene, rear)
        #expect(strong.contains(where: \.isFlowPoint) && strong.contains { !$0.isFlowPoint })
        await board.show(try loaded(false), at: 12)
        let dying = sparks(board.scene, fading)
        #expect(sparks(board.scene, rear).isEmpty && sparks(board.scene, rising).isEmpty)
        #expect(dying.map(\.frame.size) == strong.map(\.frame.size) && dying.map(\.opacity) == strong.map(\.opacity) && dying.map(\.fill) == strong.map(\.fill))
        // They are gone with the next sample.
        await board.show(try loaded(false), at: 14)
        #expect(board.scene.spatialLayers.allSatisfy { !$0.id.hasPrefix(HistoryChange.prefix) } && sparks(board.scene, rear).isEmpty)
    }

    /// One place decides whether a gear sparks, so no other part can disagree about the limit.
    @Test func gearsSparkFromTheThresholdOn() throws {
        func drawn(_ percent: Double) throws -> (flows: Int, embers: Int) {
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            try #require(HistoryBoardView(state: try state(p: percent, e: 10)).cores.first).drawTrain(&out)
            return (out.primitives.count(where: \.isFlowPoint), out.primitives.count { $0.effect?.kind == .ember })
        }
        #expect(try drawn(21.9) == (0, 0))
        #expect(try drawn(22).flows > 0 && drawn(22).embers == 0)
    }

    @Test(arguments: 0...3) func rearCaliberAndInnerTileTrainsObeyPlanarMeshingAndBridgeSupport(_ fans: Int) throws {
        let board = HistoryBoard(try state(fans: fans).data.screen.sample)
        let caliber = HistoryCaliber(board)
        // 1. Every same-plane gear pair either meshes at exact pitch tangency with opposite spin, or stays clear.
        for i in caliber.wheels.indices {
            let a = caliber.wheels[i]
            #expect(HistoryTrains.teeth.contains(a.teeth), "fans=\(fans) wheel \(i) teeth=\(a.teeth)")
            for j in (i + 1)..<caliber.wheels.count {
                let b = caliber.wheels[j]
                guard a.plane == b.plane else { continue }
                let gap = hypot(b.x - a.x, b.y - a.y) - (a.r + b.r)
                if gap < 0.7 {
                    #expect((-0.6...0.6).contains(gap), "fans=\(fans) same-plane rim collision: \(i)<->\(j) gap=\(gap)")
                    #expect(a.forward != b.forward, "fans=\(fans) same-plane spin clash: \(i)<->\(j) gap=\(gap)")
                }
            }
        }
        // 2. Every mid-plane hub rests on a bridge (<= 1.5 pt from a bridge segment).
        func segDist(_ p: Point2D, _ a: Point2D, _ b: Point2D) -> Float {
            let dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
            guard l2 > 1e-6 else { return hypot(p.x - a.x, p.y - a.y) }
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }
        for hub in caliber.hubs {
            let supported = caliber.bridges.contains { bridge in
                zip(bridge.points, bridge.points.dropFirst()).contains { segDist(hub.center, $0, $1) <= 1.5 }
            }
            #expect(supported, "fans=\(fans) mid-plane hub at \(hub.center) floats without a supporting bridge")
        }
        // 3. Visible meshes exist for every fan configuration (including 3-fan bank).
        #expect(!caliber.meshPoints(in: board).isEmpty, "fans=\(fans) must expose coplanar opposing rear meshes")
        // 4. Open-worked tile inner trains obey exact planar tangency and opposing spin.
        for id in MetricID.allCases {
            let rect = Rect2D(try #require(board.packages[id]))
            let inner = HistoryCaliber.inner(id, rect)
            for i in inner.indices {
                for j in (i + 1)..<inner.count {
                    let a = inner[i], b = inner[j]
                    let gap = hypot(b.x - a.x, b.y - a.y) - (a.r + b.r)
                    if gap < 0.7 {
                        #expect((-0.6...0.6).contains(gap), "tile \(id) inner overlap \(i)<->\(j) gap=\(gap)")
                        #expect(a.forward != b.forward, "tile \(id) inner spin clash \(i)<->\(j)")
                    }
                }
            }
        }
    }

    @Test(arguments: 0...2) func coreMovementSparksStayOnZZeroAndForkReachesImpulseRoller(_ fans: Int) throws {
        let view = HistoryBoardView(state: try state(p: 65, e: 65, fans: fans))
        for core in view.cores {
            // Fork lever ends on the central impulse roller (within 0.25 * balance.r of balance staff), not at the outer rim.
            let d = hypot(core.balance.x - core.fork.x, core.balance.y - core.fork.y)
            #expect(abs((d - core.forkLeverLength) - core.balance.r * 0.20) < 0.05)
            #expect(core.pose(.fork).shift.z > core.pose(.escape).shift.z && core.pose(.fork).shift.z < core.pose(.balance).shift.z)
            // Every core mesh spark lies on z=0 between actual work-train wheels (never on elevated tens ring or escape wheel).
            #expect(!core.meshPoints.isEmpty)
            for m in core.meshPoints {
                let dEscape = hypot(m.point.x - core.escape.x, m.point.y - core.escape.y)
                #expect(dEscape > core.escape.r + 0.5, "sparks must not emit against constant-beat escape wheel")
            }
            // Barrel outer teeth rotate even below 100 % load (no stationary barrel gear grinding against moving train).
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            core.drawTrain(&out)
            let bx = core.barrel.x, by = core.barrel.y, targetR = core.barrel.r * 0.91
            let animatedBarrelTeeth = out.primitives.filter { prim in
                guard prim.kind == .lineSegment, prim.motion.isAnimated else { return false }
                let pivotDist = hypot(prim.motion.pivot.x - bx, prim.motion.pivot.y - by)
                let r = hypot(prim.frame.midX - bx, prim.frame.midY - by)
                return pivotDist < 0.2 && abs(r - targetR) < 1.2
            }
            #expect(animatedBarrelTeeth.count >= 20, "barrel outer teeth must rotate with the core train below 100 %")
        }
    }

    @Test func aFullCoreRunsAwayAndIsCaughtAtItsNextReading() async throws {
        let drive = HistoryMovementDrive()
        let calm = try await flights(drive, 97, at: 0)
        let run = try await flights(drive, 100, at: 3), fork = try #require(run[.fork])
        for (part, rate) in [(Part.tens, HistoryCoreDial.freeRunTens), (.units, HistoryCoreDial.freeRunUnits)] {
            let flight = try #require(run[part]), rest = try #require(calm[part]).to.rotationEuler.z
            #expect(flight.timeline.repeats && flight.timeline.curve == .linear && abs(flight.timeline.duration - Float(1 / rate)) < 1e-6)
            #expect(abs(flight.from.rotationEuler.z - flight.to.rotationEuler.z - 2 * .pi) < 1e-4)
            #expect(abs((flight.from.rotationEuler.z - rest).remainder(dividingBy: 2 * .pi)) < 1e-4)
        }
        let (seated, away) = (fork.from.translation, fork.to.translation)
        #expect(simd_length(away - seated) > 3 && seated.x == 0 && seated.y == 0 && seated.z == away.z && !fork.timeline.repeats)
        let repeatedRun = try await flights(drive, 100, at: 4)
        #expect(repeatedRun.isEmpty)

        // The layer around a ring has held it back by a third of its way during the start.
        let time = 4.37, shown = try [(Part.tens, HistoryCoreDial.freeRunTens), (.units, HistoryCoreDial.freeRunUnits)].map { part, rate in
            angle(try #require(run[part]), time) + 2 * .pi * Float(rate) * HistoryMovementDrive.catchDuration / 3
        }
        let caught = try await flights(drive, 64, at: time)
        #expect(caught.count == Part.allCases.count)
        for (part, pose) in zip([Part.tens, .units], shown) {
            let flight = try #require(caught[part]), way = flight.from.rotationEuler.z - flight.to.rotationEuler.z
            #expect(abs((flight.from.rotationEuler.z - pose).remainder(dividingBy: 2 * .pi)) < 1e-4, "\(part)")
            #expect(way > 0 && way <= 2 * .pi + 1e-4 && !flight.timeline.repeats, "\(part)")
        }
        #expect(try #require(caught[.balance]).timeline.repeats)
    }

    /// A wheel cannot have its full speed at once. The layer around a ring takes it all away at the start.
    @Test func aRunawayStartsFromRestAndIsCaughtWhereItIs() async throws {
        let drive = HistoryMovementDrive(), calm = await scene(try state(p: 97)), full = await scene(try state(p: 100))
        #expect(!drive.advance(calm, at: 0).isEmpty && !calm.spatialLayers.contains { $0.id.hasPrefix("history.start.") })
        let run = drive.advance(full, at: 3)
        let caught = { drive.advance(calm, at: 3.3) }
        var shown: [Part: Float] = [:]
        for (part, rate) in [(Part.tens, HistoryCoreDial.freeRunTens), (.units, HistoryCoreDial.freeRunUnits)] {
            let ring = try #require(run.first { $0.id == HistoryMovementDrive.prefix + "P.\(part.rawValue)" + HistoryMovementDrive.run })
            let start = try #require(run.first { $0.id == HistoryMovementDrive.start("P", part) })
            #expect(start.timeline.duration == HistoryMovementDrive.catchDuration && !start.timeline.repeats)
            func turned(_ now: Double) -> Float { angle(ring, now) + angle(start, now) }
            let step = 0.001, speed = Float(rate) * 2 * .pi
            #expect(abs(turned(3 + step) - turned(3)) / Float(step) < speed * 0.01, "\(part) starts from rest")
            #expect(abs((turned(3.79) - turned(3.79 - step)) / Float(step) + speed) < speed * 0.05, "\(part) reaches its speed")
            shown[part] = turned(3.3)
        }
        let flights = caught()
        for (part, pose) in shown {
            let ring = try #require(flights.first { $0.id == HistoryMovementDrive.prefix + "P.\(part.rawValue)" })
            #expect(abs((ring.from.rotationEuler.z - pose).remainder(dividingBy: 2 * .pi)) < 1e-3, "\(part)")
        }
    }

    // MARK: - Speed

    /// Angle in turns and speed in turns per second of a wheel with its layer.
    private func shown(_ rotor: GPURotor, _ trains: HistoryTrains, at now: Double) -> (angle: Double, speed: Double) {
        func angle(_ time: Double) -> Double {
            guard let lead = trains.leads.values.lazy.compactMap({ $0[rotor] }).first else { return rotor.cycles(at: time) }
            let layer = SpatialTransition(id: "", from: HistoryChange.spin.declared(at: lead.start, turns: lead.turns), to: .identity,
                                          timeline: GPUTimeline(startTime: lead.start, duration: HistoryChange.duration, curve: .easeOut))
            return rotor.cycles(at: time) + Double(layer.transform(at: time).rotationEuler.z) / (2 * .pi)
        }
        return (angle(now), (angle(now + 0.002) - angle(now)) / 0.002)
    }

    /// The wheels of a core, the blades of a fan and the reels of the film take up a new speed from the angle and the
    /// speed that they show. So they do when the next change comes on the way, and when a bay opens on the way.
    @Test func aNewSpeedTurnsNoWheelByAJump() throws {
        var trains = HistoryTrains()
        func update(_ load: Double, eases: Bool = true, at now: Double) {
            trains.update(HistoryPace(p: load * 100, e: load * 100, options: .init()), level: 0, gpu: load, fans: [GPURotor(rate: Float(load * 2))], eases: eases, at: now)
        }
        var wheels: [(String, () -> GPURotor)] { [("P", { trains.wheel(.p, teeth: 14) }), ("E", { trains.wheel(.e, teeth: 21, forward: false) }), ("fan", { trains.blades[0] }), ("reels", { trains.reels })] }
        update(0.1, eases: false, at: 0)
        #expect(!trains.runsUp && trains.leads.isEmpty)
        // At 2.25 and 6.3 the wheels still gather speed. At 6.3 a bay opens, so they have the new speed at once.
        for (load, now, eases) in [(0.8, 2.0, true), (0.3, 2.25, true), (0.9, 6, true), (0.2, 6.3, false), (0.2, 9, true), (0.95, 12, true)] {
            let before = wheels.map { shown($0.1(), trains, at: now - 1e-5) }
            update(load, eases: eases, at: now)
            for ((name, rotor), old) in zip(wheels, before) {
                let new = shown(rotor(), trains, at: now)
                #expect(abs((new.angle - old.angle).remainder(dividingBy: 1)) < 1e-3, "\(name) angle at \(now)")
                #expect(rotor().phase >= 0 && rotor().phase < 1, "\(name)")
                if eases { #expect(abs(new.speed - old.speed) < 0.02 + abs(old.speed) * 0.02, "\(name) speed at \(now): \(old.speed) -> \(new.speed)") }
                #expect(abs(shown(rotor(), trains, at: now + 0.81).speed - Double(rotor().rate)) < 1e-2, "\(name) speed after \(now)")
            }
            #expect(trains.runsUp == (eases && now != 9))
            trains.settle(at: now)
            #expect(trains.runsUp == (eases && now != 9))
        }
        trains.settle(at: 12.9)
        #expect(!trains.runsUp && trains.leads.isEmpty)
    }

    /// ANI-008. A covered panel stands at the angles that it showed, also when it was covered during a run-up.
    @Test func aCoveredWheelResumesWhereItStoppedOnItsWay() {
        var trains = HistoryTrains()
        for (load, now) in [(0.1, 0.0), (0.9, 3)] {
            trains.update(HistoryPace(p: load * 100, e: 5, options: .init()), level: 0, gpu: load, fans: [GPURotor(rate: Float(load))], eases: now > 0, at: now)
        }
        func angles() -> [Double] { [trains.wheel(.p, teeth: 20), trains.blades[0], trains.reels].map { shown($0, trains, at: 3.3).angle } }
        let before = angles()
        trains.freeze(at: 3.3)
        #expect(!trains.runsUp)
        for (old, new) in zip(before, angles()) { #expect(abs((old - new).remainder(dividingBy: 1)) < 1e-3) }
    }

    /// A fan stops on one of nine angles, where another fan can stand already or can stop with it. Each fan takes its own way
    /// there, from the angle that it shows, and the bead on its bearing goes with it.
    @Test(arguments: [[0.0, 4000], [2000, 5000], [5000]]) func aFanThatStopsTurnsNoOtherFan(_ speeds: [Double]) async throws {
        func fans(_ rpm: [Double]) throws -> SwiftalPanelState {
            var state = try state(), screen = state.data.screen
            screen.sample?.sensors?.fans = rpm.map { .init(rpm: $0, minRPM: 0, maxRPM: 5777) }
            state.data = PanelData(screen)
            return state
        }
        /// Angles in turns of the blades of one fan, or of its bead.
        func angles(_ board: ShownBoard, _ fan: Int, bead: Bool, at now: Double) throws -> [Double] {
            let slot = Rect2D(HistoryBoard(board.state?.data.screen.sample).rotors[fan]).center, layers = board.scene.spatialLayers
            let origin = try #require(layers.first { $0.id == "history.height.registers.still" }).frame.origin, axle = Point2D(x: origin.x + slot.x, y: origin.y + slot.y)
            let spins = Dictionary(uniqueKeysWithValues: HistoryChange.flights(board.scene, at: board.shownAt).filter { $0.id.hasPrefix(HistoryChange.spin.layer("")) }
                .map { ($0.id, Double($0.transform(at: now).rotationEuler.z) / (2 * .pi)) })
            return board.scene.primitives.filter { $0.motion != .none && $0.isSpinningPoint == bead && hypot($0.motion.pivot.x - axle.x, $0.motion.pivot.y - axle.y) < 0.05 }.compactMap { shape in
                var turns = GPURotor(rate: shape.motion.rate, phase: shape.motion.phase).cycles(at: now), layer = layers.first { UInt32($0.groupId) == shape.scrollGroup }
                while let at = layer {
                    // A wheel of the rear train can stand on the same axle.
                    if at.id.contains(".rear.") { return nil }
                    (turns, layer) = (turns + (spins[at.id] ?? 0), layers.first { $0.groupId == at.parentGroup })
                }
                return turns
            }
        }
        func way(_ a: Double, _ b: Double) -> Double { (b - a).remainder(dividingBy: 1) }
        for step in 0..<100 {
            let board = ShownBoard(), stop = 6 + Double(step) * 0.05
            for (rpm, now) in [(speeds.map { _ in 3000 }, 1.0), (speeds, 3), (speeds, 5)] { await board.show(try fans(rpm), at: now) }
            let old = try speeds.indices.map { i in try [false, true].map { try angles(board, i, bead: $0, at: stop) } }
            await board.show(try fans(speeds.map { _ in 0 }), at: stop)
            let ends = try speeds.indices.map { try #require(angles(board, $0, bead: false, at: stop + 1).first) }
            guard abs(way(ends[0], ends[speeds.count - 1])) < 1e-4 else { continue }
            for (i, speed) in speeds.enumerated() {
                for (bead, was) in zip([false, true], old[i]) where !bead || speed > 0 {
                    let start = try #require(was.first), shown = try angles(board, i, bead: bead, at: stop), next = try angles(board, i, bead: bead, at: stop + 0.05)
                    #expect(!shown.isEmpty && shown.allSatisfy { abs(way(start, $0)) < 1e-3 }, "fan \(i) bead \(bead): \(start) -> \(shown)")
                    // A fan that turns goes on the same way. One that stands does not move.
                    #expect(next.allSatisfy { speed > 0 ? way(start, $0) < -0.001 : abs(way(start, $0)) < 1e-6 }, "fan \(i) bead \(bead): \(start) -> \(next)")
                }
            }
            return
        }
        Issue.record("no two fans stopped at the same angle")
    }

    /// While a machine takes up its speed, each of its wheels has one layer about its axle with turning shapes in it.
    @Test func everyWheelThatGathersSpeedTurnsInALayerOfItsOwn() async throws {
        func loaded(_ load: Double) throws -> SwiftalPanelState {
            var state = try state(p: load, e: load * 0.9), screen = state.data.screen
            screen.sample?.gpu?.usagePercent = load
            screen.sample?.sensors?.fans = Array(repeating: .init(rpm: 1500 + load * 30, minRPM: 1200, maxRPM: 5777), count: 2)
            state.data = PanelData(screen)
            return state
        }
        let board = ShownBoard(), size = HistoryBoard.size
        await board.show(try loaded(10), at: 10)
        #expect(!board.scene.spatialLayers.contains { $0.id.hasPrefix(HistoryChange.prefix) })
        await board.show(try loaded(80), at: 12)
        let view = HistoryBoardView(state: try #require(board.state)), tile = Rect2D(try #require(view.board.packages[.gpu]))
        let film = HistoryProjector(frame: tile, level: 0.8, hot: false, contrast: false).strip
        let trains = view.cores.map { core in ([core.barrel, core.third, core.fourth] + core.extras).map { Point2D(x: $0.x, y: $0.y) } }
        let expected: [(String, [Point2D])] = [
            ("P", trains[0]), ("E", trains[1]), ("fan", view.board.rotors.map { Rect2D($0).center }),
            ("reel", [film.x, film.maxX].map { Point2D(x: $0, y: film.midY) })]
        let spins = board.scene.spatialLayers.filter { $0.id.hasPrefix(HistoryChange.spin.layer("")) }
        #expect(spins.count == expected.reduce(0) { $0 + $1.1.count })
        for (machine, axles) in expected {
            #expect(!axles.isEmpty)
            for axle in axles {
                let layer = try #require(spins.first { hypot($0.declared.anchor.x * size.width - axle.x, $0.declared.anchor.y * size.height - axle.y) < 0.05 }, "\(machine) at \(axle)")
                let inside = Set([layer.groupId] + board.scene.spatialLayers.filter { $0.parentGroup == layer.groupId }.map(\.groupId))
                let shapes = board.scene.primitives.filter { $0.scrollGroup <= UInt32(UInt16.max) && inside.contains(UInt16($0.scrollGroup)) }
                #expect(!shapes.isEmpty && layer.declared.rotationEuler.z != 0, "\(machine) at \(axle)")
                for shape in shapes {
                    #expect(shape.motion.isAnimated && hypot(shape.motion.pivot.x - layer.frame.x - axle.x, shape.motion.pivot.y - layer.frame.y - axle.y) < 0.05, "\(machine) at \(axle)")
                }
            }
        }
        // The next sample at the same load takes the layers away.
        await board.show(try loaded(80), at: 14)
        #expect(!board.scene.spatialLayers.contains { $0.id.hasPrefix(HistoryChange.prefix) })
        // A runaway takes the rear train with it.
        await board.show(try loaded(100), at: 16)
        for plane in ["rear.small", "rear.large"] {
            #expect(board.scene.spatialLayers.contains { $0.id.hasPrefix(HistoryChange.spin.layer(plane)) }, "\(plane)")
        }
    }

    /// A lost RPM reading moves the dials, and Swiftal drops the flights of moved layers.
    @Test func aMovedDialStartsItsLoopsAgain() async throws {
        for p in [74.0, 100] {
            let drive = HistoryMovementDrive()
            _ = try await flights(drive, p, at: 0)
            let steady = try await flights(drive, p, at: 1)
            #expect(steady.isEmpty)
            let moved = try await flights(drive, p, at: 2, fans: 1)
            #expect(Set(moved.keys).isSuperset(of: p == 100 ? [.balance, .escape, .fork, .units, .tens] : [.balance, .escape, .fork]))
            let afterMove = try await flights(drive, p, at: 3, fans: 1)
            #expect(afterMove.isEmpty)
        }
    }

    @Test func aQuickSecondChangeDoesNotHoldBackTheCarry() async throws {
        let drive = HistoryMovementDrive()
        _ = try await flights(drive, 19, at: 0)
        let carry = try await flights(drive, 20, at: 5)
        #expect(carry[.tens] != nil)
        let next = try await flights(drive, 21, at: 5.1)
        #expect(next[.units] != nil && next[.tens] == nil)
    }

    @Test func layersThatLeaveTheSceneEndTheirLoops() async throws {
        let drive = HistoryMovementDrive()
        var loops: Set<String> = []
        func publish(_ state: SwiftalPanelState, at now: Double) async {
            for flight in drive.advance(await scene(state), at: now) {
                if flight.timeline.repeats { loops.insert(flight.id) } else { loops.remove(flight.id) }
            }
        }
        await publish(try state(p: 100), at: 0)
        #expect(loops.contains(HistoryMovementDrive.prefix + "P.units" + HistoryMovementDrive.run))
        await publish(try state(p: 60), at: 1)
        #expect(!loops.isEmpty && !loops.contains { $0.hasSuffix(HistoryMovementDrive.run) })
        await publish(try state(p: 100, options: Self.reduced), at: 2)
        #expect(loops.isEmpty)
    }

    /// ANI-008. The next surface of the panel gets the beat that the covered one had reached.
    @Test func aNewSurfaceKeepsTheBeat() async throws {
        let beat = Double(HistoryMovementDrive.beat), held = 0.3
        let beatFlights = try await flights(HistoryMovementDrive(epoch: 50 - held), 74, at: 50 + 4 * beat)
        let balance = try #require(beatFlights[.balance])
        #expect(abs(50 + 4 * beat - balance.timeline.startTime - held) < 1e-6)
        // The counter-rotation stands at zero where a beat starts, so the swing always has the same middle.
        var trains = HistoryTrains()
        for epoch in [50 - held, 1234.567] {
            trains.startBeat(at: epoch)
            #expect(trains.balance.rate == -HistoryMovementDrive.balanceTurns / HistoryMovementDrive.beat)
            for beats in [0.0, 1, 400] { #expect(abs(trains.balance.cycles(at: epoch + beats * beat).remainder(dividingBy: 1)) < 1e-3) }
        }
    }

    @Test func aLockedMovementStartsAgainFromItsOwnReading() async throws {
        let drive = HistoryMovementDrive()
        _ = try await flights(drive, 74, at: 0)
        let locked = try await flights(drive, 20, at: 1, options: Self.low)
        #expect(locked.isEmpty)
        let again = try await flights(drive, 20, at: 2)
        #expect(again.count == Part.allCases.count)
        for part in [Part.units, .tens] { #expect(try #require(again[part]).timeline.duration == 0) }
    }

    /// ANI-008. A new surface continues a runaway core from the ring angles captured when it was covered.
    @Test func aNewSurfaceResumesARunawayCoreFromItsSavedAngles() async throws {
        let saved: [Part: Float] = [.tens: -1.1, .units: -2.4]
        let drive = HistoryMovementDrive(epoch: 10, runaways: ["P": saved])
        let resumed = try await flights(drive, 100, at: 50)
        for (part, expected) in saved {
            let flight = try #require(resumed[part])
            #expect(flight.timeline.repeats && abs((flight.from.rotationEuler.z - expected).remainder(dividingBy: 2 * .pi)) < 1e-4, "\(part)")
        }
        // A blank pre-panel scene published before the board mounts must not discard the saved angles.
        #expect(!HistoryMovementDrive.hasContent(RenderScene()))
        let fullScene = await scene(try state(p: 100))
        #expect(HistoryMovementDrive.hasContent(fullScene))
        let blankFirst = HistoryMovementDrive(epoch: 10, runaways: ["P": saved])
        #expect(blankFirst.advance(RenderScene(), at: 49).isEmpty)
        let afterBlank = try await flights(blankFirst, 100, at: 50)
        for (part, expected) in saved {
            let flight = try #require(afterBlank[part])
            #expect(flight.timeline.repeats && abs((flight.from.rotationEuler.z - expected).remainder(dividingBy: 2 * .pi)) < 1e-4, "\(part)")
        }
        // If the load fell while covered, the saved runaway angles are dropped and the dial snaps to its new reading.
        let cooled = try await flights(HistoryMovementDrive(epoch: 10, runaways: ["P": saved]), 64, at: 50)
        for part in [Part.tens, .units] {
            let flight = try #require(cooled[part])
            #expect(flight.timeline.duration == 0 && flight.from == flight.to, "\(part)")
        }
    }
}
