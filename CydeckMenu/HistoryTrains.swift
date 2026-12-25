import Swiftal

/// How fast the wheels of the DEM board turn. A core at `100 %` loses its anchor, so its train runs away and takes
/// the rear train with it.
struct HistoryPace: Equatable, Sendable {
    enum Gait: Equatable, Sendable { case still, calm, runaway }

    let p: Gait
    let e: Gait
    var rear: Gait { p == .runaway || e == .runaway ? .runaway : p == .calm || e == .calm ? .calm : .still }

    /// Low Power Mode locks the works, but not a runaway: a locked ring cannot say `100 %`.
    /// Reduce Motion stops everything.
    init(p: Double?, e: Double?, options: DisplayOptions) {
        func gait(_ percent: Double?) -> Gait {
            if options.reduceMotion { return .still }
            if HistoryCoreDial.Reading(percent: percent) == .full, options.loops || options.lowPower { return .runaway }
            return options.still ? .still : .calm
        }
        self.p = gait(p)
        self.e = gait(e)
    }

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

/// Phase-continuous rotation of every wheel on the DEM board. A train has one nominal speed in teeth per
/// second, and a change of speed never moves a wheel. Swiftal turns the wheels on the GPU and rounds each to a multiple
/// of 1/256 turn per second, so the teeth of two wheels slowly drift against each other.
struct HistoryTrains: Equatable, Sendable {
    enum Train: Int, CaseIterable, Sendable { case p, e, rear }

    /// Teeth per second at the nominal drive pace, and while a core stands at `100 %`.
    static let calm = 1.2, runaway = 45.0
    static let teeth = 7...80

    /// One rotor per number of teeth in each train.
    private var rotors = Train.allCases.map { _ in teeth.map { _ in GPURotor() } }

    /// Flywheel of the steam engine (`HistoryEngine`). Its speed follows the measured power.
    private(set) var engine = GPURotor()

    /// Capsules in the tubes of the pneumatic post (`HistoryPost`), first the incoming ones. A phase of `0` is the mouth.
    private(set) var capsules = [GPURotor(), GPURotor()]
    /// Sheet that goes into the open drawer (`HistoryCabinet`).
    private(set) var paper = GPURotor()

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
        capsules = capsules.map { $0.frozen(at: now) }
        paper = paper.frozen(at: now)
    }

    /// `traffic` holds the rates of both tubes on `0...1`. A loop without work goes back to its start, and a still one
    /// keeps its place.
    mutating func updateLoops(traffic: [Float?], paper active: Bool, still: Bool, at now: Double = GPUMotionClock.now()) {
        for (tube, rate) in zip(capsules.indices, traffic) {
            let rate = rate ?? 0
            capsules[tube] = rate > 0 ? capsules[tube].rebased(rate: still ? 0 : Double(HistoryPost.pace(rate)), at: now) : GPURotor()
        }
        paper = active ? paper.rebased(rate: still ? 0 : HistoryCabinet.paperRate, at: now) : GPURotor()
    }

    /// `power` is on `0...1`. The engine stands while it is `nil`.
    mutating func update(_ pace: HistoryPace, level: Int, power: Double? = nil, at now: Double = GPUMotionClock.now()) {
        engine = engine.rebased(rate: power.map(HistoryEngine.speed) ?? 0, at: now)
        for train in Train.allCases {
            let speed = switch pace[train] {
            case .still: 0.0
            case .calm: Self.calm * Double(LoadPace.rate(level: level))
            case .runaway: Self.runaway
            }
            for (i, teeth) in Self.teeth.enumerated() {
                rotors[train.rawValue][i] = rotors[train.rawValue][i].rebased(rate: speed / Double(teeth), at: now)
            }
        }
    }
}
