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

    static func rod(_ out: inout PrimitiveEmitter, _ a: Point2D, _ b: Point2D, gauge: Float, shadows: Bool = true) {
        if shadows { cast(&out, [a, b], width: gauge, height: 2.4) }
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
    static func ironPlate(_ out: inout PrimitiveEmitter, _ boxes: [Rect2D], contrast: Bool, shadows: Bool = true) {
        if shadows && !contrast {
            for box in boxes { cast(&out, box, cornerRadius: 2.2, height: 1.8) }
        }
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
    static func wheel(_ out: inout PrimitiveEmitter, _ w: HistoryCaliber.Wheel, rotor: GPURotor, blurred: Bool, gloss: Float, shadows: Bool = true) {
        let c = w.center, r = w.r, well = max(r * 0.55, r - 7), web = gloss > 0 ? lit(w.color) : lit(w.color, 0, 0.6)
        if shadows { cast(&out, c, r, height: min(6, 2 + r * 0.12)) }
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

    // MARK: - Unfolded Chamber & Plinth Foundry Helpers

    /// Machined dark-metal patina surface for DEM detent keys and riveted chamber nameplates.
    /// Every tone maintains >= 6.0:1 WCAG contrast against its paired ink without flat pastel fills.
    struct MachinedTone: Equatable, Sendable {
        let top: ColorRGBA
        let bottom: ColorRGBA
        let rim: ColorRGBA
        let highlight: ColorRGBA
        let ink: ColorRGBA
        let accent: ColorRGBA
    }

    static func machinedTone(for metal: ColorRGBA, down: Bool = false, enabled: Bool = true) -> MachinedTone {
        guard enabled else {
            return MachinedTone(top: sootCharcoal, bottom: rivetShadow, rim: brassDark.opacity(0.65),
                                highlight: brassDark.opacity(0.4), ink: mix(parchment, castIron, 0.32), accent: castIron)
        }
        let base: ColorRGBA
        let rim: ColorRGBA
        let accent: ColorRGBA
        let ink: ColorRGBA
        if metal == verdigrisBright || metal == verdigris {
            base = mix(castIron, verdigris, down ? 0.36 : 0.30)
            rim = down ? verdigrisBright : mix(verdigrisBright, brass, 0.35)
            accent = verdigrisBright
            ink = ivory
        } else if metal == rustBright || metal == rustRed {
            base = mix(castIron, rustRed, down ? 0.44 : 0.38)
            rim = down ? rustBright : mix(rustBright, copper, 0.30)
            accent = rustBright
            ink = ivory
        } else if metal == copper {
            base = mix(castIron, copper, down ? 0.28 : 0.22)
            rim = down ? mix(copper, brassBright, 0.45) : mix(copper, brassDark, 0.25)
            accent = copper
            ink = parchment
        } else if metal == amber || metal == amberWarm || metal == brassBright {
            base = mix(castIron, amberWarm, down ? 0.24 : 0.17)
            rim = down ? amber : brassBright
            accent = amber
            ink = ivory
        } else {
            base = mix(castIron, brass, down ? 0.20 : 0.13)
            rim = down ? brassBright : brass
            accent = brass
            ink = parchment
        }
        let top = down ? rivetShadow : mix(base, ivory, 0.06)
        let bottom = down ? mix(base, sootCharcoal, 0.35) : mix(base, rivetShadow, 0.44)
        let highlight = mix(rim, ivory, 0.45).opacity(down ? 0.72 : 0.58)
        return MachinedTone(top: top, bottom: bottom, rim: rim, highlight: highlight, ink: ink, accent: accent)
    }

    /// Heavy cast-iron and double-beveled oxidized-brass chamber casing matching the upper DEM clockwork board.
    static func chamberChassis(
        _ out: inout PrimitiveEmitter,
        _ rect: Rect2D,
        cut: Float = 5.0,
        contrast: Bool,
        lowPower: Bool,
        screws: Bool = true,
        sideLugs: Bool = true
    ) {
        guard rect.width >= 16, rect.height >= 16 else { return }
        if !contrast && !lowPower {
            cast(&out, rect, cornerRadius: cut, height: 2.8, 0.72)
        }
        // Optional cast-iron & brass structural clamping ears flanking the main chamber wall.
        if sideLugs && rect.height >= 80 {
            let lugH: Float = 24
            for isRight in [false, true] {
                let lx = isRight ? rect.maxX - 1.5 : rect.x - 1.5
                let ear = Rect2D(x: lx, y: rect.midY - lugH / 2, width: 3.0, height: lugH)
                out.roundedRect(ear.expanded(0.55), fill: rivetShadow, cornerRadius: 1.0)
                out.roundedRect(ear, fill: contrast ? ivory : castIron, cornerRadius: 0.8,
                                border: contrast ? ivory : brassDark, borderWidth: 0.6,
                                gradient: contrast ? nil : lit(castIron, 0.32, 0.48))
                if !contrast {
                    for dy: Float in [-6.5, 6.5] {
                        rivet(&out, at: Point2D(x: ear.midX, y: ear.midY + dy), radius: 0.85, cap: brass)
                    }
                }
            }
        }
        // Heavy dark ink outer contour & beveled cast-iron main flange.
        out.chamferRect(rect.expanded(0.9), cut: cut + 0.7, fill: rivetShadow)
        out.chamferRect(rect, cut: cut, fill: contrast ? rivetShadow : castIron,
                        border: contrast ? ivory : brassDark, borderWidth: contrast ? 1.1 : 0.85,
                        gradient: contrast ? nil : lit(castIron, 0.30, 0.52))
        // Stepped double-beveled oxidized-brass inner molding.
        let brassBevel = rect.expanded(-1.4)
        out.chamferRect(brassBevel, cut: max(1.5, cut - 1.1), fill: contrast ? rivetShadow : sootCharcoal,
                        border: contrast ? ivory : brass, borderWidth: 1.05)
        // Recessed dark cast-iron inner chamber well.
        let innerWell = rect.expanded(-3.0)
        if innerWell.width > 8 && innerWell.height > 8 {
            out.chamferRect(innerWell, cut: max(1.0, cut - 2.2),
                            fill: contrast ? rivetShadow : sootCharcoal,
                            border: contrast ? ivory.opacity(0.45) : brassDark.opacity(0.68),
                            borderWidth: 0.65,
                            gradient: contrast ? nil : hollow(sootCharcoal, 0.14))
        }
        // Upper brushed-brass specular bevel & lower oxidized bronze lip.
        if !contrast {
            out.line(from: Point2D(x: rect.x + cut + 2, y: rect.y + 0.55),
                     to: Point2D(x: rect.maxX - cut - 2, y: rect.y + 0.55),
                     color: brassBright.opacity(0.62), width: 0.75, glow: 0)
            out.line(from: Point2D(x: rect.x + cut + 2, y: rect.maxY - 0.55),
                     to: Point2D(x: rect.maxX - cut - 2, y: rect.maxY - 0.55),
                     color: brassDark.opacity(0.75), width: 0.65, glow: 0)
        }
        // Four blued-steel slotted corner screws anchored cleanly inside the outer cast-iron flange.
        if screws && rect.width >= 40 && rect.height >= 20 {
            let insetX: Float = 4.6
            let insetY: Float = min(4.6, rect.height * 0.20)
            let corners: [(Point2D, Float)] = [
                (Point2D(x: rect.x + insetX, y: rect.y + insetY), 0.48),
                (Point2D(x: rect.maxX - insetX, y: rect.y + insetY), 2.18),
                (Point2D(x: rect.x + insetX, y: rect.maxY - insetY), 1.32),
                (Point2D(x: rect.maxX - insetX, y: rect.maxY - insetY), 2.74)
            ]
            for (pt, angle) in corners {
                if contrast {
                    out.circle(.disk(pt, 1.35), fill: ivory)
                } else {
                    screw(&out, at: pt, slot: angle)
                }
            }
        }
    }

    /// Riveted brass-and-iron knuckle hinge strap coupling the plinth key rail into the unfolded chamber.
    static func hingeStrap(
        _ out: inout PrimitiveEmitter,
        x: Float,
        topY: Float,
        bottomY: Float,
        pivotY: Float,
        width: Float = 6.4,
        contrast: Bool
    ) {
        let strap = Rect2D(x: x - width / 2, y: topY, width: width, height: bottomY - topY)
        out.roundedRect(strap.expanded(0.65), fill: rivetShadow, cornerRadius: 1.2)
        out.roundedRect(strap, fill: contrast ? rivetShadow : castIron, cornerRadius: 0.9,
                        border: contrast ? ivory : brass, borderWidth: 0.75,
                        gradient: contrast ? nil : lit(castIron, 0.34, 0.45))
        if !contrast {
            out.line(from: Point2D(x: x - width * 0.16, y: topY + 0.8),
                     to: Point2D(x: x - width * 0.16, y: bottomY - 0.8),
                     color: brassBright.opacity(0.65), width: 0.75, glow: 0)
        }
        // Horizontal turned-brass hinge knuckle barrel at the folding axis.
        let barrel = Rect2D(x: x - width / 2 - 1.4, y: pivotY - 1.65, width: width + 2.8, height: 3.3)
        out.roundedRect(barrel.expanded(0.55), fill: rivetShadow, cornerRadius: 1.4)
        out.roundedRect(barrel, fill: contrast ? ivory : brass, cornerRadius: 1.1,
                        gradient: contrast ? nil : LinearGradient(startColor: mix(brassBright, ivory, 0.45),
                                                                  endColor: brassDark, angleRadians: .pi / 2))
        if !contrast {
            out.line(from: Point2D(x: barrel.x + 1.4, y: barrel.y + 0.85),
                     to: Point2D(x: barrel.maxX - 1.4, y: barrel.y + 0.85),
                     color: ivory.opacity(0.68), width: 0.55, glow: 0)
            // Micro mounting rivet on the lower strap flange.
            if bottomY - pivotY >= 3.6 {
                rivet(&out, at: Point2D(x: x, y: bottomY - 2.0), radius: 0.9, cap: brassBright)
            }
        }
    }

    /// Heavy cast-iron and oxidized-brass lower instrument deck for inspector / alert status plates.
    static func machinedDeck(
        _ out: inout PrimitiveEmitter,
        _ rect: Rect2D,
        contrast: Bool,
        lowPower: Bool,
        rivets: Bool = true
    ) {
        if !contrast && !lowPower {
            cast(&out, rect, cornerRadius: 2.6, height: 1.8, 0.65)
        }
        out.chamferRect(rect.expanded(0.7), cut: 3.2, fill: rivetShadow)
        out.chamferRect(rect, cut: 2.6, fill: contrast ? rivetShadow : castIron,
                        border: contrast ? ivory : brass, borderWidth: 0.95,
                        gradient: contrast ? nil : lit(castIron, 0.24, 0.52))
        let inner = rect.expanded(-1.4)
        let deckFace = mix(castIron, sootCharcoal, 0.52)
        out.chamferRect(inner, cut: 1.8, fill: contrast ? rivetShadow : deckFace,
                        border: contrast ? ivory.opacity(0.5) : brassDark.opacity(0.75), borderWidth: 0.6,
                        gradient: contrast ? nil : hollow(deckFace, 0.18))
        if !contrast {
            out.line(from: Point2D(x: rect.x + 3.2, y: rect.y + 0.45),
                     to: Point2D(x: rect.maxX - 3.2, y: rect.y + 0.45),
                     color: brassBright.opacity(0.55), width: 0.6, glow: 0)
        }
        if rivets && rect.width >= 36 && rect.height >= 18 {
            let rx: Float = 3.2, ry: Float = 3.2
            for sx: Float in [rect.x + rx, rect.maxX - rx] {
                for sy: Float in [rect.y + ry, rect.maxY - ry] {
                    if contrast {
                        out.circle(.disk(Point2D(x: sx, y: sy), 0.9), fill: ivory)
                    } else {
                        rivet(&out, at: Point2D(x: sx, y: sy), radius: 0.95, cap: brass)
                    }
                }
            }
        }
    }

    /// Recessed slotted brass gauge track with ruler ticks and a sliding machined pip (echoing NET/CPU tracks above).
    static func slottedGauge(
        _ out: inout PrimitiveEmitter,
        _ track: Rect2D,
        fraction: Float,
        fill: ColorRGBA,
        contrast: Bool,
        ticks: Int = 5
    ) {
        let clamped = min(1, max(0, fraction))
        out.roundedRect(track.expanded(0.85), fill: rivetShadow, cornerRadius: 1.5)
        out.roundedRect(track.expanded(0.45), fill: contrast ? ivory : brassDark, cornerRadius: 1.2)
        out.roundedRect(track, fill: rivetShadow, cornerRadius: 0.9)
        // Recessed dark channel with warm bronze center guide rail so the full scale reads cleanly like NET's ruler.
        if !contrast {
            out.line(from: Point2D(x: track.x + 1.0, y: track.midY),
                     to: Point2D(x: track.maxX - 1.0, y: track.midY),
                     color: castIron, width: 1.0, glow: 0)
            out.line(from: Point2D(x: track.x + 0.6, y: track.y + 0.45),
                     to: Point2D(x: track.maxX - 0.6, y: track.y + 0.45),
                     color: ColorRGBA.black.opacity(0.65), width: 0.6, glow: 0)
        }
        // Crisp engraved brass/parchment calibration ticks along the upper edge of the channel.
        if ticks >= 2 && track.width >= 10 {
            for i in 0..<ticks {
                let tx = track.x + 1.2 + (track.width - 2.4) * Float(i) / Float(ticks - 1)
                let isMajor = i == 0 || i == ticks - 1 || i == ticks / 2
                out.line(from: Point2D(x: tx, y: track.y - 0.3),
                         to: Point2D(x: tx, y: track.y + (isMajor ? 1.8 : 1.1)),
                         color: contrast ? ivory.opacity(0.85) : (isMajor ? parchment.opacity(0.75) : brass.opacity(0.65)),
                         width: isMajor ? 0.55 : 0.45, glow: 0)
            }
        }
        if clamped > 0 {
            let fillW = max(1.6, (track.width - 1.0) * clamped)
            let bar = Rect2D(x: track.x + 0.5, y: track.y + 0.7, width: fillW, height: max(1.2, track.height - 1.4))
            out.roundedRect(bar, fill: contrast ? ivory : fill, cornerRadius: 0.6,
                            gradient: contrast ? nil : LinearGradient(startColor: mix(fill, ivory, 0.35),
                                                                      endColor: mix(fill, rivetShadow, 0.4), angleRadians: .pi / 2))
            // Physical sliding brass/metal indicator rider pip matching HistoryPost.drawRider.
            let pipX = min(track.maxX - 1.7, max(track.x + 1.7, track.x + 0.5 + fillW))
            let pip = Rect2D(x: pipX - 1.45, y: track.y - 1.0, width: 2.9, height: track.height + 2.0)
            out.roundedRect(pip.expanded(0.45), fill: rivetShadow, cornerRadius: 0.9)
            out.roundedRect(pip, fill: contrast ? ivory : mix(fill, amber, 0.45), cornerRadius: 0.65)
            out.line(from: Point2D(x: pipX, y: pip.y + 0.8), to: Point2D(x: pipX, y: pip.maxY - 0.8),
                     color: rivetShadow, width: 0.6, glow: 0)
        }
    }
}
