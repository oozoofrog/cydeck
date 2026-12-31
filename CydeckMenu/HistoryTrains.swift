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

/// Phase-continuous rotation of every wheel on the DEM board. A core train follows the load of its core, and the rear
/// train the strain of the system. A train has one speed in teeth per second, and a change of speed never moves a wheel. Swiftal turns the wheels on the GPU and rounds each to a multiple
/// of 1/256 turn per second, so the teeth of two wheels slowly drift against each other.
struct HistoryTrains: Equatable, Sendable {
    enum Train: Int, CaseIterable, Sendable { case p, e, rear }

    /// Teeth per second at the nominal drive pace, and while a core stands at `100 %`.
    static let calm = 1.2, runaway = 45.0
    /// Teeth per second of a core train. Equal steps of load are equal ratios of speed, so every step is as plain as the others.
    static func speed(_ load: Double) -> Double { 0.6 * pow(25, min(1, max(0, load))) }
    static let teeth = 7...80

    /// One rotor per number of teeth in each train.
    private var rotors = Train.allCases.map { _ in teeth.map { _ in GPURotor() } }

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

    /// Last load at which the sparks of each train, then of the calculator, burnt.
    private var embers = [0.0, 0, 0, 0]

    /// Load that the sparks show. Sparks that die out keep the strength they had. `nil` is the calculator.
    func sparkLoad(_ train: Train?, _ load: Double) -> Double {
        let floor = HistoryPhysicalLoad.sparkThreshold
        return load > floor ? load : max(floor, embers[train?.rawValue ?? 3])
    }

    /// Turns the balance wheels back against their eased layers. `HistoryMovementDrive` explains the beat.
    private(set) var balance = GPURotor(rate: -HistoryMovementDrive.balanceTurns / HistoryMovementDrive.beat)

    /// Puts the balance wheels at rest in the middle of their swing at `epoch`, where a beat starts.
    mutating func startBeat(at epoch: Double) {
        balance = GPURotor().rebased(rate: Double(balance.rate), at: epoch)
    }

    func rotor(_ train: Train, teeth: Int, forward: Bool = true) -> GPURotor {
        let rotor = rotors[train.rawValue][min(Self.teeth.upperBound, max(Self.teeth.lowerBound, teeth)) - Self.teeth.lowerBound]
        return forward ? rotor : GPURotor(rate: -rotor.rate, phase: -rotor.phase)
    }

    /// Holds every wheel at the angle it shows, so a covered panel resumes there.
    mutating func freeze(at now: Double = GPUMotionClock.now()) {
        rotors = rotors.map { $0.map { $0.frozen(at: now) } }
        engine = engine.frozen(at: now)
        drum = drum.frozen(at: now)
        film = film.frozen(at: now)
        reels = reels.frozen(at: now)
        mail = mail.map { $0.frozen(at: now) }
        bars = bars.map { $0.frozen(at: now) }
        signals = signals.map { $0.frozen(at: now) }
    }

    /// `power`, `cpu` and `gpu` are on `0...1`. Their machines stand while they are `nil`.
    /// `mail` holds the two network rates and `disk` the two disk rates on `0...1`.
    mutating func update(_ pace: HistoryPace, level: Int, power: Double? = nil, cpu: Double? = nil, gpu: Double? = nil, mail rates: [Float] = [0, 0],
                         disk: [Float] = [0, 0], at now: Double = GPUMotionClock.now()) {
        let loads = [pace.loads.p, pace.loads.e, [pace.loads.p, pace.loads.e, power ?? 0, cpu ?? 0, gpu ?? 0].max() ?? 0, cpu ?? 0]
        embers = zip(loads, embers).map { $0 > HistoryPhysicalLoad.sparkThreshold ? $0 : $1 }
        engine = engine.rebased(rate: power.map(HistoryEngine.speed) ?? 0, at: now)
        drum = drum.rebased(rate: cpu.map(HistoryCalculator.speed) ?? 0, at: now)
        let pictures = gpu.map(HistoryProjector.speed) ?? 0
        film = film.rebased(rate: pictures / Double(HistoryProjector.frames), at: now)
        reels = reels.rebased(rate: pictures * HistoryProjector.reelTurn, at: now)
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
            for (i, teeth) in Self.teeth.enumerated() {
                rotors[train.rawValue][i] = rotors[train.rawValue][i].rebased(rate: speed / Double(teeth), at: now)
            }
        }
    }
}
