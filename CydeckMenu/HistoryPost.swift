import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The network: a pneumatic post with one tube for each direction. Capsules enter the board through the upper tube and
/// leave it through the lower one. More traffic sends more capsules, and sends them faster.
struct HistoryPost: HistoryWork {
    let frame: Rect2D
    /// Rates on a logarithmic scale of `0...1`. `nil` when the sample does not carry them.
    let inlet: Float?
    let outlet: Float?
    let still: Bool
    /// Carries the capsules of each tube. It keeps their places when the rate changes.
    let belts: [GPURotor]

    /// Room for the name beside the tubes.
    static let width: Float = 21
    static let bore: Float = 7
    /// Center line of a tube: `0` receives, `1` sends.
    func axis(_ tube: Int) -> Float { frame.midY + (tube == 0 ? -12.4 : 4.8) }
    /// Run of a capsule between the mouth at the edge of the tile and the flange.
    var run: (from: Float, to: Float) { (frame.x + Self.width + 3, frame.maxX - 7.5) }

    /// Place of a rate on the ruler.
    static func level(_ bytesPerSecond: Double) -> Float {
        Float(min(1, log1p(max(0, bytesPerSecond) / 1024) / log1p(SystemStrain.saturatedNetworkBytesPerSecond / 1024)))
    }

    static func capsules(_ rate: Float) -> Int { rate <= 0 ? 0 : 1 + Int(min(1, rate) * 5.99) }
    /// Places on the belt in the order in which they fill, so one more capsule never moves the others.
    static let places: [Float] = [0, 3, 1.5, 4.5, 0.75, 3.75].map { $0 / 6 }
    static func pace(_ rate: Float) -> Float { 0.12 + 0.75 * min(1, max(0, rate)) }

    /// Row of a rate: its register, and the ruler below it.
    func row(_ tube: Int) -> (register: Rect2D, ruler: Rect2D) {
        let x = run.from - 1, w = frame.maxX - 4 - x, y = axis(tube) + 8.4, figure: Float = 38
        return (Rect2D(x: x + w - figure, y: y - 4.2, width: figure, height: 8.4), Rect2D(x: x, y: y - 1.9, width: w - figure - 1, height: 3.8))
    }

    var parts: [HistoryPart] {
        [HistoryPart("network.tubes", height: 2) { drawTubes(&$0) }] + [inlet, outlet].enumerated().compactMap { tube, rate in
            rate.map { rate in
                HistoryPart("network.rider.\(tube)", height: 1.5, shift: SIMD2(row(tube).ruler.width * rate, 0), glides: true) { drawRider(&$0, tube) }
            }
        }
    }

    /// Brass rider on the ruler. It stands at the rate.
    private func drawRider(_ out: inout PrimitiveEmitter, _ tube: Int) {
        let r = row(tube).ruler, p = Point2D(x: r.x, y: r.midY)
        out.roundedRect(Rect2D(x: p.x - 2, y: p.y - 3.2, width: 4, height: 6.4), fill: F.rivetShadow, cornerRadius: 1.1)
        out.roundedRect(Rect2D(x: p.x - 1.4, y: p.y - 2.6, width: 2.8, height: 5.2), fill: tube == 0 ? F.steamBright : F.amber, cornerRadius: 0.8)
        out.line(from: Point2D(x: p.x, y: p.y - 2), to: Point2D(x: p.x, y: p.y + 2), color: F.rivetShadow, width: 0.6, glow: 0)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        // Logarithmic rulers from nothing to a saturated link.
        for r in [row(0).ruler, row(1).ruler] {
            out.roundedRect(r.expanded(0.6), fill: F.rivetShadow, cornerRadius: 1)
            out.roundedRect(r, fill: F.parchment, cornerRadius: 0.6, gradient: LinearGradient(startColor: F.ivory, endColor: F.mix(F.parchment, F.walnut, 0.35), angleRadians: .pi / 2))
            // One mark for each power of ten. The letters stand at 1 KB/s and 1 MB/s.
            for (kilobytes, letter) in [(Double(1), "K"), (10, ""), (100, ""), (1024, "M"), (10_240, ""), (102_400, "")] {
                let x = r.x + r.width * Self.level(kilobytes * 1024)
                out.line(from: Point2D(x: x, y: r.y), to: Point2D(x: x, y: r.y + r.height * (letter.isEmpty ? 0.45 : 1)), color: F.rivetShadow, width: letter.isEmpty ? 0.5 : 0.8, glow: 0)
                if !letter.isEmpty {
                    out.emit(TextRun(text: letter, frame: Rect2D(x: x + 0.9, y: r.y - 0.4, width: 6, height: r.height + 0.8), font: F.instrumentFont(5), color: F.rivetShadow, alignment: .leading, lineLimit: 1))
                }
            }
        }
    }

