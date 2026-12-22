import Foundation
import Swiftal

/// Horizontal-axis odometer register. Each row (`received / remaining / total` or `t−1 / Δ / t`)
/// rides on its own independent horizontal shaft so wheels never share concentric vertical axes,
/// never reverse carry direction across adjacent columns, and stay legible from 3 to 19 digits
/// without swapping mechanisms.
struct HistoryRegister {
    struct Column: Equatable {
        let received, left, total: Int?
        let carry: Bool
    }
    let columns: [Column]
    let received, total: Int64?

    init(total limit: Int64?, received offset: Int64?) {
        let size = limit.flatMap { $0 > 0 ? $0 : nil }
        let bytes = size.flatMap { end in offset.flatMap { (0...end).contains($0) ? $0 : nil } }
        total = size
        received = bytes
        var place: Int64 = 1
        var carry = 0
        var rows: [Column] = []
        let count = max(9, String(size ?? 0).count)
        for i in 0..<count {
            defer { if i + 1 < count { place *= 10 } }
            guard let size, let bytes else {
                rows.append(Column(received: nil, left: nil, total: size.map { Int($0 / place % 10) }, carry: false))
                continue
            }
            let a = Int(bytes / place % 10), b = Int((size - bytes) / place % 10)
            let result = a + b + carry
            carry = result / 10
            rows.append(Column(received: a, left: b, total: result % 10, carry: carry == 1))
        }
        columns = rows.reversed()
    }

    init(_ notice: UpdateNotice) {
        let count: Int64?
        switch notice.phase {
        case .verifying, .ready, .installing, .restarting, .complete: count = notice.release?.bytes
        default: count = notice.receivedBytes
        }
        self.init(total: notice.release?.bytes, received: count)
    }
}

/// Heavy Industrial horizontal-axis (X-axis) brass odometer drum bank inside a riveted cast-iron cage.
///
/// Each 10-sided brass/ivory wheel rotates around its row's horizontal X shaft (`36°/digit`,
/// curved-cylinder metallic normals `isUnlit = false`, dark charcoal engraved numerals `isUnlit = true`),
/// with Geneva detent overshoot/snap-back (`dem.regkick.*` / `dem.regdetent.*`), per-row side brass
/// detent pawls (`dem.regpawl.<row>`), and rear-shaft Geneva carry levers (`dem.regcarry.*`).
struct HistoryFigureBank: SwiftalView {
    let size: Size2D
    private let scope: String
    private let digits: [[Int?]]
    private let rowValues: [Int64?]
    private let carry: [Bool]
    private let labels: [String]
    private let summary: String
    private let flat3D: Bool
    private let increaseContrast: Bool

    init(notice: UpdateNotice, size: Size2D, language: L10n.Language) {
        self.size = size
        self.scope = "update"
        self.flat3D = HistoryRenderMode.flat3D
        self.increaseContrast = HistoryRenderMode.increaseContrast
        let ledger = HistoryRegister(notice)
        digits = ledger.columns.map { [$0.received, $0.left, $0.total] }
        let rem = ledger.total.flatMap { t in ledger.received.map { t - $0 } }
        rowValues = [ledger.received, rem, ledger.total]
        carry = ledger.columns.map(\.carry)
        labels = L10n.withLocale(language.rawValue) {
            ["update.received", "update.remaining", "tree.total"].map { L10n.text($0) }
        }
        let spoken = [ledger.received, rem, ledger.total]
        summary = zip(labels, spoken).map { label, value in
            label + " " + (value.map { String($0) + " B" } ?? "—")
        }.joined(separator: ", ")
        for r in 0..<3 {
            _ = HistoryNumericMemory.resolveRegisterRow(scope: scope, row: r, newValue: rowValues[r], columnCount: digits.count)
        }
    }

    /// A first difference of adjacent peaks in whole percentage points.
    /// Never bridge a sampling gap or subtract incompatible units.
    init?(plot: HistoryPlot, language: L10n.Language) {
        switch plot.primary {
        case .cpu, .gpu, .memory, .battery: break
        default: return nil
        }
        let display = plot.display, i = display.index
        guard i > 0, let a = plot.primary.reading(display.window.bins[i - 1])?.peak,
              let b = plot.primary.reading(display.bin)?.peak,
              (0...100).contains(a), (0...100).contains(b) else { return nil }
        let prior = Int(a.rounded(.toNearestOrEven)), current = Int(b.rounded(.toNearestOrEven))
        let delta = current - prior
        size = Size2D(width: 98, height: 80)
        scope = "diff"
        flat3D = HistoryRenderMode.flat3D
        increaseContrast = HistoryRenderMode.increaseContrast
        digits = [100, 10, 1].map { unit in [prior, abs(delta), current].map { $0 / unit % 10 } }
        rowValues = [Int64(prior), Int64(abs(delta)), Int64(current)]
        carry = [false, false, false]
        labels = ["t−1", delta < 0 ? "Δ−" : delta > 0 ? "Δ+" : "Δ", "t"]
        summary = L10n.withLocale(language.rawValue) {
            L10n.text("history.difference", prior, current, delta)
        }
        for r in 0..<3 {
            _ = HistoryNumericMemory.resolveRegisterRow(scope: scope, row: r, newValue: rowValues[r], columnCount: digits.count)
        }
    }

