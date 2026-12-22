import Foundation
import Swiftal
import simd

/// Exposed vertical rack spine between the recorder and arithmetic unit.
/// Stations vary procedurally in pinion tooth count, wheel architecture,
/// metallic finish, meshed secondary gears, and mini Scotch-yoke pushrods,
/// all sharing the exact same rack pitch and drive clock.
struct HistoryCase: SwiftalView {
    let size: Size2D
    let reduced: Bool
    var pace = LoadPace.nominal
    var exchange = false
    var auxiliary = false
    var leadScrew = false
    var works: HistoryWorksPlan = .current

    static let unit: Float = 0.52
    static let pitch: Float = 2 * .pi * unit
    static let toothCount = 10
    static let radius = unit * Float(toothCount)
    static let firstTooth: Float = 63

    static func pinion(at y: Float, teeth: Int = toothCount) -> Float {
        let r = unit * Float(teeth)
        return .pi / Float(teeth) + (y - firstTooth).remainder(dividingBy: pitch) / r
    }

    /// Encode non-default tooth count cleanly in the ID so `HistoryDrive` stays stateless.
    static func pinionID(index: Int, teeth: Int) -> String {
        teeth == toothCount ? "his.case.pin.0.\(index)" : "his.case.pin.0.\(index).t\(teeth)"
    }

