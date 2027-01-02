import Foundation
import Swiftal

/// Pure horological & automata character/number display mechanisms shared across DEM process-ranking panels.
/// Enforces zero floating/digital text: every variable character sits on its own physical split-flap leaf on a steel
/// axle (`splitFlapBank`), every variable reading sits on individual cylindrical drum wheels (`drumCounter`), and
/// every serial/PID sits stamped inside a riveted brass serial plate (`stampedSerialPlate`).
extension HistoryFoundry {
    /// Mechanical Split-Flap Character Bank (Solari / horological departure-board letter drums).
    /// Renders `cells` discrete hinged flap apertures mounted on a shared horizontal axle with left/right turned brass
    /// end-bearings, vertical brass cell dividers, upper/lower lit flap halves, center split-hinge seam & brass pins,
    /// recessed drum shadows, and exactly one stamped glyph per physical flap cell.
    static func splitFlapBank(
        _ out: inout PrimitiveEmitter,
        text: String?,
        in box: Rect2D,
        cells: Int,
        ink: ColorRGBA = ivory,
        rim: ColorRGBA = brass,
        contrast: Bool,
        axleCaps: Bool = true
    ) {
        let count = max(1, cells)
        guard box.width >= 10, box.height >= 7 else { return }

        let capW: Float = axleCaps && box.width >= 26 ? 2.0 : 0
        let housing = Rect2D(x: box.x + capW, y: box.y, width: max(6, box.width - 2 * capW), height: box.height)

        // Left & right turned brass axle-bearing end caps anchoring the horizontal split-flap spindle.
        if capW > 0 {
            let capH = min(housing.height - 2.0, max(4.2, housing.height * 0.56))
            let capY = housing.midY - capH * 0.5
            for cx in [box.x, housing.maxX] {
                let cap = Rect2D(x: cx, y: capY, width: capW, height: capH)
                if contrast {
                    out.roundedRect(cap, fill: ivory, cornerRadius: 0.4)
                } else {
                    barrel(&out, cap, brass, cornerRadius: 0.45)
                    out.circle(.disk(Point2D(x: cap.midX, y: cap.midY), 0.55), fill: HistoryMovement.blued)
                }
            }
        }

        // Outer recessed cast-iron & brushed-brass housing bezel.
        out.roundedRect(housing.expanded(0.7), fill: rivetShadow, cornerRadius: 1.5)
        out.roundedRect(housing.expanded(0.35), fill: contrast ? ivory : rim, cornerRadius: 1.2,
                        gradient: contrast ? nil : lit(rim, 0.30, 0.45))
        out.roundedRect(housing, fill: rivetShadow, cornerRadius: 0.85)

        let inner = Rect2D(x: housing.x + 0.6, y: housing.y + 0.6,
                           width: max(4, housing.width - 1.2), height: max(4, housing.height - 1.2))
        let sep: Float = count >= 10 ? 0.5 : 0.6
        let cellW = (inner.width - sep * Float(count - 1)) / Float(count)
        let flapUpperTop = contrast ? rivetShadow : RGB(hex: 0x2B241E).rgba
        let flapUpperBot = contrast ? rivetShadow : RGB(hex: 0x201B16).rgba
        let flapLowerTop = contrast ? rivetShadow : RGB(hex: 0x1D1814).rgba
        let flapLowerBot = contrast ? rivetShadow : RGB(hex: 0x14100D).rgba

        let chars: [Character?] = {
            guard let text, !text.isEmpty else {
                var arr = Array<Character?>(repeating: nil, count: count)
                arr[0] = "—"
                return arr
            }
            let prefix = Array(text.prefix(count))
            return prefix.map(Optional.some) + Array(repeating: nil, count: max(0, count - prefix.count))
        }()

        // Size one serif/mechanical glyph cleanly inside a single physical flap cell so `isWhole == true` always holds.
        let maxGlyphSize = min(inner.height * 0.72, cellW * 1.15)
        let baseFontSize = max(4.2, min(7.6, maxGlyphSize))

        for i in 0..<count {
            let cx = inner.x + Float(i) * (cellW + sep)
            let cell = Rect2D(x: cx, y: inner.y, width: cellW, height: inner.height)
            let halfH = cell.height * 0.5

            // Upper & lower hinged enameled-steel flap halves catching directional upper-left foundry light.
            let upper = Rect2D(x: cell.x, y: cell.y, width: cell.width, height: max(1, halfH - 0.25))
            let lower = Rect2D(x: cell.x, y: cell.midY + 0.25, width: cell.width, height: max(1, halfH - 0.25))
            if contrast {
                out.roundedRect(cell, fill: rivetShadow, cornerRadius: 0.4)
            } else {
                out.roundedRect(upper, fill: flapUpperBot, cornerRadius: 0.35,
                                gradient: LinearGradient(startColor: flapUpperTop, endColor: flapUpperBot, angleRadians: .pi / 2))
                out.roundedRect(lower, fill: flapLowerBot, cornerRadius: 0.35,
                                gradient: LinearGradient(startColor: flapLowerTop, endColor: flapLowerBot, angleRadians: .pi / 2))
                // Recessed top & bottom drum-housing shadows.
                out.roundedRect(Rect2D(x: cell.x, y: cell.y, width: cell.width, height: min(1.5, cell.height * 0.16)),
                                fill: ColorRGBA.black.opacity(0.55), cornerRadius: 0.3)
                out.roundedRect(Rect2D(x: cell.x, y: cell.maxY - min(1.2, cell.height * 0.14), width: cell.width, height: min(1.2, cell.height * 0.14)),
                                fill: ColorRGBA.black.opacity(0.45), cornerRadius: 0.3)
            }

            // Stamped single character centered on this physical flap cell.
            if let ch = chars[i], ch != " " {
                let s = String(ch)
                let font = displayFont(baseFontSize, weight: .bold)
                    .scaled(toFit: s, width: max(2.2, cell.width - 0.7), minimumScaleFactor: 0.55)
                let glyphInk = contrast ? ivory : (text == nil ? parchment.opacity(0.6) : ink)
                out.emit(TextRun(
                    text: s,
                    frame: Rect2D(x: cell.x, y: cell.y - 0.2, width: cell.width, height: cell.height + 0.4),
                    font: font,
                    color: glyphInk,
                    alignment: .center,
                    lineLimit: 1
                ))
            }

            // Horizontal split-flap hinge cut across center + twin brass hinge pins (drawn OVER glyph so the flap split is physical!).
            out.line(from: Point2D(x: cell.x + 0.1, y: cell.midY),
                     to: Point2D(x: cell.maxX - 0.1, y: cell.midY),
                     color: contrast ? ivory.opacity(0.35) : rivetShadow.opacity(0.95), width: 0.5, glow: 0)
            if !contrast {
                out.line(from: Point2D(x: cell.x + 0.2, y: cell.midY + 0.45),
                         to: Point2D(x: cell.maxX - 0.2, y: cell.midY + 0.45),
                         color: brass.opacity(0.24), width: 0.3, glow: 0)
                // Left & right micro-hinge pins riding on the flap shaft.
                for px in [cell.x + 0.35, cell.maxX - 0.35] {
                    out.line(from: Point2D(x: px, y: cell.midY - 0.5), to: Point2D(x: px, y: cell.midY + 0.5),
                             color: brass.opacity(0.72), width: 0.45, glow: 0)
                }
            }

            // Machined brass partition fin between adjacent flap drums.
            if i < count - 1 {
                let divX = cell.maxX + sep * 0.5
                out.line(from: Point2D(x: divX, y: inner.y), to: Point2D(x: divX, y: inner.maxY),
                         color: contrast ? ivory.opacity(0.42) : brassDark.opacity(0.85), width: sep, glow: 0)
            }
        }
    }

