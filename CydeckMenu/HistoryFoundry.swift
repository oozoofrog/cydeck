import Foundation
import Swiftal

/// Steampunk materials and baroque scrollwork of Cydeck's Deus Ex (`dem`) theme (`docs/design/DEUS_EX_MACHINA.md`).
/// Four-axis contrast: Foundry (soot charcoal / cast iron / walnut), Archive (aged parchment / ivory),
/// Machinery (brushed brass / hammered copper / verdigris), and Energy (gaslamp amber / rust-red / steam blue).
enum HistoryFoundry {
    // MARK: - 4-Axis Heavy Industrial Palette

    /// Foundry — structural cast iron, soot recesses, smoked walnut.
    static let sootCharcoal = RGB(hex: 0x1F1B17).rgba
    static let castIron = RGB(hex: 0x3A2F28).rgba
    static let walnut = RGB(hex: 0x5C3A21).rgba
    static let rivetShadow = RGB(hex: 0x120F0D).rgba

    /// Archive — aged parchment and ivory dial surfaces / primary text on iron.
    static let parchment = RGB(hex: 0xE8D5B5).rgba
    static let ivory = RGB(hex: 0xEFE6D5).rgba

    /// Machinery — brushed brass, hammered copper, and oxidized verdigris complement.
    static let brass = RGB(hex: 0xB08D57).rgba
    static let brassBright = RGB(hex: 0xD4AF37).rgba
    static let brassDark = RGB(hex: 0x6E532B).rgba
    static let copper = RGB(hex: 0xB87333).rgba
    static let verdigris = RGB(hex: 0x3B7A57).rgba
    static let verdigrisBright = RGB(hex: 0x76C49A).rgba

    /// Energy & Alert — gaslamp amber, rust-red overheat, and steam/aether blue.
    static let amber = RGB(hex: 0xFFBF00).rgba
    static let amberWarm = RGB(hex: 0xE59A1A).rgba
    static let rustRed = RGB(hex: 0xA8321C).rgba
    static let rustBright = RGB(hex: 0xF2795A).rgba
    static let steamBright = RGB(hex: 0x7BC3E0).rgba

    // MARK: - Typography

    /// Victorian display serif for engraved titles and cast nameplates.
    static func displayFont(_ size: Float, weight: FontWeight = .bold) -> FontSpec {
        FontSpec(size: size, weight: weight, monospacedDigits: true, design: .serif)
    }

    /// Tabular monospace for gauge scales, counters, timestamps, and mechanical readouts.
    static func instrumentFont(_ size: Float, weight: FontWeight = .bold) -> FontSpec {
        FontSpec(size: size, weight: weight, monospaced: true, monospacedDigits: true)
    }

    /// Engraved label face with tabular numerals for mixed text/number captions.
    static func labelFont(_ size: Float, weight: FontWeight = .semibold) -> FontSpec {
        FontSpec(size: size, weight: weight, monospacedDigits: true, design: .serif)
    }

    // MARK: - Light

    /// One lamp above the upper left edge lights every flat part, like the key light of the meshes.
    static let lightAngle: Float = 1.03

    static func mix(_ a: ColorRGBA, _ b: ColorRGBA, _ t: Float) -> ColorRGBA {
        ColorRGBA(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t, a: a.a)
    }

    /// Metal that faces the lamp on one side and turns away on the other.
    static func lit(_ color: ColorRGBA, _ up: Float = 0.3, _ down: Float = 0.55) -> LinearGradient {
        LinearGradient(startColor: mix(color, ivory, up), endColor: mix(color, rivetShadow, down), angleRadians: lightAngle)
    }

    /// A hollow turns its far side to the lamp.
    static func hollow(_ color: ColorRGBA, _ up: Float = 0.25) -> LinearGradient {
        LinearGradient(startColor: mix(color, .black, 0.75), endColor: mix(color, castIron, up), angleRadians: lightAngle)
    }

