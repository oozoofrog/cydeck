import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// The last change of every figure on the board. A wheel needs the digit it leaves to turn to the next one.
struct HistoryFigures: Equatable, Sendable {
    struct Figure: Equatable, Sendable {
        let text: String
        /// Decides the way the wheels turn.
        let value: Double
        /// Flaps and the drums of the plate also turn from and to a text without a digit. A register does not.
        var flips = false
        /// Ink of a figure on the plate. It follows the load.
        var ink: ColorRGBA?
    }

    struct Turn: Equatable, Sendable {
        fileprivate(set) var figure: Figure
        /// `nil` until the figure changes. Also `nil` when a text of a register has no digit.
        fileprivate(set) var previous: String?
        fileprivate(set) var previousInk: ColorRGBA?
        fileprivate(set) var forward = true
        /// Counts the changes. Two pairs of layers take turns, so a change is always a pair that was not on the board.
        fileprivate(set) var serial = 0
    }

    private(set) var turns: [String: Turn] = [:]

    mutating func update(_ figures: [String: Figure]) {
        for (key, figure) in figures {
            guard var turn = turns[key] else { turns[key] = Turn(figure: figure); continue }
            guard turn.figure.text != figure.text else {
                turns[key]?.figure.ink = figure.ink
                continue
            }
            let old = turn.figure
            let rolls = figure.flips || [old.text, figure.text].allSatisfy { $0.contains(where: \.isNumber) }
            (turn.previous, turn.previousInk) = (rolls ? old.text : nil, old.ink)
            (turn.forward, turn.serial, turn.figure) = (figure.value >= old.value, turn.serial + 1, figure)
            turns[key] = turn
        }
        turns = turns.filter { figures[$0.key] != nil }
    }

    /// Key of the register of a metric. The network has one for each direction.
    static func key(_ id: MetricID, _ row: Int = 0) -> String { id.rawValue + (row == 0 ? "" : ".\(row)") }
    static func key(fan index: Int) -> String { "fan.\(index)" }

    /// The two figures of a row of the plate under the board.
    enum Plate: String { case name, reading }
    /// A row is a place on the plate. So its flaps turn from one screen of the plate to the next one.
    static func key(plate row: Int, _ figure: Plate) -> String { "plate.\(row).\(figure.rawValue)" }
    /// The text on flaps without a name.
    static func text(_ name: String?) -> String { name ?? "—" }
    static func name(_ text: String) -> String? { text == "—" ? nil : text }

    /// `plate` holds the rows that the plate under the board shows, by their place from the top.
    static func current(_ readings: CutawayReadings, _ sample: Snapshot?, plate: [HistoryPlateRow?] = []) -> [String: Figure] {
        var figures: [String: Figure] = [:]
        for case let (index, row?) in plate.enumerated() {
            figures[key(plate: index, .name)] = Figure(text: text(row.name), value: 0, flips: true)
            figures[key(plate: index, .reading)] = Figure(text: row.reading, value: row.value, flips: true, ink: row.ink)
        }
        for id in MetricID.allCases {
            guard let metric = readings.components[id] else { continue }
            if id == .network {
                let rates = metric.available ? metric.reading.split(separator: "\n").map(String.init) : []
                for row in 0..<2 {
                    let text = rates.indices.contains(row) ? rates[row].replacingOccurrences(of: " ", with: "") : "—"
                    let speed = row == 0 ? sample?.network.receivedBytesPerSecond : sample?.network.sentBytesPerSecond
                    figures[key(id, row)] = Figure(text: text, value: metric.available ? (speed ?? 0) : 0)
                }
                continue
            }
            // The SSD shows what is left, so its figure falls as the disk fills.
            let fraction = metric.fraction ?? 0
            figures[key(id)] = Figure(text: metric.available ? (metric.compactReading ?? metric.reading).replacingOccurrences(of: " ", with: "") : "—",
                                      value: id == .disk ? 1 - fraction : fraction)
        }
        for (index, fan) in readings.fans.enumerated() {
            figures[key(fan: index)] = Figure(text: fan.isKnown ? String(fan.rpm) : "—", value: Double(fan.rpm))
        }
        return figures
    }
}

