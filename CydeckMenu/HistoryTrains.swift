import Foundation
import Swiftal

/// How fast the wheels of the DEM board turn. A core at `100 %` loses its anchor, so its train runs away and takes
/// the rear train with it.
struct HistoryPace: Equatable, Sendable {
    enum Gait: Equatable, Sendable { case still, calm, runaway }

    let p: Gait
    let e: Gait
    /// Load of the two cores on `0...1`. `0` without a reading.
    let loads: (p: Double, e: Double)
    var rear: Gait { p == .runaway || e == .runaway ? .runaway : p == .calm || e == .calm ? .calm : .still }

    /// Low Power Mode locks the works, but not a runaway: a locked ring cannot say `100 %`.
    /// Reduce Motion stops everything.
    init(p: Double?, e: Double?, options: DisplayOptions) {
        func gait(_ percent: Double?) -> Gait {
            if options.reduceMotion { return .still }
            if HistoryCoreDial.Reading(percent: percent) == .full, options.loops || options.lowPower { return .runaway }
            return options.still ? .still : .calm
        }
        func load(_ percent: Double?) -> Double { percent.map { $0.isFinite ? min(1, max(0, $0 / 100)) : 0 } ?? 0 }
        self.p = gait(p)
        self.e = gait(e)
        loads = (load(p), load(e))
    }

    static func == (a: Self, b: Self) -> Bool { a.p == b.p && a.e == b.e && a.loads == b.loads }

    init(_ state: SwiftalPanelState) {
        // Only a core that the board shows can run away.
        let sample = state.data.screen.sample, cpu = HistoryBoard(sample).clusters.isEmpty ? nil : sample?.cpu
        self.init(p: cpu?.pCorePercent, e: cpu?.eCorePercent, options: state.theme.options)
    }

    subscript(_ train: HistoryTrains.Train) -> Gait {
        switch train {
        case .p: p
        case .e: e
        case .rear: rear
        }
    }
}

/// Frame rate of a DEM board. Most of the cost of the open panel is a fixed price per frame, so a board that only turns
/// its slow wheels draws half the frames.
enum HistoryCadence {
    static let calmFPS = 30.0
    /// Frames that one tooth needs on its way to the next one. With fewer, a wheel seems to stand or to turn back.
    static let framesPerTooth = 3.0

    /// `cpu` is on `0...1`, `level` is a `LoadPace` level. The drum of the calculator is the first part that is too fast,
    /// then the train of a busy core.
    static func isCalm(_ pace: HistoryPace, cpu: Double?, level: Int) -> Bool {
        level < LoadPace.nominal
            && calmFPS >= framesPerTooth * HistoryTrains.speed(max(pace.loads.p, pace.loads.e))
            && calmFPS >= framesPerTooth * HistoryCalculator.speed(cpu ?? 0) * Double(HistoryCalculator.pitches)
    }
}

/// A wheel has mass, so it takes up a new speed over `duration`. A `GPURotor` has the new speed at once. The layer
/// around the wheel (`HistoryChange`) takes the difference away: it starts turned by `way` and comes to rest with a
/// cubic ease-out, so the wheel starts with the angle and the speed that it showed.
struct HistoryRunUp: Equatable, Sendable {
    static let duration = 0.8
    /// Way of the layer in the unit of the speed, and the time at which it started.
    private(set) var way = 0.0, start = 0.0
    /// `nil` before the first speed. A wheel that appears already has its speed.
    private var speed: Double?

    /// Part of the run-up that is still to come.
    private func left(_ now: Double) -> Double { way == 0 ? 0 : min(1, max(0, 1 - (now - start) / Self.duration)) }

    /// Takes up `next` per second and returns the way that the rotor must go, so that the wheel stands where it is seen.
    /// The eye does not see a step of a sixth of the speed, and no step under `least`.
    mutating func take(_ next: Double, least: Double = 0, eases: Bool, at now: Double) -> Double {
        let left = left(now), seen = way * left * left * left
        defer { speed = next }
        guard eases, let speed else {
            way = 0
            return seen
        }
        guard abs(next - speed) > max(least, max(abs(next), abs(speed)) / 6) else { return 0 }
        way = (next - speed) * Self.duration / 3 + way * left * left
        start = now
        return seen - way
    }

    /// Moves the place where the wheel comes to rest.
    mutating func rest(_ shift: Double) { way -= shift }

    /// Forgets a run-up that is over, so its wheel needs no layer.
    mutating func settle(at now: Double) { if left(now) == 0 { way = 0 } }
}

/// Phase-continuous rotation of every wheel on the DEM board. A core train follows the load of its core, and the rear
/// train the strain of the system. A train has one speed in teeth per second, and a change of speed never moves a wheel. Swiftal turns the wheels on the GPU and rounds each to a multiple
/// of 1/256 turn per second, so the teeth of two wheels slowly drift against each other.
struct HistoryTrains: Equatable, Sendable {
    enum Train: Int, CaseIterable, Sendable { case p, e, rear }
    /// Wheels that take up a new speed together.
    enum Machine: Hashable, Sendable { case train(Train), fan(Int), reels }

