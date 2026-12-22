import CydeckCore
import Foundation
import Swiftal

/// Only live samples drive the case instruments. Pinning history moves the stylus
/// independently of the live sensors. Both floats use the same logarithmic scale.
struct HistoryInstruments: Sendable, Equatable {
    var temperature, pressure, inlet, outlet, index, stylus: Float?
    var speed: Float = 0
    var travel: Float = 0.5

    init(_ screen: ScreenSnapshot? = nil) {
        guard let screen, let sample = screen.sample else { return }
        index = Float(screen.sampleSequence % 4) / 3
        if let c = sample.sensors?.cpuTempCelsius, c.isFinite {
            temperature = Float(min(1, max(0, c / 110)))
        }
        if sample.isAvailable("memoryPressure") {
            switch sample.memory.pressure {
            case "normal": pressure = 0
            case "warning": pressure = 0.5
            case "critical": pressure = 1
            default: break
            }
        }
        if sample.isAvailable("network") {
            func lift(_ rate: Double) -> Float? {
                guard rate.isFinite, rate >= 0 else { return nil }
                return Float(min(1, log1p(rate / 1024) / log1p(SystemStrain.saturatedNetworkBytesPerSecond / 1024)))
            }
            inlet = lift(sample.network.receivedBytesPerSecond)
            outlet = lift(sample.network.sentBytesPerSecond)
        }
    }

    func setting(_ id: Int) -> (Float, Float) {
        switch id {
        case 80: (index ?? 0, index == nil ? 0 : 1)
        case 108: (speed, 1)
        case 118: (pressure ?? 0, pressure == nil ? 0 : 1)
        case 119: (temperature ?? 0, temperature == nil ? 0 : 1)
        case 120: (inlet ?? 0, outlet ?? 0)
        case 121: (stylus ?? 0, stylus == nil ? 0 : 1)
        default: (travel, travel)
        }
    }
}

extension HistoryPlot {
    /// Identical scales for the paper trace, the moving slats and the stylus.
    func fraction(at i: Int) -> Double? {
        if isActivity {
            return activityValues.indices.contains(i) ? activityValues[i].map { $0 / activityMax } : nil
        }
        let c = display.window.bins[i]
        switch primary {
        case .space: return c.freeChange.map { abs(Double($0)) / changeMax }
        case .incoming, .outgoing: return primary.reading(c)?.peak.map { $0 / rateMax }
        default: return primary.reading(c)?.peak.map { $0 / 100 }
        }
    }
}

/// Open construction. No plate, texture or fill behind the instruments. A run
/// starts and ends on a common shaft and adjacent runs share return pipes.
struct HistoryMachinery: Sendable {
    enum Circuit: CaseIterable, Sendable {
        case crown, board, register, processes, agents, settings, memory, service

        // Numbers refer to docs/design/MECHANISM_CATALOG.html. A run is a physical
        // sequence, not a random selection: folding never reshuffles the machinery.
        var runs: [[Int]] {
            switch self {
            case .crown: [[121, 80]]
            case .board: [
                [108, 166, 167, 168, 119], [120, 169, 170, 154, 118],
                [155, 156, 157, 158], [159, 160, 161, 162], [163, 164, 165]
            ]
            case .register: [
                [79, 81], [82, 83], [84, 85],
                [109, 110, 111], [112, 113, 114], [115, 116, 117],
                [122, 123, 124], [96, 97, 98, 99], [100, 101, 102], [103, 104],
                [105], [106, 107]
            ]
            case .processes: [
                [1, 2, 3, 4, 5], [6, 7, 8], [9, 10, 11, 12], [13, 14, 15, 16, 17],
                [18, 19, 20], [21, 22, 23, 24], [25, 26, 27, 28], [29, 30, 31, 32]
            ]
            case .agents: [
                [33, 34, 35, 36], [37, 38, 39, 40, 41], [42, 43, 44], [45, 46, 47, 48],
                [49, 50, 51, 52, 53], [54, 55, 56], [57, 58, 59, 60, 61], [62, 63, 64, 65, 66]
            ]
            case .settings: [
                [67, 68, 69, 70], [71, 72, 73], [74, 75, 76, 77, 78], [86, 87, 88],
                [89, 90, 91], [92, 93, 94, 95], [171, 172, 173, 174], [175, 176, 177, 178]
            ]
            case .memory: [
                [125, 126, 127, 128], [129, 130, 131], [132, 133, 134], [135, 136, 137, 138],
                [139, 140, 141], [142, 143, 144, 145], [146, 147, 148], [149, 150, 151, 152, 153]
            ]
            case .service: [
                [179, 180, 181, 182, 183], [184, 185, 186, 187],
                [188, 189, 190, 191], [192, 193, 194, 195], [196, 197, 198, 199, 200]
            ]
            }
        }
    }