/// A fixed-slot mechanical counter on number wheels.
///
/// The apertures, dividers, engraved sign/unit, and decimal-point shutter are physically fixed by `spec` and never
/// resize or shift with the reading. Each digit wheel sits on a 10-face decagonal drum behind an opaque cut-out bezel,
/// so both resting and newly arrived digits lie on the same plane (`height`) and turning glyphs are physically masked
/// outside their window rather than fading in front of the plate.
struct HistoryRegister: Sendable {
    /// Physical machining specification of one counter housing.
    struct Spec: Equatable, Sendable {
        /// Fixed number of digit wheel apertures (`0` for a static engraved badge like `"AC"`).
        let digits: Int
        /// Wheel index after which a fixed decimal-point shutter sits in a wider divider (`nil` when integer-only).
        let decimalAfter: Int?
        /// Permanently engraved prefix left of the wheels (`"↓"`, `"↑"`, or `""`).
        let sign: String
        /// Permanently engraved fixed unit right of the wheels (`"%"`, `"W"`, or `""`).
        let fixedUnit: String
        /// Prototype string defining the fixed width of a rotating unit drum (`"GB"`, `"MB/s"`, or `""`).
        let unitDrumPrototype: String

        static let percent = Spec(digits: 3, decimalAfter: nil, sign: "", fixedUnit: "%", unitDrumPrototype: "")
        static let storage = Spec(digits: 4, decimalAfter: 2, sign: "", fixedUnit: "", unitDrumPrototype: "GB")
        static let badge = Spec(digits: 0, decimalAfter: nil, sign: "", fixedUnit: "", unitDrumPrototype: "")

        static func watts(digits: Int = 3) -> Spec {
            Spec(digits: max(3, digits), decimalAfter: nil, sign: "", fixedUnit: "W", unitDrumPrototype: "")
        }

        static func rate(sign: String) -> Spec {
            Spec(digits: 4, decimalAfter: 2, sign: sign, fixedUnit: "", unitDrumPrototype: "MB/s")
        }

        static func fan(digits: Int = 4) -> Spec {
            Spec(digits: max(4, digits), decimalAfter: nil, sign: "", fixedUnit: "", unitDrumPrototype: "")
        }
    }

    /// Raw character groups parsed from a formatted figure string.
    struct Parts: Equatable, Sendable {
        var sign = "", digits = "", unit = ""

        init(_ text: String) {
            let wheels = text.indices.filter { text[$0].isNumber || text[$0] == "." }
            // A dash or non-numeric badge has no numeric wheels.
            guard let first = wheels.first, let last = wheels.last else { digits = text; return }
            (sign, digits, unit) = (String(text[..<first]), String(text[first...last]), String(text[text.index(after: last)...]))
        }
    }

    /// The physical wheel faces and decimal-shutter state for one reading in a fixed `Spec`.
    struct Slots: Equatable, Sendable {
        /// Right-aligned single-character wheel faces (`nil` = blank face on the wheel).
        let digits: [Character?]
        /// Whether the mechanical decimal shutter after `spec.decimalAfter` is open.
        let hasDecimal: Bool
        /// Face shown on the rotating unit drum (`""` if blank or absent).
        let unit: String

        init(_ text: String, spec: Spec) {
            guard spec.digits > 0 else {
                (digits, hasDecimal, unit) = ([], false, "")
                return
            }
            let parts = Parts(text)
            let hasDot = spec.decimalAfter != nil && parts.digits.contains(".")
            let chars = Array(parts.digits.filter { $0 != "." })
            let shown = chars.count > spec.digits ? Array(chars.suffix(spec.digits)) : chars
            digits = Array(repeating: nil, count: max(0, spec.digits - shown.count)) + shown.map { Optional($0) }
            hasDecimal = hasDot
            unit = spec.unitDrumPrototype.isEmpty ? "" : parts.unit
        }
    }

    /// Fixed geometry computed strictly from `Spec` and `box` — invariant across all readings.
    private struct Geometry {
        let spec: Spec
        let font: FontSpec, small: FontSpec
        let cellWidth: Float
        let signWidth: Float
        let unitWidth: Float
        let frame: Rect2D
        let digitArea: Rect2D
        let cells: [Rect2D]
        let signRect: Rect2D?
        let unitRect: Rect2D?
        let decimalDot: Point2D?

        static let rim: Float = 0.9
        static let divider: Float = 0.45
        static let decimalDivider: Float = 0.85
        static let unitBar: Float = 0.6