    var body: some SwiftalView {
        let w = size.width, h = size.height
        let x = auxiliary ? 12 : Float(S.panelInset) + HistorySheet.stripWidth(w - 2 * Float(S.panelInset)) + HistorySheet.gutter / 2
        let axis = x - Self.radius
        let unit = HistoryGearTrain.unit(in: Size2D(width: w - x - 6 - Float(S.panelInset), height: HistorySheet.stageHeight))
        let middle = HistorySheet.stageTop + HistorySheet.stageHeight / 2
        let span = unit * HistoryGearTrain.bearingY
        let record = HistorySheet.readingTop + HistorySheet.head
        let height = HistorySheet.readingHeight(HistorySheet.pageHeight(h))
        let start: Float = exchange ? 109 : 22
        let bottom = leadScrew ? HistorySheet.head + 32 : exchange ? h - 161 : h - 19
        let lo = Int(ceil((start - Self.firstTooth) / Self.pitch))
        let hi = Int(floor((bottom - Self.firstTooth) / Self.pitch))
        let rawStations: [Float] = exchange
            ? [123, 195, h - 179]
            : [67, 101, middle - span, middle, middle + span, HistoryPress.level, 403, record + height * 0.092, record + height * 0.2,
               record + height * 0.338, record + height * 0.492, record + height * 0.655, record + height * 0.786, record + height * 0.908,
               record + height + 16].filter { $0 < h - 23 }
        let stations = works.rackStations(ys: rawStations, exchange: exchange, auxiliary: auxiliary, width: w)
            .filter { !leadScrew || $0.y < bottom || $0.index == 5 }
        return Surface3D(id: HistoryPace.id("his.case.", reduced: reduced, pace: pace, live: "live"),
                         transform: Transform3D(translation: SIMD3(0, 0, exchange ? -86 : -8), interactive: false)) {
            ZStack(alignment: .topLeading) {
                Canvas(size: size) { f, out in
                    func point(_ dx: Float, _ y: Float) -> Point2D { .init(x: f.x + dx, y: f.y + y) }
                    // Bolted Heavy Industrial cast-iron vertical spine I-beam & cross-girders
                    // physically uniting the strip-chart recorder, hardware board, and lower engine.
                    HistoryFoundry.girder(&out, point(axis - 1, start), point(axis - 1, bottom), width: 5.2)
                    HistoryFoundry.girder(&out, point(x + 3, start), point(x + 3, bottom), width: 2.6)
                    if !exchange {
                        HistoryFoundry.girder(&out, point(axis - 1, 22), point(w - 29, 22), width: 4.4)
                        HistoryFoundry.rivet(&out, at: point(w - 29, 22), radius: 2.6, cap: HistoryFoundry.copper)
                        if !auxiliary {
                            // Left & right vertical structural tie-bars framing the open skeleton.
                            HistoryFoundry.girder(&out, point(12, 66), point(12, h - 32), width: 3.4)
                            HistoryFoundry.girder(&out, point(w - 14, 66), point(w - 14, h - 32), width: 3.4)
                            for y: Float in [66, 101, 404, h - 32] {
                                HistoryFoundry.girder(&out, point(12, y), point(w - 14, y), width: 3.6)
                                // Chamfered diagonal knee-braces & bolted depth-vault anchor gussets
                                // visually tying the horizontal cross-girders into the recessed arches and alcove bosses.
                                let braceDir: Float = y > h * 0.5 ? -1 : 1
                                let braceSpan: Float = w < 344 ? 9 : 13
                                if y + braceDir * braceSpan > 28 && y + braceDir * braceSpan < h - 22 {
                                    out.line(from: point(12, y + braceDir * braceSpan), to: point(12 + braceSpan, y),
                                             color: HistoryFoundry.rivetShadow, width: 3.0, glow: 0)
                                    out.line(from: point(12, y + braceDir * braceSpan), to: point(12 + braceSpan, y),
                                             color: HistoryFoundry.brassDark.opacity(0.85), width: 1.5, glow: 0)
                                    out.line(from: point(w - 14, y + braceDir * braceSpan), to: point(w - 14 - braceSpan, y),
                                             color: HistoryFoundry.rivetShadow, width: 3.0, glow: 0)
                                    out.line(from: point(w - 14, y + braceDir * braceSpan), to: point(w - 14 - braceSpan, y),
                                             color: HistoryFoundry.brassDark.opacity(0.85), width: 1.5, glow: 0)
                                }
                                // Skeleton openwork tying the girders down into the 3D watchmaker vault:
                                // cutaway curved bridge flanges, recessed jewel-bearing pillows and a spine
                                // knee-brace. Strokes and small bosses only, never an opaque plate.
                                for (tieX, dir) in [(Float(12), Float(1)), (w - 14, Float(-1))] {
                                    let arcR = braceSpan + 7
                                    let corner = SIMD2<Float>(tieX + dir * arcR, y + braceDir * arcR)
                                    if corner.y > 26 && corner.y < h - 20 {
                                        var prev = point(tieX, y + braceDir * arcR)
                                        for k in 1...8 {
                                            let t = Float(k) / 8 * (.pi / 2)
                                            let next = point(corner.x - dir * cos(t) * arcR, corner.y - braceDir * sin(t) * arcR)
                                            out.line(from: prev, to: next, color: HistoryFoundry.rivetShadow, width: 2.4, glow: 0)
                                            out.line(from: prev, to: next, color: HistoryFoundry.brass.opacity(0.80), width: 0.9, glow: 0)
                                            prev = next
                                        }
                                        // Lightening bore cut through the flange web.
                                        let bore = point(tieX + dir * arcR * 0.36, y + braceDir * arcR * 0.36)
                                        out.circle(Rect2D(x: bore.x - 1.9, y: bore.y - 1.9, width: 3.8, height: 3.8),
                                                   fill: HistoryFoundry.brassDark.opacity(0.9), ringWidth: 0.8)
                                    }
                                    let pillowX = tieX + dir * (braceSpan + 5)
                                    let pillow = Rect2D(x: f.x + pillowX - 3.4, y: f.y + y - 2.5, width: 6.8, height: 5.0)
                                    out.chamferRect(pillow, cut: 1.3, fill: HistoryFoundry.rivetShadow,
                                                    border: HistoryFoundry.brass.opacity(0.78), borderWidth: 0.7)
                                    HistoryChassis.jewel(&out, point(pillowX, y), 1.8)
                                }
                                let spineBrace: Float = w < 344 ? 8 : 10
                                if y + braceDir * spineBrace > 28 && y + braceDir * spineBrace < h - 22 {
                                    out.line(from: point(x + 3, y + braceDir * spineBrace), to: point(x + 3 + spineBrace, y),
                                             color: HistoryFoundry.rivetShadow, width: 2.6, glow: 0)
                                    out.line(from: point(x + 3, y + braceDir * spineBrace), to: point(x + 3 + spineBrace, y),
                                             color: HistoryFoundry.brass.opacity(0.85), width: 1.1, glow: 0)
                                }
                                let boss = Rect2D(x: f.x + axis - 5.2, y: f.y + y - 4.2, width: 8.4, height: 8.4)
                                out.chamferRect(boss, cut: 1.8, fill: HistoryFoundry.castIron,
                                                border: HistoryFoundry.brass.opacity(0.82), borderWidth: 0.9)
                                HistoryFoundry.rivet(&out, at: point(12, y), radius: 2.4, cap: HistoryFoundry.brass)
                                HistoryFoundry.rivet(&out, at: point(axis - 1, y), radius: 2.6, cap: HistoryFoundry.copper)
                                HistoryFoundry.rivet(&out, at: point(w - 14, y), radius: 2.4, cap: HistoryFoundry.brass)
                            }
                        }
                    }
                    HistoryChassis.journal(&out, point(axis - 1, start), 4.2)
                    for station in stations {
                        let px = axis + Self.unit * Float(station.teeth)
                        let p = point(px, station.y)
                        switch station.attachment {
                        case let .rod(length, angle):
                            let end = point(px + cos(angle) * length, station.y + sin(angle) * length)
                            HistoryChassis.rod(&out, p, end, gauge: 2.8)
                            HistoryChassis.journal(&out, end, 2.8)
                        case let .bracket(length, hasJewel):
                            let end = point(px + length, station.y)
                            let plate = Rect2D(x: p.x, y: p.y - 2.6, width: length, height: 5.2)
                            out.chamferRect(plate, cut: 1.5, fill: HistoryChassis.iron)
                            HistoryChassis.rod(&out, p, end, gauge: 2.2)
                            if hasJewel {
                                HistoryChassis.jewel(&out, end, 3.2)
                            } else {
                                HistoryChassis.journal(&out, end, 2.8)
                            }
                        case let .idler(_, idlerTeeth, angle, _, _):
                            let dist = Self.unit * Float(station.teeth + idlerTeeth)
                            let end = point(px + cos(angle) * dist, station.y + sin(angle) * dist)
                            out.line(from: p, to: end, color: HistoryChassis.patina, width: 3.4, glow: 0)
                            HistoryChassis.rod(&out, p, end, gauge: 2.0)
                            HistoryChassis.journal(&out, end, 2.8)
                        case let .yoke(_, angle, crank, rodLength, palette):
                            let dir = SIMD2(cos(angle), sin(angle))
                            let perp = SIMD2(-dir.y, dir.x)
                            let sleeveCenter = SIMD2(p.x, p.y) + dir * (crank + rodLength * 0.58)
                            for k in -1...1 {
                                let c = sleeveCenter + dir * (Float(k) * 2.4)
                                let hHalf: Float = k == 0 ? 4.2 : 3.1
                                let a = c - perp * hHalf, b = c + perp * hHalf
                                out.line(from: Point2D(x: a.x, y: a.y), to: Point2D(x: b.x, y: b.y),
                                         color: palette.dark.rgba, width: 2.2, glow: 0)
                                out.line(from: Point2D(x: a.x, y: a.y), to: Point2D(x: b.x, y: b.y),
                                         color: palette.bright.rgba, width: 0.9, glow: 0)
                            }
                        }
                    }
                }.frame(width: w, height: h)
                Surface3D(id: "his.rack.0", transform: .identity) {
                    Scene3D(id: "his.rack.teeth") { f in
                        HistoryTooth.rack(x: f.x + axis, firstY: f.y + Self.firstTooth + Float(lo) * Self.pitch,
                                          count: max(0, hi - lo + 1), unit: Self.unit)
                    }.frame(width: w, height: h)
                }.frame(width: w, height: h)
                ForEach(stations, id: \.index) { station in
                    stationView(station, axis: axis)
                }
            }.frame(width: w, height: h)
        }.frame(width: w, height: h)
    }

