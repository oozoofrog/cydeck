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

    /// The layer of the sparks fades. What is in it must not turn small first.
    @Test func sparksThatDieOutKeepTheirStrength() throws {
        func drawn(_ core: HistoryMovement) -> (flows: Int, embers: Int) {
            var out = PrimitiveEmitter(bounds: Rect2D(width: HistoryBoard.size.width, height: HistoryBoard.size.height))
            core.drawSparks(&out)
            return (out.primitives.count(where: \.isFlowPoint), out.primitives.count { $0.effect?.kind == .ember })
        }
        var trains = HistoryTrains()
        func core(_ p: Double) throws -> HistoryMovement {
            var state = try state(p: p, e: 10)
            trains.update(HistoryPace(state), level: 0, at: 1)
            state.trains = trains
            return try #require(HistoryBoardView(state: state).cores.first)
        }
        let quiet = try core(10), fierce = try core(85), dying = try core(10)
        #expect(quiet.sparkOpacity == 0 && fierce.sparkOpacity == 1 && dying.sparkOpacity == 0)
        #expect(drawn(fierce).embers > 0 && drawn(dying) == drawn(fierce) && drawn(quiet).embers == 0)
        // The next small sparks do not take the strength of the old ones.
        #expect(try drawn(core(30)).embers == 0 && drawn(core(10)).embers == 0)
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
        #expect(drive.advance(calm, at: 0).filter { $0.id.hasPrefix("history.start.") }.allSatisfy { $0.timeline.duration == 0 })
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
            let start = try #require(flights.first { $0.id == HistoryMovementDrive.start("P", part) })
            #expect(start.timeline.duration == 0 && start.to.rotationEuler.z == 0, "\(part)")
        }
    }

    // MARK: - Speed

    /// A board with one turning wheel.
    private func wheel(_ rotor: GPURotor) -> RenderScene {
        var scene = RenderScene()
        scene.spatialLayers = [SpatialLayerInfo(id: HistoryRotorDrive.prefix + "test", viewportID: HistoryBoard.viewportID, groupId: 1,
                                                frame: Rect2D(width: 10, height: 10), declared: Transform3D(anchor: SIMD3(0.5, 0.5, 0)),
                                                parentGroup: 0, clipRect: .infinite, zIndex: 0)]
        scene.primitives = [RenderPrimitive(frame: Rect2D(width: 1, height: 1), kind: .lineSegment, fill: .white,
                                            motion: PrimitiveMotion(pivot: Point2D(x: 5, y: 5), rate: rotor.rate, phase: rotor.phase), scrollGroup: 1)]
        return scene
    }

    @Test func aNewSpeedTurnsNoWheelByAJump() throws {
        let drive = HistoryRotorDrive()
        var rotor = GPURotor(rate: 0.25)
        var flight = try #require(drive.advance(wheel(rotor), at: 0).first)
        #expect(flight.timeline.duration == 0 && flight.to.rotationEuler.z == 0)
        #expect(drive.advance(wheel(rotor), at: 1).isEmpty)
        // The second change comes while the wheel still gathers speed.
        for (rate, now) in [(1.0, 2.0), (0.125, 2.25), (-0.5, 6)] {
            func turned(_ time: Double) -> Double { rotor.radians(at: time) + Double(angle(flight, time)) }
            func speed(_ time: Double) -> Double { (turned(time + 0.002) - turned(time - 0.002)) / 0.004 }
            let (place, pace) = (turned(now), speed(now - 0.002))
            rotor = rotor.rebased(rate: rate, at: now)
            flight = try #require(drive.advance(wheel(rotor), at: now).first)
            #expect(flight.timeline.duration == HistoryRotorDrive.duration)
            #expect(abs((turned(now) - place).remainder(dividingBy: 2 * .pi)) < 1e-3, "angle at \(now)")
            #expect(abs(speed(now + 0.002) - pace) < 0.12, "speed at \(now)")
            #expect(abs(speed(now + 0.9) - rate * 2 * .pi) < 0.02, "speed after \(now)")
        }
    }

    /// ANI-008. A new surface shows every wheel at the angle that the covered one had.
    @Test func aNewSurfaceKeepsTheAngleOfAWheel() throws {
        let id = HistoryRotorDrive.prefix + "test", drive = HistoryRotorDrive(angles: [id: 1.25])
        #expect(drive.advance(RenderScene(), at: 1).isEmpty)
        let first = try #require(drive.advance(wheel(GPURotor(rate: 0.25)), at: 2).first)
        #expect(first.timeline.duration == 0 && first.to.rotationEuler.z == 1.25)
    }

    /// Every train and fan wheel has a layer, and everything in it turns with one rotor about the pivot of the layer.
    @Test func everyWheelTurnsInALayerOfItsOwn() async throws {
        let size = HistoryBoard.size
        for p in [74.0, 100] {
            let view = try state(p: p), scene = await scene(view), board = HistoryBoard(view.data.screen.sample)
            let spins = scene.spatialLayers.filter { $0.id.hasPrefix(HistoryRotorDrive.prefix) }
            #expect(spins.count == HistoryCaliber(board).wheels.count + HistoryBoardView(state: view).cores.reduce(0) { $0 + $1.gears.count } + board.rotors.count + 2)
            for layer in spins {
                let shapes = scene.primitives.filter { $0.scrollGroup == UInt32(layer.groupId) }
                let motion = shapes.first?.motion
                #expect(shapes.allSatisfy { $0.motion == motion }, "\(layer.id)")
                guard let motion, motion.isAnimated else { continue }
                #expect(abs(motion.pivot.x - layer.frame.x - layer.declared.anchor.x * size.width) < 0.01
                    && abs(motion.pivot.y - layer.frame.y - layer.declared.anchor.y * size.height) < 0.01, "\(layer.id)")
            }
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
