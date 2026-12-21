import Foundation
import Swiftal

/// A 40 × 28 section of a common shaft. The journals at (0,14) and (40,14)
/// are in drawing space, so a larger machine needs no special-case plumbing.
struct HistoryEngraving: Sendable {
    let x, y, scale: Float
    let level, secondary: Float
    let brass, light, copper, steel, dark, teal, jewel: ColorRGBA

    init(x: Float, y: Float, scale: Float = 1, lightness: Float = 1,
         level: Float = 0.5, secondary: Float = 0.5) {
        self.x = x
        self.y = y
        self.scale = scale
        self.level = level
        self.secondary = secondary
        func alloy(_ hex: UInt32) -> ColorRGBA {
            let c = ColorRGBA(hex: hex)
            return ColorRGBA(r: c.r * lightness, g: c.g * lightness, b: c.b * lightness)
        }
        brass = alloy(0xB28C50)
        light = alloy(0xFFDC8C)
        copper = alloy(0xAF6340)
        steel = alloy(0x688485)
        dark = alloy(0x122022)
        teal = alloy(0x338C7A)
        jewel = alloy(0x87EBC1)
    }

    func draw(_ id: Int, _ out: inout PrimitiveEmitter) {
        switch id {
        case 1...66: drawLink(id, &out)
        case 67...132: drawPrecision(id, &out)
        case 133...200: drawPower(id, &out)
        default: assertionFailure("Unknown mechanism")
        }
    }

    func line(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ u: Float, _ v: Float,
              _ ink: ColorRGBA, width: Float = 1.4) {
        out.line(from: Point2D(x: x + scale*a, y: y + scale*b),
                 to: Point2D(x: x + scale*u, y: y + scale*v),
                 color: ink, width: scale*width, glow: 0)
    }

    /// One diagonal reflection on a machined face. Kept inside the metal,
    /// so the openings in a wheel still show the desktop.
    private func facet(_ c: ColorRGBA) -> LinearGradient {
        let hi = ColorRGBA(r: min(1, c.r*1.38), g: min(1, c.g*1.38), b: min(1, c.b*1.38))
        let lo = ColorRGBA(r: c.r*0.48, g: c.g*0.52, b: c.b*0.57)
        return LinearGradient(startColor: hi, endColor: lo, angleRadians: .pi * 0.37)
    }

    func box(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ w: Float, _ h: Float, _ ink: ColorRGBA) {
        out.roundedRect(Rect2D(x: x + scale*a, y: y + scale*b, width: scale*w, height: scale*h),
                        fill: ink, cornerRadius: scale * min(0.9, min(w,h)/2),
                        border: light.opacity(0.47), borderWidth: min(w,h) >= 5 ? scale*0.55 : 0,
                        gradient: facet(ink))
    }

    func disk(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ r: Float, _ ink: ColorRGBA) {
        ring(&out, a, b, r, ink, width: 0)
    }

    func ring(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ r: Float,
              _ ink: ColorRGBA, width: Float = 1.3) {
        out.circle(Rect2D(x: x + scale*(a-r), y: y + scale*(b-r), width: 2*scale*r, height: 2*scale*r),
                   fill: ink, ringWidth: scale*width, gradient: facet(ink))
    }

    func pin(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, r: Float = 2) {
        disk(&out, a, b, r, light)
        disk(&out, a, b, r * 0.54, dark)
        if scale*r > 3 { line(&out, a-r*0.4, b+r*0.4, a+r*0.4, b-r*0.4, steel, width: 0.9) }
    }

    func rod(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ u: Float, _ v: Float, width: Float = 3) {
        line(&out, a, b, u, v, brass, width: width)
        let d = width * 0.21
        line(&out, a-d, b-d, u-d, v-d, light, width: width * 0.25)
    }

    func wheel(_ out: inout PrimitiveEmitter, _ a: Float, _ b: Float, _ r: Float, teeth: Int = 8) {
        disk(&out, a, b, r * 0.88, dark)
        ring(&out, a, b, r * 0.9, brass, width: r * 0.23)
        for i in 0..<teeth {
            let t = Float(i) * 2 * .pi / Float(teeth)
            let dx = r * cos(t), dy = r * sin(t)
            let start: Float = i.isMultiple(of: 2) ? 0 : 0.8
            line(&out, a + start*dx, b + start*dy, a + dx, b + dy, brass, width: r*2.3/Float(teeth))
        }
        pin(&out, a, b, r: r * 0.34)
    }
}