        init(spec: Spec, text: String, box: Rect2D, requestedSize: Float, alignment: TextAlignment) {
            self.spec = spec
            func measure(_ s: String, _ font: FontSpec) -> Float {
                s.isEmpty ? 0 : font.width(of: s)
            }
            if spec.digits == 0 {
                var size = requestedSize
                var font = F.instrumentFont(size)
                var w = measure(text, font) + 2 * Self.rim + 2
                while size > 4.5, w > box.width {
                    size -= 0.25
                    font = F.instrumentFont(size)
                    w = measure(text, font) + 2 * Self.rim + 2
                }
                self.font = font
                self.small = F.instrumentFont(max(4.4, size * 0.8))
                self.cellWidth = 0
                self.signWidth = 0
                self.unitWidth = 0
                let h = min(box.height - 1.4, size * 1.04)
                let frameH = h + 1.8
                let left = alignment == .trailing ? box.maxX - w : alignment == .leading ? box.x : box.midX - w / 2
                self.frame = Rect2D(x: left, y: box.midY - frameH / 2, width: w, height: frameH)
                self.digitArea = Rect2D(x: left + Self.rim, y: box.midY - h / 2, width: w - 2 * Self.rim, height: h)
                self.cells = []
                self.signRect = nil
                self.unitRect = nil
                self.decimalDot = nil
                return
            }

            func metrics(for size: Float) -> (font: FontSpec, small: FontSpec, cell: Float, sign: Float, unit: Float, digitsTotal: Float, total: Float) {
                let font = F.instrumentFont(size)
                let small = F.instrumentFont(max(4.4, size * 0.8))
                let glyphW = measure("0", font)
                let cell = glyphW + 0.15
                let signW = spec.sign.isEmpty ? 0 : measure(spec.sign, small) + 0.25
                let unitW: Float
                if !spec.unitDrumPrototype.isEmpty {
                    unitW = measure(spec.unitDrumPrototype, small) + 0.5
                } else if !spec.fixedUnit.isEmpty {
                    unitW = measure(spec.fixedUnit, small) + 0.3
                } else {
                    unitW = 0
                }
                let dividers = Float(max(0, spec.digits - 1)) * Self.divider
                    + (spec.decimalAfter != nil ? Self.decimalDivider - Self.divider : 0)
                let digitsTotal = Float(spec.digits) * cell + dividers
                let unitPart = unitW > 0 ? Self.unitBar + unitW : 0
                let total = 2 * Self.rim + signW + digitsTotal + unitPart
                return (font, small, cell, signW, unitW, digitsTotal, total)
            }

            var size = requestedSize
            var m = metrics(for: size)
            while size > 4.5, m.total > box.width {
                size -= 0.25
                m = metrics(for: size)
            }
            self.font = m.font
            self.small = m.small
            self.cellWidth = m.cell
            self.signWidth = m.sign
            self.unitWidth = m.unit

            let winH = min(box.height - 2.0, size * 0.98)
            let winY = box.midY - winH / 2
            let left = alignment == .trailing ? box.maxX - m.total : alignment == .leading ? box.x : box.midX - m.total / 2
            self.frame = Rect2D(x: left, y: winY - 0.9, width: m.total, height: winH + 1.8)

            var cursor = left + Self.rim
            if m.sign > 0 {
                self.signRect = Rect2D(x: cursor, y: winY, width: m.sign, height: winH)
                cursor += m.sign
            } else {
                self.signRect = nil
            }

            let digitsX = cursor
            var builtCells: [Rect2D] = []
            var dotPoint: Point2D?
            for i in 0..<spec.digits {
                builtCells.append(Rect2D(x: cursor, y: winY, width: m.cell, height: winH))
                cursor += m.cell
                if i < spec.digits - 1 {
                    let gap = (spec.decimalAfter == i) ? Self.decimalDivider : Self.divider
                    if spec.decimalAfter == i {
                        dotPoint = Point2D(x: cursor + gap / 2, y: winY + winH - 1.35)
                    }
                    cursor += gap
                }
            }
            self.cells = builtCells
            self.decimalDot = dotPoint
            self.digitArea = Rect2D(x: digitsX, y: winY, width: cursor - digitsX, height: winH)

            if m.unit > 0 {
                self.unitRect = Rect2D(x: cursor + Self.unitBar, y: winY, width: m.unit, height: winH)
            } else {
                self.unitRect = nil
            }
        }
    }