    /// Shadow of a round part that stands `height` points above what is drawn so far.
    static func cast(_ out: inout PrimitiveEmitter, _ c: Point2D, _ r: Float, height h: Float, _ strength: Float = 0.7) {
        out.shadow(.disk(c, r), shape: .circle, color: ColorRGBA.black.opacity(strength), radius: h * 1.1, offsetX: h * 0.45, offsetY: h * 0.75)
    }

    static func cast(_ out: inout PrimitiveEmitter, _ rect: Rect2D, cornerRadius: Float, height h: Float, _ strength: Float = 0.7) {
        out.shadow(rect, cornerRadius: cornerRadius, color: ColorRGBA.black.opacity(strength), radius: h * 1.1, offsetX: h * 0.45, offsetY: h * 0.75)
    }

    /// Shadow of a bar. Two strokes make its soft edge.
    static func cast(_ out: inout PrimitiveEmitter, _ points: [Point2D], width: Float, height h: Float) {
        let moved = points.map { Point2D(x: $0.x + h * 0.45, y: $0.y + h * 0.75) }
        for (grow, alpha) in [(h * 0.8, Float(0.28)), (0, 0.42)] { out.path(moved, color: ColorRGBA.black.opacity(alpha), width: width + grow) }
    }

    // MARK: - Material & Structural Primitives

    /// Cast-iron rivet with ambient-occlusion recess and hammered copper/brass specular cap.
    static func rivet(_ out: inout PrimitiveEmitter, at p: Point2D, radius r: Float = 2.0,
                      cap: ColorRGBA = copper) {
        out.circle(Rect2D(x: p.x - r - 0.5, y: p.y - r - 0.5, width: (r + 0.5) * 2, height: (r + 0.5) * 2),
                   fill: rivetShadow)
        out.circle(Rect2D(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2), fill: cap)
        let hi = r * 0.42
        out.circle(Rect2D(x: p.x - r * 0.45, y: p.y - r * 0.45, width: hi * 2, height: hi * 2),
                   fill: ivory.opacity(0.68))
    }

    /// Heavy beveled cast-iron / brass nameplate with corner AO rivets and optional double hairline.
    static func rivetedPlate(
        _ out: inout PrimitiveEmitter,
        _ rect: Rect2D,
        cut: Float = 3.0,
        fill: ColorRGBA = sootCharcoal,
        bevel: ColorRGBA = castIron,
        rim: ColorRGBA = brass,
        doubleHairline: Bool = true,
        rivets: Bool = true,
        rivetInset: Float = 4.2,
        rivetRadius: Float = 1.8
    ) {
        guard rect.width >= 6, rect.height >= 6 else { return }
        // Outer ambient occlusion shadow & heavy cast-iron flange.
        out.chamferRect(rect.expanded(0.8), cut: cut + 0.5, fill: rivetShadow)
        out.chamferRect(rect, cut: cut, fill: bevel, gradient: lit(bevel, 0.35))
        out.chamferRect(rect.expanded(-1.0), cut: max(1, cut - 0.8), fill: fill, border: rim, borderWidth: 1.0)
        // Top brushed-brass specular bevel highlight strictly along the outer flange edge.
        let topW = max(2, rect.width - cut * 2 - 4)
        out.line(from: Point2D(x: rect.x + cut + 2, y: rect.y + 0.5),
                 to: Point2D(x: rect.x + cut + 2 + topW, y: rect.y + 0.5),
                 color: brassBright.opacity(0.55), width: 0.8, glow: 0)
        if doubleHairline && rect.width >= 28 && rect.height >= 20 {
            let inner = rect.expanded(-3.2)
            out.chamferRect(inner, cut: max(0.8, cut - 1.5), fill: .clear,
                            border: brass.opacity(0.45), borderWidth: 0.7)
        }
        if rivets && rect.width >= 20 && rect.height >= 16 {
            let inset: Float = min(rivetInset, min(rect.width, rect.height) * 0.22)
            let rr: Float = min(rivetRadius, min(rect.width, rect.height) * 0.085)
            for sx: Float in [rect.x + inset, rect.maxX - inset] {
                for sy: Float in [rect.y + inset, rect.maxY - inset] {
                    rivet(&out, at: Point2D(x: sx, y: sy), radius: rr, cap: brass)
                }
            }
        }
    }