    let circuit: Circuit
    var instruments: HistoryInstruments
    let contrast: Bool
    var powered = false

    init(_ circuit: Circuit, _ instruments: HistoryInstruments, contrast: Bool) {
        self.circuit = circuit
        self.instruments = instruments
        self.contrast = contrast
    }

    init(panel: SwiftalPanelState, plot: HistoryPlot?) {
        if panel.showSettingsSheet { circuit = .settings }
        else if panel.memoryPanel != .closed { circuit = .memory }
        else {
            switch panel.stratum {
            case .system: circuit = .register
            case .processes: circuit = .processes
            case .agents: circuit = .agents
            }
        }
        contrast = panel.theme.options.increaseContrast
        instruments = HistoryInstruments(panel.data.screen)
        powered = panel.theme.options.loops
        if let plot, let fraction = plot.fraction(at: plot.display.index) {
            instruments.stylus = Float(min(1, max(0, fraction)))
        }
    }

    private static let liveSensorIDs: Set<Int> = [80, 108, 118, 119, 120, 121]

    private func tool(_ id: Int, at p: Point2D, scale: Float, strength: Float, out: inout PrimitiveEmitter) {
        let (a, b) = instruments.setting(id)
        let unavailable = (id == 118 && instruments.pressure == nil)
            || (id == 120 && (instruments.inlet == nil || instruments.outlet == nil))
        let isLiveSensor = Self.liveSensorIDs.contains(id)
        if !isLiveSensor {
            // Avoid decorative "glued-on gear" clutter: non-sensor mounts render as quiet,
            // load-bearing cast-iron pipe collars and bolted shaft bearings.
            let collarW = max(6, 12 * scale)
            let collarH = max(4, 7 * scale)
            let rect = Rect2D(x: p.x - collarW * 0.5, y: p.y - collarH * 0.5, width: collarW, height: collarH)
            out.chamferRect(rect, cut: 1.2, fill: HistoryFoundry.castIron,
                            border: HistoryFoundry.brass.opacity(contrast ? 0.35 : 0.55), borderWidth: 0.7)
            HistoryFoundry.rivet(&out, at: p, radius: max(1.3, 1.8 * scale), cap: HistoryFoundry.copper)
            return
        }
        let tool = HistoryEngraving(x: p.x - 20*scale, y: p.y - 14*scale, scale: scale,
                                    lightness: strength * (contrast ? 0.52 : 1),
                                    level: a, secondary: b)
        if unavailable {
            // Disconnect both ends. A missing sensor must never read as zero.
            tool.rod(&out, 0, 14, 11, 14)
            tool.rod(&out, 29, 14, 40, 14)
            tool.line(&out, 11, 14, 26, 6, tool.steel, width: 3)
            tool.pin(&out, 11, 14)
            tool.pin(&out, 29, 14)
        } else {
            tool.draw(id, &out)
        }
    }

    /// Fluted drive shaft. Only the metal is opaque, including at high contrast.
    private func shaft(_ out: inout PrimitiveEmitter, _ p: Point2D, _ q: Point2D, gauge: Float = 3) {
        let h = HistoryEngraving(x: p.x, y: p.y, lightness: contrast ? 0.24 : 0.46)
        let dx = q.x-p.x, dy = q.y-p.y
        guard abs(dx) + abs(dy) > 0.5 else { return }
        h.line(&out, 0, 0, dx, dy, h.dark, width: gauge + 1.5)
        h.line(&out, 0, 0, dx, dy, h.copper, width: gauge)
        let d = gauge * 0.24
        h.line(&out, -d, -d, dx-d, dy-d, h.light, width: gauge * 0.28)
    }

