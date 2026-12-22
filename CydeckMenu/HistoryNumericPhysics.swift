import Foundation
import os
import Swiftal

/// Physical kinematics, constant-gravity split-flap release cadence, horizontal-axis
/// odometer Geneva carry causality, damped Bourdon needle springs, and digit-transition
/// memory for Cydeck's Heavy Industrial Steampunk (`dem`) theme.
enum HistoryNumericPhysics {
    /// Drive-motor cadence profile derived from `|Δ|` of the enclosing numeric reading.
    /// Individual split-flap leaves obey constant gravity (`constantFlapRecoilRadians` &
    /// `constantLeafDuration`); `|Δ|` governs motor release cadence (`releaseStride`),
    /// drum torque duration, and adjacent spindle surge.
    struct Profile: Equatable, Sendable {
        enum Band: String, Sendable { case fine, medium, surge, transfer }
        let band: Band
        let duration: Float
        /// Constant stopper micro-recoil bounce angle (radians, `1.8°`) set by leaf mass & brass stopper.
        let flapRecoilRadians: Float
        /// Motor release stride between consecutive leaves (fraction of leaf drop time).
        let releaseStride: Float
        /// Geneva detent snap-back overshoot angle (radians, `~1.8°..2.3°`) on odometer drum seating.
        let drumDetentRadians: Float
        /// Adjacent inline spindle angular velocity surge (radians added over `duration`, `+35%..+60%`).
        let spindlePulseRadians: Float
    }

    /// Fraction of split-flap stroke spent in ballistic gravity acceleration (`0.00..0.84`);
    /// remaining `0.16` performs damped stopper micro-recoil.
    static let flapDropFraction: Float = 0.84
    /// Default nominal release stride (`0.5` = at most two leaves in free fall simultaneously).
    static let releaseStride: Float = 0.5
    /// Physical minimum gravity fall + impact duration of one metal split-flap leaf.
    static let minimumLeafDuration: Float = 0.085
    /// Constant stopper micro-recoil (`1.8°`) determined by leaf mass and brass stopper stiffness.
    static let constantFlapRecoilRadians: Float = 1.8 * .pi / 180

    struct FlapTiming {
        let leafDuration: Float
        let stride: Float
        let duration: Float
        init(count: Int, profile: Profile) {
            stride = profile.releaseStride
            let span = 1 + Float(max(0, count - 1)) * stride
            leafDuration = max(minimumLeafDuration, profile.duration / span)
            duration = leafDuration * span
        }
        func release(_ index: Int) -> Float { Float(index) * leafDuration * stride }
    }

    /// Fraction of horizontal odometer drum stroke spent in Geneva engagement + pitch sweep (`0.00..0.82`);
    /// remaining `0.18` snaps back from the detent overshoot into the notch.
    static let drumSweepFraction: Float = 0.82
    /// Exact fraction of lower-place drum stroke at which its carry pinion strikes the upper wheel (`75%`).
    static let genevaCarryStrikeFraction: Double = 0.75
    /// Brass detent pawl kick lift angle (`~14°`).
    static let pawlLiftRadians: Float = 14 * .pi / 180
    /// Red carry lever strike rock angle (`~18°`).
    static let carryLeverStrikeRadians: Float = 18 * .pi / 180

    /// Bourdon pressure-gauge needle damped-spring parameters.
    static let bourdonSweepDuration: Float = 0.22
    static let bourdonSettleDuration: Float = 0.14
    static let bourdonOvershootFraction: Float = 0.12
    static let bourdonJitterRadians: Float = 1.4 * .pi / 180

    /// Strips shared unchanged trailing zero/decimal places (e.g. `82.0% -> 83.0%` => `820 -> 830` => `|Δ| = 1`)
    /// so decimal formatting never inflates a 1-unit tick into a surge burst.
    static func effectiveMagnitude(oldValue: Int, newValue: Int) -> Int {
        var a = oldValue, b = newValue
        while a != b && a % 10 == b % 10 {
            a /= 10
            b /= 10
        }
        return abs(b - a)
    }

