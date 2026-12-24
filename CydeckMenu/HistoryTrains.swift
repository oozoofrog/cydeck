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
        let cpu = state.data.screen.sample?.cpu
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

/// Phase-continuous rotation of every wheel on the DEM board. A train has one speed in teeth per second, so meshing
/// wheels keep step, and a change of speed never moves a wheel. Swiftal turns the wheels on the GPU.
struct HistoryTrains: Equatable, Sendable {
    enum Train: Int, CaseIterable, Sendable { case p, e, rear }

    /// Teeth per second at the nominal drive pace, and while a core stands at `100 %`.
    static let calm = 1.2, runaway = 45.0
    static let teeth = 7...80

    /// One rotor per number of teeth in each train.
    private var rotors = Train.allCases.map { _ in teeth.map { _ in GPURotor() } }

    func rotor(_ train: Train, teeth: Int, forward: Bool = true) -> GPURotor {
        let rotor = rotors[train.rawValue][min(Self.teeth.upperBound, max(Self.teeth.lowerBound, teeth)) - Self.teeth.lowerBound]
        return forward ? rotor : GPURotor(rate: -rotor.rate, phase: -rotor.phase)
    }

    mutating func update(_ pace: HistoryPace, level: Int, at now: Double = GPUMotionClock.now()) {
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
