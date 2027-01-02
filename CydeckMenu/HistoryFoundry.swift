import CydeckCore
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

    /// Bar for a layer that is squeezed to `scale` along one axis (`HistoryPart.widen` or `stretch`). Swiftal smooths an
    /// edge by one pixel of the squeezed axis on both axes, so a thin bar would run out along the other axis. There a short
    /// bar reaches past `rect`, and its clip, which smooths nothing, cuts it. The gradient of a stretched bar goes on at
    /// the same slope, and it is the one that a bar of the final height has. A bar of half the length keeps its smooth edges.
    static func squeezedBar(_ out: inout PrimitiveEmitter, _ rect: Rect2D, to scale: Float, widens: Bool, fill: ColorRGBA, gradient: LinearGradient? = nil) {
        var reach: Float = scale < 0.5 ? 60 : 0, slope = gradient
        let margin: Float = scale < 0.5 ? 0 : 0.5
        if let g = gradient {
            let angle = atan2(scale * sin(g.angleRadians), cos(g.angleRadians)), middle = mix(g.startColor, g.endColor, 0.5)
            let extent = cos(angle) * rect.width + sin(angle) * rect.height
            // Swiftal cuts an end color to `0...1`, so the bar reaches only as far as that color can go on.
            func room(_ m: Float, _ end: Float) -> Float { m == end ? .infinity : ((end > m ? 1 : 0) - m) / (end - m) }
            let k = min(1 + 2 * reach * cos(angle) / extent, room(middle.r, g.endColor.r), room(middle.g, g.endColor.g), room(middle.b, g.endColor.b))
            reach = (k - 1) * extent / (2 * cos(angle))
            slope = LinearGradient(startColor: mix(middle, g.startColor, k), endColor: mix(middle, g.endColor, k), angleRadians: angle)
        }
        let long = widens ? Rect2D(x: rect.x, y: rect.y - reach, width: rect.width, height: rect.height + 2 * reach)
            : Rect2D(x: rect.x - reach, y: rect.y, width: rect.width + 2 * reach, height: rect.height)
        let clip = widens ? Rect2D(x: rect.x - 1000, y: rect.y - margin, width: rect.width + 2000, height: rect.height + 2 * margin)
            : Rect2D(x: rect.x - margin, y: rect.y - 1000, width: rect.width + 2 * margin, height: rect.height + 2000)
        out.translated(by: Point2D(x: 0, y: 0), clip: clip) { $0.roundedRect(long, fill: fill, cornerRadius: margin, gradient: slope) }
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
        for (grow, alpha) in [(h * 0.8, Float(0.28)), (0, 0.42)] { out.polyline(moved, color: ColorRGBA.black.opacity(alpha), width: width + grow, glow: 0) }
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
    static func nameplate(_ out: inout PrimitiveEmitter, _ text: String, _ box: Rect2D, alignment: TextAlignment, metal: ColorRGBA, contrast: Bool,
                          shadows: Bool = true) {
        let font = displayFont(8).scaled(toFit: text, width: box.width - 1.2, minimumScaleFactor: 0.75)
        let width = min(box.width, font.width(of: text) + 4)
        let plate = Rect2D(x: alignment == .center ? box.midX - width / 2 : box.x, y: box.y, width: width, height: box.height)
        if contrast {
            out.chamferRect(plate, cut: 1.4, fill: rivetShadow, border: ivory, borderWidth: 0.6)
            return out.emit(TextRun(text: text, frame: plate, font: font, color: ivory, alignment: .center, lineLimit: 1))
        }
        if shadows { cast(&out, plate, cornerRadius: 1.4, height: 1.6) }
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
        if shadows {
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
        for (color, w) in [(rivetShadow, width + 1.8), (brass, width + 0.7), (castIron, width - 0.6)] { out.polyline(points, color: color, width: w, glow: 0) }
        // The lamp catches the upper bevel.
        out.polyline(points.map { Point2D(x: $0.x - width * 0.12, y: $0.y - width * 0.24) }, color: mix(castIron, brass, 0.55), width: width * 0.22, glow: 0)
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
    /// Every tone maintains >= 5.9:1 WCAG contrast against its paired ink without flat pastel fills.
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

    // MARK: - Shared 240 pt Unified Bay Foundry Primitives

    /// Beveled cast-iron cartridge chassis plate shared across all 7 B2 process bays and PROC / AGENT / ALERT bays.
    static func bayChassisPlate(_ out: inout PrimitiveEmitter, _ rect: Rect2D, rim: ColorRGBA, contrast: Bool) {
        let base = contrast ? rivetShadow : castIron
        out.chamferRect(rect.expanded(0.6), cut: 2.2, fill: rivetShadow)
        out.chamferRect(rect, cut: 1.9, fill: base,
                        border: contrast ? ivory : brassDark, borderWidth: 0.75,
                        gradient: contrast ? nil : lit(base, 0.28, 0.50))
        let inner = rect.expanded(-1.1)
        out.chamferRect(inner, cut: 1.3, fill: contrast ? rivetShadow : sootCharcoal, border: rim, borderWidth: 0.8)
        if !contrast {
            out.line(from: Point2D(x: rect.x + 2.2, y: rect.y + 0.45), to: Point2D(x: rect.maxX - 2.2, y: rect.y + 0.45),
                     color: brassBright.opacity(0.55), width: 0.55, glow: 0)
        }
    }

    /// Twin turned-brass hinge knuckle barrels joining the `88 | 100 | 52 pt` rigid cartridge leaves.
    static func bayHingeKnuckles(_ out: inout PrimitiveEmitter, x: Float, y: Float, height: Float, contrast: Bool) {
        let half = height * 0.34
        for ky in [y - half, y + half] {
            let barrel = Rect2D(x: x - 2.0, y: ky - 2.4, width: 4.0, height: 4.8)
            out.roundedRect(barrel.expanded(0.45), fill: rivetShadow, cornerRadius: 1.1)
            out.roundedRect(barrel, fill: contrast ? ivory : brass, cornerRadius: 0.9,
                            gradient: contrast ? nil : lit(brass, 0.4, 0.4))
            out.line(from: Point2D(x: x - 1.2, y: ky), to: Point2D(x: x + 1.2, y: ky),
                     color: rivetShadow, width: 0.65, glow: 0)
        }
    }

    /// Flush copper-patina spring-release `수납` (`STOW`) latch shared by every `240 pt` bay header right wing.
    static func bayStowLatch(_ out: inout PrimitiveEmitter, rect: Rect2D, focused: Bool, contrast: Bool) {
        bayChassisPlate(&out, rect, rim: focused ? verdigrisBright : (contrast ? ivory : brass), contrast: contrast)
        let button = rect.expanded(-3.8)
        let tone = machinedTone(for: copper, down: false, enabled: true)
        out.chamferRect(button.expanded(0.45), cut: 2.2, fill: rivetShadow)
        if contrast {
            out.chamferRect(button, cut: 1.8, fill: rivetShadow,
                            border: focused ? verdigrisBright : ivory, borderWidth: focused ? 1.5 : 0.9)
            if focused {
                out.chamferRect(button.expanded(-1.2), cut: 1.2, fill: .clear, border: amber, borderWidth: 0.8)
            }
        } else {
            out.chamferRect(button, cut: 1.8, fill: tone.bottom,
                            border: focused ? verdigrisBright : tone.rim, borderWidth: focused ? 1.3 : 0.85,
                            gradient: LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: lightAngle))
            out.line(from: Point2D(x: button.x + 2, y: button.y + 0.45), to: Point2D(x: button.maxX - 2, y: button.y + 0.45),
                     color: tone.highlight, width: 0.55, glow: 0)
        }
        let label = L10n.text("bay.stow")
        // Adaptive font down to 5.4 pt so longer locales (`RECOLHER`, `VERSTAUEN`) fit cleanly without ellipsis.
        let pinClearX: Float = button.x + 6.8
        let fullRoom = max(8, button.width - 4.0)
        let pinnedRoom = max(8, button.maxX - pinClearX - 2.0)
        var font = labelFont(7.4, weight: .bold).scaled(toFit: label, width: pinnedRoom, minimumScaleFactor: 5.4 / 7.4)
        let showPin = !contrast && font.width(of: label) <= pinnedRoom
        if showPin {
            rivet(&out, at: Point2D(x: button.x + 3.8, y: button.midY), radius: 1.05, cap: brassBright)
        } else {
            font = font.scaled(toFit: label, width: fullRoom, minimumScaleFactor: 5.2 / font.size)
        }
        let textBox = showPin
            ? Rect2D(x: pinClearX, y: button.y, width: pinnedRoom, height: button.height)
            : Rect2D(x: button.x + 2.0, y: button.y, width: fullRoom, height: button.height)
        out.emit(TextRun(text: label, frame: textBox, font: font,
                         color: contrast ? (focused ? verdigrisBright : ivory) : tone.ink, alignment: .center, lineLimit: 1))
    }

    /// A number wheel has no point. `6.4%` becomes `64%`, and `tenths` is the place of the digit that gets a light face.
    /// A version such as `1.27.0` keeps its points.
    static func wheels(_ text: String) -> (text: String, tenths: Int?) {
        let letters = Array(text), points = letters.indices.filter { letters[$0] == "." }
        guard points.count == 1, let point = points.first, point > 0, point + 1 < letters.count, letters[point - 1].isNumber, letters[point + 1].isNumber,
              point + 2 == letters.count || !letters[point + 2].isNumber else { return (text, nil) }
        return (String(letters[..<point] + letters[(point + 1)...]), point)
    }

    /// The letters of a number window in its middle, with the tenths digit on its light face.
    static func wheelText(_ out: inout PrimitiveEmitter, _ text: String, tenths: Int?, in win: Rect2D, font: FontSpec, ink: ColorRGBA, contrast: Bool) {
        let letters = Array(text)
        guard let tenths, tenths >= 0, tenths < letters.count else {
            out.emit(TextRun(text: text, frame: Rect2D(x: win.x + 1.5, y: win.y, width: win.width - 3.0, height: win.height),
                             font: font, color: ink, alignment: .center, lineLimit: 1))
            return
        }
        let prefix = String(letters[..<tenths])
        let digit = String(letters[tenths])
        let suffix = String(letters[(tenths + 1)...])
        let pad: Float = 0.85
        let prefixW: Float = prefix.isEmpty ? 0 : font.width(of: prefix)
        let digitW: Float = font.width(of: digit)
        let suffixW: Float = suffix.isEmpty ? 0 : font.width(of: suffix)
        let wheelW = digitW + pad * 2
        let totalW = prefixW + wheelW + suffixW
        let startX = win.midX - totalW / 2
        let wheelH = min(win.height - 1.6, max(font.size * 1.5, win.height - 4.0))
        let wheel = Rect2D(x: startX + prefixW, y: win.midY - wheelH / 2, width: wheelW, height: wheelH)
        if !prefix.isEmpty {
            out.emit(TextRun(text: prefix, frame: Rect2D(x: startX, y: win.y, width: prefixW + 0.6, height: win.height),
                             font: font, color: ink, alignment: .leading, lineLimit: 1))
        }
        tenthsFace(&out, wheel, contrast: contrast)
        out.emit(TextRun(text: digit, frame: Rect2D(x: wheel.x, y: win.y, width: wheel.width, height: win.height),
                         font: font, color: tenthsInk, alignment: .center, lineLimit: 1))
        if !suffix.isEmpty {
            out.emit(TextRun(text: suffix, frame: Rect2D(x: wheel.maxX, y: win.y, width: suffixW + 0.8, height: win.height),
                             font: font, color: ink, alignment: .leading, lineLimit: 1))
        }
    }

    /// Recessed mechanical odometer drum window matching upper DEM board registers & B2 bay rows.
    static func bayOdometerWindow(
        _ out: inout PrimitiveEmitter,
        rect: Rect2D,
        text: String,
        ink: ColorRGBA = ivory,
        contrast: Bool,
        highlightBorder: ColorRGBA? = nil,
        focused: Bool = false
    ) {
        let win = Rect2D(x: rect.x + 3.8, y: rect.y + 6.5, width: rect.width - 7.6, height: rect.height - 13.0)
        out.roundedRect(win.expanded(1.1), fill: rivetShadow, cornerRadius: 2.0)
        let bezel: ColorRGBA = focused ? verdigrisBright : (contrast ? ivory : (highlightBorder ?? brass))
        out.roundedRect(win.expanded(0.6), fill: bezel, cornerRadius: 1.6,
                        gradient: (contrast || focused) ? nil : lit(bezel, 0.3, 0.45))
        out.roundedRect(win, fill: rivetShadow, cornerRadius: 1.0)
        if !contrast {
            out.roundedRect(Rect2D(x: win.x + 0.4, y: win.y + 0.25, width: win.width - 0.8, height: 2.0),
                            fill: ColorRGBA.black.opacity(0.68), cornerRadius: 0.5)
            out.roundedRect(Rect2D(x: win.x + 0.4, y: win.maxY - 2.1, width: win.width - 0.8, height: 1.9),
                            fill: ColorRGBA.black.opacity(0.58), cornerRadius: 0.5)
            for rx: Float in [rect.x + 6.5, rect.maxX - 6.5] {
                rivet(&out, at: Point2D(x: rx, y: rect.y + 3.4), radius: 0.7, cap: brassDark)
                rivet(&out, at: Point2D(x: rx, y: rect.maxY - 3.4), radius: 0.7, cap: brassDark)
            }
        }
        let (text, tenths) = wheels(text)
        let room = win.width - (tenths == nil ? 3.5 : 5.2)
        let font = instrumentFont(7.0, weight: .bold).scaled(toFit: text, width: room, minimumScaleFactor: 0.75)
        let letters = Array(text)
        let extraW: Float = tenths == nil ? 0 : 1.7
        let left = win.midX - (font.width(of: text) + extraW) / 2
        for (idx, ch) in letters.enumerated().dropFirst() where ch.isNumber && idx != tenths {
            let dx = left + font.width(of: String(letters[..<idx]))
            out.line(from: Point2D(x: dx, y: win.y + 1.2), to: Point2D(x: dx, y: win.maxY - 1.2),
                     color: brassDark.opacity(0.45), width: 0.45, glow: 0)
        }
        wheelText(&out, text, tenths: tenths, in: win, font: font, ink: contrast ? ivory : ink, contrast: contrast)
        if focused && contrast {
            out.roundedRect(win.expanded(1.4), fill: .clear, cornerRadius: 2.0, border: amber, borderWidth: 0.9)
        }
    }

    /// Turned brass rank or warning medallion on the far left of an `88 pt` cartridge row.
    static func bayRankMedallion(_ out: inout PrimitiveEmitter, center: Point2D, text: String, accent: ColorRGBA, contrast: Bool) {
        out.circle(.disk(center, 6.2), fill: rivetShadow)
        out.circle(.disk(center, 5.4), fill: contrast ? sootCharcoal : castIron,
                   gradient: contrast ? nil : lit(castIron, 0.25, 0.5))
        out.circle(.disk(center, 5.4), fill: contrast ? ivory : accent, ringWidth: 0.95)
        out.emit(TextRun(text: text, frame: Rect2D(x: center.x - 5, y: center.y - 4.5, width: 10, height: 9),
                         font: instrumentFont(6.5, weight: .bold), color: ivory, alignment: .center, lineLimit: 1))
    }

    /// Compact 3-detent `CPU · MEM · DISK` brass gear-shift gate seated in the `88 × 30 pt` left bay header wing.
    /// Models a physical slotted cast-iron selector gate with horizontal brass guide bar and 3 beveled shift plungers.
    static func bayMetricShiftGate(
        _ out: inout PrimitiveEmitter,
        rect: Rect2D,
        active: OriginMetric,
        focusedMetric: OriginMetric?,
        contrast: Bool
    ) {
        bayChassisPlate(&out, rect, rim: contrast ? ivory : brass, contrast: contrast)
        let gate = Rect2D(x: rect.x + 3.0, y: rect.y + 3.2, width: rect.width - 6.0, height: rect.height - 6.4)
        out.chamferRect(gate, cut: 1.6, fill: rivetShadow, border: contrast ? ivory : brassDark, borderWidth: 0.7)
        // Recessed horizontal brass selector rail running behind all 3 key plungers
        if !contrast {
            rod(&out, Point2D(x: gate.x + 2.0, y: gate.maxY - 2.4), Point2D(x: gate.maxX - 2.0, y: gate.maxY - 2.4),
                gauge: 1.8, shadows: false)
        }
        let metrics = OriginMetric.allCases
        let gap: Float = 1.6
        let keyW = (gate.width - 3.6 - gap * Float(metrics.count - 1)) / Float(metrics.count)
        for (i, metric) in metrics.enumerated() {
            let kx = gate.x + 1.8 + Float(i) * (keyW + gap)
            let isOn = metric == active
            // Depressed active plunger sits 1.0 pt deeper into its key-well; resting plungers stand proud.
            let kr = Rect2D(x: kx, y: gate.y + (isOn ? 2.4 : 1.5), width: keyW, height: gate.height - 5.2)
            let isFocused = metric == focusedMetric
            bayMachinedLever(&out, title: metric.tag, rect: kr,
                             metal: isOn ? verdigrisBright : brass,
                             down: isOn, enabled: true, focused: isFocused, contrast: contrast, fontSize: 6.0)
            // Mechanical detent pawl notch seated directly beneath the engaged plunger on the brass rail
            if isOn {
                let pawl = Rect2D(x: kr.midX - 3.5, y: gate.maxY - 3.0, width: 7.0, height: 2.0)
                out.roundedRect(pawl, fill: contrast ? ivory : verdigrisBright, cornerRadius: 0.5)
            }
        }
    }

    /// Single machined mechanical telegraph/typewriter push-key plunger inside a `240 pt` cartridge slot.
    /// Includes recessed key-well rim, lower cast-iron bevel flange thickness, top specular crown, and twin micro-rivets.
    static func bayMachinedLever(
        _ out: inout PrimitiveEmitter,
        title: String,
        rect: Rect2D,
        metal: ColorRGBA,
        down: Bool = false,
        enabled: Bool = true,
        focused: Bool = false,
        contrast: Bool,
        fontSize: Float = 7.0
    ) {
        let tone = machinedTone(for: metal, down: down, enabled: enabled)
        // Recessed machined key-well socket
        out.chamferRect(rect.expanded(0.65), cut: 1.9, fill: rivetShadow)
        if contrast {
            out.chamferRect(rect, cut: 1.5, fill: down ? ivory : rivetShadow,
                            border: focused ? verdigrisBright : ivory, borderWidth: focused ? 1.5 : 0.85)
            if focused {
                out.chamferRect(rect.expanded(-1.1), cut: 1.0, fill: .clear, border: amber, borderWidth: 0.8)
            }
        } else {
            // Lower beveled side-flange skirt giving resting plungers physical height above the deck
            if !down {
                let skirt = Rect2D(x: rect.x, y: rect.y + 1.2, width: rect.width, height: rect.height)
                out.chamferRect(skirt, cut: 1.6, fill: mix(tone.bottom, rivetShadow, 0.55),
                                border: rivetShadow, borderWidth: 0.55)
            }
            let face = down ? Rect2D(x: rect.x, y: rect.y + 0.5, width: rect.width, height: rect.height - 0.5)
                            : Rect2D(x: rect.x, y: rect.y, width: rect.width, height: rect.height - 0.8)
            out.chamferRect(face, cut: 1.5, fill: tone.bottom,
                            border: focused ? verdigrisBright : tone.rim, borderWidth: focused ? 1.3 : (down ? 1.0 : 0.8),
                            gradient: LinearGradient(startColor: tone.top, endColor: tone.bottom, angleRadians: lightAngle))
            // Inner chamfered crown bezel + top specular highlight edge
            let crown = face.expanded(-1.2)
            if crown.width > 6 && crown.height > 4 {
                out.chamferRect(crown, cut: 1.0, fill: .clear,
                                border: down ? rivetShadow.opacity(0.45) : tone.highlight.opacity(0.42),
                                borderWidth: 0.45)
            }
            if down {
                out.line(from: Point2D(x: face.x + 1.8, y: face.maxY - 0.5), to: Point2D(x: face.maxX - 1.8, y: face.maxY - 0.5),
                         color: tone.accent, width: 0.8, glow: 0)
            } else {
                out.line(from: Point2D(x: face.x + 1.8, y: face.y + 0.5), to: Point2D(x: face.maxX - 1.8, y: face.y + 0.5),
                         color: tone.highlight, width: 0.6, glow: 0)
            }
        }
        // Measure text first; draw decorative side micro-rivets ONLY when >= 2.5 pt clearance beyond rivet outline (3.55 pt) holds.
        let rivetReserve: Float = 2 * (3.55 + 2.5) // 12.1 pt total reserved for both side rivets + clearance
        let baseRoom = max(4, rect.width - 3.6)
        let font = labelFont(fontSize, weight: .bold).scaled(toFit: title, width: baseRoom, minimumScaleFactor: 5 / fontSize)
        let advance = font.width(of: title)
        let showRivets = !contrast && rect.width >= 40 && rect.height >= 16 && advance <= rect.width - rivetReserve
        if showRivets {
            let midY = down ? (rect.y + 0.5 + (rect.height - 0.5) * 0.5) : (rect.y + (rect.height - 0.8) * 0.5)
            rivet(&out, at: Point2D(x: rect.x + 2.4, y: midY), radius: 0.65, cap: tone.rim)
            rivet(&out, at: Point2D(x: rect.maxX - 2.4, y: midY), radius: 0.65, cap: tone.rim)
        }
        let room = showRivets ? max(4, rect.width - rivetReserve) : baseRoom
        let ink = contrast ? (down ? rivetShadow : ivory) : tone.ink
        out.emit(TextRun(text: title, frame: Rect2D(x: rect.x + (rect.width - room) * 0.5, y: rect.y, width: room, height: rect.height),
                         font: font, color: ink, alignment: .center, lineLimit: 1))
    }

    /// Physical ribbed cast-iron blanking plate with resting guide rails & bolted brass arrestors for empty cartridge slots.
    static func bayBlankingSlot(_ out: inout PrimitiveEmitter, chamber: Rect2D, contrast: Bool) {
        if !contrast {
            // Diagonal machined iron foundry ribbing inside resting slot
            var rx = chamber.x + 6.0
            while rx < chamber.maxX - 4.0 {
                out.line(from: Point2D(x: rx, y: chamber.y + 2.2), to: Point2D(x: rx - 4.5, y: chamber.maxY - 2.2),
                         color: castIron.opacity(0.45), width: 0.7, glow: 0)
                rx += 7.0
            }
        }
        // Twin horizontal machined steel resting rails
        let railTop = chamber.midY - 3.6
        let railBot = chamber.midY + 3.6
        for ry in [railTop, railBot] {
            out.line(from: Point2D(x: chamber.x + 5.0, y: ry), to: Point2D(x: chamber.maxX - 5.0, y: ry),
                     color: contrast ? ivory.opacity(0.45) : brassDark.opacity(0.75), width: 0.9, glow: 0)
        }
        // Left & right bolted cast-iron end-stops + central brass arrestor stud
        for sx in [chamber.x + 5.5, chamber.maxX - 5.5] {
            let stop = Rect2D(x: sx - 1.8, y: chamber.midY - 5.0, width: 3.6, height: 10.0)
            out.roundedRect(stop, fill: contrast ? sootCharcoal : castIron, cornerRadius: 0.7,
                            border: contrast ? ivory.opacity(0.6) : brassDark, borderWidth: 0.55)
        }
        out.circle(.disk(Point2D(x: chamber.midX, y: chamber.midY), 2.4), fill: rivetShadow)
        out.circle(.disk(Point2D(x: chamber.midX, y: chamber.midY), 1.6), fill: contrast ? ivory.opacity(0.55) : brassDark)
    }

    /// Coiled helical steel/brass compression spring between `x0` and `x1` centered at `y`.
    static func bayHelicalSpring(
        _ out: inout PrimitiveEmitter,
        from x0: Float,
        to x1: Float,
        y: Float,
        radius: Float,
        coils: Int,
        color: ColorRGBA,
        contrast: Bool
    ) {
        let span = x1 - x0
        guard span > 2.0, coils > 0 else { return }
        let pitch = span / Float(coils)
        let wire = contrast ? ivory : color
        let shade = mix(wire, rivetShadow, 0.45)
        // Back diagonal turns
        for i in 0..<coils {
            let ax = x0 + Float(i) * pitch
            out.line(from: Point2D(x: ax, y: y - radius), to: Point2D(x: ax + pitch * 0.5, y: y + radius),
                     color: contrast ? ivory.opacity(0.55) : shade, width: 0.9, glow: 0)
        }
        // Front sunlit turns
        for i in 0..<coils {
            let ax = x0 + Float(i) * pitch + pitch * 0.5
            out.line(from: Point2D(x: ax, y: y + radius), to: Point2D(x: ax + pitch * 0.5, y: y - radius),
                     color: rivetShadow, width: 1.6, glow: 0)
            out.line(from: Point2D(x: ax, y: y + radius), to: Point2D(x: ax + pitch * 0.5, y: y - radius),
                     color: wire, width: 0.95, glow: 0)
        }
    }

    /// Articulated cylindrical brass drive linkage replacing flat 2D schematic lines.
    /// Draws machined cylindrical shafts, bolted cast-iron flange collars at ends, and riveted brass clevis elbows at bends.
    static func bayArticulatedLinkage(
        _ out: inout PrimitiveEmitter,
        points: [Point2D],
        accent: ColorRGBA,
        contrast: Bool,
        lowPower: Bool
    ) {
        guard points.count >= 2 else { return }
        let tube: ColorRGBA = contrast ? ivory : mix(brass, accent, 0.35)
        let hi: ColorRGBA = contrast ? ivory : mix(brassBright, ivory, 0.35)
        // Draw each cylindrical shaft segment with dark outline, core metal body, and specular highlight strip
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = hypot(dx, dy)
            guard len > 0.5 else { continue }
            let nx = -dy / len, ny = dx / len
            if !contrast && !lowPower {
                out.line(from: Point2D(x: a.x + 0.8, y: a.y + 1.2), to: Point2D(x: b.x + 0.8, y: b.y + 1.2),
                         color: rivetShadow.opacity(0.65), width: 4.8, glow: 0)
            }
            out.line(from: a, to: b, color: rivetShadow, width: 4.6, glow: 0)
            out.line(from: a, to: b, color: contrast ? sootCharcoal : castIron, width: 3.4, glow: 0)
            out.line(from: a, to: b, color: tube, width: 2.3, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: a.x + nx * 0.55, y: a.y + ny * 0.55),
                         to: Point2D(x: b.x + nx * 0.55, y: b.y + ny * 0.55),
                         color: hi.opacity(0.85), width: 0.75, glow: 0)
                // Machined brass coupling sleeves along long straight runs
                if len >= 26 {
                    let mid = Point2D(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                    let sleeve = Rect2D(x: mid.x - 2.6, y: mid.y - 2.6, width: 5.2, height: 5.2)
                    out.chamferRect(sleeve.expanded(0.4), cut: 0.9, fill: rivetShadow)
                    out.chamferRect(sleeve, cut: 0.8, fill: brass, border: brassBright, borderWidth: 0.5)
                }
            }
        }
        // Bolted flange collars at start and end docking points
        for end in [points.first!, points.last!] {
            let flange = Rect2D(x: end.x - 3.2, y: end.y - 3.2, width: 6.4, height: 6.4)
            out.chamferRect(flange.expanded(0.45), cut: 1.2, fill: rivetShadow)
            out.chamferRect(flange, cut: 1.0, fill: contrast ? sootCharcoal : castIron,
                            border: contrast ? ivory : accent, borderWidth: 0.75)
            out.circle(.disk(end, 1.3), fill: contrast ? ivory : brassBright)
        }
        // Riveted circular brass clevis elbow bearings at intermediate bends
        for joint in points.dropFirst().dropLast() {
            out.circle(.disk(joint, 4.1), fill: rivetShadow)
            out.circle(.disk(joint, 3.3), fill: contrast ? sootCharcoal : castIron,
                       gradient: contrast ? nil : lit(castIron, 0.25, 0.5))
            out.circle(.disk(joint, 3.3), fill: contrast ? ivory : accent, ringWidth: 0.9)
            out.circle(.disk(joint, 1.4), fill: contrast ? ivory : brassBright)
        }
    }

    /// Miniature gear wheel shared by pods and bay headers. Turns via GPU `rotor` (0 layout) when active,
    /// or shows a physical brass locking pawl when `pawlLocked` and stationary.
    static func bayMiniGear(_ out: inout PrimitiveEmitter, center: Point2D, radius: Float, teeth: Int,
                            color: ColorRGBA, contrast: Bool, rotor: GPURotor = GPURotor(), pawlLocked: Bool = false) {
        let rim = contrast ? ivory : color
        func drawTeethAndSpokes(_ out: inout PrimitiveEmitter) {
            for i in 0..<teeth {
                let angle = Float(i) * 2 * .pi / Float(max(1, teeth))
                out.line(from: .polar(center, radius * 0.74, angle), to: .polar(center, radius * 1.12, angle),
                         color: rivetShadow, width: 2.0, glow: 0)
                out.line(from: .polar(center, radius * 0.74, angle), to: .polar(center, radius * 1.12, angle),
                         color: rim, width: 1.05, glow: 0)
            }
            for i in 0..<4 {
                let a = Float(i) * .pi / 2 + 0.35
                out.line(from: .polar(center, radius * 0.24, a), to: .polar(center, radius * 0.56, a),
                         color: rim, width: 0.85, glow: 0)
            }
        }
        out.circle(.disk(center, radius * 0.82), fill: rivetShadow)
        if rotor.isSpinning {
            out.rotating(about: center, rotor: rotor, drawTeethAndSpokes)
        } else {
            drawTeethAndSpokes(&out)
        }
        out.circle(.disk(center, radius * 0.68), fill: rim, ringWidth: max(1.1, radius * 0.24))
        out.circle(.disk(center, max(1.2, radius * 0.22)), fill: rivetShadow)
        if pawlLocked && !rotor.isSpinning {
            // Visible brass arrestor pawl engaged in the top-right tooth notch when stationary.
            let pivot = Point2D(x: center.x + radius * 1.05, y: center.y - radius * 0.95)
            let tip = Point2D(x: center.x + radius * 0.65, y: center.y - radius * 0.65)
            out.line(from: pivot, to: tip, color: rivetShadow, width: 2.0, glow: 0)
            out.line(from: pivot, to: tip, color: contrast ? ivory : brassBright, width: 1.0, glow: 0)
            out.circle(.disk(pivot, 1.0), fill: contrast ? ivory : copper)
        }
    }
}
