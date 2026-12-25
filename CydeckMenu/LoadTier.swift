import Foundation

/// Low-Load Visual Language v1.1 (`docs/design/LOW_LOAD_VISUAL_LANGUAGE.md`). A surface never plays a
/// continuous animation at a reduced frame rate, and never steps it. Motion either runs at the full loop rate
/// or is locked. Lower load shows as lower speed, not as fewer frames. A calm Deus Ex
/// board is the exception (`HistoryCadence`).
enum LoadTier: Int, Equatable, Comparable, Sendable, Codable {
    /// Continuous 60 fps motion. Its speed follows the measured load.
    case active
    /// Low Power Mode or Reduce Motion: every mechanism locked, readings snap.
    case stasis

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Drive pace of continuous mechanisms: how fast the works turn for the current system load. The pace moves
/// through discrete levels so a surface restarts its GPU flights only when the speed really changes.
/// Surfaces evaluate it on telemetry samples, so it needs no timer.
struct LoadPace: Equatable, Sendable {
    /// Level of the nominal speed. Level `0` is the idle speed.
    static let nominal = 8
    /// Idle speed as a fraction of the nominal speed.
    static let idleRate: Float = 0.3
    /// Strain score at or below which the works idle. The score is the mean of CPU, GPU and memory use, so a
    /// resting Mac with ordinary memory use sits near here.
    static let idleScore = 25
    /// Strain score from which the works run at the nominal speed. High load never slows them.
    static let nominalScore = SystemStrain.elevatedScore
    /// Shortest wall time between two level changes.
    static let slewSeconds: Double = 0.4
    /// Levels gained per change when load rises. A falling load gives up one level per change, so the works
    /// answer a spike within about three samples and coast down over several.
    static let riseLevels = 3

    private(set) var level: Int?
    private var changedAt: Double = 0

    static func target(score: Int) -> Int {
        let span = Double(nominalScore - idleScore)
        let t = min(1, max(0, Double(score - idleScore) / span))
        return Int((t * Double(nominal)).rounded())
    }

    /// Speed multiplier of a level. Levels are evenly spaced in ratio, so every step is the same relative change.
    static func rate(level: Int) -> Float {
        let t = Float(min(nominal, max(0, level))) / Float(nominal)
        return powf(idleRate, 1 - t)
    }

    /// Moves toward the level of `score`. The first evaluation adopts it outright.
    @discardableResult
    mutating func update(score: Int, at now: Double) -> Int {
        let target = Self.target(score: score)
        guard let current = level else {
            level = target
            changedAt = now
            return target
        }
        guard target != current, now - changedAt >= Self.slewSeconds else { return current }
        let next = target > current ? min(target, current + Self.riseLevels) : current - 1
        level = next
        changedAt = now
        return next
    }
}