    /// Teeth per second at the nominal drive pace, and while a core stands at `100 %`.
    static let calm = 1.2, runaway = 45.0
    /// Teeth per second of a core train. Equal steps of load are equal ratios of speed, so every step is as plain as the others.
    static func speed(_ load: Double) -> Double { 0.6 * pow(25, min(1, max(0, load))) }
    static let teeth = 7...80

    /// One rotor per number of teeth in each train.
    private var rotors = Train.allCases.map { _ in teeth.map { _ in GPURotor() } }

    /// The same wheels where they face the viewer. A layer around each eases a new speed (`leads`).
    private var wheels = Train.allCases.map { _ in teeth.map { _ in GPURotor() } }
    private var runUps = Train.allCases.map { _ in HistoryRunUp() }
    /// Blades of each fan. Their speed is that of the `FanRotorBank`, but a layer eases it.
    private(set) var blades: [GPURotor] = []
    private var bladeRunUps: [HistoryRunUp] = [], reelRunUp = HistoryRunUp()

    /// Flywheel of the steam engine (`HistoryEngine`). Its speed follows the measured power.
    private(set) var engine = GPURotor()
    /// Drum of the calculator (`HistoryCalculator`). Its speed follows the CPU load.
    private(set) var drum = GPURotor()
    /// Film of the projector (`HistoryProjector`): one cycle is the way between its reels. Then the reels.
    private(set) var film = GPURotor(), reels = GPURotor()
    /// The two tubes of the pneumatic post (`HistoryPost`): one cycle is the way of a capsule. In, then out.
    private(set) var mail = [GPURotor(), GPURotor()]

    /// Row bars of the crossbar (`HistoryCrossbar`): one cycle is a swing to and fro. Read, then write.
    private(set) var bars = [GPURotor(), GPURotor()]
    /// The signals on those bars: one cycle is the way through the grid.
    private(set) var signals = [GPURotor(), GPURotor()]

    /// Turns the balance wheels back against their eased layers. `HistoryMovementDrive` explains the beat.
    private(set) var balance = GPURotor(rate: -HistoryMovementDrive.balanceTurns / HistoryMovementDrive.beat)

    /// Puts the balance wheels at rest in the middle of their swing at `epoch`, where a beat starts.
    mutating func startBeat(at epoch: Double) {
        balance = GPURotor().rebased(rate: Double(balance.rate), at: epoch)
    }

    func rotor(_ train: Train, teeth: Int, forward: Bool = true) -> GPURotor { Self.pick(rotors[train.rawValue], teeth, forward) }

    /// Rotor of a wheel that can have a layer of its own.
    func wheel(_ train: Train, teeth: Int, forward: Bool = true) -> GPURotor { Self.pick(wheels[train.rawValue], teeth, forward) }

    private static func pick(_ rotors: [GPURotor], _ count: Int, _ forward: Bool) -> GPURotor {
        let rotor = rotors[min(teeth.upperBound, max(teeth.lowerBound, count)) - teeth.lowerBound]
        return forward ? rotor : back(rotor)
    }

    private static func back(_ rotor: GPURotor) -> GPURotor { GPURotor(rate: -rotor.rate, phase: -rotor.phase) }

    /// The same rotor, further by `turns`. Swiftal marks no shape of a rotor that stands at exactly zero, and its layer would not find it.
    private static func turned(_ rotor: GPURotor, _ turns: Double) -> GPURotor {
        guard turns != 0 else { return rotor }
        let phase = Float((Double(rotor.phase) + turns).remainder(dividingBy: 1))
        return GPURotor(rate: rotor.rate, phase: phase == 0 ? 1e-6 : phase)
    }

    /// Turns by which the layer around a wheel starts, and the time of that start, for each rotor that takes up its speed.
    typealias Leads = [GPURotor: (turns: Double, start: Double)]

    /// Two fans can stop at the same angle, so a rotor alone does not say which wheel it is.
    var leads: [Machine: Leads] {
        var leads: [Machine: Leads] = [:]
        for train in Train.allCases {
            let run = runUps[train.rawValue]
            guard run.way != 0 else { continue }
            for (rotor, teeth) in zip(wheels[train.rawValue], Self.teeth) {
                let turns = run.way / Double(teeth)
                leads[.train(train), default: [:]][rotor] = (turns, run.start)
                leads[.train(train), default: [:]][Self.back(rotor)] = (-turns, run.start)
            }
        }
        for (i, run) in bladeRunUps.enumerated() where run.way != 0 { leads[.fan(i)] = [blades[i]: (run.way, run.start)] }
        if reelRunUp.way != 0 { leads[.reels] = [reels: (reelRunUp.way, reelRunUp.start)] }
        return leads
    }

    /// `true` while a wheel takes up its speed.
    var runsUp: Bool { (runUps + bladeRunUps + [reelRunUp]).contains { $0.way != 0 } }