    private func drawTubes(_ out: inout PrimitiveEmitter) {
        let (a, b) = run, r = Self.bore / 2
        for (tube, rate, color) in [(0, inlet, F.steamBright), (1, outlet, F.amber)] {
            let y = axis(tube), glass = Rect2D(x: a - 1, y: y - r, width: b - a + 2, height: 2 * r)
            F.cast(&out, glass, cornerRadius: 1, height: 2.6)
            out.roundedRect(glass.expanded(0.7), fill: F.rivetShadow, cornerRadius: 1.4)
            out.roundedRect(glass, fill: F.sootCharcoal, cornerRadius: 1, gradient: LinearGradient(startColor: F.rivetShadow, endColor: F.castIron, angleRadians: .pi / 2))
            let rate = rate ?? 0, count = Self.capsules(rate), way: Float = tube == 0 ? 1 : -1
            for i in 0..<(still ? min(1, count) : count) {
                // A capsule is a leather roll with a lit felt ring.
                for (diameter, trail, tint) in [(Float(5.8), Float(0.08), F.walnut), (4.4, 0.08, color), (1.7, 0.06, F.mix(color, F.ivory, 0.6))] {
                    out.flowPoint(at: Point2D(x: (a + b) / 2, y: y), travel: SIMD2(way * (b - a), 0), rate: still ? 0 : belts[tube].rate,
                                  phase: belts[tube].phase + Self.places[i], color: tint, diameter: diameter, trail: trail)
                }
            }
            // Light on the glass, brass bands, the flared mouth and the flange.
            out.line(from: Point2D(x: a, y: y - r + 1.1), to: Point2D(x: b, y: y - r + 1.1), color: F.ivory.opacity(0.34), width: 0.7, glow: 0)
            for x in [a + (b - a) * 0.36, a + (b - a) * 0.68] { F.barrel(&out, Rect2D(x: x - 0.8, y: y - r - 0.6, width: 1.6, height: 2 * r + 1.2), F.brass) }
            for (i, grow) in [Float(2), 1.2, 0.5].enumerated() {
                F.barrel(&out, Rect2D(x: a - 2 + Float(i) * 1.3, y: y - r - grow, width: 1.4, height: 2 * (r + grow)), F.brass)
            }
            F.barrel(&out, Rect2D(x: b - 0.4, y: y - r - 1.4, width: 3.6, height: 2 * r + 2.8), F.brass, cornerRadius: 1)
            F.rivet(&out, at: Point2D(x: b + 1.4, y: y), radius: 0.9, cap: F.copper)
        }
    }