    let key: String
    let text: String
    let spec: Spec
    let slots: Slots
    let box: Rect2D
    let color: ColorRGBA
    /// `false` when the wheels stand in the iron plate of a tile (`HistoryFoundry.ironPlate`).
    let framed: Bool
    /// The change that the wheels show. `nil` holds every wheel still.
    let turn: HistoryFigures.Turn?

    private let geometry: Geometry
    private let alignment: TextAlignment

    /// Plane shared by BOTH stationary digits and newly arrived rolling digits, so adjacent wheels never split under tilt.
    static let height: Float = 0.25
    /// Opaque cut-out faceplate bezel painted after all rolling layers.
    static let bezelHeight: Float = 0.50
    /// Rotation angle of one face leaving or entering the aperture on a 10-digit decagonal drum.
    static let stepAngle: Float = 48 * .pi / 180

    /// Opacity of a face `angle` away from the window. From 24° on only the edge of its digit is left in the window. From
    /// 30° on the digit would come out under the bezel and show in a gap beside the tile, so it is clear.
    /// It runs past `0...1`, so one flight crosses both limits. Swiftal clamps it.
    static func light(at angle: Float) -> Float { (30 - angle * 180 / .pi) / 6 }

    /// Radius from the drum axle to the flat face of a 10-digit decagonal wheel (`R = (H/2) / tan(18°)`).
    static func drumRadius(forWindowHeight height: Float) -> Float {
        (height / 2) / tan(.pi / 10)
    }

    init(_ key: String, _ text: String, _ box: Rect2D, size: Float, color: ColorRGBA, spec: Spec,
         alignment: TextAlignment = .center, framed: Bool = true, turn: HistoryFigures.Turn? = nil) {
        (self.key, self.text, self.spec, self.box, self.color, self.alignment) = (key, text, spec, box, color, alignment)
        self.framed = framed
        self.slots = Slots(text, spec: spec)
        self.geometry = Geometry(spec: spec, text: text, box: box, requestedSize: size, alignment: alignment)
        if spec.digits > 0, let turn, turn.previous != nil, turn.figure.text == text {
            self.turn = turn
        } else {
            self.turn = nil
        }
    }

    // MARK: - Geometry

    /// Outer frame of the fixed counter housing.
    var frame: Rect2D { geometry.frame }
    /// Fixed window rects of each digit wheel.
    var digitWindows: [Rect2D] { geometry.cells }
    /// Fixed window rect of the rotating unit drum (`nil` if unit is fixed-engraved or absent).
    var unitDrumWindow: Rect2D? { spec.unitDrumPrototype.isEmpty ? nil : geometry.unitRect }
    /// Fixed rect of the permanently engraved sign (`↓`/`↑`).
    var engravedSignFrame: Rect2D? { geometry.signRect }
    /// Fixed rect of the permanently engraved unit (`%`/`W`).
    var engravedUnitFrame: Rect2D? { spec.fixedUnit.isEmpty ? nil : geometry.unitRect }
    /// Fixed center of the mechanical decimal-point shutter (`nil` if this counter has none).
    var decimalShutterPoint: Point2D? { geometry.decimalDot }

    /// The fixed wheels that turn for the active `turn`.
    private var turning: (digits: Set<Int>, unit: Bool) {
        guard let previous = turn?.previous, spec.digits > 0 else { return ([], false) }
        let old = Slots(previous, spec: spec)
        let unitTurns = !spec.unitDrumPrototype.isEmpty && old.unit != slots.unit
        var indices = Set<Int>()
        for i in 0..<spec.digits {
            if unitTurns {
                if old.digits[i] != nil || slots.digits[i] != nil { indices.insert(i) }
            } else if old.digits[i] != slots.digits[i] {
                indices.insert(i)
            }
        }
        return (indices, unitTurns)
    }

    // MARK: - Drawing (3-layer physical sandwich)

    /// Layer 1 (`z = 0`): housing shadow, base frame, and dark recessed cylindrical drum wells.
    func drawWells(_ out: inout PrimitiveEmitter) {
        let frame = geometry.frame
        if framed {
            F.cast(&out, frame, cornerRadius: 1.4, height: 1.4)
            out.roundedRect(frame.expanded(0.4), fill: F.rivetShadow, cornerRadius: 1.8)
            out.roundedRect(frame, fill: F.brass, cornerRadius: 1.4, gradient: F.lit(F.brass, 0.4, 0.35))
        }
        for cell in geometry.cells { well(&out, cell) }
        if let unit = unitDrumWindow { well(&out, unit) }
    }