    /// Structural cast-iron I-beam / bracket anchoring a floating housing to the skeleton chassis.
    static func girder(_ out: inout PrimitiveEmitter, _ a: Point2D, _ b: Point2D, width: Float = 5.0) {
        out.line(from: a, to: b, color: rivetShadow, width: width + 1.8, glow: 0)
        out.line(from: a, to: b, color: castIron, width: width, glow: 0)
        out.line(from: a, to: b, color: brass.opacity(0.65), width: max(1.0, width * 0.26), glow: 0)
    }

    /// Dedicated mechanical unit shutter aperture (distinct recessed brass/iron window for units like GB/TB, MB/s).
    /// Outer frame sits outside `rect` so unit glyphs render on an unobstructed soot-charcoal well.
    static func unitShutter(_ out: inout PrimitiveEmitter, _ rect: Rect2D, accent: ColorRGBA = brass) {
        guard rect.width >= 8, rect.height >= 8 else { return }
        let frame = rect.expanded(0.6)
        out.chamferRect(frame, cut: 1.5, fill: castIron, border: accent.opacity(0.85), borderWidth: 0.9)
        out.roundedRect(rect, fill: sootCharcoal, cornerRadius: 0.8)
        // Subtle slit depth hairlines along the outer frame lips — never overlapping glyph pixels.
        out.line(from: Point2D(x: frame.x + 1.5, y: frame.y + 0.5),
                 to: Point2D(x: frame.maxX - 1.5, y: frame.y + 0.5),
                 color: rivetShadow.opacity(0.85), width: 0.8, glow: 0)
        out.line(from: Point2D(x: frame.x + 1.5, y: frame.maxY - 0.5),
                 to: Point2D(x: frame.maxX - 1.5, y: frame.maxY - 0.5),
                 color: rivetShadow.opacity(0.85), width: 0.8, glow: 0)
    }

    static func rod(_ out: inout PrimitiveEmitter, _ a: Point2D, _ b: Point2D, gauge: Float) {
        cast(&out, [a, b], width: gauge, height: 2.4)
        for (color, width) in [(walnut, gauge), (brass, gauge * 0.69), (ivory, gauge * 0.27)] {
            out.line(from: a, to: b, color: color, width: width, glow: 0)
        }
    }

    /// Watch jewel in a gold chaton.
    static func jewel(_ out: inout PrimitiveEmitter, at p: Point2D, radius r: Float) {
        out.circle(.disk(p, r + 1), fill: rivetShadow)
        out.circle(.disk(p, r + 0.6), fill: brassBright, gradient: lit(brassBright, 0.5))
        out.circle(.disk(p, r), fill: rustRed)
        out.circle(.disk(Point2D(x: p.x - r * 0.3, y: p.y - r * 0.3), r * 0.35), fill: rustBright)
    }

    /// Blued steel screw.
    static func screw(_ out: inout PrimitiveEmitter, at p: Point2D, slot: Float) {
        out.circle(.disk(p, 1.9), fill: rivetShadow)
        out.circle(.disk(p, 1.5), fill: HistoryMovement.blued, gradient: lit(HistoryMovement.blued, 0.55))
        out.line(from: .polar(p, 1, slot), to: .polar(p, 1, slot + .pi), color: rivetShadow, width: 0.6, glow: 0)
    }

