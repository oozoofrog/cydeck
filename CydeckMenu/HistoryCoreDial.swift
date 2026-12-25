import Foundation
import Swiftal
import simd

/// Geometry and rules of the P and E core dials in `B1`: a tens ring and an eccentric units disc, both engraved with
/// ten numerals and read at nine o'clock. Pure values, no drawing.
enum HistoryCoreDial {
    /// `100` has no numeral. Both wheels run free instead.
    enum Reading: Equatable, Sendable {
        case number(tens: Int, units: Int)
        case full

        /// `nil` for a missing or impossible sample. Rounds as `Format.percent` prints.
        init?(percent: Double?) {
            guard let percent, percent.isFinite else { return nil }
            let value = Int(min(100, max(0, percent)).rounded(.toNearestOrEven))
            self = value == 100 ? .full : .number(tens: value / 10, units: value % 10)
        }
    }

    // MARK: - Wheels

    /// Numerals per wheel. The tens ring carries a dot for zero.
    static let sectors = 10
    static let pitch = 2 * Float.pi / Float(sectors)
    /// Four teeth per numeral, so the pawl finds a gap at every resting numeral.
    static let rimTeeth = 40

    static let toothRadius: Float = 23
    static let rimRadius: Float = 22.4
    static let ringRadius: Float = 21.4
    static let holeRadius: Float = 15
    static let glyph = SIMD2<Float>(4.6, 7.9)
    static let stroke: Float = 1.2
    static let slitHeight: Float = 9.4
    /// Distance of the numerals from the axle of their own wheel.
    static let tensRadius = (ringRadius + holeRadius) / 2
    static let unitsRadius: Float = 15.7
    /// Physical outer radius of the solid ivory units disc (clears `rimRadius` at 3 o'clock by 0.2 pt).
    static let unitsOuterRadius: Float = unitsRadius + glyph.x / 2 + 0.3
    /// The units disc is cut open inside its numerals.
    static let openWork: Float = 11
    /// The units axle lies this far to the right of the tens axle.
    static let eccentricity: Float = 3.9

    /// Rotation that brings `digit` to the window. Positive turns clockwise on the screen.
    static func rest(_ digit: Int) -> Float { -Float(digit) * pitch }

    /// Wheel speeds at `100 %`, in turns per second: exact 10:1 mechanical gear ratio (`units = 10 * tens`),
    /// while staying below 0.5 numeral per frame at 60 fps so neither wheel strobes backwards.
    static let freeRunTens = 0.25, freeRunUnits = 2.5

    // MARK: - Change of reading

    /// Signed numeral steps of both wheels in a real 10:1 intermittent-carry (Geneva) counter.
    /// `units` turns the exact mechanical delta (`new - old`), and `tens` engages strictly while `units`
    /// crosses `9 -> 0` (rising) or `0 -> 9` (falling), finishing no later than `units`.
    struct Turn: Equatable, Sendable {
        let units: Int
        let tens: Int
        /// Share of the units travel (`0...1`) at which the carry pin engages the tens ring.
        let tensStart: Float
        /// Share of the units travel (`0...1`) at which the carry pin disengages the tens ring.
        let tensEnd: Float

        init(from old: Int, to new: Int) {
            let delta = new - old
            units = delta
            tens = new / 10 - old / 10
            guard tens != 0, delta != 0 else {
                (tensStart, tensEnd) = (0, 0)
                return
            }
            let total = Float(abs(delta))
            let u0 = old % 10
            let firstCross: Float
            let lastCross: Float
            if delta > 0 {
                firstCross = Float(9 - u0)
                lastCross = firstCross + Float((tens - 1) * 10 + 1)
            } else {
                firstCross = Float(u0)
                lastCross = firstCross + Float((-tens - 1) * 10 + 1)
            }
            tensStart = max(0, min(1, firstCross / total))
            tensEnd = max(tensStart + 1 / total, min(1, lastCross / total))
        }
    }

    // MARK: - Numerals

    /// Stroke paths on a 5 x 9 grid: tens digit = column, units digit = row.
    private static let marks: [[[Int]]] = [
        [[10, 30, 41, 47, 38, 18, 7, 1, 10]], [[11, 20, 28], [18, 38]], [[1, 10, 30, 41, 43, 8, 48]],
        [[1, 10, 30, 41, 43, 34, 14], [34, 45, 47, 38, 18, 7]], [[38, 30, 5, 45]], [[40, 0, 4, 34, 45, 47, 38, 18, 7]],
        [[41, 30, 10, 1, 7, 18, 38, 47, 45, 34, 14, 5]], [[0, 40, 18]],
        [[14, 3, 1, 10, 30, 41, 43, 34, 14, 5, 7, 18, 38, 47, 45, 34]], [[43, 34, 14, 3, 1, 10, 30, 41, 47, 38, 18, 7]],
    ]

    /// Center lines of an upright numeral around its own center. `stroke` stays inside `size`.
    static func paths(_ digit: Int, size: SIMD2<Float> = glyph, stroke: Float = stroke) -> [[SIMD2<Float>]] {
        marks[digit].map { path in
            path.map { SIMD2((Float($0 / 10) / 4 - 0.5) * (size.x - stroke), (Float($0 % 10) / 8 - 0.5) * (size.y - stroke)) }
        }
    }

    /// A point of an upright numeral, engraved `sector` places clockwise of nine o'clock, relative to the axle.
    static func engraved(_ point: SIMD2<Float>, sector: Float, radius: Float) -> SIMD2<Float> {
        let turn = sector * pitch, c = cos(turn), s = sin(turn), x = point.x - radius
        return SIMD2(x * c - point.y * s, x * s + point.y * c)
    }

    // MARK: - Window

    /// Half the height of the bridge that crosses the dial, including its two rails.
    static let bridgeHalf: Float = slitHeight / 2 + 2
    /// Openings in the bridge over the resting tens and units numerals, relative to the tens axle.
    static let cells: [Rect2D] = {
        let left = -ringRadius + 0.6, wall = -holeRadius + 0.05, end = eccentricity - unitsRadius + glyph.x / 2 + 0.8
        return [(left, wall - 0.3), (wall + 0.4, end)].map { Rect2D(x: $0, y: -slitHeight / 2, width: $1 - $0, height: slitHeight) }
    }()

    // MARK: - Place on the board

    /// The dial stays round. A wider slot moves it toward the middle and leaves the outer side to the movement.
    static func center(in slot: CGRect, isP: Bool, rotor: CGRect?) -> SIMD2<Float> {
        let room = max(0, Float(slot.width) / 2 - toothRadius)
        return SIMD2(Float(slot.midX) + (isP ? room : -room), rotor.map { Float($0.midY) } ?? Float(slot.minY) - 11.1 + toothRadius)
    }
}
