import Foundation
import Swiftal
import simd

private typealias F = HistoryFoundry

/// The SSD: the crossbar switch of a telephone exchange. A row bar and a column bar choose one crossing, as flash memory
/// chooses a cell, and a latch keeps what was set there. A lying latch is used room and an upright one is free. Work moves
/// row bars: a read rocks the latches of its rows, and a write swings one latch of each of its rows between free and used.
struct HistoryCrossbar: HistoryWork {
    static let columns = 6
    /// Most rows that one direction can move. Both together fit the smallest grid.
    static let most = 4
    /// Turn of a lying latch.
    static let lying: Float = -0.72
    static let free = F.mix(F.brassBright, F.ivory, 0.45), taken = F.mix(F.copper, F.rivetShadow, 0.42)

    let frame: Rect2D
    /// Used part of the disk on `0...1`. `nil` when it is unknown.
    let level: Float?
    let hot: Bool
    /// Read and write rate on `0...1` (`rate`).
    var read: Float = 0, write: Float = 0
    var still = false
    /// Swing of the bars, and the way of the signals along them. Read, then write.
    var bars = [GPURotor(), GPURotor()], signals = [GPURotor(), GPURotor()]

    // MARK: - Scale

    /// A rate from 1 MB/s to 4 GB/s on a logarithmic scale. Less is the idle murmur of the system.
    static func rate(_ bytesPerSecond: Double) -> Float {
        guard bytesPerSecond >= 1_000_000 else { return 0 }
        return Float(min(1, 0.02 + 0.98 * log10(bytesPerSecond / 1_000_000) / log10(4000)))
    }
    /// Rows that work at a rate.
    static func count(_ rate: Float) -> Int { rate <= 0 ? 0 : 1 + Int(min(1, rate) * (Float(most) - 0.01)) }
    /// Swings of a bar per second.
    static func swing(_ rate: Float) -> Double { rate <= 0 ? 0 : 0.7 * pow(5, Double(min(1, rate))) }
    /// Ways of a signal per second.
    static func pace(_ rate: Float) -> Float { rate <= 0 ? 0 : 0.4 + 1.4 * min(1, rate) }

    // MARK: - Layout

    /// Plate of the name and the figure.
    var plate: Rect2D { Rect2D(x: frame.midX - 19, y: frame.maxY - 29.4, width: 38, height: HistoryDieTiles.Label.columnHeight) }
    var well: Rect2D { Rect2D(x: frame.x + 4, y: frame.y + 4, width: frame.width - 8, height: plate.y - frame.y - 5) }
    var rows: Int { min(14, max(2 * Self.most, Int(well.height / 7.2))) }
    private var pitch: SIMD2<Float> { SIMD2((well.width - 2.4) / Float(Self.columns), (well.height - 1.6) / Float(rows)) }
    private var length: Float { min(7.6, pitch.y * 0.98) }
    /// Row `0` is the lowest.
    func cell(_ row: Int, _ column: Int) -> Point2D {
        Point2D(x: well.x + 1.2 + (Float(column) + 0.42) * pitch.x, y: well.maxY - 0.8 - (Float(row) + 0.5) * pitch.y)
    }

    /// A column bar stands on the right of its latches, so the crossing of the two bars is in sight.
    private func post(_ column: Int) -> Float { cell(0, column).x + pitch.x / 2 }

    /// Latches that lie. They fill the grid from the bottom. Only an empty disk has none, and only a full one has no upright latch.
    var used: Int {
        guard let level, level > 0 else { return 0 }
        let all = rows * Self.columns
        return level >= 1 ? all : min(all - 1, max(1, Int((level * Float(all)).rounded())))
    }

    /// Rows in the order in which writes take them: up from the first free latch, then down from there.
    private var order: [Int] {
        let first = min(rows - 1, used / Self.columns)
        return Array(first..<rows) + (0..<first).reversed()
    }
    /// Rows of the reads. They never use a row that a faster write could take, so no row changes its work.
    var readRows: [Int] {
        let rest = order.dropFirst(Self.most), full = used / Self.columns
        return Array((rest.filter { $0 < full }.sorted(by: >) + rest.filter { $0 >= full }).prefix(Self.count(read)))
    }
    /// Crossings of the writes, one for each row. The first is the next free latch.
    var writes: [(row: Int, column: Int)] {
        let column = min(used, rows * Self.columns - 1) % Self.columns
        return order.prefix(Self.count(write)).enumerated().map { ($1, (column + $0 * 2) % Self.columns) }
    }

    // MARK: - Drawing

    func drawBase(_ out: inout PrimitiveEmitter) {
        out.roundedRect(well.expanded(1), fill: F.brassDark, cornerRadius: 2.6, gradient: F.lit(F.brassDark, 0.3, 0.5))
        out.roundedRect(well, fill: F.rivetShadow, cornerRadius: 1.8)
        for c in 0..<Self.columns {
            let x = post(c), a = Point2D(x: x, y: well.y + 0.8), b = Point2D(x: x, y: well.maxY - 0.8)
            out.line(from: a, to: b, color: F.mix(F.brass, F.rivetShadow, 0.3), width: 1.6, glow: 0)
            out.line(from: Point2D(x: x - 0.4, y: a.y), to: Point2D(x: x - 0.4, y: b.y), color: F.mix(F.brass, F.ivory, 0.35), width: 0.5, glow: 0)
        }
    }

