import CydeckCore
import Foundation
import Swiftal

private typealias F = HistoryFoundry

/// Only the peak and the difference register come from the recording. The shaft,
/// cards and thermometer remain attached to the live instrument bus.
struct HistoryCPUEngine {
    struct Bank {
        let name: String
        let count: Int
        let percent: Double?
        var efficiency: Bool { name == "E-CORE" }
        func columns(in width: Float) -> Int { min(max(0, count), Int((width - 8)/3.6)) }
        var label: String { name + " " + (percent.map { String(format: "%.0f%%", $0) } ?? "—") }
        var lift: Float { Float(min(1, max(0, (percent ?? 0) / 100))) }
    }

    struct Layout {
        let size: Size2D
        let barrel, counter, rack, drum, cards, dial: Rect2D
        static func barrelHeight(_ height: Float) -> Float { min(60, height * 0.24) - 3 }
        static func shaftY(_ height: Float) -> Float { barrelHeight(height) - 17 }
        var shaftY: Float { Self.shaftY(size.height) }
        init(width w: Float, height h: Float) {
            size = .init(width: w, height: h)
            let top = Self.barrelHeight(h) + 3
            let middle = max(80, min(h * 0.36, 99))
            let split = w - 104
            barrel = .init(x: 0, y: 0, width: w, height: top - 3)
            counter = .init(x: 1, y: top, width: split - 1, height: middle * 0.56)
            rack = .init(x: 1, y: counter.maxY + 3, width: split - 1, height: middle * 0.44 - 3)
            drum = .init(x: w - 98, y: top + (middle - 80)/2, width: 98, height: 80)
            let bottom = top + middle + 5
            let diameter = min(h - bottom - 1, 96)
            cards = .init(x: 1, y: bottom, width: w - diameter - 9, height: h - bottom - 1)
            dial = .init(x: w - diameter - 1, y: cards.midY - diameter/2, width: diameter, height: diameter)
        }
    }

    let layout: Layout
    let banks: [Bank]
    let reading: String
    let split: (user: Double, system: Double)?
    let loads: [Double?]
    let cores: Int
    let temperature: Double?
    let powerWatts: Double?
    let cpuLoadFraction: Double
    let heatFraction: Double
    let contrast = HistoryRenderMode.increaseContrast
    let reduced: Bool
    let cutoff: Bool
    let mode, interval, live, pinnedLabel, peakLabel: String
    let pinned: Bool

    init(sample: Snapshot?, plot: HistoryPlot, width: Float, height: Float, reduced: Bool = false) {
        layout = Layout(width: width, height: height)
        let cpu = sample?.isAvailable("cpu") == true ? sample?.cpu : nil
        cores = max(0, sample?.cpu.logicalCores ?? 0)
        if let p = cpu?.pCorePercent, let e = cpu?.eCorePercent {
            banks = [Bank(name: "P-CORE", count: cpu?.pCoreCount ?? 0, percent: p),
                     Bank(name: "E-CORE", count: cpu?.eCoreCount ?? 0, percent: e)]
        } else {
            banks = [Bank(name: "CPU", count: cores, percent: cpu?.usagePercent)]
        }
        let d = plot.display
        pinned = d.pinned != nil
        let value = pinned ? plot.primary.reading(d.bin)?.peak : cpu?.usagePercent
        reading = value.map { String(format: "%.1f%%", $0) } ?? "—"
        split = pinned ? nil : cpu.map { ($0.userPercent, $0.systemPercent) }
        let queue = sample?.isAvailable("loadAverage") == true ? sample?.cpu : nil
        loads = [queue?.loadAverage1m, queue?.loadAverage5m, queue?.loadAverage15m]
        temperature = sample?.sensors?.cpuTempCelsius.flatMap { $0.isFinite ? $0 : nil }
        powerWatts = sample?.sensors?.systemWatts.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let rawLoad = (cpu?.usagePercent ?? 0) / 100
        cpuLoadFraction = rawLoad.isFinite ? min(1, max(0, rawLoad)) : 0
        let sensorHeat = CutawayReadings.heatFraction(celsius: temperature, thermalState: sample?.thermalState)
        heatFraction = HistoryPhysicalLoad.effectiveHeat(sensorHeat: sensorHeat, load: cpuLoadFraction)
        self.reduced = reduced
        cutoff = (temperature ?? 0) >= 90 || sample?.thermalState == "serious" || sample?.thermalState == "critical"
        live = L10n.text("history.live")
        pinnedLabel = L10n.text("history.pinned")
        peakLabel = L10n.text("history.peak")
        mode = pinned ? pinnedLabel + " · " + peakLabel : live
        interval = plot.interval
    }

