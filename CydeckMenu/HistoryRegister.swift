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
    }

    struct Turn: Equatable, Sendable {
        fileprivate(set) var figure: Figure
        /// `nil` until the figure changes. Also `nil` when a text has no digit.
        fileprivate(set) var previous: String?
        fileprivate(set) var forward = true
        /// Counts the changes. Two pairs of layers take turns, so a change is always a pair that was not on the board.
        fileprivate(set) var serial = 0
    }

    private(set) var turns: [String: Turn] = [:]

    mutating func update(_ figures: [String: Figure]) {
        for (key, figure) in figures {
            guard var turn = turns[key] else { turns[key] = Turn(figure: figure); continue }
            guard turn.figure.text != figure.text else { continue }
            let old = turn.figure
            let rolls = [old.text, figure.text].allSatisfy { $0.contains(where: \.isNumber) }
            turn.previous = rolls ? old.text : nil
            (turn.forward, turn.serial, turn.figure) = (figure.value >= old.value, turn.serial + 1, figure)
            turns[key] = turn
        }
        turns = turns.filter { figures[$0.key] != nil }
    }

    /// Key of the register of a metric. The network has one for each direction.
    static func key(_ id: MetricID, _ row: Int = 0) -> String { id.rawValue + (row == 0 ? "" : ".\(row)") }
    static func key(fan index: Int) -> String { "fan.\(index)" }

    static func current(_ readings: CutawayReadings, _ sample: Snapshot?) -> [String: Figure] {
        var figures: [String: Figure] = [:]
        for id in MetricID.allCases {
            guard let metric = readings.components[id] else { continue }
            let rates = id == .network && metric.available ? metric.reading.split(separator: "\n").map(String.init) : []
            if rates.count == 2 {
                for (row, rate) in rates.enumerated() {
                    let speed = row == 0 ? sample?.network.receivedBytesPerSecond : sample?.network.sentBytesPerSecond
                    figures[key(id, row)] = Figure(text: rate.replacingOccurrences(of: " ", with: ""), value: speed ?? 0)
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

/// A figure on number wheels. Each digit has its own wheel and window, and so has the unit. A sign in front of the digits
/// never changes, so it is engraved. The wheels have a brass frame, or share the iron plate of a name.
struct HistoryRegister: Sendable {
    /// The three groups of characters of a figure.
    struct Parts: Equatable, Sendable {
        var sign = "", digits = "", unit = ""

        init(_ text: String) {
            let wheels = text.indices.filter { text[$0].isNumber || text[$0] == "." }
            // A dash stands on one wheel.
            guard let first = wheels.first, let last = wheels.last else { digits = text; return }
            (sign, digits, unit) = (String(text[..<first]), String(text[first...last]), String(text[text.index(after: last)...]))
        }
    }

    /// Places of the groups in the frame.
    private struct Layout {
        let parts: Parts
        let font: FontSpec, small: FontSpec
        let step: Float, sign: Float, unit: Float

        static let rim: Float = 1.1, bar: Float = 0.8

        init(_ text: String, size: Float) {
            func width(_ text: String, _ font: FontSpec) -> Float { text.isEmpty ? 0 : CoreTextMeasurer.shared.measure(text, font: font).width }
            parts = Parts(text)
            font = F.instrumentFont(size)
            small = F.instrumentFont(max(5, size * 0.8))
            step = width(parts.digits, font) / Float(max(1, parts.digits.count))
            sign = width(parts.sign, small)
            unit = parts.unit.isEmpty ? 0 : width(parts.unit, small) + 1
        }

        var digits: Float { step * Float(parts.digits.count) }
        var width: Float { 2 * Self.rim + sign + digits + (unit > 0 ? Self.bar + unit : 0) }
    }

    let key: String
    let text: String
    let box: Rect2D
    let color: ColorRGBA
    /// `false` when the wheels stand in the plate of a name (`HistoryFoundry.ironPlate`).
    let framed: Bool
    /// The change that the wheels show. `nil` prints the figure.
    let turn: HistoryFigures.Turn?

    private let layout: Layout
    private let alignment: TextAlignment

    /// The layers of the wheels stand just above the plate.
    static let height: Float = 0.8

    init(_ key: String, _ text: String, _ box: Rect2D, size: Float, color: ColorRGBA, alignment: TextAlignment = .center,
         framed: Bool = true, turn: HistoryFigures.Turn? = nil) {
        (self.key, self.text, self.box, self.color, self.alignment) = (key, text, box, color, alignment)
        self.framed = framed
        var size = size, layout = Layout(text, size: size)
        while size > 5.5, layout.width > box.width {
            size -= 0.5
            layout = Layout(text, size: size)
        }
        self.layout = layout
        var active = turn?.previous != nil && turn?.figure.text == text ? turn : nil
        if let previous = active?.previous {
            let old = Layout(previous, size: layout.font.size)
            let newWin = Self.windows(layout, box: box, alignment: alignment, fontSize: layout.font.size)
            let oldWin = Self.windows(old, box: box, alignment: alignment, fontSize: layout.font.size)
            let inside = Rect2D(x: Self.left(layout, box: box, alignment: alignment), y: newWin.digits.y - 0.9,
                                width: layout.width, height: newWin.digits.height + 1.8)
            let unitTurns = old.parts.unit != layout.parts.unit
            let digitsFit = old.parts.digits.count <= layout.parts.digits.count
                && oldWin.digits.x >= newWin.digits.x - 0.01 && oldWin.digits.maxX <= newWin.digits.maxX + 0.01
            let unitFits = !unitTurns || (oldWin.unit.x >= inside.x - 0.01 && oldWin.unit.maxX <= inside.maxX + 0.01)
            // Snap when the outgoing figure cannot fit in full inside the new frame, so no digit or unit is dropped.
            if old.parts.sign != layout.parts.sign || !digitsFit || !unitFits { active = nil }
        }
        self.turn = active
    }

    // MARK: - Layout

    private static func left(_ layout: Layout, box: Rect2D, alignment: TextAlignment) -> Float {
        alignment == .trailing ? box.maxX - layout.width : alignment == .leading ? box.x : box.midX - layout.width / 2
    }

    private func left(_ layout: Layout) -> Float { Self.left(layout, box: box, alignment: alignment) }

    /// Room of the digits and of the unit in a layout of this register. Both share the height of the frame.
    private static func windows(_ layout: Layout, box: Rect2D, alignment: TextAlignment, fontSize: Float) -> (digits: Rect2D, unit: Rect2D) {
        let height = min(box.height - 1.4, fontSize * 1.06), y = box.midY - height / 2
        let x = left(layout, box: box, alignment: alignment) + Layout.rim + layout.sign
        return (Rect2D(x: x, y: y, width: layout.digits, height: height),
                Rect2D(x: x + layout.digits + Layout.bar, y: y, width: layout.unit, height: height))
    }

    private func windows(_ layout: Layout) -> (digits: Rect2D, unit: Rect2D) {
        Self.windows(layout, box: box, alignment: alignment, fontSize: self.layout.font.size)
    }

    /// Room of the wheels with the brass around them.
    var frame: Rect2D {
        let window = windows(layout).digits
        return Rect2D(x: left(layout), y: window.y - 0.9, width: layout.width, height: window.height + 1.8)
    }

    /// The wheels that turn. Another number of digits or another unit moves all of them.
    private var turning: (digits: Set<Int>, unit: Bool) {
        guard let previous = turn?.previous else { return ([], false) }
        let old = Parts(previous), new = layout.parts, a = Array(old.digits), b = Array(new.digits)
        let all = old.unit != new.unit || a.count != b.count
        return (Set(b.indices.filter { all || a[$0] != b[$0] }), old.unit != new.unit)
    }

    // MARK: - Drawing

    /// The frame, its windows and every wheel that stands still.
    func draw(_ out: inout PrimitiveEmitter) {
        let (digits, unit) = windows(layout), frame = frame
        if framed {
            F.cast(&out, frame, cornerRadius: 1.4, height: 1.4)
            out.roundedRect(frame.expanded(0.4), fill: F.rivetShadow, cornerRadius: 1.8)
            out.roundedRect(frame, fill: F.brass, cornerRadius: 1.4, gradient: F.lit(F.brass, 0.4, 0.35))
        }
        for i in 0..<layout.parts.digits.count {
            window(&out, Rect2D(x: digits.x + Float(i) * layout.step + 0.25, y: digits.y, width: layout.step - 0.5, height: digits.height))
        }
        if layout.unit > 0 { window(&out, unit) }
        if layout.sign > 0 {
            text(&out, layout.parts.sign, layout.small, framed ? F.rivetShadow : F.parchment, Rect2D(x: digits.x - layout.sign, y: digits.y, width: layout.sign, height: digits.height))
        }
        let turning = turning
        print(&out, layout) { !turning.digits.contains($0) }
        if !turning.unit { printUnit(&out, layout) }
    }

    /// The rim of a wheel turns away from the eye at the top and at the bottom.
    private func window(_ out: inout PrimitiveEmitter, _ r: Rect2D) {
        let face = F.mix(F.castIron, F.walnut, 0.25), half = r.height / 2
        out.roundedRect(r.expanded(0.2), fill: F.rivetShadow, cornerRadius: 0.6)
        out.linearGradient(Rect2D(x: r.x, y: r.y, width: r.width, height: half), startColor: F.rivetShadow, endColor: face, angleRadians: .pi / 2)
        out.linearGradient(Rect2D(x: r.x, y: r.y + half, width: r.width, height: half), startColor: face, endColor: F.rivetShadow, angleRadians: .pi / 2)
    }

    private func text(_ out: inout PrimitiveEmitter, _ text: String, _ font: FontSpec, _ color: ColorRGBA, _ r: Rect2D) {
        // Spare room keeps rounding from cutting the text.
        out.emit(TextRun(text: text, frame: Rect2D(x: r.x - 0.5, y: r.y, width: r.width + 1, height: r.height), font: font, color: color, alignment: .center, lineLimit: 1))
    }

    /// Prints some digits in their places. The others leave a gap of one character.
    private func print(_ out: inout PrimitiveEmitter, _ layout: Layout, _ shows: (Int) -> Bool) {
        let shown = String(layout.parts.digits.enumerated().map { shows($0.offset) ? $0.element : " " }), r = windows(layout).digits
        guard shown.contains(where: { $0 != " " }) else { return }
        out.emit(TextRun(text: shown, frame: Rect2D(x: r.x, y: r.y, width: r.width + 1, height: r.height), font: layout.font, color: color,
                         alignment: .leading, lineLimit: 1))
    }

    private func printUnit(_ out: inout PrimitiveEmitter, _ layout: Layout) {
        if layout.unit > 0 { text(&out, layout.parts.unit, layout.small, color, windows(layout).unit) }
    }

    /// The wheels that come up and the wheels that leave. Each layer turns about the axle behind the windows.
    var parts: [HistoryPart] {
        guard let turn, let previous = turn.previous else { return [] }
        let turning = turning, new = windows(layout).digits, now = layout, inside = frame
        guard !turning.digits.isEmpty || turning.unit else { return [] }
        let old = Layout(previous, size: layout.font.size), sameLength = old.parts.digits.count == now.parts.digits.count
        let name = "\(key).\(turn.serial % 2)", axle = Point2D(x: inside.midX, y: new.midY), quarter: Float = turn.forward ? .pi / 2 : -.pi / 2
        return [
            HistoryPart(name + HistoryGlideDrive.leaves, height: Self.height, tilt: quarter, about: axle, depth: new.height / 2, opacity: 0, rolls: true) { out in
                print(&out, old) { sameLength ? turning.digits.contains($0) : true }
                if turning.unit { printUnit(&out, old) }
            },
            HistoryPart(name + HistoryGlideDrive.comes, height: Self.height, about: axle, depth: new.height / 2, rolls: true) { out in
                print(&out, now) { turning.digits.contains($0) }
                if turning.unit { printUnit(&out, now) }
            }
        ]
    }
}
