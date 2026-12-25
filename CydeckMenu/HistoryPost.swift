import CydeckCore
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
    /// Phase of the capsules in each tube. It keeps their places when the rate changes.
    let rotors: [GPURotor]

    static let width: Float = 38
    static let bore: Float = 6
    /// Center line of a tube: `0` receives, `1` sends.
    func axis(_ tube: Int) -> Float { frame.midY + (tube == 0 ? -10.2 : 10.2) }
    /// Run of a capsule between the mouth at the edge of the tile and the flange.
    var run: (from: Float, to: Float) { (frame.x + 4, frame.x + Self.width - 5) }

    /// Received and sent bytes on the logarithmic scale of the rulers.
    static func traffic(_ sample: Snapshot?) -> [Float?] {
        guard let sample, sample.isAvailable("network") else { return [nil, nil] }
        return [sample.network.receivedBytesPerSecond, sample.network.sentBytesPerSecond].map { rate in
            guard rate.isFinite, rate >= 0 else { return nil }
            return Float(min(1, log1p(rate / 1024) / log1p(SystemStrain.saturatedNetworkBytesPerSecond / 1024)))
        }
    }

    static func capsules(_ rate: Float) -> Int { rate <= 0 ? 0 : 1 + Int(min(1, rate) * 2.99) }
    static func pace(_ rate: Float) -> Float { 0.25 + 0.95 * min(1, max(0, rate)) }

    /// Row of a rate: its register, and the ruler below it.
    func row(_ tube: Int) -> (register: Rect2D, ruler: Rect2D) {
        let x = frame.x + Self.width + 2, w = frame.maxX - x - 4, y = frame.midY + (tube == 0 ? -14.8 : 0.8)
        return (Rect2D(x: x, y: y, width: w, height: 10.4), Rect2D(x: x + 1, y: y + 12.4, width: w - 2, height: 1.4))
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
        out.roundedRect(Rect2D(x: p.x - 1.7, y: p.y - 1.9, width: 3.4, height: 3.8), fill: F.rivetShadow, cornerRadius: 1)
        out.roundedRect(Rect2D(x: p.x - 1.2, y: p.y - 1.5, width: 2.4, height: 3), fill: tube == 0 ? F.steamBright : F.amber, cornerRadius: 0.7)
    }

    func drawBase(_ out: inout PrimitiveEmitter) {
        // Logarithmic rulers from nothing to a saturated link.
        for r in [row(0).ruler, row(1).ruler] {
            out.roundedRect(r.expanded(0.5), fill: F.rivetShadow, cornerRadius: 1)
            out.roundedRect(r, fill: F.brassDark, cornerRadius: 0.7)
            for i in 0...10 {
                let x = r.x + r.width * Float(i) / 10
                out.line(from: Point2D(x: x, y: r.y - (i.isMultiple(of: 5) ? 0.5 : 0)), to: Point2D(x: x, y: r.maxY), color: F.parchment, width: 0.45, glow: 0)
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
            let rotor = rotors[tube], count = Self.capsules(rate ?? 0), way: Float = tube == 0 ? 1 : -1
            for i in 0..<(rotor.isSpinning ? count : min(1, count)) {
                // A capsule is a leather roll with a lit felt ring.
                for (diameter, trail, tint) in [(Float(4.6), Float(0.13), F.walnut), (3.2, 0.13, F.mix(color, F.walnut, 0.25)), (1.2, 0.1, F.mix(color, F.ivory, 0.6))] {
                    out.flowPoint(at: Point2D(x: (a + b) / 2, y: y), travel: SIMD2(way * (b - a), 0), rate: rotor.rate,
                                  // Three fixed places, so one more capsule never moves the others.
                                  phase: rotor.phase + Float(i) / 3, color: tint, diameter: diameter, trail: trail)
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
}