    /// Multi-Wheel Mechanical Odometer Drum Register (individual cylindrical digit wheels + dedicated unit drum).
    /// Splits `text` into separate physical wheel cells (one digit per curved cylinder + fixed brass decimal shutter +
    /// thicker brass bulkhead separating the rotating unit drum) framed by a lit brass bezel and optional axle caps.
    static func drumCounter(
        _ out: inout PrimitiveEmitter,
        text: String,
        in box: Rect2D,
        ink: ColorRGBA = ivory,
        rim: ColorRGBA = brass,
        contrast: Bool,
        axleCaps: Bool = true
    ) {
        guard box.width >= 10, box.height >= 7 else { return }

        let capW: Float = axleCaps && box.width >= 28 ? 1.9 : 0
        let housing = Rect2D(x: box.x + capW, y: box.y, width: max(8, box.width - 2 * capW), height: box.height)

        if capW > 0 {
            let capH = min(housing.height - 1.8, max(4.0, housing.height * 0.56))
            let capY = housing.midY - capH * 0.5
            for cx in [box.x, housing.maxX] {
                let cap = Rect2D(x: cx, y: capY, width: capW, height: capH)
                if contrast {
                    out.roundedRect(cap, fill: ivory, cornerRadius: 0.4)
                } else {
                    barrel(&out, cap, brass, cornerRadius: 0.45)
                    out.circle(.disk(Point2D(x: cap.midX, y: cap.midY), 0.5), fill: HistoryMovement.blued)
                }
            }
        }

        // Brass cutout mask bezel recessed over dark drum cavity.
        out.roundedRect(housing.expanded(0.8), fill: rivetShadow, cornerRadius: 1.7)
        out.roundedRect(housing.expanded(0.4), fill: contrast ? ivory : rim, cornerRadius: 1.35,
                        gradient: contrast ? nil : lit(rim, 0.30, 0.45))
        out.roundedRect(housing, fill: rivetShadow, cornerRadius: 0.9)

        let inner = Rect2D(x: housing.x + 0.7, y: housing.y + 0.7,
                           width: max(6, housing.width - 1.4), height: max(4, housing.height - 1.4))

        // Parse into individual digit wheels, optional decimal point index, and trailing unit drum string.
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var digits: [Character] = []
        var decimalAfter: Int? = nil
        var unit = ""
        var seenDigit = false
        for ch in trimmed {
            if ch.isNumber {
                seenDigit = true
                digits.append(ch)
            } else if ch == ".", seenDigit, unit.isEmpty, decimalAfter == nil {
                decimalAfter = digits.count - 1
            } else if seenDigit {
                if ch != " " { unit.append(ch) }
            }
        }

        let drawCylinderShading: (inout PrimitiveEmitter, Rect2D) -> Void = { out, wheel in
            guard !contrast else { return }
            let crownH = max(1.0, wheel.height * 0.24)
            out.roundedRect(Rect2D(x: wheel.x, y: wheel.y, width: wheel.width, height: min(1.8, wheel.height * 0.22)),
                            fill: ColorRGBA.black.opacity(0.72), cornerRadius: 0.35)
            out.roundedRect(Rect2D(x: wheel.x, y: wheel.maxY - min(1.6, wheel.height * 0.20), width: wheel.width, height: min(1.6, wheel.height * 0.20)),
                            fill: ColorRGBA.black.opacity(0.62), cornerRadius: 0.35)
            out.roundedRect(Rect2D(x: wheel.x + 0.2, y: wheel.midY - crownH * 0.5, width: max(1, wheel.width - 0.4), height: crownH),
                            fill: ivory.opacity(0.06), cornerRadius: 0.3)
        }

        guard !digits.isEmpty else {
            // Resting blank drum face (`—` or `…`) locked inside a single dark drum aperture.
            drawCylinderShading(&out, inner)
            let font = instrumentFont(min(7.2, inner.height * 0.68), weight: .bold)
                .scaled(toFit: trimmed, width: max(4, inner.width - 1.4), minimumScaleFactor: 0.6)
            out.emit(TextRun(text: trimmed, frame: inner, font: font, color: contrast ? ivory : ink, alignment: .center, lineLimit: 1))
            return
        }

        let hasUnit = !unit.isEmpty
        let bulkhead: Float = hasUnit ? 0.95 : 0
        let digitSep: Float = 0.55
        let decimalSep: Float = 1.75
        let unitShare: Float = hasUnit ? min(0.46, max(0.24, Float(unit.count) * 0.13 + 0.11)) : 0
        let unitW: Float = hasUnit ? max(7.0, (inner.width - bulkhead) * unitShare) : 0
        let digitsAreaW = max(6.0, inner.width - bulkhead - unitW)
        let totalSeps = (0..<max(0, digits.count - 1)).reduce(Float(0)) { acc, idx in
            acc + (decimalAfter == idx ? decimalSep : digitSep)
        }
        let digitW = max(2.8, (digitsAreaW - totalSeps) / Float(digits.count))
        let digitFontSize = max(4.4, min(7.4, min(inner.height * 0.72, digitW * 1.25)))

        var cursorX = inner.x
        for (idx, d) in digits.enumerated() {
            let wheel = Rect2D(x: cursorX, y: inner.y, width: digitW, height: inner.height)
            if !contrast {
                out.roundedRect(wheel, fill: RGB(hex: 0x171310).rgba, cornerRadius: 0.35)
            }
            drawCylinderShading(&out, wheel)
            let s = String(d)
            let font = instrumentFont(digitFontSize, weight: .bold)
                .scaled(toFit: s, width: max(2.2, wheel.width - 0.5), minimumScaleFactor: 0.55)
            out.emit(TextRun(text: s, frame: Rect2D(x: wheel.x, y: wheel.y - 0.2, width: wheel.width, height: wheel.height + 0.4),
                             font: font, color: contrast ? ivory : ink, alignment: .center, lineLimit: 1))
            cursorX = wheel.maxX
            if idx < digits.count - 1 {
                let isDec = decimalAfter == idx
                let sepW = isDec ? decimalSep : digitSep
                let divX = cursorX + sepW * 0.5
                out.line(from: Point2D(x: divX, y: inner.y), to: Point2D(x: divX, y: inner.maxY),
                         color: contrast ? ivory.opacity(0.45) : brassDark.opacity(isDec ? 0.95 : 0.82),
                         width: isDec ? 0.9 : digitSep, glow: 0)
                if isDec {
                    // Dedicated brass decimal-point shutter window with high-contrast enamel dot.
                    let dotC = Point2D(x: divX, y: inner.maxY - 2.3)
                    out.circle(.disk(dotC, 1.3), fill: rivetShadow)
                    out.circle(.disk(dotC, 0.95), fill: contrast ? ivory : mix(ink, ivory, 0.4))
                }
                cursorX += sepW
            }
        }

        if hasUnit {
            let sepX = inner.x + digitsAreaW + bulkhead * 0.5
            out.line(from: Point2D(x: sepX, y: inner.y - 0.3), to: Point2D(x: sepX, y: inner.maxY + 0.3),
                     color: contrast ? ivory : brass, width: bulkhead, glow: 0)
            let unitRect = Rect2D(x: inner.x + digitsAreaW + bulkhead, y: inner.y, width: unitW, height: inner.height)
            if !contrast {
                out.roundedRect(unitRect, fill: RGB(hex: 0x201A14).rgba, cornerRadius: 0.35)
            }
            drawCylinderShading(&out, unitRect)
            let unitFont = instrumentFont(max(4.0, min(6.2, inner.height * 0.58)), weight: .bold)
                .scaled(toFit: unit, width: max(3.5, unitRect.width - 0.9), minimumScaleFactor: 0.5)
            out.emit(TextRun(text: unit, frame: unitRect, font: unitFont,
                             color: contrast ? ivory : mix(ink, parchment, 0.35), alignment: .center, lineLimit: 1))
        }
    }