    static func profile(magnitude: Int, isTransfer: Bool = false) -> Profile {
        if isTransfer {
            return Profile(
                band: .transfer,
                duration: 0.085,
                flapRecoilRadians: constantFlapRecoilRadians,
                releaseStride: 0.50,
                drumDetentRadians: 1.8 * .pi / 180,
                spindlePulseRadians: 0.38
            )
        }
        let mag = abs(magnitude)
        if mag <= 1 {
            return Profile(
                band: .fine,
                duration: 0.12,
                flapRecoilRadians: constantFlapRecoilRadians,
                releaseStride: 0.50,
                drumDetentRadians: 1.8 * .pi / 180,
                spindlePulseRadians: 0.42
            )
        } else if mag <= 9 {
            return Profile(
                band: .medium,
                duration: 0.18,
                flapRecoilRadians: constantFlapRecoilRadians,
                releaseStride: 0.46,
                drumDetentRadians: 2.0 * .pi / 180,
                spindlePulseRadians: 0.64
            )
        } else {
            return Profile(
                band: .surge,
                duration: 0.24,
                flapRecoilRadians: constantFlapRecoilRadians,
                releaseStride: 0.40,
                drumDetentRadians: 2.3 * .pi / 180,
                spindlePulseRadians: 0.90
            )
        }
    }

    /// GPU mirror. The face touches the stop at `-π`. The two recoil curves
    /// cancel before impact and give a positive, smooth return.
    static func ballisticFlapAngle(normalizedTime u: Float, recoil: Float) -> Float {
        let t = min(1, max(0, u))
        if t < flapDropFraction {
            let p = t / flapDropFraction
            return -Float.pi * p * p * (1.5 - 0.5 * p)
        }
        let p = (t - flapDropFraction) / (1 - flapDropFraction)
        return -Float.pi + recoil * 6.75 * p * (1 - p) * (1 - p)
    }

    /// A decimal carousel has one immutable front/back pair per detent.
    /// Magnitude changes motor release cadence, never the printing order or gravity.
    static func burstSequence(from oldDigit: Int, to newDigit: Int, carried: Int = 0) -> [(front: Int, back: Int)] {
        let count = carried + (newDigit - oldDigit - carried + 20) % 10
        return (0..<count).map { step in
            let front = (oldDigit + step) % 10
            return (front, (front + 1) % 10)
        }
    }

    /// Signed mechanical drum step count from `oldDigit` to `newDigit` honoring mathematical sign `rowSign`:
    /// - `rowSign > 0`: strictly forward (`+1...+9`, e.g., `2 → 8` is `+6`, `9 → 0` is `+1`).
    /// - `rowSign < 0`: strictly reverse (`-1...-9`, e.g., `8 → 2` is `-6`, `0 → 9` is `-1`).
    /// - `rowSign == 0`: shortest signed step fallback.
    static func drumSignedSteps(from oldDigit: Int, to newDigit: Int, rowSign: Int) -> Int {
        guard oldDigit != newDigit else { return 0 }
        let fwd = (newDigit - oldDigit + 10) % 10
        let rev = (oldDigit - newDigit + 10) % 10
        if rowSign > 0 { return fwd }
        if rowSign < 0 { return -rev }
        return fwd <= rev ? fwd : -rev
    }

    /// Computes exact Geneva carry delays (`0.75 × stepDuration` per carry stage) and the set of
    /// columns whose carry pinion physically engages its left neighbor when `oldValue → newValue`.
    /// Column indices follow `HistoryFigureBank` order: `0` = leftmost (most significant), `columnCount - 1` = units.
    static func genevaCarryDelays(
        oldValue: Int64,
        newValue: Int64,
        columnCount: Int,
        stepDuration: Double
    ) -> (delays: [Double], carriedColumns: Set<Int>) {
        guard columnCount > 0 else { return ([], []) }
        var delays = Array(repeating: 0.0, count: columnCount)
        var carried: Set<Int> = []
        guard oldValue != newValue else { return (delays, carried) }

        let increasing = newValue > oldValue
        let totalDelta = abs(newValue - oldValue)
        var place: Int64 = 1
        var lowerCarryChainDelay = 0.0
        let strikeStride = min(0.095, stepDuration * genevaCarryStrikeFraction)

        for col in stride(from: columnCount - 1, through: 0, by: -1) {
            let oldDigit = Int((oldValue / place) % 10)
            let newDigit = Int((newValue / place) % 10)
            let nextPlace = place * 10
            let upperChanged = col > 0 && ((oldValue / nextPlace) != (newValue / nextPlace))
            let wrappedDigit = increasing ? (newDigit < oldDigit) : (newDigit > oldDigit)
            let isGenuineRollover = upperChanged && totalDelta < nextPlace && wrappedDigit
            let isMultiDecadeJump = upperChanged && totalDelta >= nextPlace

            if col < columnCount - 1 && carried.contains(col + 1) {
                delays[col] = lowerCarryChainDelay
            }
            if isGenuineRollover && oldDigit != newDigit {
                carried.insert(col)
                lowerCarryChainDelay = delays[col] + (col == columnCount - 1 ? stepDuration * genevaCarryStrikeFraction : strikeStride)
            } else if isMultiDecadeJump {
                carried.insert(col)
                lowerCarryChainDelay = delays[col] + 0.03
            } else {
                lowerCarryChainDelay = 0
            }
            place = nextPlace
        }
        return (delays, carried)
    }
}