    /// The bars run through guides at both ends, so only their studs show the way.
    private func drawBars(_ out: inout PrimitiveEmitter) {
        let reads = readRows, writes = writes, drop = length * 0.36
        // The column of a write shines from the top down to its latch.
        for cross in writes {
            let x = post(cross.column)
            out.line(from: Point2D(x: x, y: well.y + 0.8), to: Point2D(x: x, y: cell(cross.row, 0).y + drop), color: F.amber, width: 1.4, glow: 0)
        }
        for row in 0..<rows {
            let y = cell(row, 0).y + drop, a = Point2D(x: well.x + 0.8, y: y), b = Point2D(x: well.maxX - 0.8, y: y)
            let reading = reads.firstIndex(of: row), writing = writes.firstIndex { $0.row == row }
            let color = reading != nil ? F.steamBright : writing != nil ? F.amber : F.mix(F.brass, F.rivetShadow, 0.35)
            out.line(from: Point2D(x: a.x, y: y + 0.7), to: Point2D(x: b.x, y: y + 0.7), color: ColorRGBA.black.opacity(0.6), width: 2, glow: 0)
            out.line(from: a, to: b, color: color, width: 1.5, glow: 0)
            guard let index = reading ?? writing, !still else { continue }
            let side = reading != nil ? 0 : 1, bar = bars[side], signal = signals[side], sign: Float = side == 0 ? 1 : -1
            for c in 0..<Self.columns {
                let p = Point2D(x: post(c), y: y)
                out.spinningPoint(SIMD3(1.5, 0, 0), about: p, axis: SIMD3(0, 1, 0), rate: Double(bar.rate), phase: bar.phase + Self.shift(index),
                                  focalDistance: 4000, color: F.rivetShadow, diameter: 1.3)
            }
            // What is read leaves the grid, and what is written comes in.
            out.flowPoint(at: Point2D(x: well.midX, y: y), travel: SIMD2(sign * (well.width - 4), 0), rate: signal.rate, phase: signal.phase + Self.shift(index),
                          color: F.mix(color, .white, 0.75), diameter: 1.9, trail: 0.12)
        }
    }

    /// The rows of one direction do not move together.
    private static func shift(_ index: Int) -> Float { [0, 0.5, 0.25, 0.75][index % most] }

    private func drawLatches(_ out: inout PrimitiveEmitter) {
        // The room of an unknown disk is neither used nor free.
        guard level != nil else { return }
        let reads = readRows, writes = writes
        let taken = hot ? F.mix(F.rustRed, F.copper, 0.25) : Self.taken
        for row in 0..<rows {
            for column in 0..<Self.columns {
                let c = cell(row, column), lies = row * Self.columns + column < used
                if let i = writes.firstIndex(where: { $0 == (row, column) }) {
                    latch(&out, c, turn: Self.lying / 2, rock: -Self.lying / 2, color: F.amber, rotor: bars[1], phase: Self.shift(i))
                } else if lies, let i = reads.firstIndex(of: row) {
                    latch(&out, c, turn: Self.lying, rock: 0.26, color: F.steamBright, rotor: bars[0], phase: Self.shift(i))
                } else {
                    latch(&out, c, turn: lies ? Self.lying : 0, color: lies ? taken : Self.free)
                }
            }
        }
    }

    /// A lever on a pin. `rock` is the angle that it swings to each side of `turn`.
    private func latch(_ out: inout PrimitiveEmitter, _ c: Point2D, turn: Float, rock: Float = 0, color: ColorRGBA, rotor: GPURotor = .init(), phase: Float = 0) {
        let way = SIMD2(sin(turn), -cos(turn)), across = SIMD2(-way.y, way.x), width = min(3, pitch.x * 0.4), half = (length - width) / 2
        func at(_ d: Float) -> Point2D { Point2D(x: c.x + way.x * d, y: c.y + way.y * d) }
        for (ink, w) in [(F.rivetShadow, width + 1.1), (color, width)] {
            guard rock > 0, !still else {
                out.line(from: at(-half), to: at(half), color: ink, width: w, glow: 0)
                continue
            }
            // Seen from far away, a point on a wheel only goes to and fro. Its way grows with its distance from the pin.
            for d in [-half, -half / 2, 0, half / 2, half] {
                let reach = across * (tan(rock) * d)
                out.spinningPoint(SIMD3(reach.x, reach.y, 0), about: at(d), axis: SIMD3(way.x, way.y, 0), rate: Double(rotor.rate),
                                  phase: rotor.phase + phase, focalDistance: 4000, color: ink, diameter: w)
            }
        }
        if rock == 0 || still {
            // The lamp lights the left edge.
            let edge = SIMD2(-abs(across.x), across.x < 0 ? across.y : -across.y) * (width * 0.27)
            out.line(from: Point2D(x: at(-half).x + edge.x, y: at(-half).y + edge.y), to: Point2D(x: at(half).x + edge.x, y: at(half).y + edge.y),
                     color: F.mix(color, F.ivory, 0.5), width: 0.7, glow: 0)
        }
        out.circle(.disk(c, 0.55), fill: F.rivetShadow)
    }

