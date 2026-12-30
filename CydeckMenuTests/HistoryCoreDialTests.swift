import Foundation
import simd
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

private typealias Dial = HistoryCoreDial

/// Rules and geometry of the P and E core dials (`docs/design/DEUS_EX_BOARD.md`).
struct HistoryCoreDialTests {
    /// Points on the center lines of one engraved numeral, at most 0.2 pt apart. A dot stands for the tens zero.
    private func ink(_ digit: Int, sector: Float, radius: Float, dot: Bool) -> [SIMD2<Float>] {
        if dot && digit == 0 { return [Dial.engraved(.zero, sector: sector, radius: radius)] }
        return Dial.paths(digit).flatMap { path in
            zip(path, path.dropFirst()).flatMap { a, b in
                let n = max(1, Int((simd_distance(a, b) / 0.2).rounded(.up)))
                return (0...n).map { Dial.engraved(a + (b - a) * Float($0) / Float(n), sector: sector, radius: radius) }
            }
        }
    }

    private var wheels: [(radius: Float, dot: Bool)] { [(Dial.tensRadius, true), (Dial.unitsRadius, false)] }

    @Test func readingsRoundLikeThePrintedValue() {
        for tenth in 0...1000 {
            let percent = Double(tenth) / 10, printed = Format.percent(percent)
            switch Dial.Reading(percent: percent) {
            case .full: #expect(printed == "100%")
            case let .number(tens, units): #expect(printed == "\(tens * 10 + units)%")
            case nil: Issue.record("\(percent)")
            }
        }
        #expect(Dial.Reading(percent: -3) == .number(tens: 0, units: 0) && Dial.Reading(percent: 104) == .full)
        // A missing sample never becomes 0 %.
        for missing in [nil, Double.nan, .infinity] { #expect(Dial.Reading(percent: missing) == nil) }
    }

    @Test func everyChangeObeysTenToOneGenevaCarryKinematics() {
        func lands(_ old: Int, _ steps: Int, _ new: Int) -> Bool {
            let error = (Dial.rest(old) + Dial.rest(steps) - Dial.rest(new)) / (2 * .pi)
            return abs(error - error.rounded()) < 1e-4
        }
        for old in 0..<100 {
            for new in 0..<100 {
                let turn = Dial.Turn(from: old, to: new), sign = (new - old).signum()
                #expect(turn.units == new - old, "\(old) -> \(new)")
                #expect(lands(old % 10, turn.units, new % 10) && lands(old / 10, turn.tens, new / 10), "\(old) \(new)")
                #expect(turn.units * sign >= 0 && turn.tens * sign >= 0 && abs(turn.tens) < 10, "\(old) \(new)")
                if old / 10 == new / 10 {
                    #expect(turn.tens == 0 && turn.tensStart == 0 && turn.tensEnd == 0)
                } else {
                    #expect(turn.tensStart >= 0 && turn.tensStart < turn.tensEnd && turn.tensEnd <= 1, "\(old) -> \(new)")
                }
            }
        }
        #expect(Dial.Turn(from: 74, to: 78) == Dial.Turn(from: 14, to: 18))
        // 78 -> 82: units crosses 9->0 during step [1, 2] of 4 -> tens engages strictly over [0.25, 0.50].
        let carry = Dial.Turn(from: 78, to: 82)
        #expect(carry.units == 4 && carry.tens == 1 && abs(carry.tensStart - 0.25) < 1e-6 && abs(carry.tensEnd - 0.50) < 1e-6)
        // 40 -> 50: units makes one full revolution (+10), carrying tens on the final tenth [0.9, 1.0].
        let decade = Dial.Turn(from: 40, to: 50)
        #expect(decade.units == 10 && decade.tens == 1 && abs(decade.tensStart - 0.9) < 1e-6 && abs(decade.tensEnd - 1.0) < 1e-6)
        // 12 -> 72: units makes six full revolutions (+60), engaging tens from first carry (7/60) to last (58/60).
        let multi = Dial.Turn(from: 12, to: 72)
        #expect(multi.units == 60 && multi.tens == 6 && abs(multi.tensStart - 7.0 / 60) < 1e-6 && abs(multi.tensEnd - 58.0 / 60) < 1e-6)
        // 21 -> 19: borrow on [0.5, 1.0].
        let borrow = Dial.Turn(from: 21, to: 19)
        #expect(borrow.units == -2 && borrow.tens == -1 && abs(borrow.tensStart - 0.5) < 1e-6 && abs(borrow.tensEnd - 1.0) < 1e-6)
    }

    @Test func theWindowHoldsTheWholeNumeralAndNoNeighbour() {
        let half = Dial.slitHeight / 2, edge = Dial.stroke / 2
        for (radius, dot) in wheels {
            for digit in 0..<10 {
                #expect(ink(digit, sector: 0, radius: radius, dot: dot).allSatisfy { abs($0.y) + edge <= half - 0.5 })
                for other in 1..<10 {
                    let near = ink((digit + other) % 10, sector: Float(other), radius: radius, dot: dot).filter { $0.x < 0 }
                    #expect(near.allSatisfy { abs($0.y) - edge >= half }, "\(digit) \(other) at \(radius)")
                }
            }
        }
    }

    /// The board leans up to 7° after the pointer, and the window stands above the wheels. Projects the strokes with the
    /// heights of the real layers.
    @Test @MainActor func noNeighbourEntersTheWindowOfALeaningBoard() async throws {
        var screen = try PanelFixtures.screen(formFactor: .macBookPro)
        screen.panelAppearance = .dem
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 360, height: HistoryBoard.panelHeight))
        let scene = await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(screen)),
                                  viewport: .init(width: 360, height: Float(HistoryBoard.panelHeight))).buildScene()
        func height(_ suffix: String) throws -> Float {
            try #require(scene.spatialLayers.first { $0.id.hasSuffix(suffix) }).declared.translation.z
        }
        let face = try height("P.face"), half = Dial.slitHeight / 2, edge = Dial.stroke / 2
        for (wheel, layer) in zip(wheels, ["P.tens", "P.units"]) {
            let depth = try face - height(layer)
            #expect(depth > 0)
            for degrees: Float in [-7, 7] {
                let (s, c) = (sin(degrees * .pi / 180), cos(degrees * .pi / 180))
                for digit in 0..<10 {
                    // Both planes shorten by the same cosine. The window also shifts by its height above the wheel.
                    func inWindow(_ p: SIMD2<Float>) -> Float { p.y - depth * s / c }
                    #expect(ink(digit, sector: 0, radius: wheel.radius, dot: wheel.dot).allSatisfy { abs(inWindow($0)) + edge <= half })
                    for other in 1..<10 {
                        let near = ink((digit + other) % 10, sector: Float(other), radius: wheel.radius, dot: wheel.dot).filter { $0.x < 0 }
                        #expect(near.allSatisfy { abs(inWindow($0)) - edge >= half }, "\(digit) \(other) at \(wheel.radius), \(degrees)°")
                    }
                }
            }
        }
    }

    /// Numerals turn as one rigid wheel, so the gap between neighbours is the same in every phase of a turn.
    @Test func neighboursStayApartWhileAWheelTurns() {
        for (radius, dot) in wheels {
            for digit in 0..<10 {
                let a = ink(digit, sector: 0, radius: radius, dot: dot), b = ink((digit + 1) % 10, sector: 1, radius: radius, dot: dot)
                let gap = a.lazy.flatMap { p in b.lazy.map { simd_distance(p, $0) } }.min()! - Dial.stroke
                #expect(gap >= 1.4, "\(digit) at \(radius): \(gap)")
            }
        }
    }

    @Test func theUnitsDiscReadsThroughTheHoleAndClearsTheOuterRimWithTenToOneRunaway() {
        let reach = Dial.unitsRadius + Dial.glyph.x / 2
        #expect(reach - Dial.eccentricity <= Dial.holeRadius - 0.8)
        // Strict positive mechanical clearance at 3 o'clock for both the numeral ink and the solid ivory units disc.
        #expect(Dial.unitsOuterRadius + Dial.eccentricity < Dial.rimRadius - 0.1)
        #expect(Dial.tensRadius + Dial.glyph.x / 2 <= Dial.ringRadius - 0.5 && Dial.tensRadius - Dial.glyph.x / 2 >= Dial.holeRadius + 0.5)
        #expect(Dial.rimTeeth.isMultiple(of: Dial.sectors))
        // Exact 10:1 mechanical gear ratio at 100 % runaway while staying below Nyquist aliasing at 60 fps.
        #expect(abs(Dial.freeRunUnits - Dial.freeRunTens * 10) < 1e-9)
        for rate in [Dial.freeRunTens, Dial.freeRunUnits] { #expect(rate / Motion.loopFPS < 0.5 / Double(Dial.sectors)) }
    }

    @Test @MainActor func dialsClearTheRotorsTheTilesAndEachOther() throws {
        let fan = try #require(try PanelFixtures.screen(formFactor: .macBookPro).sample?.sensors?.fans.first)
        for count in 0...2 {
            var sample = try PanelFixtures.screen(formFactor: .macBookPro).sample
            sample?.sensors?.fans = Array(repeating: fan, count: count)
            let board = HistoryBoard(sample)
            #expect(board.clusters.count == 2)
            let centers = board.clusters.enumerated().map { Dial.center(in: $1, isP: $0 == 0, rotor: board.rotors.first) }
            for center in centers {
                let dial = Rect2D.disk(Point2D(x: center.x, y: center.y), Dial.toothRadius)
                #expect(dial.x >= 0 && dial.y >= 0 && dial.maxX <= HistoryBoard.size.width && dial.maxY <= HistoryBoard.size.height, "\(count) fans")
                for other in board.rotors + Array(board.packages.values) {
                    let common = dial.intersected(with: Rect2D(other))
                    #expect(common.width <= 0 || common.height <= 0, "\(count) fans \(other)")
                }
            }
            #expect(centers[0].x + centers[1].x == HistoryBoard.size.width && centers[0].y == centers[1].y)
            #expect(centers[1].x - centers[0].x > 2 * Dial.toothRadius)
        }
    }
}
