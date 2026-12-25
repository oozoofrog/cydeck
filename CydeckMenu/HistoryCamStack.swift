import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The memory: the cam stack of a writing automaton.
///
/// The automaton remembers in brass. Every cam holds one part of what it knows, and a finger reads the profile of the
/// top cam. The height of the stack is the memory in use. A spring presses on the stack: its color is the memory pressure.
struct HistoryCamStack: HistoryWork {
    static let cams = 8

    let frame: Rect2D
    /// Height of the stack on `0...1`.
    let level: Float
    let hot: Bool
    /// `nil` when the sample does not carry the memory pressure.
    let pressure: Double?
    let rotor: GPURotor

    // MARK: - Layout

    static let textHeight: Float = 13
    /// Plate of the name and the figure.
    var plate: Rect2D { Rect2D(x: frame.x + 2, y: frame.maxY - Self.textHeight - 0.4, width: frame.width - 4, height: 11) }
    private var top: Float { frame.y + 5 }
    private var bottom: Float { frame.maxY - Self.textHeight - 2.5 }
    var shaftX: Float { frame.x + 20.5 }
    var postX: Float { frame.maxX - 9 }
    /// Lowest and highest place of the reading finger.
    var foot: Float { bottom - 4.5 }
    var travel: Float { foot - top - 10 }
    var shift: Float { -level * travel }
    private var springTop: Float { top + 1.4 }
    private var springLength: Float { foot - 3 - springTop }
    /// The spring always fills the room between the bridge and the stack.
    var springScale: Float { (springLength + shift) / springLength }

    /// Cams that lie complete below the finger.
    static func complete(_ level: Float) -> Int { Int(min(1, max(0, level)) * Float(cams)) }
    /// The profile of a cam is its content, so no two neighbors have the same reach.
    private static let reach: [Float] = [13.6, 10.8, 13, 11.4, 14, 10.6, 12.4, 11.6]
    private static let metals = [F.brass, F.verdigris, F.copper]

    // MARK: - Works

    func drawBase(_ out: inout PrimitiveEmitter) {
        F.plate(&out, from: frame.x + 4, to: frame.maxX - 4, y: top)
        F.plate(&out, from: frame.x + 4, to: frame.maxX - 4, y: bottom)
        // Crest of the bridge: two scrolls carry the upper pivot of the shaft.
        F.rod(&out, Point2D(x: shaftX, y: top), Point2D(x: shaftX, y: bottom), gauge: 2.4)
        F.rod(&out, Point2D(x: postX, y: top + 1), Point2D(x: postX, y: bottom - 1), gauge: 2)
        for i in 0...10 {
            let y = foot - travel * Float(i) / 10
            out.line(from: Point2D(x: postX + 2.4, y: y), to: Point2D(x: postX + (i.isMultiple(of: 5) ? 5.4 : 4), y: y),
                     color: i >= 8 ? F.rustBright : F.parchment, width: 0.7, glow: 0)
        }
        let pitch = travel / Float(Self.cams)
        F.cast(&out, Rect2D(x: shaftX - 12, y: foot + shift, width: 24, height: -shift + 3), cornerRadius: 2, height: 3)
        F.hoop(&out, shaftX, foot + 1.6, 11, F.brassDark, width: 2.2)
        for i in 0..<Self.complete(level) { cam(&out, i, y: foot - (Float(i) + 0.5) * pitch, height: pitch) }
        F.jewel(&out, at: Point2D(x: shaftX, y: top), radius: 1.3)
    }

    private func cam(_ out: inout PrimitiveEmitter, _ i: Int, y: Float, height: Float) {
        let metal = F.heated(Self.metals[i % Self.metals.count], level)
        F.hoop(&out, shaftX, y, Self.reach[i % Self.cams], metal, light: F.mix(metal, F.ivory, 0.5), width: height + 0.2)
    }

