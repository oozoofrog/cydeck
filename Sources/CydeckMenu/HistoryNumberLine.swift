import Foundation
import Swiftal

/// Shapes units and signs as whole strings while indexing ASCII decimal digits by place value.
/// Optional `fixedIntegerSlots` reserves physically fixed leading blank slots so a counter bank
/// never teleports or changes width as integer digit counts change.
struct HistoryNumberLine {
    enum Part: Equatable {
        case blank(place: Int)
        case digit(Int, place: Int, magnitude: Int?)
        case unit(String)
        case legend(String)
    }

    let parts: [Part]
    let font: FontSpec
    let advances: [Float]
    let width: Float
    let unitSignature: String
    let precision: Int

    /// Physical telemetry units that occupy their own recessed mechanical unit shutter.
    static func isUnitToken(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        switch trimmed {
        case "%", "pp", "°C", "°F", "B", "KB", "MB", "GB", "TB",
             "B/s", "KB/s", "MB/s", "GB/s", "TB/s",
             "KiB/s", "MiB/s", "GiB/s", "kB/s",
             "RPM", "W", "GHz", "MHz", "µs", "ms", "mV", "V":
            return true
        default:
            return false
        }
    }

    init?(_ run: TextRun, fixedIntegerSlots: Int = 0) {
        guard !run.text.contains("···"), run.text != "SHA-256" else { return nil }
        let chars = Array(run.text)
        func digit(_ i: Int) -> Int? {
            guard chars.indices.contains(i), chars[i].isASCII else { return nil }
            return chars[i].wholeNumberValue
        }
        var tokens: [Part] = []
        var unitParts: [String] = []
        var firstPrecision = 0
        var i = 0, field = 0
        while i < chars.count {
            let start = i
            if digit(i) == nil {
                repeat { i += 1 } while i < chars.count && digit(i) == nil
                let text = String(chars[start..<i])
                if field > 0 && Self.isUnitToken(text) {
                    tokens.append(.unit(text))
                    unitParts.append(text.trimmingCharacters(in: .whitespaces))
                } else {
                    tokens.append(.legend(text))
                }
                continue
            }
            var decimal: Int?
            while i < chars.count {
                if digit(i) != nil { i += 1; continue }
                guard decimal == nil, digit(i + 1) != nil else { break }
                if chars[i] == "." { decimal = i }
                else if chars[i] != "," { break }
                i += 1
            }
            let value = Int(String(chars[start..<i].filter { $0.isNumber }))
            let integerDigits = chars[start..<(decimal ?? i)].filter { $0.isNumber }.count
            let fractionalDigits = decimal.map { chars[($0 + 1)..<i].filter { $0.isNumber }.count } ?? 0
            if field == 0 { firstPrecision = fractionalDigits }

            // Reserve leading blank leaves for fixed-width mechanical banks (first numeric field).
            let slotCount = field == 0 ? max(integerDigits, fixedIntegerSlots) : integerDigits
            var place = 3 + slotCount - 1 - field * 1_000
            if slotCount > integerDigits {
                for _ in 0..<(slotCount - integerDigits) {
                    tokens.append(.blank(place: place))
                    place -= 1
                }
            }
            for j in start..<i {
                if let d = digit(j) {
                    tokens.append(.digit(d, place: place, magnitude: value))
                    place -= 1
                } else {
                    tokens.append(.legend(String(chars[j])))
                }
            }
            field += 1
        }
        guard field > 0 else { return nil }
        parts = tokens
        unitSignature = unitParts.joined(separator: "|")
        precision = firstPrecision

        func measure(_ font: FontSpec) -> [Float] {
            tokens.map {
                switch $0 {
                case .digit, .blank: return font.size * 0.68
                case .unit(let text), .legend(let text):
                    return CoreTextMeasurer.shared.measure(text, font: font).width
                }
            }
        }
        var face = run.font
        var widths = measure(face)
        // CoreText rounds some glyph advances. Re-measure at the actual size.
        for _ in 0..<4 {
            let sum = widths.reduce(0, +)
            guard sum > run.frame.width, sum > 0 else { break }
            face.size *= max(0, run.frame.width - 0.25) / sum
            widths = measure(face)
        }
        font = face
        advances = widths
        width = widths.reduce(0, +)
    }
}