/// Thread-safe, deterministic digit & register-row history allowing `HistoryCounter` and
/// `HistoryFigureBank` to render true 3-layer old→new split-flaps and carry metadata while
/// keeping unit tests completely isolated via `@TaskLocal` overrides.
enum HistoryNumericMemory {
    struct FlapChange: Equatable, Sendable {
        let oldDigit: Int
        let newDigit: Int
        let magnitude: Int
        let isTransfer: Bool
        var carriedLeaves: Int = 0
        var changed: Bool { oldDigit != newDigit || carriedLeaves > 0 }
    }

    struct RegisterRowState: Equatable, Sendable {
        let oldValue: Int64?
        let newValue: Int64?
        let columnCount: Int
    }

    /// Optional deterministic override for unit tests and offline Metal movie captures.
    @TaskLocal static var flapOverrides: [String: FlapChange]? = nil
    /// Optional deterministic override for `HistoryFigureBank` row values `(row -> RegisterRowState)`.
    @TaskLocal static var registerOverrides: [Int: RegisterRowState]? = nil
    /// Optional deterministic clock override for cache expiry checks.
    @TaskLocal static var clockOverride: Double? = nil

    /// Published release times, in the same clock domain as the host's GPU
    /// transitions. This is a bounded snapshot per slot, never an event queue.
    struct Stroke: Sendable {
        let front: Int
        let start: Double
        let duration: Float
        let setback: Float
        let rackInset: Float
        var drop: Float { duration * HistoryNumericPhysics.flapDropFraction }
        var impact: Double { start + Double(drop) }
        var end: Double { start + Double(duration) }
    }

    private struct StoredFlap: Sendable {
        var prev: Int
        var curr: Int
        var magnitude: Int
        var rowValue: Int?
        var unitSignature: String
        var precision: Int
        var changedAt: Double
        var carried = 0
        var strokes: [Stroke] = []
    }

    private struct StoredRow: Sendable {
        var prev: Int64?
        var curr: Int64?
        var changedAt: Double
    }

    private struct State: Sendable {
        var flaps: [String: StoredFlap] = [:]
        var rows: [String: StoredRow] = [:]
    }

    private static let store = OSAllocatedUnfairLock(initialState: State())

    /// Clears live runtime caches (used by tests when verifying cold-start behavior).
    static func reset() {
        store.withLock {
            $0.flaps.removeAll()
            $0.rows.removeAll()
        }
    }

    /// Prunes disappeared leading slots on `(counterID, row)` so a vanished leading digit
    /// (e.g. `10% → 9%`) never leaks a stale memory entry when that place reappears later (`9% → 20%`).
    static func pruneDisappearedFlaps(counterID: String, row: Int, activeKeys: Set<String>) {
        let prefix = "dem.flap.\(counterID).\(row)."
        store.withLock { state in
            state.flaps = state.flaps.filter { key, _ in
                !key.hasPrefix(prefix) || activeKeys.contains(key)
            }
        }
    }