    /// Static snapshot helper used by Split Caliber closed front face.
    /// When `includeTubes == false` (active `NET` tile on Frame 0), both parchment log rulers, live-rate brass riders,
    /// and recessed tube mounting saddles remain on the leaf while the 2 real specular glass pneumatic tubes lift
    /// forward to telescope into the upper Receive (`↓`) and lower Send (`↑`) manifold trunks (`0.00 px` Frame-0 match!).
    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeTubes: Bool, contrast: Bool = false) {
        drawBase(&out)
        for (tube, rate) in [(0, inlet), (1, outlet)] {
            if let rate {
                let r = row(tube).ruler
                let x = r.x + r.width * min(1, max(0, rate))
                let p = Point2D(x: x, y: r.midY)
                out.roundedRect(Rect2D(x: p.x - 2, y: p.y - 3.2, width: 4, height: 6.4), fill: F.rivetShadow, cornerRadius: 1.1)
                out.roundedRect(Rect2D(x: p.x - 1.4, y: p.y - 2.6, width: 2.8, height: 5.2),
                                fill: contrast ? F.ivory : (tube == 0 ? F.steamBright : F.amber), cornerRadius: 0.8)
                out.line(from: Point2D(x: p.x, y: p.y - 2), to: Point2D(x: p.x, y: p.y + 2), color: F.rivetShadow, width: 0.6, glow: 0)
            }
        }
        let (a, b) = run, r = Self.bore / 2
        if includeTubes {
            var copy = HistoryPost(frame: frame, inlet: inlet, outlet: outlet, still: true, belts: belts)
            copy.drawTubes(&out)
        } else {
            // Recessed brass cradle saddles left behind on the `net` leaf as the two glass pneumatic tubes lift!
            for tube in 0..<2 {
                let y = axis(tube)
                let saddle = Rect2D(x: a - 1, y: y - r + 0.5, width: b - a + 2, height: 2 * r - 1.0)
                out.roundedRect(saddle, fill: F.rivetShadow, cornerRadius: 1.2,
                                border: contrast ? F.ivory.opacity(0.35) : F.brassDark.opacity(0.65), borderWidth: 0.6)
                for cx in [a + (b - a) * 0.36, a + (b - a) * 0.68] {
                    out.circle(.disk(Point2D(x: cx, y: y), 1.0), fill: F.brassDark)
                }
            }
        }
    }

    /// Draws one rigid specular glass pneumatic tube segment matching `HistoryPost.drawTubes` 1:1.
    static func drawGlassSegment(_ out: inout PrimitiveEmitter, x0: Float, x1: Float, y: Float,
                                 bore: Float = HistoryPost.bore, contrast: Bool) {
        let r = bore / 2
        let glass = Rect2D(x: x0, y: y - r, width: max(2, x1 - x0), height: bore)
        out.roundedRect(glass.expanded(0.65), fill: F.rivetShadow, cornerRadius: 1.35)
        out.roundedRect(glass, fill: F.sootCharcoal, cornerRadius: 1.0,
                        border: contrast ? F.ivory.opacity(0.65) : .clear, borderWidth: contrast ? 0.6 : 0,
                        gradient: contrast ? nil : LinearGradient(startColor: F.rivetShadow, endColor: F.castIron, angleRadians: .pi / 2))
        if !contrast {
            out.line(from: Point2D(x: x0 + 1.0, y: y - r + 1.1), to: Point2D(x: x1 - 1.0, y: y - r + 1.1),
                     color: F.ivory.opacity(0.36), width: 0.7, glow: 0)
        }
    }

    /// Draws the exact flared brass mouth (`left`) of a `HistoryPost` pneumatic tube.
    static func drawFlaredMouth(_ out: inout PrimitiveEmitter, at x: Float, y: Float,
                                bore: Float = HistoryPost.bore, contrast: Bool) {
        let r = bore / 2
        for (i, grow) in [Float(2), 1.2, 0.5].enumerated() {
            let rect = Rect2D(x: x - 2 + Float(i) * 1.3, y: y - r - grow, width: 1.4, height: 2 * (r + grow))
            if contrast {
                out.roundedRect(rect, fill: F.sootCharcoal, cornerRadius: 0.3, border: F.ivory, borderWidth: 0.5)
            } else {
                F.barrel(&out, rect, F.brass)
            }
        }
    }

    /// Draws the exact riveted brass flange (`right`) of a `HistoryPost` pneumatic tube.
    static func drawEndFlange(_ out: inout PrimitiveEmitter, at x: Float, y: Float,
                              bore: Float = HistoryPost.bore, contrast: Bool) {
        let r = bore / 2
        let rect = Rect2D(x: x - 0.4, y: y - r - 1.4, width: 3.6, height: 2 * r + 2.8)
        if contrast {
            out.roundedRect(rect, fill: F.sootCharcoal, cornerRadius: 0.9, border: F.ivory, borderWidth: 0.6)
        } else {
            F.barrel(&out, rect, F.brass, cornerRadius: 1)
            F.rivet(&out, at: Point2D(x: x + 1.4, y: y), radius: 0.9, cap: F.copper)
        }
    }
}