    var body: some SwiftalView {
        // Unified horizontal-axis odometer drum bank across the full 3..19 digit range.
        // Because drum radius lives along the vertical/depth axis rather than column width,
        // even 19-digit `Int64.max` byte counts stay wide and legible without swapping mechanisms.
        cylinders
    }

    private var cylinders: some SwiftalView {
        let small = digits.count == 3
        let dense = digits.count > 9
        let inset: Float = small ? 0 : dense ? 6 : 16
        let axis: Float = small ? 22 : dense ? 48 : 68
        let unitW: Float = small ? 14 : 13
        let pitch = (size.width - axis - inset - unitW - 4) / Float(digits.count)
        let y: Float = small ? 40 : 160
        let h: Float = 21.0
        let contrast = increaseContrast
        // One `36°` digit sector spans `14.8 · π/10 ≈ 4.65pt` of arc each side of centre, the slit half-height.
        // A numeral is printed in `±3.8pt` of it, so at rest the neighbours' ink projects beyond `±5.0pt`
        // (behind the mask) and mid-roll the two part-visible numerals stay `≥ 1.7pt` apart.
        let radius: Float = 14.8
        // `3pt` (`1.8pt` dense) between drums for the brass separation flange seen through each slit.
        let wheelWidth = max(6.0, pitch - (dense ? 1.8 : 3.0))
        let face = Self.drum(.zero, r: radius, width: wheelWidth, marked: true, sum: false, contrast: contrast)
        let sum = Self.drum(.zero, r: radius, width: wheelWidth, marked: true, sum: true, contrast: contrast)
        let blank = Self.drum(.zero, r: radius, width: wheelWidth, marked: false, sum: false, contrast: contrast)
        let bedZ: Float = flat3D ? -1.6 : -(radius * 2 + 1.5)
        let drumZ: Float = flat3D ? -0.6 : -(radius + 0.6)
        let rulerZ: Float = 0.5
        let apertureHalfH: Float = 4.65

        return ZStack(alignment: .topLeading) {
            Surface3D(id: "dem.register.bed", transform: Transform3D(translation: SIMD3(0, 0, bedZ))) {
                Canvas(size: size) { f, out in
                    let cy = f.y + y
                    let bankLeft = f.x + axis
                    let bankWidth = Float(digits.count) * pitch
                    out.roundedRect(Rect2D(x: bankLeft - 1, y: cy - 39, width: bankWidth + 2, height: 78),
                                    fill: HistoryFoundry.sootCharcoal)
                    // Three independent horizontal drive shafts (one per row) behind the drums.
                    for j in 0..<3 {
                        let rowY = cy + Float(j - 1) * h
                        let shaftStart = Point2D(x: bankLeft - 2, y: rowY)
                        let shaftEnd = Point2D(x: bankLeft + bankWidth + 2, y: rowY)
                        HistoryChassis.rod(&out, shaftStart, shaftEnd, gauge: 2.2)
                    }
                }
            }.frame(width: size.width, height: size.height)

            ForEach(0..<digits.count, id: \.self) { index in
                let x = axis + (Float(index) + 0.5) * pitch
                ForEach(0..<3, id: \.self) { row in
                    let digit = digits[index][row]
                    // Horizontal X-axis rotation: `theta = -digit * π/5` brings `digit` cleanly to `+Z`.
                    let theta = -Float(digit ?? 0) * .pi / 5
                    let rowY = y + Float(row - 1) * h
                    let position = SIMD3(x, rowY, drumZ)
                    let drumAnchor = SIMD3(x / max(1, size.width), rowY / max(1, size.height), drumZ)
                    let transform = flat3D
                        ? Transform3D(translation: position)
                        : Transform3D(translation: position, rotationEuler: SIMD3(theta, 0, 0))
                    // Outer Geneva detent overshoot + snap-back wrappers (`dem.regkick.*` + `dem.regdetent.*`).
                    Surface3D(id: "dem.regkick.\(row).\(index)", transform: Transform3D(anchor: drumAnchor)) {
                        Surface3D(id: "dem.regdetent.\(row).\(index)", transform: Transform3D(anchor: drumAnchor)) {
                            Scene3D(id: "dem.figure.\(row).\(index)", transform: transform) { f in
                                var mesh = flat3D
                                    ? Self.flatDrum(digit: digit, width: wheelWidth, halfH: apertureHalfH + 0.5, sum: row == 2, contrast: contrast)
                                    : (digit == nil ? blank : row == 2 ? sum : face)
                                if f.x != 0 || f.y != 0 {
                                    let shift = SIMD3(f.x, f.y, Float(0))
                                    for i in mesh.vertices.indices { mesh.vertices[i].position += shift }
                                }
                                return mesh
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }

                // Inter-column rocking rust-red Geneva carry lever mounted on the rear parallel carry shaft.
                if index > 0 {
                    let carryPos = Point2D(x: x - pitch * 0.5, y: y + 10)
                    let carryAnchor = SIMD3(carryPos.x / max(1, size.width), carryPos.y / max(1, size.height), 0)
                    let activeCarry = carry.indices.contains(index) && carry[index]
                    Surface3D(id: "dem.regcarryup.\(index)", transform: Transform3D(anchor: carryAnchor)) {
                        Scene3D(id: "dem.regcarry.\(index)", transform: Transform3D(translation: SIMD3(0, 0, rulerZ + 1.0))) { f in
                            Self.carryLeverMesh(at: Point2D(x: f.x + carryPos.x, y: f.y + carryPos.y), active: activeCarry)
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }
            }

            // Three independent row detent pawls (one per horizontal shaft — physically locks each row separately!).
            ForEach(0..<3, id: \.self) { row in
                let pawlX = size.width - inset - unitW - 2.5
                let pawlY = y + Float(row - 1) * h
                let pawlPos = Point2D(x: pawlX, y: pawlY)
                let pawlAnchor = SIMD3(pawlPos.x / max(1, size.width), pawlPos.y / max(1, size.height), 0)
                Surface3D(id: "dem.regpawlup.\(row)", transform: Transform3D(anchor: pawlAnchor)) {
                    Scene3D(id: "dem.regpawl.\(row)", transform: Transform3D(translation: SIMD3(0, 0, rulerZ + 0.8))) { f in
                        Self.detentPawlMesh(at: Point2D(x: f.x + pawlPos.x, y: f.y + pawlPos.y))
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }

            // Coplanar front cast-iron faceplate framing all three viewing slits,
            // side labels, unit shutters, rivets, and outer bezel with zero tilt parallax.
            Surface3D(id: "dem.register.rulers", transform: Transform3D(translation: SIMD3(0, 0, rulerZ))) {
                Canvas(size: size) { f, out in
                    let shadowAlpha: Float = contrast ? 0.24 : 0.5
                    let left = f.x + inset, right = f.maxX - inset, cy = f.y + y
                    let box = Rect2D(x: left, y: cy - 40, width: right - left, height: 80)
                    let bankLeft = f.x + axis
                    let bankWidth = Float(digits.count) * pitch
                    let bankRight = bankLeft + bankWidth

                    // Left label panel & right unit panel around the drum aperture bank.
                    out.roundedRect(Rect2D(x: left + 1.5, y: cy - 39, width: max(0, axis - inset - 1.5), height: 78),
                                    fill: HistoryFoundry.sootCharcoal)
                    out.roundedRect(Rect2D(x: bankRight, y: cy - 39, width: max(0, right - bankRight - 1.5), height: 78),
                                    fill: HistoryFoundry.sootCharcoal)

                    // Outer opaque top/bottom bands sealing the 14.8pt drums cleanly inside the 80pt cage.
                    let outerBandH = max(0, 40 - 1.5 * h)
                    out.roundedRect(Rect2D(x: bankLeft - 1, y: cy - 40, width: bankWidth + 2, height: outerBandH + 1),
                                    fill: HistoryFoundry.sootCharcoal)
                    out.roundedRect(Rect2D(x: bankLeft - 1, y: cy + 1.5 * h - 1, width: bankWidth + 2, height: outerBandH + 1),
                                    fill: HistoryFoundry.sootCharcoal)
                    for row in -1...1 {
                        let rowCenter = cy + Float(row) * h
                        let maskH = h * 0.5 - apertureHalfH + 0.5
                        // 100% opaque cast-iron mask bars strictly hiding adjacent ±36° facets.
                        out.roundedRect(Rect2D(x: bankLeft - 0.5, y: rowCenter - h * 0.5 - 0.5, width: bankWidth + 1, height: maskH),
                                        fill: HistoryFoundry.sootCharcoal)
                        out.roundedRect(Rect2D(x: bankLeft - 0.5, y: rowCenter + apertureHalfH, width: bankWidth + 1, height: maskH),
                                        fill: HistoryFoundry.sootCharcoal)
                        // Recessed slit shadow: a dark `0.5pt` band under each lip and a softer `0.35pt` band
                        // inside it, both ending at `±3.8pt`, clear of every printed stroke at rest.
                        for (depth, inset, alpha) in [(Float(0.5), Float(0), shadowAlpha), (0.35, 0.5, shadowAlpha * 0.42)] {
                            out.roundedRect(Rect2D(x: bankLeft, y: rowCenter - apertureHalfH + inset, width: bankWidth, height: depth),
                                            fill: HistoryFoundry.rivetShadow.opacity(alpha))
                            out.roundedRect(Rect2D(x: bankLeft, y: rowCenter + apertureHalfH - inset - depth, width: bankWidth, height: depth),
                                            fill: HistoryFoundry.rivetShadow.opacity(alpha))
                        }
                        // Fine brass window bezel lips along the masked boundary.
                        out.line(from: Point2D(x: bankLeft, y: rowCenter - apertureHalfH - 0.4),
                                 to: Point2D(x: bankLeft + bankWidth, y: rowCenter - apertureHalfH - 0.4),
                                 color: HistoryFoundry.brass.opacity(0.75), width: 0.8, glow: 0)
                        out.line(from: Point2D(x: bankLeft, y: rowCenter + apertureHalfH + 0.4),
                                 to: Point2D(x: bankLeft + bankWidth, y: rowCenter + apertureHalfH + 0.4),
                                 color: HistoryFoundry.brassDark.opacity(0.85), width: 0.8, glow: 0)
                    }
                    for i in carry.indices where carry[i] {
                        let x = bankLeft + (Float(i) + 0.5) * pitch
                        let q = Rect2D(x: x - pitch / 2 - 2, y: cy + 7.5, width: 4, height: 6)
                        out.roundedRect(q, fill: HistoryFoundry.rustRed)
                        out.roundedRect(Rect2D(x: q.x, y: q.y, width: q.width, height: 1.5), fill: HistoryFoundry.ivory)
                    }
                    // Shaft end rivets, row labels, and recessed unit shutters coplanar with the slits.
                    for j in 0..<3 {
                        let rowY = cy + Float(j - 1) * h
                        let shaftStart = Point2D(x: f.x + axis - 2, y: rowY)
                        let shaftEnd = Point2D(x: right - unitW - 2, y: rowY)
                        HistoryFoundry.rivet(&out, at: shaftStart, radius: 1.5, cap: HistoryFoundry.copper)
                        HistoryFoundry.rivet(&out, at: shaftEnd, radius: 1.5, cap: HistoryFoundry.copper)

                        let rect = Rect2D(x: left + 3, y: rowY - 8, width: axis - inset - 6, height: 16)
                        out.sheetText(labels[j], rect, HistoryFoundry.instrumentFont(dense ? 9 : 10),
                                      j == 1 && small ? HistoryFoundry.amber : HistoryFoundry.ivory, alignment: .center)
                        let suffix = Rect2D(x: right - unitW - 1, y: rowY - 7.5, width: unitW - 1, height: 15)
                        HistoryFoundry.unitShutter(&out, suffix, accent: HistoryFoundry.brass)
                        let unit = small ? (j == 1 ? "pp" : "%") : "B"
                        out.sheetText(unit, suffix, HistoryFoundry.instrumentFont(9.5), HistoryFoundry.ivory, alignment: .center)
                    }
                    // Outer hollow cast-iron bezel frame around the faceplate.
                    out.chamferRect(box.expanded(0.8), cut: 4.5, fill: .clear, border: HistoryFoundry.rivetShadow, borderWidth: 1.4)
                    out.chamferRect(box, cut: 4.0, fill: .clear, border: HistoryFoundry.castIron, borderWidth: 1.4)
                    out.chamferRect(box.expanded(-1.0), cut: 3.2, fill: .clear, border: HistoryFoundry.brass, borderWidth: 1.0)
                    let topW = max(2, box.width - 12)
                    out.line(from: Point2D(x: box.x + 6, y: box.y + 0.5),
                             to: Point2D(x: box.x + 6 + topW, y: box.y + 0.5),
                             color: HistoryFoundry.brassBright.opacity(0.55), width: 0.8, glow: 0)
                }
            }.frame(width: size.width, height: size.height)

            // Static lit assemblies (no transform, no flight). Each mesh stays outside every
            // `dem.figure.*` slit's printed area and carries no `isUnlit` vertex.
            let plan = Plan(columns: digits.count, axis: axis, pitch: pitch, y: y, rowPitch: h,
                            apertureHalfH: apertureHalfH, rulerZ: rulerZ, drumZ: drumZ, radius: radius,
                            wheelWidth: wheelWidth, carry: carry, contrast: contrast)
            Scene3D(id: "dem.regcage") { f in
                plan.cage(origin: Point2D(x: f.x, y: f.y))
            }.frame(width: size.width, height: size.height)
            if !flat3D {
                Scene3D(id: "dem.regflange") { f in
                    plan.flanges(origin: Point2D(x: f.x, y: f.y))
                }.frame(width: size.width, height: size.height)
            }
            Scene3D(id: "dem.regtrain") { f in
                plan.carryTrain(origin: Point2D(x: f.x, y: f.y))
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
        .accessibility(identifier: small ? "history.difference" : "update.bytes", label: summary, role: .staticText)
    }

    /// Static geometry plan for the coaxial drum register. All three meshes are built from the same
    /// layout constants the `dem.figure.*` drums and the ruler slits use, so they never drift apart.
    private struct Plan: Sendable {
        let columns: Int
        let axis, pitch, y, rowPitch, apertureHalfH, rulerZ, drumZ, radius, wheelWidth: Float
        let carry: [Bool]
        let contrast: Bool

        private var glint: Float { contrast ? 0.42 : 0.28 }
        private var bevel: ColorRGBA { contrast ? HistoryFoundry.brass : HistoryFoundry.brassDark }

        /// `dem.regcage`: chamfered cast-iron gallery rims along every slit edge (raised to `rulerZ + 1.6`,
        /// so each masked band between two slits reads as a framed cutaway window), inward-facing well
        /// walls from the ruler plane down to `-0.3` (in front of the `-0.6` drum and `-0.48` ink), and
        /// brass hex corner bolts. The two right-hand bolts beside the top gallery give way to the spur gear.
        func cage(origin: Point2D) -> Mesh3D {
            typealias Cast = HistoryNumericCast
            var m = Mesh3D()
            let left = origin.x + axis, right = left + Float(columns) * pitch, cy = origin.y + y
            let wellZ: Float = -0.3
            for row in -1...1 {
                let rc = cy + Float(row) * rowPitch
                for sign: Float in [-1, 1] {
                    let inner = rc + sign * (apertureHalfH + 0.1), outer = rc + sign * (apertureHalfH + 1.45)
                    Cast.slab(&m, Rect2D(x: left - 0.6, y: min(inner, outer), width: right - left + 1.2, height: abs(outer - inner)),
                              z0: rulerZ, z1: rulerZ + 1.6, cut: 0.5, top: HistoryFoundry.castIron, bevel: bevel,
                              wall: HistoryFoundry.rivetShadow, emissive: glint)
                    let edge = rc + sign * apertureHalfH
                    Cast.quad(&m, SIMD3(left, edge, rulerZ), SIMD3(right, edge, rulerZ),
                              SIMD3(right, edge, wellZ), SIMD3(left, edge, wellZ), HistoryFoundry.rivetShadow)
                    let besideGear = (row == -1 && sign > 0) || (row == 0 && sign < 0)
                    for x in besideGear ? [left - 1.3] : [left - 1.3, right + 1.3] {
                        let bolt = Point2D(x: x, y: rc + sign * (apertureHalfH + 1.75))
                        Cast.polarPrism(&m, center: bolt, z0: rulerZ, z1: rulerZ + 1.9, hub: 0,
                                        profile: Cast.ringProfile(sides: 6, radius: 0.95, phase: .pi / 6),
                                        face: HistoryFoundry.brass, wall: HistoryFoundry.brassDark, emissive: glint)
                        Cast.polarPrism(&m, center: bolt, z0: rulerZ + 1.9, z1: rulerZ + 2.2, hub: 0,
                                        profile: Cast.ringProfile(sides: 10, radius: 0.45),
                                        face: HistoryFoundry.brassBright, wall: HistoryFoundry.brass, emissive: glint)
                    }
                }
                for x in [left, right] {
                    Cast.quad(&m, SIMD3(x, rc - apertureHalfH, rulerZ), SIMD3(x, rc + apertureHalfH, rulerZ),
                              SIMD3(x, rc + apertureHalfH, wellZ), SIMD3(x, rc - apertureHalfH, wellZ),
                              HistoryFoundry.rivetShadow)
                }
            }
            return m
        }

        /// `dem.regflange`: shared X spindle per row plus a smooth brass separation flange in every inter-drum
        /// gap (`0.85 ×` gap wide, `r + 0.5` radius, front at `drumZ + r + 0.5 = -0.1`). Through each slit the
        /// flange reads as a curved brass ring between two numerals, never over one. Omitted in `flat3D`.
        func flanges(origin: Point2D) -> Mesh3D {
            typealias Cast = HistoryNumericCast
            var m = Mesh3D()
            let left = origin.x + axis, cy = origin.y + y
            let gap = max(0.4, pitch - wheelWidth)
            for row in -1...1 {
                let rc = cy + Float(row) * rowPitch
                Cast.cylinderX(&m, y: rc, z: drumZ, radius: 1.6, from: left - 1, to: left + Float(columns) * pitch + 1,
                               color: HistoryFoundry.castIron, emissive: glint)
                for i in 0...columns {
                    let x = left + Float(i) * pitch
                    Cast.cylinderX(&m, y: rc, z: drumZ, radius: radius + 0.5, from: x - 0.425 * gap, to: x + 0.425 * gap,
                                   sides: 24, color: i == columns ? HistoryFoundry.copper : HistoryFoundry.brass,
                                   emissive: glint)
                }
            }
            return m
        }

        /// `dem.regtrain`, mounted head-on in the top gallery (the masked band between the `t-1` and `Δ+`
        /// slits): a machined steel carry arbor, a `4`-slot Geneva wheel (`R = min(4, 0.27 · pitch)`) on every
        /// inter-column boundary with its driver — locking disc, crank and pin — at the `√2 R` centre distance,
        /// the pin lit amber while `carry[i]` is set (matching `dem.regcarry.<i>`), else bright brass; the
        /// right-hand `12`-tooth spur drive gear; and, in the bottom gallery, the steel lever shaft the
        /// `dem.regcarry.*` levers rock on.
        func carryTrain(origin: Point2D) -> Mesh3D {
            typealias Cast = HistoryNumericCast
            var m = Mesh3D()
            let left = origin.x + axis, right = left + Float(columns) * pitch
            let arborY = origin.y + y - rowPitch * 0.5
            let steel = HistoryNumericCast.steel
            Cast.slab(&m, Rect2D(x: left - 2.4, y: arborY - 1.6, width: 2.0, height: 3.2), z0: rulerZ, z1: 2.0, cut: 0.4,
                      top: HistoryFoundry.castIron, bevel: bevel, wall: HistoryFoundry.rivetShadow, emissive: glint)
            Cast.cylinderX(&m, y: arborY, z: 0.95, radius: 0.7, from: left - 1.2, to: right + 2.2, sides: 12,
                           color: steel, emissive: glint)
            let wheelR = min(4.0, pitch * 0.27)
            // Engagement 35° into the stroke: slot axis at `α`, pin at `d` from the wheel centre with `|pin − driver| = R`.
            let alpha: Float = 35 * .pi / 180
            let span = wheelR * Float(2).squareRoot()
            let d = span * cos(alpha) - (wheelR * wheelR - span * span * sin(alpha) * sin(alpha)).squareRoot()
            for i in 1..<max(1, columns) {
                let c = Point2D(x: left + Float(i) * pitch, y: arborY)
                Cast.polarPrism(&m, center: c, z0: 0.9, z1: 1.55, hub: wheelR * 0.18,
                                profile: Cast.genevaProfile(radius: wheelR, phase: alpha),
                                face: HistoryFoundry.brassBright, wall: HistoryFoundry.brass, emissive: glint)
                Cast.polarPrism(&m, center: c, z0: 1.55, z1: 1.9, hub: 0,
                                profile: Cast.ringProfile(sides: 6, radius: wheelR * 0.24),
                                face: HistoryFoundry.copper, wall: HistoryFoundry.brassDark, emissive: glint)
                let driver = Point2D(x: c.x + span, y: c.y)
                Cast.polarPrism(&m, center: driver, z0: 0.8, z1: 1.3, hub: 0,
                                profile: Cast.ringProfile(sides: 20, radius: wheelR * 0.55),
                                face: HistoryFoundry.brassDark, wall: HistoryFoundry.rivetShadow, emissive: glint)
                let pin = Point2D(x: c.x + d * cos(alpha), y: c.y + d * sin(alpha))
                let along = SIMD2(pin.x - driver.x, pin.y - driver.y) / wheelR
                let side = SIMD2(-along.y, along.x) * 0.45
                func lift(_ p: SIMD2<Float>) -> SIMD3<Float> { SIMD3(p.x, p.y, 1.62) }
                let a = SIMD2(driver.x, driver.y), b = SIMD2(pin.x, pin.y)
                Cast.quad(&m, lift(a - side), lift(b - side), lift(b + side), lift(a + side), HistoryFoundry.brass,
                          emissive: glint, normal: SIMD3(0, 0, 1))
                let active = carry.indices.contains(i) && carry[i]
                Cast.polarPrism(&m, center: pin, z0: 0.9, z1: 2.1, hub: 0,
                                profile: Cast.ringProfile(sides: 10, radius: min(0.55, wheelR * 0.13)),
                                face: active ? HistoryFoundry.amber : HistoryFoundry.brassBright,
                                wall: active ? HistoryFoundry.copper : HistoryFoundry.brass, emissive: active ? 0.85 : glint + 0.2)
                Cast.polarPrism(&m, center: driver, z0: 1.3, z1: 1.75, hub: 0,
                                profile: Cast.ringProfile(sides: 6, radius: wheelR * 0.2, phase: .pi / 6),
                                face: HistoryFoundry.copper, wall: HistoryFoundry.copperDark, emissive: glint)
            }
            let drive = Point2D(x: right + 1.5, y: arborY)
            Cast.polarPrism(&m, center: drive, z0: 0.8, z1: 1.7, hub: 0.6,
                            profile: Cast.gearProfile(teeth: 12, root: 3.15, tip: 3.85),
                            face: HistoryFoundry.brass, wall: HistoryFoundry.brassDark, emissive: glint + 0.1)
            Cast.polarPrism(&m, center: drive, z0: 1.7, z1: 2.1, hub: 0,
                            profile: Cast.ringProfile(sides: 6, radius: 1.1, phase: .pi / 6),
                            face: HistoryFoundry.copper, wall: HistoryFoundry.brassDark, emissive: glint)
            let leverY = origin.y + y + 10
            Cast.cylinderX(&m, y: leverY, z: 0.95, radius: 0.6, from: left - 1.2, to: right + 0.6, sides: 10,
                           color: steel, emissive: glint)
            return m
        }
    }

    // A single-line engraved numeral, in a 4 × 8 grid. Triangles
    // keep the marks visible at grazing angles under orthographic projection.
    static let marks: [[Int]] = [
        [10,30,41,47,38,18,7,1,10], [2,20,28,8,48], [1,10,30,41,43,5,8,48],
        [0,30,41,43,24,34,45,47,38,8], [37,30,5,45], [40,0,4,34,45,47,38,8],
        [40,20,2,7,18,38,47,45,34,4], [0,40,18], [14,3,1,10,30,41,43,34,14,5,7,18,38,47,45,34],
        [4,34,43,41,30,10,1,3,14,34,43,46,28,8]
    ]

    /// True cylindrical horizontal-axis (X) odometer drum.
    ///
    /// Each `36°` digit sector is `4` smooth-normal strips (`3` on a blank drum) on a radius-`r` cylinder,
    /// so Blinn-Phong shades a continuous curvature instead of flat facets, and the sector edges dip to
    /// `86%` albedo as the printed gutter between numerals. Numerals are bent onto radius `r + 0.12`
    /// (strokes split every `0.9pt`) and confined to `±glyphArc(r)` of arc inside their `±πr/10` sector:
    /// neighbouring numerals keep a `≥ 2.4pt` gap, so mid-roll the slit shows two whole, separated part
    /// glyphs and never two colliding ones. The surface is symmetric about the axle, so `mesh.bounds` (the
    /// `dem.figure.*` rotation pivot) stays centred on it. A blank drum stays at `240` indices
    /// (`10 × (3 strips + 1 dash) × 6`), the size `HistoryContrastTests` uses to skip it.
    static func drum(_ center: Point2D, r: Float, width: Float? = nil,
                     marked: Bool, sum: Bool, contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let face = sum ? HistoryFoundry.ivory : RGB(hex: 0xEDE0C6).rgba
        let metalEmissive: Float = contrast ? 0.55 : 0.24
        let halfW = (width ?? (r * 1.15)) * 0.5
        let sector = Float.pi / 5
        let inkR = r + 0.12

        // Point at angular offset `a` from sector `t`'s centre on radius `rad`. Local `(rad·sin a, rad·cos a)`
        // turned by `t` about X lands at world angle `β = a − t`: `y = rad·sin β`, `z = rad·cos β`.
        func vertex(_ t: Float, _ x: Float, _ a: Float, _ rad: Float, _ color: ColorRGBA, unlit: Bool, emissive: Float) {
            let n = SIMD3<Float>(0, sin(a - t), cos(a - t))
            var v = Vertex3D(position: SIMD3(center.x + x, center.y + rad * n.y, rad * n.z), normal: n,
                             color: color, emissive: emissive)
            v.isUnlit = unlit
            mesh.vertices.append(v)
        }
        func quad() {
            let i = UInt32(mesh.vertices.count - 4)
            mesh.indices += [i, i + 1, i + 2, i, i + 2, i + 3]
        }
        func seam(_ color: ColorRGBA, _ a: Float) -> ColorRGBA {
            guard abs(abs(a) - sector / 2) < 1e-4 else { return color }
            return ColorRGBA(r: color.r * 0.86, g: color.g * 0.86, b: color.b * 0.86, a: color.a)
        }

        let rim = min(1.3, halfW * 0.16)
        let bands: [(Float, Float, ColorRGBA)] = marked
            ? [(-halfW, -halfW + rim, HistoryFoundry.walnut), (-halfW + rim, halfW - rim, face), (halfW - rim, halfW, HistoryFoundry.brass)]
            : [(-halfW, halfW, face)]
        let strips = marked ? 4 : 3
        let glyphHalf = glyphArc(r)
        let strokeHalf: Float = min(0.62, glyphHalf * 0.17)
        let usableW = max(1.6, halfW - rim - 0.55)
        let usableH = glyphHalf - strokeHalf
        let stepX = min(usableW / 2, usableH * 0.44)
        let stepY = usableH / 4
        func xy(_ k: Int) -> SIMD2<Float> {
            SIMD2(Float(k / 10 - 2) * stepX, Float(k % 10 - 4) * stepY)
        }

        for digit in 0..<10 {
            let t = Float(digit) * sector
            for j in 0..<strips {
                let a0 = -sector / 2 + Float(j) * sector / Float(strips)
                let a1 = a0 + sector / Float(strips)
                for (x0, x1, color) in bands {
                    vertex(t, x0, a0, r, seam(color, a0), unlit: false, emissive: metalEmissive)
                    vertex(t, x1, a0, r, seam(color, a0), unlit: false, emissive: metalEmissive)
                    vertex(t, x1, a1, r, seam(color, a1), unlit: false, emissive: metalEmissive)
                    vertex(t, x0, a1, r, seam(color, a1), unlit: false, emissive: metalEmissive)
                    quad()
                }
            }

            let mark = marked ? marks[digit] : [4, 44]
            for (u, v) in zip(mark, mark.dropFirst()) {
                let a = xy(u), b = xy(v)
                let len = hypot(b.x - a.x, b.y - a.y)
                guard len > 1e-4 else { continue }
                let d = (b - a) / len
                let n = SIMD2(-d.y, d.x) * strokeHalf
                let cap = d * (strokeHalf * 0.45)
                let p0 = a - n - cap, p1 = b - n + cap, p2 = b + n + cap, p3 = a + n - cap
                let pieces = marked ? max(1, Int((len / 0.9).rounded(.up))) : 1
                for i in 0..<pieces {
                    let s0 = Float(i) / Float(pieces), s1 = Float(i + 1) / Float(pieces)
                    for p in [p0 + (p1 - p0) * s0, p0 + (p1 - p0) * s1, p3 + (p2 - p3) * s1, p3 + (p2 - p3) * s0] {
                        vertex(t, p.x, p.y / inkR, inkR, HistoryFoundry.sootCharcoal, unlit: true, emissive: 0)
                    }
                    quad()
                }
            }
        }
        return mesh
    }

    /// Half-height (arc, points) of a drum numeral: `3.8pt` on the `14.8pt` register drum, leaving a
    /// `≥ 0.85pt` printed gutter to each `±4.65pt` sector edge (`≥ 1.7pt` between neighbouring numerals).
    static func glyphArc(_ r: Float) -> Float {
        min(3.8, r * .pi / 10 - 0.85)
    }

    /// Single flat `+Z` drum facet for the `flat3D` morph cassette so tilting `dem.xf.cage`
    /// never exposes adjacent ±36° cylinder facets or shears against the front slit mask.
    static func flatDrum(digit: Int?, width: Float, halfH: Float, sum: Bool, contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let face = sum ? HistoryFoundry.ivory : RGB(hex: 0xEDE0C6).rgba
        let metalEmissive: Float = contrast ? 0.72 : 0.62
        let halfW = width * 0.5
        let rim = min(1.3, halfW * 0.16)

        func point(_ lx: Float, _ ly: Float, _ lz: Float, _ ink: ColorRGBA, unlit: Bool, emissive: Float) {
            var v = Vertex3D(position: SIMD3(lx, ly, lz), normal: SIMD3(0, 0, 1), color: ink, emissive: emissive)
            v.isUnlit = unlit
            mesh.vertices.append(v)
        }
        func quad() {
            let i = UInt32(mesh.vertices.count - 4)
            mesh.indices += [i, i + 1, i + 2, i, i + 2, i + 3]
        }

        for (x0, x1, color) in [(-halfW, -halfW + rim, HistoryFoundry.walnut),
                                (-halfW + rim, halfW - rim, face),
                                (halfW - rim, halfW, HistoryFoundry.brass)] {
            point(x0, -halfH, 0, color, unlit: false, emissive: metalEmissive)
            point(x1, -halfH, 0, color, unlit: false, emissive: metalEmissive)
            point(x1,  halfH, 0, color, unlit: false, emissive: metalEmissive)
            point(x0,  halfH, 0, color, unlit: false, emissive: metalEmissive)
            quad()
        }

        let mark = digit.map { marks[$0] } ?? [4, 44]
        let usableW = max(1.6, halfW - rim - 0.55)
        let usableH = max(2.4, halfH - 0.65)
        let stepX = min(usableW / 2, usableH * 0.34)
        let stepY = usableH / 4
        let strokeHalf = min(0.76, max(0.46, stepX * 0.46))
        func xy(_ k: Int) -> SIMD2<Float> {
            SIMD2(Float(k / 10 - 2) * stepX, Float(k % 10 - 4) * stepY)
        }
        for (u, v) in zip(mark, mark.dropFirst()) {
            let a = xy(u), b = xy(v)
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 1e-4 else { continue }
            let d = (b - a) / len
            let n = SIMD2(-d.y, d.x) * strokeHalf
            let cap = d * (strokeHalf * 0.45)
            for p in [a - n - cap, b - n + cap, b + n + cap, a + n - cap] {
                point(p.x, p.y, 0.14, HistoryFoundry.sootCharcoal, unlit: true, emissive: 0)
            }
            quad()
        }
        return mesh
    }

    private static func detentPawlMesh(at p: Point2D) -> Mesh3D {
        var mesh = Mesh3D()
        let arm = Rect2D(x: p.x - 1.4, y: p.y - 3.2, width: 2.8, height: 6.4)
        mesh.block(arm, cut: 0.7, bottom: -0.4, top: 0.9,
                   face: HistoryFoundry.brass, wall: HistoryFoundry.castIron, rim: HistoryFoundry.ivory)
        let tooth = Rect2D(x: p.x - 2.6, y: p.y - 1.1, width: 2.0, height: 2.2)
        mesh.block(tooth, cut: 0.4, bottom: 0.0, top: 1.0,
                   face: HistoryFoundry.copper, wall: HistoryFoundry.walnut, rim: HistoryFoundry.ivory)
        let pin = Rect2D(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)
        mesh.block(pin, cut: 0.4, bottom: 0.7, top: 1.4,
                   face: HistoryFoundry.rustRed, wall: HistoryFoundry.walnut, rim: HistoryFoundry.ivory)
        return mesh
    }

    private static func carryLeverMesh(at p: Point2D, active: Bool) -> Mesh3D {
        var mesh = Mesh3D()
        let bodyColor = HistoryFoundry.rustRed
        let rimColor = active ? HistoryFoundry.amber : HistoryFoundry.brass
        let arm = Rect2D(x: p.x - 2.0, y: p.y - 3.6, width: 4.0, height: 7.2)
        mesh.block(arm, cut: 0.9, bottom: -0.4, top: 0.9,
                   face: bodyColor, wall: HistoryFoundry.castIron, rim: rimColor)
        let cap = Rect2D(x: p.x - 1.6, y: p.y - 3.4, width: 3.2, height: 1.6)
        mesh.block(cap, cut: 0.4, bottom: 0.5, top: 1.2,
                   face: active ? HistoryFoundry.amber : HistoryFoundry.ivory,
                   wall: HistoryFoundry.walnut, rim: HistoryFoundry.ivory)
        return mesh
    }
}