    /// An independent constant-speed accessory shaft keeps its phase through
    /// load changes and gear shifts. Both equal pulleys share one angular speed.
    private func belt(_ out: inout PrimitiveEmitter, from p: Point2D, to q: Point2D, radius: Float) {
        let dx = q.x - p.x, dy = q.y - p.y
        let length = hypot(dx, dy)
        guard length > radius*2 else { return }
        let h = HistoryEngraving(x: p.x, y: p.y, lightness: contrast ? 0.26 : 0.53)
        let circumference = 2 * Float.pi * radius
        let turns = GPUMotionClock.quantize(rate: Double(26 / circumference))
        let speed = turns * circumference
        // Metal quantizes both clocks. Match the visible tangent travel to the
        // rounded rate, letting the end of each highlight pass under the rim.
        let rate = GPUMotionClock.quantize(rate: Double(speed / length))
        guard rate > 0 else { return }
        let travel = SIMD2(dx, dy) * (speed / (rate * length))
        for d: Float in [-1, 1] {
            let x = d*radius*dy/length, y = -d*radius*dx/length
            h.line(&out, x, y, x+dx, y+dy, h.steel, width: 2.1)
            h.line(&out, x, y, x+dx, y+dy, h.brass, width: 0.75)
            if powered {
                out.flowPoint(at: .init(x: p.x+x+dx/2, y: p.y+y+dy/2),
                              travel: travel*d, rate: rate, phase: 0.25,
                              color: h.light, diameter: 1.55, trail: 0.07)
            }
        }
        for t: Float in [0, 1] {
            let x = t*dx, y = t*dy
            h.disk(&out, x, y, radius+1, h.steel)
            h.disk(&out, x, y, radius-0.8, h.dark)
            h.ring(&out, x, y, radius-1.5, h.copper)
            h.pin(&out, x, y, r: radius*0.41)
            if powered {
                out.spinningPoint(SIMD3(radius*0.71,0,0), about: .init(x: p.x+x, y: p.y+y),
                                  axis: SIMD3(0,0,1), rate: Double(turns),
                                  focalDistance: 300, color: h.light, diameter: 1.5)
            }
        }
    }

    private func run(_ ids: [Int], _ l: Float, _ r: Float, _ y: Float,
                     _ limit: Float, _ strength: Float, _ out: inout PrimitiveEmitter) {
        let step = (r-l)/Float(ids.count)
        let scale = min(limit, step/43)
        var last = Point2D(x: l, y: y)
        for (i, id) in ids.enumerated() {
            let x = l + step * (Float(i)+0.5)
            // All journals on a rigid shaft must be coaxial.
            let cy = y
            let s = scale * [Float(0.96), 0.72, 1, 0.83, 0.91][i % 5]
            let start = Point2D(x: x - 20*s, y: cy)
            shaft(&out, last, start)
            if step - 40*s > 9 {
                let ferrule = HistoryEngraving(x: start.x, y: cy, lightness: strength)
                ferrule.box(&out, -2, -3.3, 4, 6.6, ferrule.steel)
                ferrule.box(&out, -0.6, -3.4, 1.2, 6.8, ferrule.brass)
            }
            tool(id, at: .init(x: x, y: cy), scale: s, strength: strength, out: &out)
            last = .init(x: x + 20*s, y: cy)
        }
        shaft(&out, last, .init(x: r, y: y))
    }

    /// Shared projected core, including the compact HUD and both travelling carriages.
    func core(_ f: Rect2D, _ out: inout PrimitiveEmitter) {
        let rows = Circuit.board.runs
        let l = f.x + 18, r = f.maxX - 18
        let a = f.y + 15, b = f.maxY - 15
        for side in 0...1 {
            let x = side == 0 ? l : r
            let y = side == 0 ? a : b
            let dir: Float = side == 0 ? 1 : -1
            belt(&out, from: .init(x: x, y: a + 12),
                 to: .init(x: x + dir * 0.32 * f.width, y: a + 0.36*(b-a)), radius: 6)
            belt(&out, from: .init(x: x, y: b - 13),
                 to: .init(x: x + dir * 0.28 * f.width, y: b - 0.30*(b-a)), radius: 5)
            run(rows[side], l, r, y, 1, 0.88, &out)
            let inner = x + (side == 0 ? 6 : -6)
            shaft(&out, .init(x: inner, y: a), .init(x: inner, y: b), gauge: 2)
            var last = a
            for (i,id) in rows[side+2].enumerated() {
                let mid = a + (b-a) * (Float(i)+0.5)/4
                let s: Float = i.isMultiple(of: 2) ? 0.61 : 0.52
                // Cross-shaft between two right-angle bearings, carried on the
                // vertical post. The tools' journals are horizontal.
                shaft(&out, .init(x: x, y: last), .init(x: x, y: mid))
                tool(id, at: .init(x: x, y: mid), scale: s, strength: 0.64, out: &out)
                for sign: Float in [-1, 1] {
                    HistoryChassis.journal(&out, .init(x: x + sign*20*s, y: mid), 2)
                }
                last = mid
            }
            shaft(&out, .init(x: x, y: last), .init(x: x, y: b))
        }
        run(rows[4], l, r, a + 0.32*(b-a), 1.28, 0.54, &out)
    }