    var parts: [HistoryPart] {
        [HistoryPart("disk.bars", height: 1.4) { drawBars(&$0) }, HistoryPart("disk.latches", height: 3) { drawLatches(&$0) }]
    }

    // MARK: - 1:1 Split Caliber Hero Crossbar Cartridge

    /// Exact center & dimensions of the central 2-column crossbar relay cassette (`16.0 × ~41.9 pt`) lifted straight
    /// out of `well` with `0.00 px` jump and pivoted `-90°` to dock horizontally onto the opened `SSD` rocker shaft!
    var cartridgeCenter: Point2D { well.center }
    var cartridgeSize: Size2D { Size2D(width: 16.0, height: max(28.0, min(44.0, well.height - 2.0))) }

    /// Static snapshot helper used by Split Caliber closed front face (`includeCartridge: false` lifts the central
    /// 2-column crossbar relay cassette while preserving the outer 4 columns, row bars, and brass frame!).
    func drawStaticSnapshot(_ out: inout PrimitiveEmitter, includeCartridge: Bool) {
        drawBase(&out)
        let drop = length * 0.36
        for row in 0..<rows {
            let y = cell(row, 0).y + drop
            out.line(from: Point2D(x: well.x + 0.8, y: y), to: Point2D(x: well.maxX - 0.8, y: y),
                     color: F.mix(F.brass, F.rivetShadow, 0.35), width: 1.4, glow: 0)
        }
        if level != nil {
            let taken = hot ? F.mix(F.rustRed, F.copper, 0.25) : Self.taken
            for row in 0..<rows {
                for column in 0..<Self.columns {
                    if !includeCartridge && (column == 2 || column == 3) { continue }
                    let c = cell(row, column), lies = row * Self.columns + column < used
                    latch(&out, c, turn: lies ? Self.lying : 0, color: lies ? taken : Self.free)
                }
            }
        }
        if includeCartridge {
            drawHeroCartridge(&out, at: cartridgeCenter, size: cartridgeSize, contrast: false)
        }
    }

    /// Rigid 1:1 vertical crossbar relay latch cassette (`16.0 × ~41.9 pt`, `scale == .one`, `0 px` Frame-0 jump!)
    /// that pivots `-90°` along the transfer rail to become a horizontal `41.9 × 16.0 pt` shutter cartridge on the
    /// opened `SSD` rocker shaft!
    func drawHeroCartridge(_ out: inout PrimitiveEmitter, at c: Point2D, size s: Size2D, contrast: Bool) {
        let body = Rect2D(x: c.x - s.width * 0.5, y: c.y - s.height * 0.5, width: s.width, height: s.height)
        out.roundedRect(body.expanded(0.9), fill: F.rivetShadow, cornerRadius: 1.8)
        out.roundedRect(body, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 1.4,
                        border: contrast ? F.ivory : F.brassBright, borderWidth: 0.95)
        // Central rocker shaft running along the tall axis (becomes horizontal crossbar shaft after -90° pivot!)
        F.rod(&out, Point2D(x: c.x, y: body.y + 1.8), Point2D(x: c.x, y: body.maxY - 1.8), gauge: 2.0, shadows: false)
        let slats = 6
        let frac = level ?? 0.5
        let usedCount = Int((min(1, max(0, frac)) * Float(slats)).rounded())
        for i in 0..<slats {
            let sy = body.maxY - 5.2 - Float(i) * ((body.height - 10.4) / Float(slats - 1))
            let isUsed = i < usedCount
            let col: ColorRGBA = contrast ? (isUsed ? F.ivory : F.sootCharcoal)
                : (isUsed ? F.amberWarm : F.verdigrisBright)
            // After +90° CW turntable pivot, bottom used slats land on the LEFT leaning `\` (`-41°`),
            // and top free slats land on the RIGHT upright `|`, matching the flanking levers on the rocker shaft 1:1!
            let half: Float = 5.2
            let tilt: Float = isUsed ? -2.4 : 0.0
            let p0 = Point2D(x: c.x - half, y: sy - tilt)
            let p1 = Point2D(x: c.x + half, y: sy + tilt)
            out.line(from: p0, to: p1, color: F.rivetShadow, width: 3.2, glow: 0)
            out.line(from: p0, to: p1, color: col, width: 2.1, glow: 0)
            out.circle(.disk(Point2D(x: c.x, y: sy), 0.7), fill: F.rivetShadow)
        }
        F.jewel(&out, at: Point2D(x: c.x, y: body.y + 3.0), radius: 1.2)
        F.jewel(&out, at: Point2D(x: c.x, y: body.maxY - 3.0), radius: 1.2)
    }
}