    var temperatureLabel: String { temperature.map { String(format: "%.0f°C", $0) } ?? "—" }
    func cardLabel(_ i: Int) -> String {
        ["1m ", "5m ", "15m "][i] + (loads[i].map { String(format: "%.1f", $0) } ?? "—")
    }
    var summary: String {
        var labels = [mode, interval, "CPU " + reading]
        if let split { labels.append(String(format: "USER %.1f%%, SYS %.1f%%", split.user, split.system)) }
        labels += [live] + banks.map(\.label) + loads.indices.map(cardLabel) + [temperatureLabel]
        return labels.joined(separator: ", ")
    }

    // These ranks share the transformer's telescoping drawer mounts.
    enum Part: Int, CaseIterable { case barrel = 0, counter = 2, rack = 3, cards = 5, thermometer = 6 }

    func part(_ part: Part) -> AnySwiftalView {
        let size = layout.size
        switch part {
        case .barrel:
            return AnySwiftalView(barrel)
        case .counter:
            return AnySwiftalView(HistoryCounter(id: "record", size: size, fixedIntegerSlots: 3) { out in
                let box = layout.counter
                F.rivetedPlate(&out, box, bevel: F.brassDark, rivetRadius: 1.3)
                out.emit(TextRun(text: reading, frame: box.expanded(-6),
                                 font: F.instrumentFont(min(40, box.height * 0.72)),
                                 color: F.ivory, alignment: .center, lineLimit: 1))
            }.frame(width: size.width, height: size.height))
        default:
            return AnySwiftalView(Canvas(size: size) { frame, out in
                var ink = PrimitiveEmitter(bounds: .init(width: size.width, height: size.height))
                switch part {
                case .rack: differential(&ink, layout.rack)
                case .cards: magazines(&ink, layout.cards)
                case .thermometer: thermometer(&ink, layout.dial)
                default: break
                }
                out.emitTranslated(ink, dx: frame.x, dy: frame.y)
            }.frame(width: size.width, height: size.height))
        }
    }