    /// Resolves `(oldDigit, newDigit, magnitude)` for a split-flap slot `id`.
    /// Tracks `unitSignature` and `precision` so crossing unit or decimal boundaries
    /// (`990 KB/s → 1.0 MB/s`, `99.9 → 100`) never inflates `magnitude` into a false surge.
    static func resolveFlap(
        id: String,
        newDigit: Int,
        rowValue: Int?,
        isTransfer: Bool,
        unitSignature: String = "",
        precision: Int = 0
    ) -> FlapChange {
        if let forced = flapOverrides?[id] {
            return forced
        }
        let now = clockOverride ?? GPUMotionClock.now()
        return store.withLock { state in
            guard var entry = state.flaps[id] else {
                state.flaps[id] = StoredFlap(
                    prev: newDigit, curr: newDigit, magnitude: 0,
                    rowValue: rowValue, unitSignature: unitSignature, precision: precision, changedAt: now
                )
                return FlapChange(oldDigit: newDigit, newDigit: newDigit, magnitude: 0, isTransfer: isTransfer)
            }
            if entry.curr == newDigit {
                let deadline = max(entry.strokes.last?.end ?? entry.changedAt, entry.changedAt + 0.45)
                if now <= deadline && (entry.prev != entry.curr || entry.carried > 0) {
                    return FlapChange(oldDigit: entry.prev, newDigit: entry.curr,
                                      magnitude: entry.magnitude, isTransfer: isTransfer, carriedLeaves: entry.carried)
                }
                entry.carried = 0
                entry.strokes.removeAll()
                entry.prev = newDigit
                entry.magnitude = 0
                entry.rowValue = rowValue
                entry.unitSignature = unitSignature
                entry.precision = precision
                state.flaps[id] = entry
                return FlapChange(oldDigit: newDigit, newDigit: newDigit, magnitude: 0, isTransfer: isTransfer)
            }
            let boundaryCrossed = entry.unitSignature != unitSignature || entry.precision != precision
            let mag: Int
            if boundaryCrossed {
                // Unit/precision re-indexing uses a controlled medium tempo rather than raw string subtraction.
                mag = 2
            } else if let rNew = rowValue, let rOld = entry.rowValue {
                mag = max(1, HistoryNumericPhysics.effectiveMagnitude(oldValue: rOld, newValue: rNew))
            } else {
                mag = max(1, abs(newDigit - entry.curr))
            }
            // Once released a printed face must finish its stroke. All unreleased
            // faces are replaceable, even if the next sample reverses direction.
            let pending = entry.strokes.drop(while: { $0.impact <= now })
            let active = Array(pending.prefix(while: { $0.start <= now }))
            let from = pending.first?.front ?? entry.curr
            state.flaps[id] = StoredFlap(
                prev: from, curr: newDigit, magnitude: mag,
                rowValue: rowValue, unitSignature: unitSignature, precision: precision,
                changedAt: now, carried: active.count, strokes: active
            )
            return FlapChange(oldDigit: from, newDigit: newDigit, magnitude: mag,
                              isTransfer: isTransfer, carriedLeaves: active.count)
        }
    }

    /// Called at publication, when the drive knows the actual GPU start time.
    /// A replacement can need two already released leaves plus nine new ones.
    static func schedule(id: String, digit: Int, count: Int, profile: HistoryNumericPhysics.Profile,
                         now: Double) -> [Stroke] {
        store.withLock { state in
            let entry = state.flaps[id]
            let front = (digit - count + 20) % 10
            let matches = entry?.curr == digit && entry?.prev == front
            var strokes: [Stroke] = []
            if let entry, matches {
                strokes = Array(entry.strokes.prefix(min(count, entry.carried)))
            }
            let retained = strokes.count
            let fresh = count - retained
            if fresh > 0 {
                let timing = HistoryNumericPhysics.FlapTiming(count: fresh, profile: profile)
                let start = max(now, strokes.last?.end ?? now)
                for k in 0..<fresh {
                    let number = (front + retained + k) % 10
                    strokes.append(Stroke(front: number, start: start + Double(timing.release(k)),
                                          duration: timing.leafDuration, setback: Float(fresh - 1 - k) * 0.11,
                                          rackInset: retained == 0 ? 0 : 1.05))
                }
            }
            if matches { state.flaps[id]?.strokes = strokes }
            return strokes
        }
    }

    /// Resolves `(oldValue, newValue)` for a `HistoryFigureBank` row (`scope + row`) so `HistoryDrive`
    /// knows exact signed direction and Geneva carry strike timing.
    static func resolveRegisterRow(scope: String, row: Int, newValue: Int64?, columnCount: Int) -> RegisterRowState {
        if let forced = registerOverrides?[row] {
            return forced
        }
        let key = "\(scope).\(row)"
        let now = clockOverride ?? GPUMotionClock.now()
        return store.withLock { state in
            guard var entry = state.rows[key] else {
                state.rows[key] = StoredRow(prev: newValue, curr: newValue, changedAt: now)
                return RegisterRowState(oldValue: newValue, newValue: newValue, columnCount: columnCount)
            }
            if entry.curr == newValue {
                if now - entry.changedAt <= 0.60 && entry.prev != entry.curr {
                    return RegisterRowState(oldValue: entry.prev, newValue: entry.curr, columnCount: columnCount)
                }
                entry.prev = newValue
                state.rows[key] = entry
                return RegisterRowState(oldValue: newValue, newValue: newValue, columnCount: columnCount)
            }
            let updated = StoredRow(prev: entry.curr, curr: newValue, changedAt: now)
            state.rows[key] = updated
            return RegisterRowState(oldValue: updated.prev, newValue: updated.curr, columnCount: columnCount)
        }
    }

    /// Extracts an integer magnitude key from a text run (e.g., `"82.0%"` -> `820`, `"09:07:30"` -> `90730`).
    static func parsedIntegerValue(from text: String) -> Int? {
        var value = 0
        var found = false
        for ch in text where ch.isASCII {
            if let d = ch.wholeNumberValue {
                if value > 100_000_000 { break }
                value = value * 10 + d
                found = true
            }
        }
        return found ? value : nil
    }
}