    /// Cast-iron watch bridge with a brass edge.
    static func bridge(_ out: inout PrimitiveEmitter, _ points: [Point2D], width: Float) {
        cast(&out, points, width: width, height: 4.5)
        for (color, w) in [(rivetShadow, width + 1.8), (brass, width + 0.7), (castIron, width - 0.6)] { out.path(points, color: color, width: w) }
        // The lamp catches the upper bevel.
        out.path(points.map { Point2D(x: $0.x - width * 0.12, y: $0.y - width * 0.24) }, color: mix(castIron, brass, 0.55), width: width * 0.22)
    }

    /// Train wheel with a dished web. At runaway speed its teeth blur into one band.
    static func wheel(_ out: inout PrimitiveEmitter, _ w: HistoryCaliber.Wheel, rotor: GPURotor, blurred: Bool, gloss: Float) {
        let c = w.center, r = w.r, well = max(r * 0.55, r - 7), web = gloss > 0 ? lit(w.color) : lit(w.color, 0, 0.6)
        cast(&out, c, r, height: min(6, 2 + r * 0.12))
        out.circle(.disk(c, r + 0.6), fill: rivetShadow)
        if blurred {
            out.circle(.disk(c, r), fill: w.color.opacity(0.45), ringWidth: 2)
        } else {
            out.rotating(about: c, rotor: rotor) { out in
                for i in 0..<w.teeth {
                    let a = Float(i) * 2 * .pi / Float(w.teeth)
                    out.line(from: .polar(c, r - 2, a), to: .polar(c, r - 0.7, a), color: w.color, width: 1.6, glow: 0)
                }
            }
        }
        out.circle(.disk(c, r - 1.7), fill: w.color, gradient: web)
        if gloss > 0 { out.circle(.disk(c, r - 2.3), fill: brassBright.opacity(gloss), ringWidth: 0.5) }
        // The web is as thick as its lip, which the lamp lights on the far side.
        out.circle(.disk(c, well + 0.8), fill: w.color, gradient: LinearGradient(startColor: rivetShadow, endColor: web.startColor, angleRadians: lightAngle))
        out.circle(.disk(c, well), fill: rivetShadow, gradient: hollow(rivetShadow, gloss > 0 ? 0.45 : 0.1))
        out.rotating(about: c, rotor: rotor) { out in
            for i in 0..<w.holes {
                let hole = Point2D.polar(c, (r - 1.7 + well) / 2, Float(i) * 2 * .pi / Float(w.holes))
                out.line(from: hole, to: hole, color: rivetShadow, width: 2.2, glow: 0)
            }
            for i in 0..<w.spokes {
                out.line(from: c, to: .polar(c, well + 0.5, Float(i) * 2 * .pi / Float(w.spokes)), color: w.color, width: max(1.2, r * 0.1), glow: 0)
            }
        }
    }

    /// Twelve-tooth bevel dial with one index dot.
    static func dial(_ out: inout PrimitiveEmitter, center: Point2D, radius r: Float) {
        for i in 0..<12 {
            let t = Float(i) * .pi / 6
            out.line(from: Point2D(x: center.x + cos(t) * r * 0.65, y: center.y + sin(t) * r * 0.65),
                     to: Point2D(x: center.x + cos(t) * r, y: center.y + sin(t) * r),
                     color: walnut, width: 0.26 * r, glow: 0)
        }
        func disk(_ k: Float) -> Rect2D { Rect2D(x: center.x - r * k, y: center.y - r * k, width: r * k * 2, height: r * k * 2) }
        for (k, color) in [(Float(0.83), sootCharcoal), (0.706, brass), (0.564, ivory), (0.457, walnut), (0.32, rustRed)] {
            out.circle(disk(k), fill: color)
        }
        out.circle(Rect2D(x: center.x + r * 0.58 - 0.9, y: center.y - 0.9, width: 1.8, height: 1.8), fill: sootCharcoal)
    }