    /// One independent drive per hinge. The stationary and the folding panel
    /// share these exact footprints, including the split at each button joint.
    enum RegisterMount: Sendable {
        case span(Int), record(Int), footer(Int)
    }

    private func register(_ mount: RegisterMount, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let width = HistorySheet.boardWidth(f.width - 2 * Float(S.panelInset))
        let left = f.maxX - Float(S.panelInset) - width
        let top = f.y + HistorySheet.head + HistorySheet.readingTop
        let reading = HistorySheet.readingHeight(HistorySheet.pageHeight(f.height))
        let index: Int
        let x1, x2, y, limit: Float
        switch mount {
        case let .span(i):
            let edges: [Float] = [0, 0.29, 0.58, 1]
            index = i
            x1 = left + edges[i]*width
            x2 = left + edges[i+1]*width
            y = top - HistorySheet.row/2
            limit = 1.05
        case let .record(i):
            index = 3 + i
            x1 = left
            x2 = left + width
            y = top + HistoryTransformerPose.rowFractions[i]*reading
            limit = min(1.2, reading*0.10/28)
        case let .footer(i):
            index = 10 + i
            x1 = left + (i == 0 ? 0 : 0.45*width)
            x2 = left + (i == 0 ? 0.45*width : width)
            y = top + reading + HistorySheet.row/2
            limit = 1.05
        }
        let l = x1 + 6, r = x2 - 6
        // Recessed bolted anchor collars seating each register shaft into the deeper vault bosses.
        for endX in [l, r] {
            let collar = Rect2D(x: endX - 3.0, y: y - 3.8, width: 6.0, height: 7.6)
            out.chamferRect(collar, cut: 1.2, fill: HistoryFoundry.sootCharcoal,
                            border: HistoryFoundry.brass.opacity(contrast ? 0.42 : 0.68), borderWidth: 0.7)
            HistoryFoundry.rivet(&out, at: Point2D(x: endX, y: y), radius: 1.2, cap: HistoryFoundry.brass)
        }
        // Each return runs under its own row between two journal bearings.
        // No drive ever spans a folding seam or stretches during telescoping.
        belt(&out, from: .init(x: l, y: y), to: .init(x: r, y: y), radius: 4.5)
        run(Circuit.register.runs[index], l, r, y, limit, 0.56, &out)
    }

