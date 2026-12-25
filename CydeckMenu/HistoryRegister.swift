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
        /// `nil` until the figure changes. Also `nil` when a text has no digit or the unit changes: the old digits never
        /// stood beside the new unit.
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
            let rolls = [old.text, figure.text].allSatisfy { $0.contains(where: \.isNumber) } && Self.unit(old.text) == Self.unit(figure.text)
            turn.previous = rolls ? old.text : nil
            (turn.forward, turn.serial, turn.figure) = (figure.value >= old.value, turn.serial + 1, figure)
            turns[key] = turn
        }
        turns = turns.filter { figures[$0.key] != nil }
    }

    /// Everything that is engraved beside the wheels.
    private static func unit(_ text: String) -> String { text.filter { !HistoryRegister.isWheel($0) } }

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

/// A figure on number wheels, one digit on each wheel. The unit is engraved beside the window.
struct HistoryRegister: Sendable {
    let key: String
    let text: String
    let box: Rect2D
    let color: ColorRGBA
    /// The change that the wheels show. `nil` prints the figure.
    let turn: HistoryFigures.Turn?

    private let font: FontSpec
    private let left: Float
    private let step: Float
    private let alignment: TextAlignment
    private var width: Float { step * Float(text.count) }

    /// The layers of the wheels stand just above the plate.
    static let height: Float = 0.8

    init(_ key: String, _ text: String, _ box: Rect2D, size: Float, color: ColorRGBA, alignment: TextAlignment = .center, turn: HistoryFigures.Turn? = nil) {
        (self.key, self.text, self.box, self.color, self.alignment) = (key, text, box, color, alignment)
        self.turn = turn?.previous != nil && turn?.figure.text == text ? turn : nil
        var font = F.instrumentFont(size)
        while font.size > 5.5, CoreTextMeasurer.shared.measure(text, font: font).width > box.width - 2 { font.size -= 0.5 }
        let width = CoreTextMeasurer.shared.measure(text, font: font).width
        self.font = font
        step = width / Float(max(1, text.count))
        left = alignment == .trailing ? box.maxX - width : alignment == .leading ? box.x : box.midX - width / 2
    }

    fileprivate static func isWheel(_ c: Character) -> Bool { c.isNumber || c == "." }

    /// Window over the wheels. `nil` for a text without digits.
    var window: Rect2D? {
        let wheels = Array(text).indices.filter { Self.isWheel(Array(text)[$0]) }, height = min(box.height, font.size * 1.06)
        guard let first = wheels.first, let last = wheels.last else { return nil }
        return Rect2D(x: left + Float(first) * step, y: box.midY - height / 2, width: Float(last - first + 1) * step, height: height)
    }

    /// Places of the wheels that turn. Another number of characters moves every wheel.
    private var turning: Set<Int> {
        guard let old = turn?.previous.map(Array.init) else { return [] }
        let new = Array(text)
        return Set(new.indices.filter { Self.isWheel(new[$0]) && (old.count != new.count || old[$0] != new[$0]) })
    }

    /// The window, the wheels and every character that stands still.
    func draw(_ out: inout PrimitiveEmitter) {
        if let window {
            out.roundedRect(window.expanded(0.9), fill: F.brass, cornerRadius: 1.4, gradient: F.lit(F.brass, 0.4))
            out.roundedRect(window.expanded(0.2), fill: F.rivetShadow, cornerRadius: 0.8)
            // The rim of a wheel turns away from the eye at the top and at the bottom.
            let face = F.mix(F.castIron, F.walnut, 0.25), half = window.height / 2
            for i in 0..<Int((window.width / step).rounded()) {
                let x = window.x + Float(i) * step + 0.35
                out.linearGradient(Rect2D(x: x, y: window.y, width: step - 0.7, height: half), startColor: F.rivetShadow, endColor: face, angleRadians: .pi / 2)
                out.linearGradient(Rect2D(x: x, y: window.y + half, width: step - 0.7, height: half), startColor: face, endColor: F.rivetShadow, angleRadians: .pi / 2)
            }
        }
        let turning = turning
        guard !turning.isEmpty else {
            return out.emit(TextRun(text: text, frame: box, font: font, color: color, alignment: alignment, lineLimit: 1))
        }
        print(&out, text, left: left) { !turning.contains($0) }
    }

    /// Prints some characters in their places. The others leave a gap of one character.
    private func print(_ out: inout PrimitiveEmitter, _ text: String, left: Float, _ shows: (Int) -> Bool) {
        let shown = String(text.enumerated().map { shows($0.offset) ? $0.element : " " })
        guard shown.contains(where: { $0 != " " }) else { return }
        out.emit(TextRun(text: shown, frame: Rect2D(x: left, y: box.y, width: step * Float(text.count) + 1, height: box.height), font: font, color: color,
                         alignment: .leading, lineLimit: 1))
    }

    /// The digits that come up and the digits that leave. Each layer turns about the axle behind the window.
    var parts: [HistoryPart] {
        guard let turn, let previous = turn.previous, let window, !turning.isEmpty else { return [] }
        let turning = turning, old = Array(previous), sameLength = previous.count == text.count
        let oldLeft = left + (alignment == .leading ? 0 : alignment == .trailing ? 1 : 0.5) * step * Float(text.count - previous.count)
        let name = "\(key).\(turn.serial % 2)", axle = Point2D(x: window.midX, y: window.midY), quarter: Float = turn.forward ? .pi / 2 : -.pi / 2
        return [
            HistoryPart(name + HistoryGlideDrive.leaves, height: Self.height, tilt: quarter, about: axle, depth: window.height / 2, opacity: 0, rolls: true) {
                print(&$0, previous, left: oldLeft) { i in
                    // A wheel that the shorter window no longer shows is gone at once.
                    let x = oldLeft + (Float(i) + 0.5) * step
                    return sameLength ? turning.contains(i) : Self.isWheel(old[i]) && x > window.x && x < window.maxX
                }
            },
            HistoryPart(name + HistoryGlideDrive.comes, height: Self.height, about: axle, depth: window.height / 2, rolls: true) {
                print(&$0, text, left: left) { turning.contains($0) }
            }
        ]
    }
}