    /// Fixed-width mechanical knife switch for binary settings toggles.
    static func knifeSwitch(_ out: inout PrimitiveEmitter, center p: Point2D, engaged: Bool) {
        // Cast-iron mounting base.
        let base = Rect2D(x: p.x - 7, y: p.y - 9, width: 14, height: 18)
        out.chamferRect(base, cut: 2, fill: castIron, border: brass.opacity(0.75), borderWidth: 0.9)
        // Upper and lower copper contact jaws.
        let topJaw = Point2D(x: p.x + 1, y: p.y - 5.5)
        let botJaw = Point2D(x: p.x + 1, y: p.y + 5.5)
        let pivot = Point2D(x: p.x - 2.5, y: p.y)
        for jaw in [topJaw, botJaw] {
            out.roundedRect(Rect2D(x: jaw.x - 2.2, y: jaw.y - 1.6, width: 4.4, height: 3.2), fill: copper)
        }
        // Brass blade angled to the active jaw.
        let tip = engaged ? topJaw : botJaw
        out.line(from: pivot, to: tip, color: rivetShadow, width: 3.6, glow: 0)
        out.line(from: pivot, to: tip, color: brassBright, width: 2.2, glow: 0)
        // Pivot rivet & walnut grip knob.
        rivet(&out, at: pivot, radius: 2.1, cap: brass)
        let knob = Point2D(x: tip.x + 2.0, y: tip.y + (engaged ? -1.4 : 1.4))
        out.circle(Rect2D(x: knob.x - 2.8, y: knob.y - 2.8, width: 5.6, height: 5.6),
                   fill: engaged ? ivory.opacity(0.85) : brass)
        out.circle(Rect2D(x: knob.x - 2.1, y: knob.y - 2.1, width: 4.2, height: 4.2),
                   fill: engaged ? amber : walnut)
    }

    // MARK: - Bourdon Pressure Gauge (Analog Dial + Convex Glass)

    /// Sweeps `270°` from `-135°` (7:30 o'clock, `fraction = 0`) clockwise to `+135°` (4:30 o'clock, `fraction = 1`),
    /// measured in screen radians where `0` is 12 o'clock (top) and positive rotates clockwise.
    static func bourdonAngle(fraction: Float) -> Float {
        let clamped = min(1, max(0, fraction))
        return (-135 + clamped * 270) * .pi / 180
    }