    func draw(_ f: Rect2D, _ out: inout PrimitiveEmitter) {
        let rows = circuit.runs
        let inset = Float(S.panelInset)
        let hasStrip = circuit == .register || circuit == .processes || circuit == .agents
        let l = f.x + (hasStrip ? inset + HistorySheet.stripWidth(f.width - inset*2) + 6 : 11)
        let r = f.maxX - 11
        if circuit == .crown {
            run(rows[0], f.maxX-154, f.maxX-43, f.y+22, 1.15, 0.9, &out)
            return
        }
        let ys: [Float]
        let span = HistorySheet.pageHeight(f.height)
        let start = f.y + HistorySheet.head
        let strength: Float
        switch circuit {
        case .register:
            for i in 0..<3 { register(.span(i), in: f, &out) }
            for i in HistoryTransformerPose.rowFractions.indices { register(.record(i), in: f, &out) }
            for i in 0..<2 { register(.footer(i), in: f, &out) }
            return
        case .processes, .agents:
            // The event trace owns y=148...204, including gaps between samples.
            ys = [18, 60, 121, 226] + [0.49, 0.63, 0.79, 0.95].map { $0 * span }
            strength = 0.51
        case .settings, .memory:
            ys = [0.12, 0.23, 0.35, 0.45, 0.58, 0.72, 0.84, 0.95].map { f.y + $0 * f.height }
            strength = 0.48
        case .service:
            ys = [0.13, 0.24, 0.62, 0.76, 0.9].map { f.y + $0 * f.height }
            strength = 0.55
        case .board: core(f, &out); return
        case .crown: return
        }
        let centers = (circuit == .processes || circuit == .agents) ? ys.map { start+$0 } : ys
        for (i, y) in centers.enumerated() {
            if i > 0 {
                let prev = centers[i-1]
                if y - prev > 46 && !((circuit == .processes || circuit == .agents) && i == 3) {
                    // Leave the live event trace completely open.
                    let t: Float = i.isMultiple(of: 2) ? 0.25 : 0.76
                    let x = l + (r-l)*t
                    let reach = min((r-l)*0.25, (y-prev)*0.68)
                    let end = x + (t < 0.5 ? reach : -reach)
                    belt(&out, from: .init(x: x, y: prev), to: .init(x: end, y: y), radius: 7)
                    let other = r - (x-l)
                    let socket = r - (end-l)
                    shaft(&out, .init(x: other, y: prev), .init(x: other, y: (prev+y)/2))
                    shaft(&out, .init(x: other, y: (prev+y)/2), .init(x: socket, y: y))
                    HistoryChassis.journal(&out, .init(x: other, y: (prev+y)/2), 4.3)
                }
                let edge = i.isMultiple(of: 2) ? l : r
                let dir: Float = edge == l ? 1 : -1
                let p = Point2D(x: edge, y: prev), q = Point2D(x: edge, y: y)
                shaft(&out, p, q, gauge: 4)
                let d = dir*5
                shaft(&out, .init(x: edge+d, y: prev), .init(x: edge+d, y: y), gauge: 1.8)
                let stop = HistoryEngraving(x: edge, y: (prev+y)/2, lightness: contrast ? 0.32 : 0.74)
                stop.box(&out, -4, -5, 8, 10, stop.steel)
                for offset: Float in [-4, 2] { stop.box(&out, -5, offset, 10, 2, stop.brass) }
                stop.pin(&out, 0, 0, r: 1.8)
            }
            let space = min(i > 0 ? y-centers[i-1] : 48, i+1 < centers.count ? centers[i+1]-y : 48)
            // Bolted arch tie-lug pillow blocks anchoring each cross-shaft into the recessed vault and alcove bosses.
            for endX in [l, r] {
                let lug = Rect2D(x: endX - 3.6, y: y - 4.4, width: 7.2, height: 8.8)
                out.chamferRect(lug, cut: 1.4, fill: HistoryFoundry.sootCharcoal,
                                border: HistoryFoundry.brass.opacity(contrast ? 0.45 : 0.72), borderWidth: 0.75)
                HistoryFoundry.rivet(&out, at: Point2D(x: endX, y: y), radius: 1.4, cap: HistoryFoundry.copper)
                // Recessed jewel-bearing pillow and a slim chamfered knee-brace dropping into the
                // deeper watchmaker vault, riding the vertical edge shaft (no plate behind the run).
                let inward: Float = endX == l ? 1 : -1
                let drop = min(9, space * 0.24)
                if drop >= 5 {
                    let pillow = Rect2D(x: endX - 2.6, y: y + drop - 2.2, width: 5.2, height: 4.4)
                    out.chamferRect(pillow, cut: 1.1, fill: HistoryFoundry.rivetShadow,
                                    border: HistoryFoundry.brass.opacity(contrast ? 0.42 : 0.70), borderWidth: 0.6)
                    HistoryChassis.jewel(&out, Point2D(x: endX, y: y + drop), 1.5)
                    let braceA = Point2D(x: endX, y: y - drop)
                    let braceB = Point2D(x: endX + inward * drop * 0.8, y: y - 4.4)
                    out.line(from: braceA, to: braceB, color: HistoryFoundry.rivetShadow, width: 2.2, glow: 0)
                    out.line(from: braceA, to: braceB,
                             color: HistoryFoundry.brass.opacity(contrast ? 0.40 : 0.72), width: 0.8, glow: 0)
                }
            }
            run(rows[i], l, r, y, min(1.92, space/29), strength, &out)
        }
    }

    var crown: Self { Self(.crown, instruments, contrast: contrast) }

    func mounted(size: Size2D, includeCrown: Bool = false, mount: RegisterMount? = nil) -> some SwiftalView {
        Canvas(size: size) { f, out in
            if let mount { register(mount, in: f, &out) }
            else { draw(f, &out) }
            if includeCrown { crown.draw(f, &out) }
        }
            .frame(width: size.width, height: size.height).inert(true)
    }
}
