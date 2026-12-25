import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry

/// The clock of the movement: an enamel dial with two blued hands on the beam above the rotors. It prints no figures.
struct HistoryClock: Equatable, Sendable {
    static let second = "history.clock.second"
    static let minutesPerDay = 1440

    let center: Point2D
    /// Outer edge of the case.
    let radius: Float
    /// Minutes since the midnight on which the count began. The count goes on after midnight, so no hand turns back.
    let minute: Int

    /// Angles from 12 o'clock.
    var hourHand: Float { Float(minute) * 2 * .pi / 720 }
    var minuteHand: Float { Float(minute) * 2 * .pi / 60 }
    var dial: Float { radius * 0.8 }

    /// Local time for VoiceOver.
    var spoken: String {
        let now = ((minute % Self.minutesPerDay) + Self.minutesPerDay) % Self.minutesPerDay
        return String(format: "%d:%02d", now / 60, now % 60)
    }

    private static func local(_ date: Date, _ zone: TimeZone) -> Double { date.timeIntervalSinceReferenceDate + Double(zone.secondsFromGMT(for: date)) }

    /// Minutes of the local clock at `date`, counted from the local midnight before `start`.
    static func minute(at date: Date, since start: Date, zone: TimeZone = .current) -> Int {
        Int(floor(local(date, zone) / 60)) - Int(floor(local(start, zone) / 86400)) * minutesPerDay
    }

    /// Seconds of the current minute.
    static func seconds(at date: Date) -> Double {
        let s = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        return s < 0 ? s + 60 : s
    }

    // MARK: - Case

    /// The case, the dial and its marks.
    func drawCase(_ out: inout PrimitiveEmitter) {
        let c = center, r = radius
        // Two scrolls carry the crown.
        for side: Float in [-1, 1] {
            let way = F.curl(from: Point2D(x: 0.6, y: -r - 2), heading: 0.12, length: r * 1.15, bend: (0.02, 0.62), steps: 18)
            F.scroll(&out, way.map { Point2D(x: c.x + side * $0.point.x, y: c.y + $0.point.y) }, width: (1.9, 1.4), height: 2.4)
        }
        F.cast(&out, c, r, height: 6, 0.85)
        out.circle(.disk(c, r + 0.7), fill: F.rivetShadow)
        out.circle(.disk(c, r), fill: F.brass, gradient: F.lit(F.brass, 0.6, 0.6))
        // Coin edge.
        for i in 0..<48 {
            let a = Float(i) * .pi / 24
            out.line(from: .polar(c, r - 1.2, a), to: .polar(c, r - 0.1, a), color: F.brassDark, width: 0.5, glow: 0)
        }
        out.circle(.disk(c, dial + 1), fill: F.rivetShadow)
        out.circle(.disk(c, dial), fill: F.parchment, gradient: F.lit(F.parchment, 0.4, 0.3))
        // The bezel shades the edge of the dial.
        out.circle(.disk(Point2D(x: c.x + 0.4, y: c.y + 0.7), dial + 0.3), fill: ColorRGBA.black.opacity(0.28), ringWidth: 1.5)
        for i in 0..<12 {
            let a = Float(i) * .pi / 6 - .pi / 2, long = i.isMultiple(of: 3)
            out.line(from: .polar(c, dial * 0.9, a), to: .polar(c, dial * (long ? 0.62 : 0.76), a),
                     color: i == 0 ? F.rustRed : F.sootCharcoal, width: long ? 1.5 : 0.8, glow: 0)
        }
        F.jewel(&out, at: Point2D(x: c.x, y: c.y - r - 1.6), radius: 1.4)
    }

    // MARK: - Hands

    /// Breguet hand, drawn at 12 o'clock: a blade, and a ring before its point.
    private func hand(_ out: inout PrimitiveEmitter, length: Float, width: Float, eye: Float) {
        let c = center, blue = F.mix(HistoryMovement.blued, F.rivetShadow, 0.45)
        func up(_ d: Float) -> Point2D { Point2D(x: c.x, y: c.y - d) }
        out.line(from: up(-length * 0.18), to: up(length), color: blue, width: width, glow: 0)
        out.circle(.disk(up(length * 0.68), eye), fill: blue)
        out.circle(.disk(up(length * 0.68), eye * 0.42), fill: F.parchment)
        out.circle(.disk(c, width * 1.15), fill: blue)
    }

    /// The hour hand and the minute hand glide to every new minute.
    var parts: [HistoryPart] {
        [HistoryPart("clock.hour", height: 9, turn: hourHand, about: center, glides: true) { hand(&$0, length: dial * 0.56, width: 1.8, eye: 1.7) },
         HistoryPart("clock.minute", height: 9.8, turn: minuteHand, about: center, glides: true) { hand(&$0, length: dial * 0.88, width: 1.25, eye: 1.35) }]
    }

    /// The second hand at 12 o'clock. `HistoryClockDrive` turns its layer.
    func drawSecond(_ out: inout PrimitiveEmitter) {
        let c = center
        out.line(from: Point2D(x: c.x, y: c.y + dial * 0.3), to: Point2D(x: c.x, y: c.y - dial * 0.86), color: F.rustRed, width: 0.6, glow: 0)
        drawPin(&out)
    }

    func drawPin(_ out: inout PrimitiveEmitter) {
        out.circle(.disk(center, 1.3), fill: F.brassDark)
        out.circle(.disk(center, 0.9), fill: F.brassBright)
    }
}

/// Turns the second hand with one endless GPU flight. It uses no layout pass and no timer.
/// Confined to the serial layout queue of one engine, which publishes every scene, so it needs no lock.
final class HistoryClockDrive: @unchecked Sendable {
    /// Seconds by which the hand may be off, for example after a change of the system clock. Then the next scene sets it.
    static let tolerance = 0.5

    private var flight: SpatialTransition?

    /// `seconds` is the part of the minute that has passed at `now`.
    func advance(_ scene: RenderScene, at now: Double, seconds: Double) -> [SpatialTransition] {
        guard let layer = scene.spatialLayers.first(where: { $0.id == HistoryClock.second }) else {
            defer { flight = nil }
            // Swiftal would keep asking for frames for a loop whose layer is gone.
            return flight.map { [SpatialTransition(id: $0.id, from: $0.from, to: $0.from, timeline: GPUTimeline(startTime: now, duration: 0))] } ?? []
        }
        if let flight, flight.from == layer.declared, abs((now - flight.timeline.startTime - seconds).remainder(dividingBy: 60)) < Self.tolerance { return [] }
        var end = layer.declared
        end.rotationEuler.z += 2 * .pi
        let next = SpatialTransition(id: HistoryClock.second, from: layer.declared, to: end,
                                     timeline: GPUTimeline(startTime: now - seconds, duration: 60, curve: .linear, repeats: true))
        flight = next
        return [next]
    }
}
