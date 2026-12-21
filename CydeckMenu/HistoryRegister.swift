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
/// with Geneva detent overshoot/snap-back (`his.regkick.*` / `his.regdetent.*`), per-row side brass
/// detent pawls (`his.regpawl.<row>`), and rear-shaft Geneva carry levers (`his.regcarry.*`).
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
        // Drum radius fits strictly one digit facet inside each viewing slit:
        // `facetHalfH = 14.8 * tan(18°) ≈ 4.81pt` (9.62pt face) > `apertureHalfH = 4.65pt` (9.3pt slit).
        let radius: Float = 14.8
        let wheelWidth = max(6.0, pitch - (dense ? 1.2 : 2.2))
        let face = Self.drum(.zero, r: radius, width: wheelWidth, marked: true, sum: false, contrast: contrast)
        let sum = Self.drum(.zero, r: radius, width: wheelWidth, marked: true, sum: true, contrast: contrast)
        let blank = Self.drum(.zero, r: radius, width: wheelWidth, marked: false, sum: false, contrast: contrast)
        let bedZ: Float = flat3D ? -1.6 : -(radius * 2 + 1.5)
        let drumZ: Float = flat3D ? -0.6 : -(radius + 0.6)
        let rulerZ: Float = 0.5
        let apertureHalfH: Float = 4.65

        return ZStack(alignment: .topLeading) {
            Surface3D(id: "his.register.bed", transform: Transform3D(translation: SIMD3(0, 0, bedZ))) {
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
                    // Outer Geneva detent overshoot + snap-back wrappers (`his.regkick.*` + `his.regdetent.*`).
                    Surface3D(id: "his.regkick.\(row).\(index)", transform: Transform3D(anchor: drumAnchor)) {
                        Surface3D(id: "his.regdetent.\(row).\(index)", transform: Transform3D(anchor: drumAnchor)) {
                            Scene3D(id: "his.figure.\(row).\(index)", transform: transform) { f in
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
                    Surface3D(id: "his.regcarryup.\(index)", transform: Transform3D(anchor: carryAnchor)) {
                        Scene3D(id: "his.regcarry.\(index)", transform: Transform3D(translation: SIMD3(0, 0, rulerZ + 1.0))) { f in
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
                Surface3D(id: "his.regpawlup.\(row)", transform: Transform3D(anchor: pawlAnchor)) {
                    Scene3D(id: "his.regpawl.\(row)", transform: Transform3D(translation: SIMD3(0, 0, rulerZ + 0.8))) { f in
                        Self.detentPawlMesh(at: Point2D(x: f.x + pawlPos.x, y: f.y + pawlPos.y))
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }

            // Coplanar front cast-iron faceplate framing all three viewing slits,
            // side labels, unit shutters, rivets, and outer bezel with zero tilt parallax.
            Surface3D(id: "his.register.rulers", transform: Transform3D(translation: SIMD3(0, 0, rulerZ))) {
                Canvas(size: size) { f, out in
                    let vignetteAlpha: Float = contrast ? 0.14 : 0.28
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
                        // Subtle recessed slit shadow inside the aperture (preserves top/bottom stroke contrast).
                        out.roundedRect(Rect2D(x: bankLeft, y: rowCenter - apertureHalfH, width: bankWidth, height: 1.0),
                                        fill: HistoryFoundry.rivetShadow.opacity(vignetteAlpha))
                        out.roundedRect(Rect2D(x: bankLeft, y: rowCenter + apertureHalfH - 1.0, width: bankWidth, height: 1.0),
                                        fill: HistoryFoundry.rivetShadow.opacity(vignetteAlpha))
                        // Fine brass window bezel lips along the masked boundary.
                        out.line(from: Point2D(x: bankLeft, y: rowCenter - apertureHalfH - 0.4),
                                 to: Point2D(x: bankLeft + bankWidth, y: rowCenter - apertureHalfH - 0.4),
                                 color: HistoryFoundry.brass.opacity(0.75), width: 0.8, glow: 0)
                        out.line(from: Point2D(x: bankLeft, y: rowCenter + apertureHalfH + 0.4),
                                 to: Point2D(x: bankLeft + bankWidth, y: rowCenter + apertureHalfH + 0.4),
                                 color: HistoryFoundry.brassDark.opacity(0.85), width: 0.8, glow: 0)
                    }
                    // Column washer dividers drawn on top of the slit mask to separate each wheel cleanly.
                    for i in 0...digits.count {
                        let x = bankLeft + Float(i) * pitch
                        let colW: Float = dense ? 1.1 : 1.8
                        out.roundedRect(Rect2D(x: x - colW * 0.5, y: cy - 33, width: colW, height: 66),
                                        fill: HistoryFoundry.castIron)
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
        }.frame(width: size.width, height: size.height)
        .accessibility(identifier: small ? "history.difference" : "update.bytes", label: summary, role: .staticText)
    }

    // A single-line engraved numeral, in a 4 × 8 grid. Triangles
    // keep the marks visible at grazing angles under orthographic projection.
    static let marks: [[Int]] = [
        [10,30,41,47,38,18,7,1,10], [2,20,28,8,48], [1,10,30,41,43,5,8,48],
        [0,30,41,43,24,34,45,47,38,8], [37,30,5,45], [40,0,4,34,45,47,38,8],
        [40,20,2,7,18,38,47,45,34,4], [0,40,18], [14,3,1,10,30,41,43,34,14,5,7,18,38,47,45,34],
        [4,34,43,41,30,10,1,3,14,34,43,46,28,8]
    ]

    /// 10-sided horizontal-axis (X-axis) brass/ivory odometer drum with outward radial normals
    /// (`isUnlit = false`, warm emissive) so the front reading slit catches metallic sheen while
    /// upper and lower curved facets darken naturally. Engraved charcoal ink stays `isUnlit = true`.
    static func drum(_ center: Point2D, r: Float, width: Float? = nil,
                     marked: Bool, sum: Bool, contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let face = sum ? HistoryFoundry.ivory : RGB(hex: 0xEDE0C6).rgba
        let metalEmissive: Float = contrast ? 0.72 : 0.52
        let halfW = (width ?? (r * 1.15)) * 0.5
        let facetHalfH = r * tan(Float.pi / 10)

        func point(_ t: Float, _ lx: Float, _ ly: Float, _ lz: Float,
                   _ ink: ColorRGBA, unlit: Bool, emissive: Float) {
            // Rotate local `(lx, ly, lz)` around horizontal X-axis by `+t`:
            // `y' = ly * cos(t) - lz * sin(t)`, `z' = ly * sin(t) + lz * cos(t)`.
            let ct = cos(t), st = sin(t)
            let p = SIMD3(center.x + lx,
                          center.y + ly * ct - lz * st,
                          ly * st + lz * ct)
            let n = SIMD3<Float>(0, -st, ct)
            var v = Vertex3D(position: p, normal: n, color: ink, emissive: emissive)
            v.isUnlit = unlit
            mesh.vertices.append(v)
        }
        func quad() {
            let i = UInt32(mesh.vertices.count - 4)
            mesh.indices += [i, i + 1, i + 2, i, i + 2, i + 3]
        }

        for digit in 0..<10 {
            let t = Float(digit) * .pi / 5
            // Left bronze shoulder, brushed parchment/ivory face, right brass rim across wheel width.
            let rim = min(1.3, halfW * 0.16)
            for (x0, x1, color) in [(-halfW, -halfW + rim, HistoryFoundry.walnut),
                                    (-halfW + rim, halfW - rim, face),
                                    (halfW - rim, halfW, HistoryFoundry.brass)] {
                point(t, x0, -facetHalfH, r, color, unlit: false, emissive: metalEmissive)
                point(t, x1, -facetHalfH, r, color, unlit: false, emissive: metalEmissive)
                point(t, x1,  facetHalfH, r, color, unlit: false, emissive: metalEmissive)
                point(t, x0,  facetHalfH, r, color, unlit: false, emissive: metalEmissive)
                quad()
            }

            let mark = marked ? marks[digit] : [4, 44]
            let usableW = max(1.6, halfW - rim - 0.55)
            let usableH = max(2.4, facetHalfH - 0.65)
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
                    point(t, p.x, p.y, r + 0.14, HistoryFoundry.sootCharcoal, unlit: true, emissive: 0)
                }
                quad()
            }
        }
        return mesh
    }

    /// Single flat `+Z` drum facet for the `flat3D` morph cassette so tilting `his.xf.cage`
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