    /// Riveted miniature cast-brass serial-number plaque (used for PIDs in DEM process bays — replaces naked "PID N" text).
    static func stampedSerialPlate(
        _ out: inout PrimitiveEmitter,
        prefix: String = "№",
        number: Int32,
        in box: Rect2D,
        contrast: Bool
    ) {
        guard box.width >= 18, box.height >= 6.5 else { return }
        let label = "\(prefix)\(number)"
        let font = instrumentFont(min(5.4, box.height * 0.64), weight: .semibold)
            .scaled(toFit: label, width: max(8, box.width - 7.5), minimumScaleFactor: 0.65)
        let neededW = min(box.width, font.width(of: label) + 8.5)
        let plate = Rect2D(x: box.x, y: box.midY - min(box.height, 8.2) * 0.5,
                           width: neededW, height: min(box.height, 8.2))
        out.chamferRect(plate.expanded(0.35), cut: 1.0, fill: rivetShadow)
        out.chamferRect(plate, cut: 0.85, fill: contrast ? rivetShadow : sootCharcoal,
                        border: contrast ? ivory.opacity(0.8) : brassDark, borderWidth: 0.55,
                        gradient: contrast ? nil : lit(castIron, 0.14, 0.52))
        if !contrast {
            for rx in [plate.x + 1.8, plate.maxX - 1.8] {
                out.circle(.disk(Point2D(x: rx, y: plate.midY), 0.55), fill: brass)
            }
        }
        out.emit(TextRun(text: label,
                         frame: Rect2D(x: plate.x + 3.0, y: plate.y, width: max(4, plate.width - 6.0), height: plate.height),
                         font: font, color: contrast ? ivory : parchment, alignment: .center, lineLimit: 1))
    }
}
