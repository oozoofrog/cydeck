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

    static func rod(_ out: inout PrimitiveEmitter, _ a: Point2D, _ b: Point2D, gauge: Float) {
        cast(&out, [a, b], width: gauge, height: 2.4)
        for (color, width) in [(walnut, gauge), (brass, gauge * 0.69), (ivory, gauge * 0.27)] {
            out.line(from: a, to: b, color: color, width: width, glow: 0)
        }
    }

    /// Light on the lower edge of an engraved letter. The same text lies over it in dark ink.
    static let engravedEdge = mix(ivory, brassBright, 0.25)

    /// A name that is cut into a metal plate. The plate is as wide as its name and stands where `alignment` puts it in
    /// `box`. The lamp stands above, so it lights the lower wall of each cut.
    static func nameplate(_ out: inout PrimitiveEmitter, _ text: String, _ box: Rect2D, alignment: TextAlignment, metal: ColorRGBA, contrast: Bool) {
        var size: Float = 8
        var font = displayFont(size)
        while size > 6, CoreTextMeasurer.shared.measure(text, font: font).width > box.width - 1.2 {
            size -= 0.5
            font = displayFont(size)
        }
        let width = min(box.width, CoreTextMeasurer.shared.measure(text, font: font).width + 4)
        let plate = Rect2D(x: alignment == .center ? box.midX - width / 2 : box.x, y: box.y, width: width, height: box.height)
        if contrast {
            out.chamferRect(plate, cut: 1.4, fill: rivetShadow, border: ivory, borderWidth: 0.6)
            return out.emit(TextRun(text: text, frame: plate, font: font, color: ivory, alignment: .center, lineLimit: 1))
        }
        cast(&out, plate, cornerRadius: 1.4, height: 1.6)
        out.chamferRect(plate.expanded(0.5), cut: 1.7, fill: rivetShadow)
        out.chamferRect(plate, cut: 1.4, fill: metal, gradient: lit(metal, 0.35, 0.04))
        out.line(from: Point2D(x: plate.x + 1.6, y: plate.y + 0.35), to: Point2D(x: plate.maxX - 1.6, y: plate.y + 0.35), color: mix(metal, ivory, 0.7), width: 0.5, glow: 0)
        for (offset, ink) in [(Float(0.45), engravedEdge), (0, rivetShadow)] {
            let frame = Rect2D(x: plate.x + offset * 0.8, y: plate.y + offset, width: plate.width, height: plate.height)
            out.emit(TextRun(text: text, frame: frame, font: font, color: ink, alignment: .center, lineLimit: 1))
        }
    }

    /// Cast-iron plate with a brass edge that holds a name and its number wheels. Its boxes are the parts of one casting.
    static func ironPlate(_ out: inout PrimitiveEmitter, _ boxes: [Rect2D], contrast: Bool) {
        for box in boxes { cast(&out, box, cornerRadius: 2.2, height: 1.8) }
        for (grow, color) in [(Float(0.5), rivetShadow), (0, contrast ? ivory : brass)] {
            for box in boxes { out.roundedRect(box.expanded(grow), fill: color, cornerRadius: 2.2 + grow, gradient: grow > 0 || contrast ? nil : lit(brass, 0.35, 0.35)) }
        }
        let iron = mix(castIron, brass, 0.3)
        for box in boxes { out.roundedRect(box.expanded(-0.8), fill: contrast ? rivetShadow : iron, cornerRadius: 1.5, gradient: contrast ? nil : lit(iron, 0.12, 0.5)) }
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
}
