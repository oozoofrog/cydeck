import Foundation
import simd
import Swiftal
import Testing

@testable import CydeckCore
@testable import CydeckMenu

private typealias Dial = HistoryCoreDial

/// Rules and geometry of the P and E core dials (`docs/design/DEUS_EX_B1_CPU_VISUAL_LANGUAGE.md`).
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

    @Test func everyChangeLandsOnItsNumeralInTheDirectionOfTheValue() {
        func lands(_ old: Int, _ steps: Int, _ new: Int) -> Bool {
            let error = (Dial.rest(old) + Dial.rest(steps) - Dial.rest(new)) / (2 * .pi)
            return abs(error - error.rounded()) < 1e-4
        }
        for old in 0..<100 {
            for new in 0..<100 {
                let turn = Dial.Turn(from: old, to: new), sign = (new - old).signum()
                #expect(lands(old % 10, turn.units, new % 10) && lands(old / 10, turn.tens, new / 10), "\(old) \(new)")
                #expect(turn.units * sign >= 0 && turn.tens * sign >= 0 && abs(turn.units) < 10 && abs(turn.tens) < 10, "\(old) \(new)")
                if old / 10 == new / 10 { #expect(turn.tens == 0) }
            }
        }
        #expect(Dial.Turn(from: 74, to: 78) == Dial.Turn(from: 14, to: 18))
        let carry = Dial.Turn(from: 78, to: 82)
        #expect(carry.units == 4 && carry.tens == 1 && carry.tensStart == 0.75)
        #expect(Dial.Turn(from: 40, to: 50).tensStart == 0)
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

    @Test func theUnitsDiscReadsThroughTheHoleAndHidesUnderTheRim() {
        let reach = Dial.unitsRadius + Dial.glyph.x / 2
        #expect(reach - Dial.eccentricity <= Dial.holeRadius - 0.8)
        #expect(reach + Dial.eccentricity <= Dial.rimRadius + 0.001)
        #expect(Dial.tensRadius + Dial.glyph.x / 2 <= Dial.ringRadius - 0.5 && Dial.tensRadius - Dial.glyph.x / 2 >= Dial.holeRadius + 0.5)
        #expect(Dial.rimTeeth.isMultiple(of: Dial.sectors))
        for rate in [Dial.freeRunTens, Dial.freeRunUnits] { #expect(rate / Motion.loopFPS < 0.5 / Double(Dial.sectors)) }
    }

    @Test @MainActor func dialsClearTheRotorsTheTilesAndEachOther() throws {
        let fan = try #require(try PanelFixtures.screen(formFactor: .macBookPro).sample?.sensors?.fans.first)
        for count in 0...2 {
            var sample = try PanelFixtures.screen(formFactor: .macBookPro).sample
            sample?.sensors?.fans = Array(repeating: fan, count: count)
            let board = HistoryBoard(sample)
            #expect(board.clusters.count == 2)
            let seats = board.clusters.enumerated().map { Dial.seat(in: $1, isP: $0 == 0, rotor: board.rotors.first) }
            func box(_ c: SIMD2<Float>, _ r: Float) -> CGRect { CGRect(x: CGFloat(c.x - r), y: CGFloat(c.y - r), width: CGFloat(2 * r), height: CGFloat(2 * r)) }
            let bounds = CGRect(x: 0, y: 0, width: CGFloat(HistoryBoard.size.width), height: CGFloat(HistoryBoard.size.height))
            for seat in seats {
                for part in [box(seat.center, Dial.toothRadius), box(seat.escapeCenter, seat.escapeRadius)] {
                    #expect(bounds.contains(part), "\(count) fans")
                    for other in board.rotors + Array(board.packages.values) { #expect(!part.intersects(other), "\(count) fans \(part) \(other)") }
                }
            }
            #expect(seats[0].center.x + seats[1].center.x == HistoryBoard.size.width && seats[0].center.y == seats[1].center.y)
            #expect(seats[1].center.x - seats[0].center.x > 2 * Dial.toothRadius)
        }
    }
}