    /// Layer 2 (`z = height`): stationary wheel faces (resting on the exact same plane as arriving wheels).
    func drawDigits(_ out: inout PrimitiveEmitter) {
        guard spec.digits > 0 else { return }
        let turning = turning
        emitDigits(&out, slots) { !turning.digits.contains($0) }
        if !turning.unit { emitUnitDrum(&out, slots) }
    }

    /// Layer 3 (`z = bezelHeight`, painted AFTER `parts`): opaque cut-out faceplate mask with fixed apertures,
    /// dividers, mechanical decimal shutter, and permanently engraved sign / fixed unit / static badge.
    func drawBezel(_ out: inout PrimitiveEmitter, contrast: Bool = false) {
        let frame = geometry.frame
        if spec.digits == 0 {
            let plateFill = contrast ? F.rivetShadow : F.castIron
            out.roundedRect(frame, fill: plateFill, cornerRadius: 1.2, border: contrast ? F.ivory : F.brassDark, borderWidth: 0.5)
            emitCentered(&out, text, geometry.font, contrast ? F.ivory : color, geometry.digitArea)
            return
        }

        // Open windows whose interiors must remain unobstructed.
        var openWindows = geometry.cells
        if let unit = unitDrumWindow { openWindows.append(unit) }
        guard let firstWin = openWindows.first, let lastWin = openWindows.last else { return }

        // Opaque bezel surround extends cleanly above/below the windows while staying strictly inside `box`.
        let padY: Float = 1.65
        let topY = max(box.y, min(frame.y, firstWin.y - padY))
        let botY = min(box.maxY, max(frame.maxY, firstWin.maxY + padY))
        let outer = Rect2D(x: frame.x, y: topY, width: frame.width, height: botY - topY)
        let bezelFill = contrast ? F.rivetShadow : (framed ? F.brass : F.castIron)
        let bezelGrad: LinearGradient? = contrast ? nil : (framed ? F.lit(F.brass, 0.4, 0.35) : F.lit(F.castIron, 0.08, 0.45))

        func strip(_ r: Rect2D, fill: ColorRGBA = bezelFill, gradient: LinearGradient? = bezelGrad) {
            guard r.width > 0.01, r.height > 0.01 else { return }
            out.roundedRect(r, fill: fill, cornerRadius: 0, gradient: gradient)
        }

        // For brass-framed counters (fan hubs), blend the mask margin outside `frame` into the dark hub interior.
        if framed {
            let hubFill = contrast ? F.rivetShadow : F.sootCharcoal
            strip(Rect2D(x: outer.x, y: outer.y, width: outer.width, height: max(0, frame.y - outer.y)), fill: hubFill, gradient: nil)
            strip(Rect2D(x: outer.x, y: frame.maxY, width: outer.width, height: max(0, outer.maxY - frame.maxY)), fill: hubFill, gradient: nil)
        }
        let railTop = framed ? frame.y : outer.y
        let railBot = framed ? frame.maxY : outer.maxY
        // Top and bottom solid rails above and below every aperture.
        strip(Rect2D(x: frame.x, y: railTop, width: frame.width, height: firstWin.y - railTop))
        strip(Rect2D(x: frame.x, y: firstWin.maxY, width: frame.width, height: railBot - firstWin.maxY))
        // Left solid rail (holds permanently engraved sign).
        strip(Rect2D(x: frame.x, y: firstWin.y, width: firstWin.x - frame.x, height: firstWin.height))
        // Right solid rail (holds permanently engraved fixedUnit or right bezel lip).
        strip(Rect2D(x: lastWin.maxX, y: firstWin.y, width: frame.maxX - lastWin.maxX, height: firstWin.height))
        // Solid vertical divider walls between every adjacent open aperture.
        for (a, b) in zip(openWindows, openWindows.dropFirst()) {
            strip(Rect2D(x: a.maxX, y: firstWin.y, width: b.x - a.maxX, height: firstWin.height))
        }

        // Outer hairline bezel rim and inner aperture shadow lips.
        out.roundedRect(frame, fill: .clear, cornerRadius: framed ? 1.4 : 1.0,
                        border: contrast ? F.ivory : (framed ? F.brassBright.opacity(0.6) : F.brassDark.opacity(0.85)), borderWidth: 0.55)
        for win in openWindows {
            out.roundedRect(win, fill: .clear, cornerRadius: 0.4, border: F.rivetShadow.opacity(0.75), borderWidth: 0.45)
            out.line(from: Point2D(x: win.x + 0.25, y: win.y + 0.25), to: Point2D(x: win.maxX - 0.25, y: win.y + 0.25),
                     color: ColorRGBA.black.opacity(0.55), width: 0.55, glow: 0)
        }

        // Mechanical decimal-point shutter seated inside the fixed divider wall.
        if let dot = geometry.decimalDot {
            out.circle(.disk(dot, 0.7), fill: F.rivetShadow)
            if slots.hasDecimal {
                out.circle(.disk(dot, 0.48), fill: contrast ? F.ivory : color)
            }
        }

        // Permanently engraved sign and fixed unit.
        let engravedInk = contrast ? F.ivory : (framed ? F.rivetShadow : F.parchment)
        if let signRect = engravedSignFrame {
            emitCentered(&out, spec.sign, geometry.small, engravedInk, signRect)
        }
        if let fixedUnitRect = engravedUnitFrame {
            emitCentered(&out, spec.fixedUnit, geometry.small, contrast ? F.ivory : color, fixedUnitRect)
        }
    }

