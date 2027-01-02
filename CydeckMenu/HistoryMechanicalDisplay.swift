import Foundation
import Swiftal

/// Pure horological & automata character/number display mechanisms shared across DEM process-ranking panels.
/// Enforces zero floating/digital text: every variable character sits on its own physical split-flap leaf on a steel
/// axle (`splitFlapBank`), every variable reading sits on individual cylindrical drum wheels (`drumCounter`), and
/// every serial/PID sits stamped inside a riveted brass serial plate (`stampedSerialPlate`).
extension HistoryFoundry {
    /// Mechanical Split-Flap Character Bank (Solari / horological departure-board letter drums) at rest.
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
        HistoryFlapBank(box, cells: cells, ink: ink, rim: rim, contrast: contrast, axleCaps: axleCaps)?.draw(&out, text)
    }

    /// Multi-Wheel Mechanical Odometer Drum Register (individual cylindrical digit wheels + dedicated unit drum) at rest.
    static func drumCounter(
        _ out: inout PrimitiveEmitter,
        text: String,
        in box: Rect2D,
        ink: ColorRGBA = ivory,
        rim: ColorRGBA = brass,
        contrast: Bool,
        axleCaps: Bool = true
    ) {
        HistoryDrumCounter(box, ink: ink, rim: rim, contrast: contrast, axleCaps: axleCaps)?.draw(&out, text)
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

private typealias F = HistoryFoundry

/// Discrete hinged flap apertures on a shared horizontal axle with turned brass end-bearings, brass cell dividers, a
/// split-hinge seam with brass pins, recessed drum shadows, and exactly one stamped glyph for each flap.
/// A flap is two halves. The upper one of the old character falls and shows the lower one of the new character.
struct HistoryFlapBank: Sendable {
    enum Half { case upper, lower }

    let count: Int
    let ink: ColorRGBA, rim: ColorRGBA
    let contrast: Bool
    private let box: Rect2D, housing: Rect2D, inner: Rect2D
    private let capWidth: Float, gap: Float, cellWidth: Float

    /// `nil` when the box is too small for a flap.
    init?(_ box: Rect2D, cells: Int, ink: ColorRGBA, rim: ColorRGBA, contrast: Bool, axleCaps: Bool = true) {
        guard box.width >= 10, box.height >= 7 else { return nil }
        (self.box, self.ink, self.rim, self.contrast) = (box, ink, rim, contrast)
        count = max(1, cells)
        capWidth = axleCaps && box.width >= 26 ? 2.0 : 0
        housing = Rect2D(x: box.x + capWidth, y: box.y, width: max(6, box.width - 2 * capWidth), height: box.height)
        inner = Rect2D(x: housing.x + 0.6, y: housing.y + 0.6, width: max(4, housing.width - 1.2), height: max(4, housing.height - 1.2))
        gap = count >= 10 ? 0.5 : 0.6
        cellWidth = (inner.width - gap * Float(count - 1)) / Float(count)
    }

    /// The line that the flaps turn on. It lies on a whole point, or the edge of a half would let the letter behind it through.
    var axle: Float { inner.midY.rounded() }

    func cell(_ i: Int) -> Rect2D { Rect2D(x: inner.x + Float(i) * (cellWidth + gap), y: inner.y, width: cellWidth, height: inner.height) }

    /// One character for each flap. A bank without a text shows a dash on the first one.
    func letters(_ text: String?) -> [Character?] {
        let shown: [Character?] = (text.flatMap { $0.isEmpty ? nil : $0 } ?? "—").prefix(count).map { $0 == " " ? nil : $0 }
        return shown + Array(repeating: nil, count: count - shown.count)
    }

    /// The flaps that have to turn between two texts.
    func turning(from old: String?, to new: String?) -> Set<Int> {
        let before = letters(old), after = letters(new)
        return Set((0..<count).filter { before[$0] != after[$0] })
    }

    /// The bank at rest.
    func draw(_ out: inout PrimitiveEmitter, _ text: String?) {
        drawHousing(&out)
        drawFlaps(&out, text, 0..<count)
        drawFins(&out)
    }

    /// The axle bearings and the recessed cast-iron and brushed-brass bezel.
    func drawHousing(_ out: inout PrimitiveEmitter) {
        if capWidth > 0 {
            let height = min(housing.height - 2.0, max(4.2, housing.height * 0.56))
            for x in [box.x, housing.maxX] {
                let cap = Rect2D(x: x, y: housing.midY - height * 0.5, width: capWidth, height: height)
                if contrast {
                    out.roundedRect(cap, fill: F.ivory, cornerRadius: 0.4)
                } else {
                    F.barrel(&out, cap, F.brass, cornerRadius: 0.45)
                    out.circle(.disk(Point2D(x: cap.midX, y: cap.midY), 0.55), fill: HistoryMovement.blued)
                }
            }
        }
        out.roundedRect(housing.expanded(0.7), fill: F.rivetShadow, cornerRadius: 1.5)
        out.roundedRect(housing.expanded(0.35), fill: contrast ? F.ivory : rim, cornerRadius: 1.2, gradient: contrast ? nil : F.lit(rim, 0.30, 0.45))
        out.roundedRect(housing, fill: F.rivetShadow, cornerRadius: 0.85)
    }

    /// Both halves of these flaps with their characters.
    func drawFlaps(_ out: inout PrimitiveEmitter, _ text: String?, _ cells: some Sequence<Int>) {
        let letters = letters(text)
        for i in cells {
            drawLeaf(&out, i, .upper)
            drawLeaf(&out, i, .lower)
            drawHinge(&out, i)
            drawLetter(&out, i, letters[i], dim: text == nil)
        }
    }

    /// One half of these flaps, with the half of the character that is on it. It is opaque, so it hides the half behind it.
    func drawFlaps(_ out: inout PrimitiveEmitter, _ text: String?, _ cells: some Sequence<Int>, half: Half) {
        let letters = letters(text), top = half == .upper ? inner.y - 1 : axle
        let side = Rect2D(x: inner.x - 1, y: top, width: inner.width + 2, height: (half == .upper ? axle : inner.maxY + 1) - top)
        out.translated(by: Point2D(x: 0, y: 0), clip: side) { out in
            for i in cells {
                let cell = cell(i)
                // It ends short of the fins, which stand in front of the flaps.
                out.roundedRect(Rect2D(x: cell.x + 0.5, y: cell.y, width: cell.width - 1, height: cell.height), fill: F.rivetShadow, cornerRadius: 0)
                drawLeaf(&out, i, .upper)
                drawLeaf(&out, i, .lower)
                drawHinge(&out, i)
                drawLetter(&out, i, letters[i], dim: text == nil)
            }
        }
    }

    /// The brass fins between the flaps.
    func drawFins(_ out: inout PrimitiveEmitter) {
        for i in 0..<(count - 1) {
            let x = cell(i).maxX + gap * 0.5
            out.line(from: Point2D(x: x, y: inner.y), to: Point2D(x: x, y: inner.maxY),
                     color: contrast ? F.ivory.opacity(0.42) : F.brassDark.opacity(0.85), width: gap, glow: 0)
        }
    }

    /// The cut between the halves of a flap, and its two brass pins.
    private func drawHinge(_ out: inout PrimitiveEmitter, _ i: Int) {
        let cell = cell(i)
        out.line(from: Point2D(x: cell.x + 0.1, y: cell.midY), to: Point2D(x: cell.maxX - 0.1, y: cell.midY),
                 color: contrast ? F.ivory.opacity(0.35) : F.rivetShadow.opacity(0.95), width: 0.5, glow: 0)
        guard !contrast else { return }
        out.line(from: Point2D(x: cell.x + 0.2, y: cell.midY + 0.45), to: Point2D(x: cell.maxX - 0.2, y: cell.midY + 0.45),
                 color: F.brass.opacity(0.24), width: 0.3, glow: 0)
        for x in [cell.x + 0.35, cell.maxX - 0.35] {
            out.line(from: Point2D(x: x, y: cell.midY - 0.5), to: Point2D(x: x, y: cell.midY + 0.5), color: F.brass.opacity(0.72), width: 0.45, glow: 0)
        }
    }

    /// The enameled steel of one half. It catches the light of the foundry from the upper left.
    private func drawLeaf(_ out: inout PrimitiveEmitter, _ i: Int, _ half: Half) {
        let cell = cell(i), height = max(1, cell.height * 0.5 - 0.25)
        let leaf = Rect2D(x: cell.x, y: half == .upper ? cell.y : cell.midY + 0.25, width: cell.width, height: height)
        guard !contrast else { return out.roundedRect(cell, fill: F.rivetShadow, cornerRadius: 0.4) }
        let (top, bottom) = half == .upper ? (RGB(hex: 0x2B241E).rgba, RGB(hex: 0x201B16).rgba) : (RGB(hex: 0x1D1814).rgba, RGB(hex: 0x14100D).rgba)
        out.roundedRect(leaf, fill: bottom, cornerRadius: 0.35, gradient: LinearGradient(startColor: top, endColor: bottom, angleRadians: .pi / 2))
        // The housing shades the flaps at the top and at the bottom.
        let shade = half == .upper ? min(1.5, cell.height * 0.16) : min(1.2, cell.height * 0.14)
        out.roundedRect(Rect2D(x: cell.x, y: half == .upper ? cell.y : cell.maxY - shade, width: cell.width, height: shade),
                        fill: ColorRGBA.black.opacity(half == .upper ? 0.55 : 0.45), cornerRadius: 0.3)
    }

    private func drawLetter(_ out: inout PrimitiveEmitter, _ i: Int, _ letter: Character?, dim: Bool) {
        guard let letter else { return }
        let cell = cell(i), text = String(letter)
        // One glyph fits in one flap, so that no text is ever cut.
        let size = max(4.2, min(7.6, min(inner.height * 0.72, cellWidth * 1.15)))
        out.emit(TextRun(text: text, frame: Rect2D(x: cell.x, y: cell.y - 0.2, width: cell.width, height: cell.height + 0.4),
                         font: F.displayFont(size, weight: .bold).scaled(toFit: text, width: max(2.2, cell.width - 0.7), minimumScaleFactor: 0.55),
                         color: contrast ? F.ivory : dim ? F.parchment.opacity(0.6) : ink, alignment: .center, lineLimit: 1))
    }
}

/// Separate physical wheel cells (one digit on each curved cylinder, a fixed brass decimal shutter and a thicker brass
/// bulkhead before the unit drum) in a lit brass bezel with optional axle caps.
struct HistoryDrumCounter: Sendable {
    /// What one wheel shows.
    struct Wheel: Equatable, Sendable {
        enum Kind { case digit, unit, blank }
        let kind: Kind
        let text: String
        let frame: Rect2D
        let font: FontSpec
    }

    /// The wheels of one text. Their number and their widths follow it.
    struct Face: Equatable, Sendable {
        var wheels: [Wheel] = []
        var decimalAfter: Int?
    }

    let ink: ColorRGBA, rim: ColorRGBA
    let contrast: Bool
    private let box: Rect2D, housing: Rect2D, inner: Rect2D
    private let capWidth: Float
    private static let bulkhead: Float = 0.95, digitGap: Float = 0.55, decimalGap: Float = 1.75

    /// `nil` when the box is too small for a wheel.
    init?(_ box: Rect2D, ink: ColorRGBA, rim: ColorRGBA, contrast: Bool, axleCaps: Bool = true) {
        guard box.width >= 10, box.height >= 7 else { return nil }
        (self.box, self.ink, self.rim, self.contrast) = (box, ink, rim, contrast)
        capWidth = axleCaps && box.width >= 28 ? 1.9 : 0
        housing = Rect2D(x: box.x + capWidth, y: box.y, width: max(8, box.width - 2 * capWidth), height: box.height)
        inner = Rect2D(x: housing.x + 0.7, y: housing.y + 0.7, width: max(6, housing.width - 1.4), height: max(4, housing.height - 1.4))
    }

    /// The line that the wheels turn on, and how far it lies behind their front. A quarter turn takes a digit to the edge
    /// of its window, where it stands on its side. So no digit ever leaves the window.
    var axle: Point2D { Point2D(x: inner.midX, y: inner.midY) }
    var radius: Float { inner.height * 0.45 }

    /// Splits a text into digit wheels, the place of the decimal point and the unit. A text without a digit has one drum.
    func face(_ text: String) -> Face {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var digits: [Character] = [], unit = "", face = Face()
        for letter in trimmed {
            if letter.isNumber {
                digits.append(letter)
            } else if letter == ".", !digits.isEmpty, unit.isEmpty, face.decimalAfter == nil {
                face.decimalAfter = digits.count - 1
            } else if !digits.isEmpty, letter != " " {
                unit.append(letter)
            }
        }
        guard !digits.isEmpty else {
            face.wheels = [Wheel(kind: .blank, text: trimmed, frame: inner, font: F.instrumentFont(min(7.2, inner.height * 0.68), weight: .bold)
                .scaled(toFit: trimmed, width: max(4, inner.width - 1.4), minimumScaleFactor: 0.6))]
            return face
        }
        let bulkhead = unit.isEmpty ? 0 : Self.bulkhead
        let share = min(0.46, max(0.24, Float(unit.count) * 0.13 + 0.11))
        let unitWidth = unit.isEmpty ? 0 : max(7.0, (inner.width - bulkhead) * share)
        let area = max(6.0, inner.width - bulkhead - unitWidth)
        let gaps = (0..<(digits.count - 1)).map { face.decimalAfter == $0 ? Self.decimalGap : Self.digitGap }
        let width = max(2.8, (area - gaps.reduce(0, +)) / Float(digits.count))
        let size = max(4.4, min(7.4, min(inner.height * 0.72, width * 1.25)))
        var x = inner.x
        for (i, digit) in digits.enumerated() {
            let frame = Rect2D(x: x, y: inner.y, width: width, height: inner.height), text = String(digit)
            face.wheels.append(Wheel(kind: .digit, text: text, frame: frame, font: F.instrumentFont(size, weight: .bold)
                .scaled(toFit: text, width: max(2.2, width - 0.5), minimumScaleFactor: 0.55)))
            x = frame.maxX + (i < gaps.count ? gaps[i] : 0)
        }
        if !unit.isEmpty {
            let frame = Rect2D(x: inner.x + area + bulkhead, y: inner.y, width: unitWidth, height: inner.height)
            face.wheels.append(Wheel(kind: .unit, text: unit, frame: frame, font: F.instrumentFont(max(4.0, min(6.2, inner.height * 0.58)), weight: .bold)
                .scaled(toFit: unit, width: max(3.5, unitWidth - 0.9), minimumScaleFactor: 0.5)))
        }
        return face
    }

    /// The change from one text to another one. With other windows every wheel turns, and the decimal point with them:
    /// a point between the old digits would show a wrong number.
    struct Turn {
        let old: Face, new: Face
        let leaves: [Int], comes: [Int]
        let point: Bool
    }

    /// `nil` when no wheel has to turn.
    func turn(from before: String, to after: String) -> Turn? {
        let old = face(before), new = face(after)
        guard old.decimalAfter == new.decimalAfter, old.wheels.map(\.frame) == new.wheels.map(\.frame) else {
            return Turn(old: old, new: new, leaves: Array(old.wheels.indices), comes: Array(new.wheels.indices), point: true)
        }
        let turning = new.wheels.indices.filter { old.wheels[$0].text != new.wheels[$0].text }
        return turning.isEmpty ? nil : Turn(old: old, new: new, leaves: turning, comes: turning, point: false)
    }

    /// The counter at rest.
    func draw(_ out: inout PrimitiveEmitter, _ text: String) {
        let face = face(text)
        drawHousing(&out)
        drawWells(&out, face)
        drawPoint(&out, face, ink)
        drawFigures(&out, face, face.wheels.indices, ink)
    }

    /// Axle caps and the brass bezel over the dark cavity of the drums.
    func drawHousing(_ out: inout PrimitiveEmitter) {
        if capWidth > 0 {
            let height = min(housing.height - 1.8, max(4.0, housing.height * 0.56))
            for x in [box.x, housing.maxX] {
                let cap = Rect2D(x: x, y: housing.midY - height * 0.5, width: capWidth, height: height)
                if contrast {
                    out.roundedRect(cap, fill: F.ivory, cornerRadius: 0.4)
                } else {
                    F.barrel(&out, cap, F.brass, cornerRadius: 0.45)
                    out.circle(.disk(Point2D(x: cap.midX, y: cap.midY), 0.5), fill: HistoryMovement.blued)
                }
            }
        }
        out.roundedRect(housing.expanded(0.8), fill: F.rivetShadow, cornerRadius: 1.7)
        out.roundedRect(housing.expanded(0.4), fill: contrast ? F.ivory : rim, cornerRadius: 1.35, gradient: contrast ? nil : F.lit(rim, 0.30, 0.45))
        out.roundedRect(housing, fill: F.rivetShadow, cornerRadius: 0.9)
    }

    /// The wheels without their figures, and the walls between them.
    func drawWells(_ out: inout PrimitiveEmitter, _ face: Face) {
        for (i, wheel) in face.wheels.enumerated() {
            let frame = wheel.frame
            if wheel.kind == .unit {
                let x = frame.x - Self.bulkhead * 0.5
                out.line(from: Point2D(x: x, y: inner.y - 0.3), to: Point2D(x: x, y: inner.maxY + 0.3),
                         color: contrast ? F.ivory : F.brass, width: Self.bulkhead, glow: 0)
            }
            if !contrast {
                if wheel.kind != .blank {
                    out.roundedRect(frame, fill: RGB(hex: wheel.kind == .unit ? 0x201A14 : 0x171310).rgba, cornerRadius: 0.35)
                }
                // The crown of the cylinder is light, and it is dark where it turns away.
                let crown = max(1.0, frame.height * 0.24), top = min(1.8, frame.height * 0.22), bottom = min(1.6, frame.height * 0.20)
                out.roundedRect(Rect2D(x: frame.x, y: frame.y, width: frame.width, height: top), fill: ColorRGBA.black.opacity(0.72), cornerRadius: 0.35)
                out.roundedRect(Rect2D(x: frame.x, y: frame.maxY - bottom, width: frame.width, height: bottom), fill: ColorRGBA.black.opacity(0.62), cornerRadius: 0.35)
                out.roundedRect(Rect2D(x: frame.x + 0.2, y: frame.midY - crown * 0.5, width: max(1, frame.width - 0.4), height: crown),
                                fill: F.ivory.opacity(0.06), cornerRadius: 0.3)
            }
            guard wheel.kind == .digit, i + 1 < face.wheels.count, face.wheels[i + 1].kind == .digit else { continue }
            let decimal = face.decimalAfter == i, x = frame.maxX + (decimal ? Self.decimalGap : Self.digitGap) * 0.5
            out.line(from: Point2D(x: x, y: inner.y), to: Point2D(x: x, y: inner.maxY),
                     color: contrast ? F.ivory.opacity(0.45) : F.brassDark.opacity(decimal ? 0.95 : 0.82), width: decimal ? 0.9 : Self.digitGap, glow: 0)
        }
    }

    /// The decimal shutter with its enamel dot.
    func drawPoint(_ out: inout PrimitiveEmitter, _ face: Face, _ ink: ColorRGBA) {
        guard let i = face.decimalAfter, face.wheels.indices.contains(i + 1), face.wheels[i + 1].kind == .digit else { return }
        let dot = Point2D(x: face.wheels[i].frame.maxX + Self.decimalGap * 0.5, y: inner.maxY - 2.3)
        out.circle(.disk(dot, 1.3), fill: F.rivetShadow)
        out.circle(.disk(dot, 0.95), fill: contrast ? F.ivory : F.mix(ink, F.ivory, 0.4))
    }

    /// The figures on these wheels.
    func drawFigures(_ out: inout PrimitiveEmitter, _ face: Face, _ wheels: some Sequence<Int>, _ ink: ColorRGBA) {
        for i in wheels {
            let wheel = face.wheels[i], spare: Float = wheel.kind == .digit ? 0.2 : 0
            out.emit(TextRun(text: wheel.text, frame: Rect2D(x: wheel.frame.x, y: wheel.frame.y - spare, width: wheel.frame.width, height: wheel.frame.height + 2 * spare),
                             font: wheel.font, color: contrast ? F.ivory : wheel.kind == .unit ? F.mix(ink, F.parchment, 0.35) : ink,
                             alignment: .center, lineLimit: 1))
        }
    }
}