    private var barrel: some SwiftalView {
        let size = layout.size
        let y = layout.shaftY
        let width = (size.width - 30) / Float(banks.count)
        let temper = HistoryPhysicalLoad.temperColor(heat: heatFraction, highContrast: contrast)
        let alpha: Float = contrast ? 0.55 : 1
        let watts = Float(HistoryPhysicalLoad.powerFraction(powerWatts))
        let heat = heatFraction
        let load = cpuLoadFraction
        let isReduced = reduced
        return ZStack(alignment: .topLeading) {
            Canvas(size: size) { f, out in
                let axis = f.y + y
                HistoryChassis.rod(&out, .init(x: f.x, y: axis), .init(x: f.maxX - 3, y: axis), gauge: 6)
                if heat > 0 {
                    out.stroke(.init(x: f.x + 12, y: axis), .init(x: f.maxX - 12, y: axis),
                               temper.opacity(Float(0.28 + 0.42 * heat) * alpha), 2.2)
                }
                for x in [f.x + 8, f.maxX - 8] {
                    F.rivetedPlate(&out, .init(x: x - 5, y: axis - 15, width: 10, height: 30),
                                   fill: F.brassDark, doubleHairline: false)
                    // Subtle copper commutator brush glow at the journal housings.
                    if watts > 0 {
                        out.disk(.init(x: x, y: axis), 6.2, F.copper.opacity(watts * 0.6 * alpha))
                        out.disk(.init(x: x, y: axis), 4.6, F.amber.opacity(watts * 0.74 * alpha))
                    }
                    HistoryChassis.jewel(&out, .init(x: x, y: axis), 4)
                }
                for (i, bank) in banks.enumerated() {
                    let mid = f.x + 15 + width * (Float(i) + 0.5)
                    let box = Rect2D(x: mid - width/2 + 1, y: f.y + 1, width: width - 2, height: 13)
                    out.chamferRect(box, cut: 3, fill: F.parchment, border: F.brass, borderWidth: 1)
                    let base = axis - 14.4
                    HistoryChassis.rod(&out, .init(x: box.x, y: base), .init(x: box.maxX, y: base), gauge: 1.6)
                    if heat > 0 {
                        out.stroke(.init(x: box.x + 2, y: base), .init(x: box.maxX - 2, y: base),
                                   temper.opacity(Float(0.35 + 0.45 * heat) * alpha), 1.0)
                    }
                    // Contact-tangent friction micro-sparks strictly along the cam rocker rail.
                    if load >= 0.25 {
                        let stress = min(1, (load - 0.25) / 0.73)
                        let rate: Float = isReduced ? 0 : GPUMotionClock.quantize(rate: 0.95 + stress * 1.25)
                        for k in 0..<2 {
                            let sx = box.x + (k == 0 ? box.width * 0.28 : box.width * 0.72)
                            out.flowPoint(at: .init(x: sx, y: base),
                                          travel: SIMD2(k == 0 ? -9 : 9, -2.5),
                                          rate: rate,
                                          phase: Float(i) * 0.4 + Float(k) * 0.5,
                                          color: (stress > 0.5 ? F.amber : F.brassBright).opacity(Float(0.28 + 0.7 * stress) * alpha),
                                          diameter: 1.1 + Float(stress) * 0.6, trail: 0.16)
                        }
                    }
                    let n = bank.columns(in: width)
                    for j in 0..<n {
                        let x = mid - width/2 + 4 + (Float(j) + 0.5) * (width - 8) / Float(n)
                        HistoryChassis.rod(&out, .init(x: x, y: box.maxY), .init(x: x - 1.6, y: base), gauge: 2.1)
                        F.rivet(&out, at: .init(x: x - 1.6, y: base), radius: 1, cap: F.brass)
                    }
                    let label = pinned ? live + " " + bank.label : bank.label
                    out.sheetText(label, Rect2D(x: box.x + 5, y: box.y, width: box.width - 10, height: box.height), F.instrumentFont(10), F.sootCharcoal, alignment: .center)
                    for x in [box.x + 3, box.maxX - 3] {
                        F.rivet(&out, at: .init(x: x, y: box.midY), radius: 0.9, cap: F.brass)
                    }
                }
            }
            Scene3D(id: "his.spindle.record.barrel") { frame in
                mechanism(frame, cams: false)
            }.frame(width: size.width, height: size.height)
            Scene3D(id: "his.mill.cams") { frame in
                mechanism(frame, cams: true)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    static let studRows = 8

    /// Eight stud rows per revolution. A rocker for each column rides a matching
    /// eccentric at eight times shaft speed. Opposing pins keep the pivot centered.
    private func mechanism(_ f: Rect2D, cams: Bool) -> Mesh3D {
        var mesh = Mesh3D()
        let width = (f.width - 30) / Float(banks.count)
        let y = f.y + layout.shaftY
        for (i, bank) in banks.enumerated() {
            let x = f.x + 15 + Float(i) * width
            let n = bank.columns(in: width)
            let pitch = (width - 8) / Float(max(1, n))
            if !cams {
                let temper = HistoryPhysicalLoad.temperColor(heat: heatFraction, highContrast: contrast)
                mesh.millCylinder(x, x + width, y, 11, temper: temper)
                for edge in [x, x + width - 4] {
                    mesh.millCylinder(edge, edge + 4, y, 12.8, collar: true, temper: temper)
                }
            }
            for j in 0..<n {
                let cx = x + 4 + pitch * (Float(j) + 0.5)
                let phase = Float(j % 5) * 2 * .pi / Float(5 * Self.studRows)
                let lift = bank.lift
                if cams {
                    let pivot = SIMD3(cx - 1.6, y - 14.4, 0)
                    let angle = phase * Float(Self.studRows)
                    let throwRadius = 0.65 + 1.05 * lift
                    let end = pivot + SIMD3(2.5, -cos(angle) * throwRadius, -sin(angle) * throwRadius)
                    mesh.millLever(pivot, end)
                } else {
                    for k in 0..<Self.studRows {
                        let a = phase + Float(k) * 2 * .pi / Float(Self.studRows)
                        let normal = SIMD3<Float>(0, cos(a), sin(a))
                        let head = SIMD3(cx, y, 0) + normal * (12.1 + lift * 1.9)
                        mesh.millPin(head, normal, radius: bank.efficiency ? 1.12 : 1.64,
                                     length: 1.7 + lift * 1.9, efficiency: bank.efficiency)
                    }
                }
            }
        }
        return mesh
    }
}

private extension Mesh3D {
    mutating func millCylinder(_ x: Float, _ end: Float, _ y: Float, _ r: Float, collar: Bool = false, temper: ColorRGBA? = nil) {
        let rim = temper ?? F.brass
        let band: [ColorRGBA] = collar ? [F.brassDark, rim, F.brassBright, F.castIron] :
            [F.brassDark, rim, F.brass, F.parchment, F.brass, rim, F.walnut]
        for i in 0...32 {
            let a = Float(i) * .pi / 16
            let normal = SIMD3<Float>(0, cos(a), sin(a))
            let pos = SIMD3(x, y, 0) + normal * r
            for (j, color) in band.enumerated() {
                let u = Float(j)/Float(band.count - 1)
                let p = pos + SIMD3((end - x) * u, 0, 0)
                vertices.append(Vertex3D(position: p, normal: normal, color: color, emissive: 0.32))
                if i > 0 && j > 0 {
                    let d = UInt32(vertices.count - 1), b = d - UInt32(band.count)
                    indices += [b-1, b, d, b-1, d, d-1]
                }
            }
        }
    }

    mutating func millPin(_ p: SIMD3<Float>, _ n: SIMD3<Float>, radius r: Float, length: Float, efficiency: Bool) {
        let rim = efficiency ? F.verdigris : F.brassDark
        let cap = efficiency ? F.verdigris : F.brassDark
        let base = UInt32(vertices.count)
        vertices.append(Vertex3D(position: p + n * 0.4, normal: n, color: efficiency ? F.verdigrisBright : F.ivory, emissive: 0.75))
        for i in 0...8 {
            let a = Float(i) * .pi/4
            let side = SIMD3(cos(a), -n.z * sin(a), n.y * sin(a))
            let tip = p + side * r
            vertices.append(Vertex3D(position: tip, normal: n, color: cap, emissive: 0.5))
            vertices.append(Vertex3D(position: tip - n * length, normal: side, color: rim))
            if i > 0 {
                let d = UInt32(vertices.count - 1)
                indices += [base, d-3, d-1, d-3, d-2, d, d-3, d, d-1]
            }
        }
    }

    mutating func millLever(_ a: SIMD3<Float>, _ b: SIMD3<Float>) {
        let offset = SIMD3<Float>(0, 0.7, 0)
        let depth = SIMD3<Float>(0, 0, 0.7)
        let edges = [offset, depth, -offset, -depth, offset]
        for (u, v) in zip(edges, edges.dropFirst()) {
            facet(a + u, b + u, b + v, a + v, F.brass)
        }
        millPin(b, SIMD3(0, 0, 1), radius: 0.95, length: 1, efficiency: false)
    }
}

private extension PrimitiveEmitter {
    mutating func stroke(_ a: Point2D, _ b: Point2D, _ color: ColorRGBA, _ width: Float) {
        line(from: a, to: b, color: color, width: width, glow: 0)
    }

    mutating func disk(_ c: Point2D, _ radius: Float, _ color: ColorRGBA) {
        circle(.init(x: c.x - radius, y: c.y - radius, width: 2*radius, height: 2*radius), fill: color)
    }

    mutating func bezel(_ c: Point2D, _ r: Float, face: ColorRGBA) {
        disk(c, r, F.rivetShadow)
        disk(c, r - 0.8, F.brassDark)
        disk(.init(x: c.x, y: c.y - 0.6), r - 1.6, F.brass)
        disk(c, r - 2.5, F.parchment)
        disk(c, r - 3.2, F.walnut)
        disk(c, r - 4.3, face)
    }
}

private func polar(_ c: Point2D, _ r: Float, _ angle: Float) -> Point2D {
    .init(x: c.x + r * cos(angle), y: c.y + r * sin(angle))
}

extension HistoryCPUEngine {
    private func differential(_ out: inout PrimitiveEmitter, _ f: Rect2D) {
        let c = Point2D(x: f.midX, y: f.midY)
        let radius = min(16, f.height/2 - 4)
        let pitch = 2 * Float.pi * radius / 18
        let balance = split.map { Float(($0.user - $0.system)/max(1, $0.user + $0.system)) }
        let angle = (balance ?? 0) * 1.18
        F.rivetedPlate(&out, f, doubleHairline: false, rivets: false)
        for side: Float in [-1, 1] {
            let y = c.y + side * radius
            let metal = balance == nil ? F.agedInk : side < 0 ? F.brass : F.verdigrisBright
            out.stroke(.init(x: f.x + 4, y: y), .init(x: f.maxX - 4, y: y), metal, 2.6)
            let offset = (-side * radius * angle).truncatingRemainder(dividingBy: pitch)
            for i in -24...24 {
                let x = c.x + Float(i) * pitch + offset + pitch/2
                guard x >= f.x + 4, x <= f.maxX - 4 else { continue }
                out.stroke(.init(x: x, y: y), .init(x: x, y: y - side * 2.5), metal, pitch * 0.46)
            }
        }
        for i in 0..<18 {
            let a = angle - .pi/2 + Float(i) * .pi/9
            out.stroke(polar(c, radius - 4, a), polar(c, radius, a), F.brass, pitch * 0.48)
        }
        out.disk(c, radius - 1, F.walnut)
        out.disk(c, radius - 2, F.parchment)
        out.disk(c, radius - 3, F.brass)
        let labels = split.map { [String(format: "USER %.0f%%", $0.user), String(format: "SYS %.0f%%", $0.system)] }
            ?? (pinned ? [pinnedLabel, peakLabel] : ["USER —", "SYS —"])
        let w = f.width/2 - radius - 3
        for i in 0..<2 {
            let box = Rect2D(x: i == 0 ? f.x + 3 : c.x + radius, y: c.y - 6, width: w, height: 12)
            out.sheetText(labels[i], box, F.instrumentFont(10), F.ivory, alignment: .center)
        }
        if balance != nil {
            out.stroke(polar(c, -radius * 0.38, angle - .pi/2), polar(c, radius - 3, angle - .pi/2), F.sootCharcoal, 2)
        } else {
            out.stroke(polar(c, -6, 0), polar(c, 6, 0), F.sootCharcoal, 2)
        }
        F.rivet(&out, at: c, radius: 2, cap: balance == nil ? F.rustRed : F.copper)
    }

    private func magazines(_ out: inout PrimitiveEmitter, _ f: Rect2D) {
        F.rivetedPlate(&out, f, bevel: F.brassDark, rivetRadius: 1.3)
        let width = (f.width - 10) / 3
        for i in loads.indices {
            let x = f.x + 5 + width * Float(i)
            let bottom = f.maxY - 6
            let fraction = cores > 0 ? min(1, max(0, Float(loads[i] ?? 0)/Float(cores))) : 0
            let rise = (f.height - 43) * fraction
            let top = bottom - rise - 15
            let pivot = Point2D(x: x + width - 4, y: f.y + 8)
            let foot = Point2D(x: x + width * 0.31, y: top - 2)
            HistoryChassis.rod(&out, pivot, .init(x: pivot.x, y: bottom), gauge: 2.8)
            let joint = Point2D(x: foot.x, y: pivot.y + 12 - fraction * 10)
            HistoryChassis.rod(&out, joint, foot, gauge: 2.9)
            HistoryChassis.rod(&out, pivot, joint, gauge: 5)
            F.rivet(&out, at: joint, radius: 1.7, cap: F.brass)
            F.rivet(&out, at: pivot, radius: 2, cap: F.brass)
            F.rivet(&out, at: foot, radius: 1.6, cap: F.brass)
            let label = Rect2D(x: x + 1, y: top, width: width - 2, height: 14)
            for j in 0..<Int(ceil(rise/2.6)) {
                let y = bottom - Float(j) * 2.6
                out.roundedRect(.init(x: label.x, y: y - 2.6, width: label.width, height: 2.4),
                                fill: j.isMultiple(of: 3) ? F.agedInk : F.parchment, cornerRadius: 0.7)
                for k in 0..<7 where (k * 3 + j + i) % 5 < 2 {
                    let pos = Point2D(x: label.x + label.width * Float(k + 1)/8, y: y - 1.4)
                    out.disk(pos, 0.7, F.castIron)
                }
            }
            out.chamferRect(label, cut: 2, fill: F.parchment)
            out.sheetText(cardLabel(i), label, F.instrumentFont(10), F.sootCharcoal, alignment: .center)
        }
        if pinned {
            let plaque = Rect2D(x: f.midX - 20, y: f.y + 3, width: 40, height: 11)
            out.chamferRect(plaque, cut: 2, fill: F.castIron)
            out.sheetText(live, plaque, F.labelFont(9), F.ivory, alignment: .center)
        }
    }

    private func thermometer(_ out: inout PrimitiveEmitter, _ f: Rect2D) {
        let c = Point2D(x: f.midX, y: f.midY)
        let r = f.height/2
        out.bezel(c, r, face: temperature == nil ? F.castIron : F.parchment)
        guard let temperature else {
            for i in 0..<8 {
                F.rivet(&out, at: polar(c, r - 9, Float(i) * .pi/4), radius: 2.1, cap: F.brass)
            }
            out.sheetText("—", f, F.instrumentFont(18), F.ivory, alignment: .center)
            return
        }
        let t = min(1, max(0, Float(temperature - 20)/85))
        let ribbon = cutoff ? F.rustRed : temperature >= 75 ? F.amber : F.copper
        let sweep = Float.pi * 1.52
        let start = (Float.pi - sweep)/2 + .pi
        let hand = start + sweep * t
        for i in 0...60 {
            let a = start + sweep * Float(i)/60
            let major = i.isMultiple(of: 5)
            out.stroke(polar(c, r - 6, a), polar(c, r - (major ? 11 : 8), a),
                       i > 49 ? F.rustRed : F.castIron, major ? 1.1 : 0.55)
        }
        let turns = 4 + 3 * t
        let steps = Int(turns * 36)
        var coil: [Point2D] = [c]
        for j in 1...steps {
            let u = Float(j)/Float(steps)
            let a = hand - (1 - u) * turns * 2 * .pi
            coil.append(polar(c, 2 + u * (r - 14), a))
        }
        for (width, color) in [(Float(2.4), F.castIron), (1.5, ribbon), (0.38, F.parchment)] {
            for (a, b) in zip(coil, coil.dropFirst()) { out.stroke(a, b, color, width) }
        }
        let pinAngle = cutoff ? hand : start + sweep
        let pin = polar(c, r - (cutoff ? 9 : 7), pinAngle)
        out.stroke(polar(c, r - 5, pinAngle), pin, F.rustRed, 2.2)
        out.stroke(polar(c, -r * 0.38, hand), polar(c, r - 9, hand), F.sootCharcoal, 2.7)
        out.stroke(c, polar(c, r - 10, hand), F.brass, 0.9)
        F.rivet(&out, at: pin, radius: cutoff ? 3.2 : 1.9, cap: F.rustRed)
        F.rivet(&out, at: c, radius: 3.3, cap: F.brass)
        let badge = Rect2D(x: c.x - 19, y: f.maxY - 21, width: 38, height: 13)
        out.chamferRect(badge, cut: 3, fill: cutoff ? F.rustRed : F.ivory, border: F.brassDark, borderWidth: 0.8)
        out.sheetText(temperatureLabel, badge, F.instrumentFont(11), cutoff ? F.ivory : F.sootCharcoal, alignment: .center)
    }
}

extension HistoryCPUEngine {
    static func boardAngle(_ fraction: Float) -> Float { (fraction - 0.5) * .pi }

    /// Keep the moving pointer above the numeral window, including at both stops.
    static func boardDial(_ f: Rect2D) -> (center: Point2D, radius: Float) {
        let r = min(f.height/2 - 0.6, f.width * 0.225)
        return (.init(x: f.midX, y: f.midY - 3), r)
    }

    static func chronometer(_ out: inout PrimitiveEmitter, _ f: Rect2D, title: String, value: String,
                            temp: String?, level: Float, hot: Bool, needle: Bool, clusters: Bool) {
        let dial = boardDial(f)
        let c = Point2D(x: f.midX, y: f.midY)
        let r = dial.radius
        let w = f.width/2 - r
        for i in 0..<2 {
            let x = i == 0 ? f.x + 2 : f.midX + r - 1
            let y = f.midY - 3
            let h = min(9, f.height * 0.21)
            for (j, color) in [F.walnut, F.brassDark, F.brass, F.parchment, F.brass, F.brassDark].enumerated() {
                let row = y - h + 2 * h * Float(j)/6
                out.roundedRect(.init(x: x, y: row, width: w - 1, height: h/3 + 0.3), fill: color)
            }
            for j in 0..<3 {
                for k in 0..<4 {
                    let p = Point2D(x: x + (Float(k) + 0.6) * (w - 2)/4, y: y + Float(j - 1)*h*0.61)
                    F.rivet(&out, at: p, radius: 0.87, cap: i == 1 && clusters ? F.verdigris : F.brass)
                }
            }
            let edge = i == 0 ? x + 1 : x + w - 2
            HistoryChassis.rod(&out, .init(x: edge, y: y - h), .init(x: edge, y: y + h), gauge: 2)
        }
        out.bezel(c, r, face: F.ivory)
        for j in 0...24 {
            let a = boardAngle(Float(j)/24) - .pi/2
            out.stroke(polar(c, r - 4.5, a), polar(c, r - (j.isMultiple(of: 4) ? 7 : 5.5), a), F.castIron, 0.65)
        }
        let left = Rect2D(x: f.x + 1, y: min(f.maxY - 12, f.midY + 6), width: w - 1, height: 10)
        let right = Rect2D(x: f.maxX - w, y: left.y, width: w - 1, height: 10)
        for plate in [left, right] { out.chamferRect(plate, cut: 1, fill: F.sootCharcoal) }
        out.sheetText(title, left, F.displayFont(9), F.ivory, alignment: .center)
        let window = Rect2D(x: c.x - 14, y: c.y + 2, width: 28, height: 10)
        out.chamferRect(window, cut: 2, fill: F.ivory, border: F.brass, borderWidth: 0.65)
        out.sheetText(temp ?? "—", window, F.instrumentFont(8.5), F.sootCharcoal, alignment: .center)
        out.sheetText(value, right, F.instrumentFont(10), hot ? F.amber : F.ivory, alignment: .center)
        if needle {
            F.bourdonNeedle(&out, center: dial.center, radius: r * 0.61, angle: boardAngle(level), hot: hot)
        }
    }
}

/// The screw belongs to the strip's scrolling coordinate space. The follower
/// and the cursor use the same bin midpoint even on the first and last slats.
struct HistoryLeadScrew: SwiftalView {
    let height: Float
    let index: Int
    var reach: Float = 1
    var load: Float = 0
    var heat: Float = 0
    var reduced: Bool = false
    private let contrast = HistoryRenderMode.increaseContrast
    var cursor: Float {
        HistorySheet.cursorY(index, height: height)
    }
    var body: some SwiftalView {
        let width = HistorySheet.gutter
        let size = Size2D(width: width, height: height)
        let top = HistorySheet.margin - 5
        let length = height - 2*top
        let axis = HistorySheet.readingTop + HistoryCPUEngine.Layout.shaftY(HistorySheet.readingHeight(height))
        let effHeat = HistoryPhysicalLoad.effectiveHeat(sensorHeat: Double(heat), load: Double(load))
        let temper = HistoryPhysicalLoad.temperColor(heat: effHeat)
        let alpha: Float = contrast ? 0.55 : 1
        return ZStack(alignment: .topLeading) {
            Scene3D(id: "his.mill.screw") { f in
                HistoryMechanism.helicalWorm(origin: .init(x: f.midX, y: f.y + top), length: length,
                                             vertical: true, turns: Int(length/4), radius: 2.65, palette: .brass)
            }.frame(width: width, height: height)
            Surface3D(id: "his.mill.carriage", transform: .init(translation: SIMD3(0, 0, 6))) {
                Canvas(size: size) { f, out in
                    for y in [f.y + top, f.maxY - top] {
                        HistoryChassis.journal(&out, .init(x: f.midX, y: y), 4)
                    }
                    let drive = Point2D(x: f.midX, y: f.y + axis)
                    HistoryChassis.rod(&out, drive, .init(x: f.maxX, y: drive.y), gauge: 4)
                    let carriage = Rect2D(x: f.x + 0.8, y: f.y + cursor - 6, width: width - 1.6, height: 12)
                    out.chamferRect(carriage, cut: 2, fill: F.brass, border: temper, borderWidth: 1)
                    out.stroke(.init(x: f.x, y: carriage.midY), .init(x: f.midX, y: carriage.midY), F.copper, 3)
                    F.rivet(&out, at: .init(x: f.midX, y: carriage.midY), radius: 2, cap: temper)
                    if load >= 0.25 {
                        let stress = min(1, (load - 0.25) / 0.73)
                        let rate: Float = reduced ? 0 : GPUMotionClock.quantize(rate: Double(1.0 + stress * 1.1))
                        out.flowPoint(at: .init(x: f.midX, y: carriage.midY),
                                      travel: SIMD2(0, -8 - stress * 5),
                                      rate: rate, phase: 0.3,
                                      color: F.amber.opacity((0.28 + 0.7 * stress) * alpha),
                                      diameter: 1.1 + stress * 0.6, trail: 0.16)
                    }
                }.frame(width: width, height: height)
            }.frame(width: width, height: height)
            Surface3D(id: "his.mill.bevel", transform: .init(translation: SIMD3(0, 0, 5), anchor: SIMD3(0.5, axis/height, 0))) {
                Canvas(size: size) { f, out in
                    HistoryChassis.dial(&out, center: .init(x: f.midX, y: f.y + axis), radius: 4.4, angle: 0)
                }
            }.frame(width: width, height: height)
        }.frame(width: width, height: height).opacity(reach)
    }
}

#if DEBUG
import AppKit
import protocol SwiftUI.View

@MainActor
private enum HistoryCPUPreviewFixtures {
    static func panelState(width: CGFloat = 360, pinned: Int? = nil, language: L10n.Language = .ko,
                           intel: Bool = false, hot: Bool = false) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .his
        guard var sample = screen.sample else { throw CocoaError(.fileReadUnknown) }
        sample.cpu.usagePercent = hot ? 100 : 64.2
        sample.cpu.userPercent = hot ? 80 : 48
        sample.cpu.systemPercent = hot ? 20 : 16.2
        sample.cpu.pCorePercent = intel ? nil : (hot ? 100 : 74)
        sample.cpu.eCorePercent = intel ? nil : (hot ? 100 : 31)
        sample.cpu.loadAverage1m = 4.2
        sample.cpu.loadAverage5m = 3.8
        sample.cpu.loadAverage15m = 3.1
        sample.sensors?.cpuTempCelsius = intel ? nil : (hot ? 99 : 68)
        sample.thermalState = hot ? "critical" : "nominal"
        screen.sample = sample
        let points = (0..<30).map { i in
            var point = HistoryPoint(snapshot: sample)
            point.t = Date(timeIntervalSince1970: Double(i * 30 + 10))
            point.cpuPercent = Double((i * 13) % 100)
            point.gpuPercent = Double((i * 7) % 100)
            point.memoryPressure = i == 14 ? "critical" : i == 15 ? "warning" : "normal"
            return point
        }
        let window = HistoryWindow(points: points, span: .quarterHour, through: Date(timeIntervalSince1970: 895))
        return SwiftalPanelState(data: PanelData(screen), theme: Theme(),
                                 size: CGSize(width: width, height: S.panelHeight),
                                 history: HistoryDisplay(window: window, pinned: pinned), language: language)
    }

    static func hostPanel(width: CGFloat = 360, pinned: Int? = nil, language: L10n.Language = .ko,
                          intel: Bool = false, hot: Bool = false) -> NSView {
        do {
            let state = try panelState(width: width, pinned: pinned, language: language, intel: intel, hot: hot)
            let root = SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
            let size = Size2D(width: Float(width), height: Float(S.panelHeight))
            return try renderCanvasHost(root: root, viewport: size)
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }

    static func hostHUD() -> NSView {
        do {
            let state = try panelState()
            let presentation = OverlayPresentation(screen: state.data.screen, agentActiveRecently: false,
                                                   options: .init(), panelWidth: 360)
            let hud = SwiftalOverlayState(presentation: presentation, theme: Theme(), language: .ko)
            return try renderCanvasHost(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport)
        } catch {
            return NSTextField(wrappingLabelWithString: error.localizedDescription)
        }
    }

    private static func renderCanvasHost<V: SwiftalView>(root: V, viewport: Size2D) throws -> NSView {
        let host = try SwiftalHostView(root: root, clearColor: .clear, context: SwiftalMetalContext.shared())
        // Canvas can capture the view before its Metal layer presents a frame.
        let scene = host.engine.buildSceneSync(viewport: viewport, scale: 2)
        let image = try host.metalView.renderer.renderOffscreen(scene: scene)
        host.wantsLayer = true
        host.layer?.contents = image
        return host
    }
}

#Preview("Swiftal · CPU 실시간 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    HistoryCPUPreviewFixtures.hostPanel()
}

#Preview("Swiftal · CPU 구간 고정 (360pt)", traits: .fixedLayout(width: 360, height: 690)) {
    HistoryCPUPreviewFixtures.hostPanel(pinned: 14)
}

#Preview("Swiftal · CPU 과열 (99°C)", traits: .fixedLayout(width: 360, height: 690)) {
    HistoryCPUPreviewFixtures.hostPanel(hot: true)
}

#Preview("Swiftal · CPU Intel · 무센서", traits: .fixedLayout(width: 360, height: 690)) {
    HistoryCPUPreviewFixtures.hostPanel(intel: true)
}

#Preview("Swiftal · CPU 320pt (EN)", traits: .fixedLayout(width: 320, height: 690)) {
    HistoryCPUPreviewFixtures.hostPanel(width: 320, language: .en)
}

#Preview("Swiftal · CPU 컴팩트 HUD", traits: .fixedLayout(width: 260, height: 236)) {
    HistoryCPUPreviewFixtures.hostHUD()
}
#endif