    /// Convenience all-in-one draw (used by standalone unit tests).
    func draw(_ out: inout PrimitiveEmitter, contrast: Bool = false) {
        drawWells(&out)
        drawDigits(&out)
        drawBezel(&out, contrast: contrast)
    }

    /// Recessed dark cylindrical well behind one aperture.
    private func well(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        let face = F.mix(F.castIron, F.walnut, 0.25), half = r.height / 2
        out.roundedRect(r.expanded(0.2), fill: F.rivetShadow, cornerRadius: 0.5)
        out.linearGradient(Rect2D(x: r.x, y: r.y, width: r.width, height: half), startColor: F.rivetShadow, endColor: face, angleRadians: .pi / 2)
        out.linearGradient(Rect2D(x: r.x, y: r.y + half, width: r.width, height: half), startColor: face, endColor: F.rivetShadow, angleRadians: .pi / 2)
    }

    private func emitCentered(_ out: inout PrimitiveEmitter, _ text: String, _ font: FontSpec, _ color: ColorRGBA, _ r: Rect2D) {
        // Spare room keeps rounding from clipping a glyph.
        out.emit(TextRun(text: text, frame: Rect2D(x: r.x - 0.5, y: r.y, width: r.width + 1, height: r.height),
                         font: font, color: color, alignment: .center, lineLimit: 1))
    }

    private func emitDigits(_ out: inout PrimitiveEmitter, _ slots: Slots, _ shows: (Int) -> Bool) {
        for (i, ch) in slots.digits.enumerated() where shows(i) {
            guard let ch else { continue }
            emitCentered(&out, String(ch), geometry.font, color, geometry.cells[i])
        }
    }

    private func emitUnitDrum(_ out: inout PrimitiveEmitter, _ slots: Slots) {
        guard let rect = unitDrumWindow, !slots.unit.isEmpty else { return }
        emitCentered(&out, slots.unit, geometry.small, color, rect)
    }

    /// The wheels that come up and the wheels that leave on a 10-digit decagonal drum (`depth = drumRadius`).
    var parts: [HistoryPart] {
        guard let turn, let previous = turn.previous, spec.digits > 0 else { return [] }
        let turning = turning
        guard !turning.digits.isEmpty || turning.unit else { return [] }
        let old = Slots(previous, spec: spec)
        let now = slots
        let win = geometry.digitArea
        let radius = Self.drumRadius(forWindowHeight: win.height)
        let name = "\(key).\(turn.serial % 2)"
        let axle = Point2D(x: geometry.frame.midX, y: win.midY)
        let angle: Float = turn.forward ? Self.stepAngle : -Self.stepAngle
        return [
            HistoryPart(name + HistoryGlideDrive.leaves, height: Self.height, tilt: angle, about: axle, depth: radius, opacity: 0, rolls: true) { out in
                emitDigits(&out, old) { turning.digits.contains($0) }
                if turning.unit { emitUnitDrum(&out, old) }
            },
            HistoryPart(name + HistoryGlideDrive.comes, height: Self.height, about: axle, depth: radius, opacity: 1, rolls: true) { out in
                emitDigits(&out, now) { turning.digits.contains($0) }
                if turning.unit { emitUnitDrum(&out, now) }
            }
        ]
    }
}