    private func stationView(_ station: HistoryRackStation, axis: Float) -> AnySwiftalView {
        let w = size.width, h = size.height
        let px = axis + Self.unit * Float(station.teeth)
        let phase = Self.pinion(at: station.y, teeth: station.teeth)
        let pinID = Self.pinionID(index: station.index, teeth: station.teeth)
        let wheel = HistoryGearTrain.Wheel(
            id: pinID, teeth: station.teeth, direction: 1, center: .zero, phase: phase,
            parent: nil, style: station.style, palette: station.palette
        )
        let primary = Scene3D(id: wheel.id, transform: Transform3D(translation: SIMD3(0, 0, 2))) { frame in
            HistoryMechanism.spoked(wheel, center: Point2D(x: frame.x + px, y: frame.y + station.y), unit: Self.unit)
        }.frame(width: w, height: h)

        switch station.attachment {
        case .rod, .bracket:
            return AnySwiftalView(primary)

        case let .idler(baseID, idlerTeeth, angle, style, palette):
            let secondary = wheel.meshing(
                "\(station.index).t\(idlerTeeth)", teeth: idlerTeeth, along: angle,
                prefix: "his.case.aux.", style: style, palette: palette
            )
            let sx = px + secondary.center.x * Self.unit
            let sy = station.y + secondary.center.y * Self.unit
            let _ = baseID
            let pair = ZStack(alignment: .topLeading) {
                primary
                Scene3D(id: secondary.id, transform: Transform3D(translation: SIMD3(0, 0, 1.5))) { frame in
                    HistoryMechanism.spoked(secondary, center: Point2D(x: frame.x + sx, y: frame.y + sy), unit: Self.unit)
                }.frame(width: w, height: h)
            }.frame(width: w, height: h)
            return AnySwiftalView(pair)

        case let .yoke(_, angle, crank, rodLength, palette):
            let dir = SIMD2(cos(angle), sin(angle))
            let perp = SIMD2(-dir.y, dir.x)
            let p0 = SIMD2(px, station.y)
            let p1 = p0 + dir * (crank * 0.5)
            let p2 = p0 + dir * crank
            let prefix = "his.case.yoke.\(station.index).t\(station.teeth)."
            func anchor(_ p: SIMD2<Float>, depth: Float = 0) -> Transform3D {
                Transform3D(translation: SIMD3(0, 0, depth), anchor: SIMD3(p.x / w, p.y / h, 0), interactive: false)
            }
            let assembly = ZStack(alignment: .topLeading) {
                primary
                Surface3D(id: prefix + "0", transform: anchor(p0, depth: -1)) {
                    ZStack(alignment: .topLeading) {
                        Surface3D(id: prefix + "1", transform: anchor(p1)) {
                            Surface3D(id: prefix + "2", transform: anchor(p2)) {
                                Canvas(size: size) { f, out in
                                    let base = p2 + SIMD2(f.x, f.y)
                                    let tip = base + dir * rodLength
                                    out.line(from: Point2D(x: base.x, y: base.y), to: Point2D(x: tip.x, y: tip.y),
                                             color: palette.dark.rgba, width: 2.8, glow: 0)
                                    out.line(from: Point2D(x: base.x, y: base.y), to: Point2D(x: tip.x, y: tip.y),
                                             color: HistoryMechanism.ivory, width: 1.1, glow: 0)
                                    let sA = base - perp * (crank + 1.8), sB = base + perp * (crank + 1.8)
                                    out.line(from: Point2D(x: sA.x, y: sA.y), to: Point2D(x: sB.x, y: sB.y),
                                             color: HistoryChassis.iron, width: 3.6, glow: 0)
                                    out.line(from: Point2D(x: sA.x, y: sA.y), to: Point2D(x: sB.x, y: sB.y),
                                             color: palette.bright.rgba, width: 1.4, glow: 0)
                                }
                            }.frame(width: w, height: h)
                        }.frame(width: w, height: h)
                        Surface3D(id: prefix + "pin", transform: Transform3D(translation: SIMD3(0, 0, 2), interactive: false)) {
                            Canvas(size: size) { f, out in
                                HistoryChassis.journal(&out, Point2D(x: f.x + p2.x, y: f.y + p2.y), 1.8)
                            }
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }.frame(width: w, height: h)
            }.frame(width: w, height: h)
            return AnySwiftalView(assembly)
        }
    }
}

extension HistoryChassis {
    static let iron = HistoryFoundry.sootCharcoal
    static let patina = HistoryFoundry.castIron
    static let copper = HistoryFoundry.copper
    static let tarnish = HistoryFoundry.walnut
    static let shadow = HistoryFoundry.rivetShadow
    static let vellum = HistoryFoundry.parchment

    static func key(_ out: inout PrimitiveEmitter, _ f: Rect2D, depressed: Bool) {
        let b = f.expanded(-1)
        HistoryFoundry.rivetedPlate(
            &out, b, cut: 3.5,
            fill: depressed ? HistoryFoundry.sootCharcoal : HistoryFoundry.parchment,
            bevel: depressed ? HistoryFoundry.castIron : HistoryFoundry.walnut,
            rim: depressed ? HistoryFoundry.amberWarm : HistoryFoundry.brass,
            doubleHairline: b.height >= 26,
            rivets: b.width >= 36 && b.height >= 22
        )
        if depressed {
            // Gaslamp amber indicator pilot bar along the bottom lip of the engaged cast plate.
            let barW = min(22, max(8, b.width * 0.28))
            out.roundedRect(Rect2D(x: b.midX - barW / 2, y: b.maxY - 3.6, width: barW, height: 1.8),
                            fill: HistoryFoundry.amber)
        }
    }
}