    /// Draws the static Bourdon pressure dial (cast-iron flange, brass bezel, graduated ticks,
    /// danger zone arc, convex glass specular arc). Optionally draws the needle statically when
    /// not driven as an independent GPU layer.
    static func bourdonDial(
        _ out: inout PrimitiveEmitter,
        center c: Point2D,
        radius r: Float,
        fraction: Float,
        dangerFrom: Float = 0.78,
        accent: ColorRGBA = verdigrisBright,
        contrast: Bool = false,
        drawNeedle: Bool = true
    ) {
        guard r >= 9 else { return }
        func ring(_ scale: Float) -> Rect2D {
            let d = r * scale
            return Rect2D(x: c.x - d, y: c.y - d, width: d * 2, height: d * 2)
        }
        // Heavy cast-iron bezel + brushed brass rim + dark soot recessed dial well.
        out.circle(ring(1.06), fill: rivetShadow)
        out.circle(ring(1.0), fill: castIron)
        out.circle(ring(1.0), fill: brass, ringWidth: max(1.1, r * 0.08))
        out.circle(ring(0.88), fill: sootCharcoal)
        out.circle(ring(0.88), fill: brassDark, ringWidth: 0.8)
        // Subtle aged-parchment inner ring track for ticks.
        out.circle(ring(0.78), fill: parchment.opacity(contrast ? 0.45 : 0.28), ringWidth: 0.7)

        // Graduated scale ticks (`0..10` major/minor ticks across 270°).
        let tickCount = r >= 18 ? 10 : 6
        for i in 0...tickCount {
            let f = Float(i) / Float(tickCount)
            let a = bourdonAngle(fraction: f) - .pi / 2 // screen angle (0 = +X, + = clockwise)
            let major = i.isMultiple(of: 2)
            let rOuter = r * 0.82
            let rInner = r * (major ? 0.62 : 0.70)
            let p0 = Point2D(x: c.x + cos(a) * rInner, y: c.y + sin(a) * rInner)
            let p1 = Point2D(x: c.x + cos(a) * rOuter, y: c.y + sin(a) * rOuter)
            let isDanger = f >= dangerFrom
            let isFilled = f <= fraction + 0.001
            let color: ColorRGBA = isDanger
                ? (isFilled ? rustBright : rustRed)
                : (isFilled ? (fraction >= dangerFrom ? amber : accent) : parchment.opacity(0.62))
            out.line(from: p0, to: p1, color: color, width: major ? 1.5 : 0.9, glow: 0)
        }

        // Curved danger-zone arc along outer rim (`dangerFrom...1.0`).
        let segs = 6
        for s in 0..<segs {
            let f0 = dangerFrom + (1 - dangerFrom) * Float(s) / Float(segs)
            let f1 = dangerFrom + (1 - dangerFrom) * Float(s + 1) / Float(segs)
            let a0 = bourdonAngle(fraction: f0) - .pi / 2
            let a1 = bourdonAngle(fraction: f1) - .pi / 2
            let rr = r * 0.85
            out.line(from: Point2D(x: c.x + cos(a0) * rr, y: c.y + sin(a0) * rr),
                     to: Point2D(x: c.x + cos(a1) * rr, y: c.y + sin(a1) * rr),
                     color: fraction >= dangerFrom ? rustBright : rustRed, width: 1.6, glow: 0)
        }

        if drawNeedle {
            bourdonNeedle(&out, center: c, radius: r, angle: bourdonAngle(fraction: fraction),
                          hot: fraction >= dangerFrom)
        }

        // Convex glass specular highlight arc (upper-left quadrant).
        let glassR = r * 0.72
        for s in 0..<4 {
            let a0 = -Float.pi * 0.82 + Float(s) * 0.16
            let a1 = a0 + 0.16
            out.line(from: Point2D(x: c.x + cos(a0) * glassR, y: c.y + sin(a0) * glassR),
                     to: Point2D(x: c.x + cos(a1) * glassR, y: c.y + sin(a1) * glassR),
                     color: ivory.opacity(contrast ? 0.18 : 0.30), width: max(1.0, r * 0.06), glow: 0)
        }
    }

    /// Draws a weighted Bourdon gauge pointer needle with counterweight tail and brass center cap.
    static func bourdonNeedle(
        _ out: inout PrimitiveEmitter,
        center c: Point2D,
        radius r: Float,
        angle: Float,
        hot: Bool
    ) {
        let a = angle - .pi / 2
        let tip = Point2D(x: c.x + cos(a) * r * 0.74, y: c.y + sin(a) * r * 0.74)
        let tail = Point2D(x: c.x - cos(a) * r * 0.24, y: c.y - sin(a) * r * 0.24)
        out.line(from: tail, to: tip, color: rivetShadow, width: max(2.4, r * 0.13), glow: 0)
        out.line(from: tail, to: tip, color: hot ? amber : brassBright, width: max(1.3, r * 0.075), glow: 0)
        rivet(&out, at: c, radius: max(2.2, r * 0.14), cap: hot ? rustBright : copper)
    }

    // MARK: - Glass Mercury / Coolant Sight-Tube Level Meter

    // MARK: - Glass Mercury / Coolant Sight-Tube Level Meter