    /// Forgets the run-ups that are over. The next scene then needs no layers for them.
    mutating func settle(at now: Double) {
        for i in runUps.indices { runUps[i].settle(at: now) }
        for i in bladeRunUps.indices { bladeRunUps[i].settle(at: now) }
        reelRunUp.settle(at: now)
    }

    /// Holds every wheel at the angle it shows, so a covered panel resumes there.
    mutating func freeze(at now: Double = GPUMotionClock.now()) {
        rotors = rotors.map { $0.map { $0.frozen(at: now) } }
        for train in runUps.indices {
            let shift = runUps[train].take(0, eases: false, at: now)
            for (i, teeth) in Self.teeth.enumerated() { wheels[train][i] = Self.turned(wheels[train][i].frozen(at: now), shift / Double(teeth)) }
        }
        for i in blades.indices { blades[i] = Self.turned(blades[i].frozen(at: now), bladeRunUps[i].take(0, eases: false, at: now)) }
        let shift = reelRunUp.take(0, eases: false, at: now)
        (runUps, bladeRunUps, reelRunUp) = (runUps.map { _ in .init() }, bladeRunUps.map { _ in .init() }, .init())
        engine = engine.frozen(at: now)
        drum = drum.frozen(at: now)
        film = film.frozen(at: now)
        reels = Self.turned(reels.frozen(at: now), shift)
        mail = mail.map { $0.frozen(at: now) }
        bars = bars.map { $0.frozen(at: now) }
        signals = signals.map { $0.frozen(at: now) }
    }

    /// `power`, `cpu` and `gpu` are on `0...1`. Their machines stand while they are `nil`.
    /// `mail` holds the two network rates and `disk` the two disk rates on `0...1`. `fans` are the rotors of the `FanRotorBank`.
    /// Without `eases`, wheels, blades and reels have the new speed at once, and no wheel moves.
    mutating func update(_ pace: HistoryPace, level: Int, power: Double? = nil, cpu: Double? = nil, gpu: Double? = nil, mail rates: [Float] = [0, 0],
                         disk: [Float] = [0, 0], fans: [GPURotor] = [], eases: Bool = false, at now: Double = GPUMotionClock.now()) {
        engine = engine.rebased(rate: power.map(HistoryEngine.speed) ?? 0, at: now)
        drum = drum.rebased(rate: cpu.map(HistoryCalculator.speed) ?? 0, at: now)
        let pictures = gpu.map(HistoryProjector.speed) ?? 0
        film = film.rebased(rate: pictures / Double(HistoryProjector.frames), at: now)
        reels = Self.turned(reels.rebased(rate: pictures * HistoryProjector.reelTurn, at: now),
                            reelRunUp.take(pictures * HistoryProjector.reelTurn, eases: eases, at: now))
        if blades.count != fans.count { (blades, bladeRunUps) = (fans, fans.map { _ in .init() }) }
        for (i, fan) in fans.enumerated() {
            let stops = blades[i].isSpinning && !fan.isSpinning
            blades[i] = Self.turned(blades[i].rebased(rate: Double(fan.rate), at: now), bladeRunUps[i].take(Double(fan.rate), eases: eases, at: now))
            guard stops else { continue }
            // Stopped blades stand on a blade pitch, like the rotor of the bank.
            let pitch = Double(HistoryBoard.bladeCount), phase = Double(blades[i].phase)
            let shift = (phase * pitch).rounded() / pitch - phase
            blades[i] = Self.turned(blades[i], shift)
            if eases { bladeRunUps[i].rest(shift) }
        }
        mail = zip(mail, rates).map { $0.rebased(rate: $1 > 0 ? Double(HistoryPost.pace($1)) : 0, at: now) }
        bars = zip(bars, disk).map { $0.rebased(rate: HistoryCrossbar.swing($1), at: now) }
        signals = zip(signals, disk).map { $0.rebased(rate: Double(HistoryCrossbar.pace($1)), at: now) }
        for train in Train.allCases {
            let speed = switch pace[train] {
            case .still: 0.0
            case .calm:
                switch train {
                case .p: Self.speed(pace.loads.p)
                case .e: Self.speed(pace.loads.e)
                case .rear: Self.calm * Double(LoadPace.rate(level: level))
                }
            case .runaway: Self.runaway
            }
            // With a step of half a tooth per second, a run-up shifts a tooth by less than half a point. Nobody sees that, but every wheel would need a layer.
            let shift = runUps[train.rawValue].take(speed, least: 0.5, eases: eases, at: now)
            for (i, teeth) in Self.teeth.enumerated() {
                rotors[train.rawValue][i] = rotors[train.rawValue][i].rebased(rate: speed / Double(teeth), at: now)
                wheels[train.rawValue][i] = Self.turned(wheels[train.rawValue][i].rebased(rate: speed / Double(teeth), at: now), shift / Double(teeth))
            }
        }
    }
}