    var parts: [HistoryPart] {
        let pivot = Point2D(x: shaftX, y: foot), lift = SIMD2(0, shift)
        return [
            HistoryPart("memory.spring", height: 2.5, stretch: springScale, about: Point2D(x: shaftX, y: springTop), glides: true) { drawSpring(&$0) },
            HistoryPart("memory.cam", height: 11, shift: lift, tilt: F.flat, about: pivot, glides: true) { drawTopCam(&$0) },
            HistoryPart("memory.finger", height: 5, shift: lift, glides: true) { drawFinger(&$0) }
        ]
    }

    private var springColor: ColorRGBA {
        guard let pressure else { return HistoryMovement.steel }
        return pressure >= 1 ? F.rustBright : pressure >= 0.5 ? F.amber : HistoryMovement.steel
    }

    /// Drawn at its longest. The layer squeezes it.
    private func drawSpring(_ out: inout PrimitiveEmitter) {
        let turns = 7, pitch = springLength / Float(turns), half: Float = 5.4
        for i in 0..<turns {
            let y = springTop + Float(i) * pitch
            let a = Point2D(x: shaftX + half, y: y), b = Point2D(x: shaftX - half, y: y + pitch * 0.4), c = Point2D(x: shaftX + half, y: y + pitch)
            out.line(from: a, to: b, color: F.mix(springColor, F.rivetShadow, 0.6), width: 1.2, glow: 0)
            out.line(from: b, to: c, color: F.rivetShadow, width: 2.4, glow: 0)
            out.line(from: b, to: c, color: springColor, width: 1.4, glow: 0)
        }
    }

    /// The cam under the finger lies flat, so its lobes sweep past the finger.
    private func drawTopCam(_ out: inout PrimitiveEmitter) {
        let c = Point2D(x: shaftX, y: foot), metal = F.heated(F.brass, level), light = F.mix(metal, F.ivory, 0.3)
        for (grow, color) in [(Float(1.4), F.rivetShadow), (0, metal)] {
            out.circle(.disk(c, 10 + grow / 2), fill: color)
            out.rotating(about: c, rotor: rotor) { out in
                for (i, reach) in [Float(10.8), 8, 11.3, 8.8].enumerated() {
                    let a = Float(i) * .pi / 2 + (i == 2 ? 0.35 : 0)
                    out.line(from: .polar(c, 2, a), to: .polar(c, reach, a), color: color, width: 6.2 + grow, glow: 0)
                }
            }
        }
        out.rotating(about: c, rotor: rotor) { out in
            for i in 0..<4 {
                let a = Float(i) * .pi / 2 + .pi / 4
                out.line(from: .polar(c, 6.8, a), to: .polar(c, 7.6, a), color: F.rivetShadow, width: 2.4, glow: 0)
            }
        }
        out.circle(.disk(c, 4.6), fill: F.rivetShadow)
        out.circle(.disk(c, 4), fill: light)
    }

    /// Seat of the spring, and the finger on its carriage. The finger points at the scale of the post.
    private func drawFinger(_ out: inout PrimitiveEmitter) {
        F.hoop(&out, shaftX, foot - 1.8, 4.8, HistoryMovement.steel, light: F.ivory, width: 1.6)
        let carriage = Point2D(x: postX, y: foot), tip = Point2D(x: shaftX + 11.6, y: foot + 0.6)
        F.cast(&out, [carriage, tip], width: 1.6, height: 2.4)
        for (color, width) in [(F.rivetShadow, Float(2.6)), (F.mix(HistoryMovement.steel, F.ivory, 0.3), 1.5)] {
            out.line(from: carriage, to: tip, color: color, width: width, glow: 0)
        }
        out.roundedRect(Rect2D(x: postX - 3, y: foot - 3, width: 6, height: 6), fill: F.brass, cornerRadius: 1, border: F.rivetShadow, borderWidth: 0.6,
                        gradient: F.lit(F.brass, 0.5))
        out.line(from: Point2D(x: postX + 2.6, y: foot), to: Point2D(x: postX + 5.6, y: foot), color: hot ? F.rustBright : F.ivory, width: 1.1, glow: 0)
        F.jewel(&out, at: tip, radius: 1.1)
    }
}