    /// Industrial glass level tube with cast-iron end caps, graduated brass ticks, glowing fluid
    /// column, meniscus highlight, and glass specular streak.
    static func mercuryTube(
        _ out: inout PrimitiveEmitter,
        rect: Rect2D,
        fraction: Float,
        fluidColor: ColorRGBA,
        vertical: Bool,
        contrast: Bool = false
    ) {
        guard rect.width >= 6, rect.height >= 6 else { return }
        let clamped = min(1, max(0, fraction))
        // Cast-iron channel & end glands.
        out.roundedRect(rect, fill: sootCharcoal, cornerRadius: 2.0,
                        border: brass.opacity(0.75), borderWidth: 0.9)
        let inner = rect.expanded(-1.4)
        if vertical {
            // Top and bottom brass gland caps.
            let capH: Float = min(3.2, rect.height * 0.12)
            out.roundedRect(Rect2D(x: rect.x - 1, y: rect.y, width: rect.width + 2, height: capH), fill: copper)
            out.roundedRect(Rect2D(x: rect.x - 1, y: rect.maxY - capH, width: rect.width + 2, height: capH), fill: copper)
            let usableH = max(2, inner.height - capH * 2)
            let fillH = usableH * clamped
            if fillH > 0.5 {
                let topY = inner.maxY - capH - fillH
                out.roundedRect(Rect2D(x: inner.x + 0.6, y: topY, width: max(1, inner.width - 1.2), height: fillH),
                                fill: fluidColor, cornerRadius: 0.8)
                // Bright meniscus line.
                out.line(from: Point2D(x: inner.x + 0.6, y: topY + 0.6),
                         to: Point2D(x: inner.maxX - 0.6, y: topY + 0.6),
                         color: ivory.opacity(0.9), width: 1.1, glow: 0)
            }
            // Graduated brass ticks across glass tube.
            for i in 1..<5 {
                let ty = inner.y + capH + usableH * Float(i) / 5
                out.line(from: Point2D(x: inner.x, y: ty),
                         to: Point2D(x: inner.x + inner.width * 0.45, y: ty),
                         color: parchment.opacity(0.55), width: 0.8, glow: 0)
            }
            // Convex glass specular highlight streak along left inner wall.
            out.line(from: Point2D(x: inner.x + 1.4, y: inner.y + capH + 1),
                     to: Point2D(x: inner.x + 1.4, y: inner.maxY - capH - 1),
                     color: ivory.opacity(contrast ? 0.16 : 0.28), width: 1.0, glow: 0)
        } else {
            // Horizontal glass sight-tube.
            let capW: Float = min(3.2, rect.width * 0.10)
            out.roundedRect(Rect2D(x: rect.x, y: rect.y - 0.6, width: capW, height: rect.height + 1.2), fill: copper)
            out.roundedRect(Rect2D(x: rect.maxX - capW, y: rect.y - 0.6, width: capW, height: rect.height + 1.2), fill: copper)
            let usableW = max(2, inner.width - capW * 2)
            let fillW = usableW * clamped
            if fillW > 0.5 {
                let startX = inner.x + capW
                out.roundedRect(Rect2D(x: startX, y: inner.y + 0.6, width: fillW, height: max(1, inner.height - 1.2)),
                                fill: fluidColor, cornerRadius: 0.8)
                out.line(from: Point2D(x: startX + fillW - 0.6, y: inner.y + 0.6),
                         to: Point2D(x: startX + fillW - 0.6, y: inner.maxY - 0.6),
                         color: ivory.opacity(0.9), width: 1.1, glow: 0)
            }
            for i in 1..<5 {
                let tx = inner.x + capW + usableW * Float(i) / 5
                out.line(from: Point2D(x: tx, y: inner.y),
                         to: Point2D(x: tx, y: inner.y + inner.height * 0.45),
                         color: parchment.opacity(0.55), width: 0.8, glow: 0)
            }
            out.line(from: Point2D(x: inner.x + capW + 1, y: inner.y + 1.2),
                     to: Point2D(x: inner.maxX - capW - 1, y: inner.y + 1.2),
                     color: ivory.opacity(contrast ? 0.16 : 0.28), width: 0.9, glow: 0)
        }
    }
}
