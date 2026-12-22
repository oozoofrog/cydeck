import Foundation
import Swiftal
import simd

/// Fixed lettering and decimal separators share a plate with independently indexed
/// true 3-layer split-flap counters (`DEUS_EX_NUMERIC_VISUAL_LANGUAGE.md` v1.0).
///
/// Assign places from the right so a new leading digit does not inherit the ones wheel's angle.
/// Every digit slot comprises:
/// - **Static Base Plate** (`his.fbase.*`): upper half showing `newDigit`, lower half showing `newDigit`,
///   and a riveted bronze center hinge seam (`y = 0`).
/// - **Previous Bottom Overlay** (`his.fbot.*`): holds `oldDigit`'s lower half until the falling leaf lands.
/// - **Dynamic Falling Shadow** (`his.fshd.*`): grows downward from the center hinge as the leaf sweeps overhead.
/// - **Double-Sided Falling Leaf(s)** (`his.fleaf.*` burst intermediates + final `his.flap.*`):
///   front face carries `oldDigit`'s upper half (`0° → -90°`), back face carries `newDigit`'s lower half
///   (`-90° → -180°`), catching directional Metal specular highlights via rigid normals (`isUnlit = false`).
/// - **Side Brass Detent Pawl** (`his.fpawl.*`): lifts `~14°` on release and snaps back into the notch on landing.
struct HistoryCounter: SwiftalView {
    let id: String
    let size: Size2D
    let plate: PrimitiveEmitter
    let wheels: [Digit]
    let spindles: [HistorySpindle]
    let pawls: [PawlAnchor]
    /// One static lit cast-iron/brass bay assembly per plated numeric row (`his.fcage.<id>.<row>`).
    let cages: [HistoryFlapCage]
    let increaseContrast: Bool

    struct PawlAnchor: Identifiable {
        let id: String
        let row: Int
        let position: Point2D
    }

    struct Digit {
        let id: String
        let counterID: String
        let row: Int
        let place: Int
        let center: Point2D
        let width, height: Float
        let oldNumber: Int
        let number: Int
        let magnitude: Int
        let isTransfer: Bool
        let carriedLeaves: Int

        var isFlipping: Bool { oldNumber != number || carriedLeaves > 0 }

        var burstPairs: [(front: Int, back: Int)] {
            HistoryNumericPhysics.burstSequence(from: oldNumber, to: number, carried: carriedLeaves)
        }

        /// Encodes `number` as `-Float(number) * .pi / 5` (matching existing horological detent
        /// convention); `buildFallingLeaf` pre-rotates its local vertices by `+number * π/5 + π`
        /// so at rest the leaf lands flat at exact `180°` showing `newDigit`'s lower half!
        /// Keep `translation.z == 0` here — Z-layer placement lives on the outer `his.fdrop.*`
        /// wrapper so rotating by `+π` at `t = 0` never flips `+z` into `-z` behind `fbase`!
        var settledLeafPose: Transform3D {
            Transform3D(
                translation: .zero,
                rotationEuler: SIMD3(-Float(number) * .pi / 5, 0, 0),
                scale: .one
            )
        }

        // During a panel morph the enclosing row carries the entire latched assembly.
        var basePose: Transform3D {
            Transform3D(translation: SIMD3(0, 0, 0.12))
        }
    }

    init(id: String, size: Size2D, exposed: Bool = false, mechanical: Bool = true, fixedIntegerSlots: Int = 0,
         draw: (inout PrimitiveEmitter) -> Void) {
        self.id = id
        self.size = size
        self.increaseContrast = HistoryRenderMode.increaseContrast
        let bounds = Rect2D(width: size.width, height: size.height)
        var ink = PrimitiveEmitter(bounds: bounds)
        draw(&ink)
        var face = PrimitiveEmitter(bounds: bounds)
        // Each engraving sits on a cast-iron rail reaching back to the spine.
        // Draw shafts first so no bar can cross a switch or a label.
        var rods: [HistorySpindle] = []
        let lines = ink.textRuns.map { (id == "name" || !mechanical) ? nil : HistoryNumberLine($0, fixedIntegerSlots: fixedIntegerSlots) }
        let runs: [TextRun] = ink.textRuns.enumerated().map { row, original in
            var run = original
            let measured = lines[row]?.width ?? CoreTextMeasurer.shared.measure(original.text, font: original.font).width
            if exposed && !(id == "update" && original.frame.height == 24) {
                if original.alignment == .leading && original.frame.x < 3.5 && original.frame.width - measured >= 7 {
                    let shift = 3.5 - original.frame.x
                    run.frame = Rect2D(x: original.frame.x + shift, y: original.frame.y,
                                       width: original.frame.width - shift, height: original.frame.height)
                } else if original.alignment == .trailing && size.width - original.frame.maxX < 3.5 && original.frame.width - measured >= 7 {
                    let shift = 3.5 - (size.width - original.frame.maxX)
                    run.frame = Rect2D(x: original.frame.x, y: original.frame.y,
                                       width: original.frame.width - shift, height: original.frame.height)
                }
            }
            return run
        }
        func glyphRect(_ row: Int) -> Rect2D {
            let run = runs[row]
            let measured = lines[row]?.width ?? CoreTextMeasurer.shared.measure(run.text, font: run.font).width
            let span = min(run.frame.width, measured)
            let h = min(run.frame.height, lines[row] != nil ? max(run.font.size * 1.14, 13) : run.font.size * 1.36)
            let start = run.alignment == .leading ? run.frame.x :
                (run.alignment == .center ? run.frame.midX - span / 2 : run.frame.maxX - span)
            return Rect2D(x: start, y: run.frame.midY - h / 2, width: span, height: h)
        }
        let glyphRects = runs.indices.map(glyphRect)
        let plateRects = glyphRects.map { g in
            Rect2D(x: g.x - 3.5, y: g.y - 2.2, width: g.width + 7.0, height: g.height + 4.4)
        }
        let seats = plateRects.map { p in
            let x = max(0, p.x)
            let maxX = min(size.width, p.maxX)
            return Rect2D(x: x, y: p.y, width: max(0, maxX - x), height: p.height)
        }
        if exposed {
            let rows = Dictionary(grouping: seats, by: { $0.midY })
            for (index, y) in rows.keys.sorted().enumerated() {
                guard let row = rows[y], let first = row.min(by: { $0.x < $1.x }),
                      let last = row.max(by: { $0.maxX < $1.maxX }) else { continue }
                let update = id == "update"
                let start: Float = update ? 21 : 0
                let end = min(size.width - (update ? 21 : 3), last.maxX + 9)
                HistoryFoundry.girder(&face, Point2D(x: start, y: y), Point2D(x: end, y: y), width: 3.4)
                if end > 7 { HistoryFoundry.rivet(&face, at: Point2D(x: end, y: y), radius: 2.3, cap: HistoryFoundry.brass) }
                if id == "strip" || id == "trace" || !mechanical { continue }
                let left = first.maxX + 3
                let right: Float
                if id == "record" && first.width < size.width * 0.57 && y > size.height * 0.30 && y < size.height * 0.60 {
                    right = size.width - 98
                } else if row.count == 2 {
                    right = last.x - 3
                } else if id == "name" {
                    right = size.width - 4
                } else { continue }
                guard right - left >= 14 else { continue }
                for x in [left, right] {
                    HistoryChassis.journal(&face, Point2D(x: x, y: y), 3.4)
                }
                let span = right - left
                let couplerKind = HistoryWorksPlan.current.couplerKind(readoutID: id, rowIndex: index, span: span)
                rods.append(HistorySpindle(id: "his.spindle.\(id).\(index)", a: Point2D(x: left, y: y),
                                           length: span, size: size, kind: couplerKind))
            }
        }
        spindles = rods
        for p in ink.primitives { face.emit(p) }
        var digits: [Digit] = []
        var rowPawls: [Int: Point2D] = [:]
        var rowCages: [HistoryFlapCage] = []
        let isTransfer = id == "update" || id == "update.bytes"
        for (row, original) in runs.enumerated() {
            var run = original
            let plated = exposed && !(id == "update" && run.frame.height == 24)
            if plated {
                HistoryFoundry.rivetedPlate(
                    &face, plateRects[row], cut: 2.0,
                    fill: HistoryFoundry.sootCharcoal,
                    bevel: HistoryFoundry.castIron,
                    rim: run.color == HistorySheet.cursor ? HistoryFoundry.rustRed : HistoryFoundry.brass,
                    doubleHairline: false,
                    rivets: false
                )
                run.color = run.color == HistorySheet.cursor ? HistoryFoundry.rustBright :
                    run.color == HistorySheet.teal ? HistoryFoundry.verdigrisBright : HistoryFoundry.ivory
            }
            guard let line = lines[row] else { face.emit(run); continue }
            let height = min(line.font.size * 1.09, run.frame.height)
            let extra = run.frame.width - line.width
            var x = run.frame.x + (run.alignment == .leading ? 0 : run.alignment == .center ? extra / 2 : extra)
            var activeRowKeys: Set<String> = []
            // Every mechanical row gets its housing. Only a plated row has a known free margin
            // for the end pillow blocks; elsewhere the host (e.g. the CPU engine plate) owns it.
            var cage = HistoryFlapCage(id: "his.fcage.\(id).\(row)", seat: seats[row], midY: run.frame.midY,
                                       faceHeight: height, lineMinX: x, plated: plated)
            var previousIsBay: Bool? = nil
            for (part, advance) in zip(line.parts, line.advances) {
                defer { x += advance }
                let isBay: Bool
                switch part {
                case .blank, .digit: isBay = true
                case .unit, .legend: isBay = false
                }
                if isBay {
                    let digitBay: Bool
                    if case .digit = part { digitBay = true } else { digitBay = false }
                    cage.bays.append(.init(center: Point2D(x: x + advance / 2, y: run.frame.midY),
                                           width: advance, height: height, blank: !digitBay,
                                           leadFree: previousIsBay == nil && plated ? max(0, x - seats[row].x) : 0,
                                           trailFree: 0))
                }
                previousIsBay = isBay
                switch part {
                case .blank:
                    // Fixed-width blank dark-iron flap plate (zero digit teleportation).
                    let blankRect = Rect2D(x: x + 0.5, y: run.frame.midY - height * 0.50, width: max(1, advance - 1), height: height)
                    face.roundedRect(blankRect, fill: HistoryFoundry.castIron, cornerRadius: 1.0,
                                     border: HistoryFoundry.rivetShadow, borderWidth: 0.8)
                    face.line(from: Point2D(x: blankRect.x + 1, y: run.frame.midY),
                              to: Point2D(x: blankRect.maxX - 1, y: run.frame.midY),
                              color: HistoryFoundry.sootCharcoal, width: 1.0, glow: 0)
                case let .digit(number, place, rowNumericValue):
                    let key = "his.flap.\(id).\(row).\(place)"
                    activeRowKeys.insert(key)
                    let center = Point2D(x: x + advance / 2, y: run.frame.midY)
                    let resolved = HistoryNumericMemory.resolveFlap(
                        id: key, newDigit: number, rowValue: rowNumericValue, isTransfer: isTransfer,
                        unitSignature: line.unitSignature, precision: line.precision
                    )
                    digits.append(Digit(
                        id: key, counterID: id, row: row, place: place,
                        center: center, width: advance, height: height,
                        oldNumber: resolved.oldDigit, number: number,
                        magnitude: resolved.magnitude, isTransfer: isTransfer,
                        carriedLeaves: resolved.carriedLeaves
                    ))
                    face.roundedRect(Rect2D(x: x, y: center.y - height * 0.54, width: advance, height: height * 1.08),
                                     fill: HistoryFoundry.rivetShadow)
                    if exposed {
                        // Mount the detent past the unit shutter, never over a digit, °C or %.
                        let bounds = seats[row]
                        let hasRoom = bounds.maxX + 6 <= size.width
                        let candidate = Point2D(x: hasRoom ? bounds.maxX + 3 : max(3, bounds.x - 3),
                                                y: center.y)
                        if let existing = rowPawls[row] {
                            if candidate.x > existing.x { rowPawls[row] = candidate }
                        } else {
                            rowPawls[row] = candidate
                        }
                    }
                case let .unit(text):
                    let box = Rect2D(x: x, y: run.frame.y, width: advance, height: run.frame.height)
                    let shutterH = min(run.frame.height, max(height * 1.04, 12))
                    let shutter = Rect2D(x: x + 0.4, y: run.frame.midY - shutterH * 0.5,
                                         width: max(4, advance - 0.8), height: shutterH)
                    HistoryFoundry.unitShutter(&face, shutter, accent: HistoryFoundry.brass)
                    cage.gates.append(shutter)
                    face.emit(TextRun(text: text, frame: box, font: line.font, color: run.color, alignment: .center, lineLimit: 1))
                case let .legend(text):
                    let box = Rect2D(x: x, y: run.frame.y, width: advance, height: run.frame.height)
                    face.emit(TextRun(text: text, frame: box, font: line.font, color: run.color, alignment: .center, lineLimit: 1))
                }
            }
            if previousIsBay == true, plated, !cage.bays.isEmpty {
                cage.bays[cage.bays.count - 1].trailFree = max(0, seats[row].maxX - x)
            }
            cage.lineMaxX = x
            let compactUpdate = id == "update" && run.frame.height == 24
            if !compactUpdate && !cage.bays.isEmpty { rowCages.append(cage) }
            HistoryNumericMemory.pruneDisappearedFlaps(counterID: id, row: row, activeKeys: activeRowKeys)
        }
        plate = face
        cages = rowCages
        wheels = digits
        pawls = rowPawls.keys.sorted().map { row in
            PawlAnchor(id: "his.fpawl.\(id).\(row)", row: row, position: rowPawls[row]!)
        }
    }

    var body: some SwiftalView {
        let w = size.width, h = size.height
        let contrast = increaseContrast
        return ZStack(alignment: .topLeading) {
            Canvas(size: size) { f, out in out.emitTranslated(plate, dx: f.x, dy: f.y) }
            ForEach(spindles, id: \.id) { $0 }
            // Static depth-buffered bay assemblies: no transform, no flight, rebuilt only with layout.
            ForEach(cages, id: \.id) { cage in
                Scene3D(id: cage.id) { f in
                    cage.mesh(origin: Point2D(x: f.x, y: f.y), contrast: contrast)
                }.frame(width: w, height: h)
            }
            ForEach(wheels, id: \.id) { digit in
                digitAssembly(digit, contrast: contrast)
            }
            ForEach(pawls, id: \.id) { pawl in
                let anchor = SIMD3(pawl.position.x / max(1, w), pawl.position.y / max(1, h), 0)
                Surface3D(id: "his.fpawlup.\(id).\(pawl.row)", transform: Transform3D(anchor: anchor)) {
                    Scene3D(id: pawl.id, transform: Transform3D(translation: SIMD3(0, 0, 0.90))) { f in
                        Self.buildDetentPawl(at: Point2D(x: f.x + pawl.position.x, y: f.y + pawl.position.y))
                    }.frame(width: w, height: h)
                }.frame(width: w, height: h)
            }
        }.frame(width: w, height: h)
    }

    /// Renders the complete true 3-layer split-flap assembly for one digit slot:
    /// 1. Static base plate (`his.fbase.*`) showing `newDigit` upper + lower halves & center hinge seam.
    /// 2. Previous bottom overlay (`his.fbot.*`) holding `oldDigit`'s lower half until landing.
    /// 3. Dynamic falling drop shadow (`his.fshdin.*` / `his.fshd.*`) growing from the hinge over the lower half.
    /// 4. Double-sided falling split-flap leaves (`burstPairs`, final leaf carries `digit.id = "his.flap.*"`),
    ///    each wrapped in 2 ballistic GPU layers (`his.fdrop.*` linear + `his.faccel.*` easeOut) + inner recoil!
    private func digitAssembly(_ digit: Digit, contrast: Bool) -> AnySwiftalView {
        let w = size.width, h = size.height
        let anchor = SIMD3(digit.center.x / max(1, w), digit.center.y / max(1, h), 0)
        let burst = digit.burstPairs
        let finalBack = digit.number
        let finalFront = (finalBack + 9) % 10
        let extraLeaves = burst.count > 1 ? Array(burst.dropLast().enumerated()) : []

        return AnySwiftalView(
            ZStack(alignment: .topLeading) {
                // 1. Static base plate (upper = newDigit, lower = newDigit, riveted bronze center hinge seam).
                Scene3D(id: "his.fbase.\(digit.counterID).\(digit.row).\(digit.place)", transform: digit.basePose) { f in
                    Self.buildStaticBase(
                        digit: digit.number,
                        center: Point2D(x: f.x + digit.center.x, y: f.y + digit.center.y),
                        width: digit.width, height: digit.height, contrast: contrast
                    )
                }.frame(width: w, height: h)

                // 2. Old lower half overlay (`opacity = 0` at rest; held opaque `1` by `HistoryDrive` until leaf lands).
                if digit.isFlipping {
                    Scene3D(id: "his.fbot.\(digit.counterID).\(digit.row).\(digit.place)",
                            transform: Transform3D(translation: SIMD3(0, 0, 0.24), opacity: 0)) { f in
                        Self.buildHalfPlate(
                            digit: digit.oldNumber, upper: false,
                            center: Point2D(x: f.x + digit.center.x, y: f.y + digit.center.y),
                            width: digit.width, height: digit.height, contrast: contrast
                        )
                    }.frame(width: w, height: h)

                    // 3. Dynamic falling shadow quad anchored at the center hinge (`y = center.y`).
                    Surface3D(id: "his.fshdin.\(digit.counterID).\(digit.row).\(digit.place)",
                              transform: Transform3D(anchor: anchor, opacity: 1)) {
                        Scene3D(id: "his.fshd.\(digit.counterID).\(digit.row).\(digit.place)",
                                transform: Transform3D(translation: SIMD3(0, 0, 0.34), opacity: 0)) { f in
                            Self.buildDropShadow(
                                center: Point2D(x: f.x + digit.center.x, y: f.y + digit.center.y),
                                width: digit.width, height: digit.height
                            )
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }

                // Space the stack along the rotating local normal. An earlier leaf
                // starts in front, then seats behind its successor after the half turn.
                // Reserve space for two carried leaves plus the nine possible fresh ones.
                ForEach(extraLeaves, id: \.offset) { idx, pair in
                    let leafID = "his.fleaf.\(idx).\(digit.counterID).\(digit.row).\(digit.place)"
                    let setback = Float(extraLeaves.count - idx) * 0.11
                    Surface3D(id: "his.fdrop.\(leafID)", transform: Transform3D(translation: SIMD3(0, 0, 1.58), anchor: anchor)) {
                        Surface3D(id: "his.faccel.\(leafID)", transform: Transform3D(anchor: anchor)) {
                            Scene3D(id: leafID, transform: Transform3D(
                                translation: SIMD3(0, 0, -setback),
                                rotationEuler: SIMD3(-Float.pi, 0, 0),
                                opacity: 0
                            )) { f in
                                Self.buildFallingLeaf(
                                    frontDigit: pair.front, backDigit: pair.back,
                                    center: Point2D(x: f.x + digit.center.x, y: f.y + digit.center.y),
                                    width: digit.width, height: digit.height, contrast: contrast
                                )
                            }.frame(width: w, height: h)
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }

                // 4b. Final landing leaf (carries stable ID `"his.flap.\(id).\(row).\(place)"`).
                //     Pre-rotated by `+number * π/5 + π` around its hinge so `settledLeafPose (-number * π/5)`
                //     lands flat at `180°` showing `newDigit`'s bottom half while preserving exact digit angle encoding.
                Surface3D(id: "his.fdrop.\(digit.id)", transform: Transform3D(translation: SIMD3(0, 0, 1.58), anchor: anchor)) {
                    Surface3D(id: "his.faccel.\(digit.id)", transform: Transform3D(anchor: anchor)) {
                        Surface3D(id: "his.fstop.\(digit.id)", transform: Transform3D(anchor: anchor)) {
                            Scene3D(id: digit.id, transform: digit.settledLeafPose) { f in
                                Self.buildFallingLeaf(
                                    frontDigit: finalFront, backDigit: finalBack,
                                    center: Point2D(x: f.x + digit.center.x, y: f.y + digit.center.y),
                                    width: digit.width, height: digit.height, contrast: contrast,
                                    preRotateX: Float(digit.number) * .pi / 5 + .pi
                                )
                            }.frame(width: w, height: h)
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }.frame(width: w, height: h)
            }.frame(width: w, height: h)
        )
    }

    // MARK: - Split-Flap 3D Geometry Builders (Rigid Normals for Real Metal Shading)

    private static let seamGap: Float = 0.013

    private static func emitQuad(
        into mesh: inout Mesh3D,
        points: [SIMD3<Float>],
        normal: SIMD3<Float>,
        color: ColorRGBA,
        emissive: Float = 0,
        unlit: Bool = false
    ) {
        let base = UInt32(mesh.vertices.count)
        for p in points {
            var v = Vertex3D(position: p, normal: normal, color: color, emissive: emissive)
            v.isUnlit = unlit
            mesh.vertices.append(v)
        }
        mesh.indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }

    /// Clips a normalized numeral segment `(a, b)` cleanly to the upper (`y <= -seamGap`) or
    /// lower (`y >= +seamGap`) split-flap half.
    private static func clipSegment(_ a: SIMD2<Float>, _ b: SIMD2<Float>, upper: Bool) -> (SIMD2<Float>, SIMD2<Float>)? {
        // A bar exactly on the hinge (notably 6, 8 and 9) has ink on BOTH
        // leaves. Let onFace clip the expanded stroke, never its centre line.
        if a.y == 0 && b.y == 0 { return (a, b) }
        let bound: Float = upper ? -seamGap : seamGap
        let inA = upper ? (a.y <= bound) : (a.y >= bound)
        let inB = upper ? (b.y <= bound) : (b.y >= bound)
        if !inA && !inB { return nil }
        if inA && inB { return (a, b) }
        let dy = b.y - a.y
        guard abs(dy) > 1e-5 else { return nil }
        let t = (bound - a.y) / dy
        let hit = a + (b - a) * t
        return inA ? (a, hit) : (hit, b)
    }

    /// Appends one brushed-metal split-flap half (`upper` or `lower`) with directional lighting
    /// (`isUnlit = false`, warm emissive preservation) and crisp engraved dark numerals (`isUnlit = true`).
    /// When `mirrorForBackFace == true`, vertices are reflected in Y (`y' = -y`) and face `-Z` so
    /// rotating the leaf `-π` around X lands the bottom half right-side-up facing `+Z`!
    private static func appendHalfFace(
        into mesh: inout Mesh3D,
        digit: Int,
        upper: Bool,
        center: Point2D,
        width: Float,
        height: Float,
        zOffset: Float,
        mirrorForBackFace: Bool,
        contrast: Bool
    ) {
        let emissive: Float = contrast ? 0.64 : 0.40
        let faceNormal = SIMD3<Float>(0, 0, mirrorForBackFace ? -1 : 1)
        let strokeZ = zOffset + (mirrorForBackFace ? -0.012 : 0.012)

        func world(_ lx: Float, _ ly: Float, _ lz: Float) -> SIMD3<Float> {
            let yMapped = mirrorForBackFace ? -ly : ly
            return SIMD3(center.x + lx * width, center.y + yMapped * height, lz)
        }

        // 5-band metallic lamination clipped strictly to upper (`-0.50..-seamGap`) or lower (`+seamGap..+0.50`).
        let bands: [(Float, Float, ColorRGBA)] = [
            (-0.50, -0.42, HistoryMechanism.bronze),
            (-0.42, -0.37, HistoryMechanism.brass),
            (-0.37,  0.37, HistoryMechanism.ivory),
            ( 0.37,  0.41, HistoryChassis.vellum),
            ( 0.41,  0.50, HistoryChassis.copper),
        ]
        let loClip: Float = upper ? -0.50 : seamGap
        let hiClip: Float = upper ? -seamGap : 0.50
        for (a, b, tone) in bands {
            var y0 = max(a, loClip)
            let y1 = min(b, hiClip)
            guard y1 > y0 + 0.002 else { continue }
            if !upper && tone == HistoryMechanism.ivory && y0 < min(0.14, y1) {
                // Cast shadow of the overhanging upper leaf: the lit card face darkens to 70% at the
                // seam and recovers by `0.14h`. Only face metal changes; the ink stays pure `isUnlit`.
                let end = min(0.14, y1)
                let shade = ColorRGBA(r: tone.r * 0.70, g: tone.g * 0.70, b: tone.b * 0.66, a: tone.a)
                let base = UInt32(mesh.vertices.count)
                for (p, c) in [(world(-0.45, y0, zOffset), shade), (world(0.45, y0, zOffset), shade),
                               (world(0.45, end, zOffset), tone), (world(-0.45, end, zOffset), tone)] {
                    mesh.vertices.append(Vertex3D(position: p, normal: faceNormal, color: c, emissive: emissive))
                }
                mesh.indices += [base, base + 1, base + 2, base, base + 2, base + 3]
                y0 = end
                guard y1 > y0 + 0.002 else { continue }
            }
            emitQuad(
                into: &mesh,
                points: [world(-0.45, y0, zOffset), world(0.45, y0, zOffset),
                         world(0.45, y1, zOffset), world(-0.45, y1, zOffset)],
                normal: faceNormal, color: tone, emissive: emissive, unlit: false
            )
        }

        // Engraved single-line vector numeral clipped cleanly at the horizontal split seam.
        let path = HistoryFigureBank.marks[min(max(0, digit), 9)]
        func xy(_ code: Int) -> SIMD2<Float> {
            SIMD2(Float(code / 10 - 2) * 0.115, Float(code % 10 - 4) * 0.071)
        }
        for (u, v) in zip(path, path.dropFirst()) {
            guard let (a, b) = clipSegment(xy(u), xy(v), upper: upper) else { continue }
            let d = b - a
            let len = hypot(d.x, d.y)
            guard len > 1e-4 else { continue }
            let normal = SIMD2(-d.y, d.x) / len
            let crossbar = a.y == 0 && b.y == 0
            let n = normal * SIMD2(0.081, crossbar ? 0.069 : 0.049)
            let cap = (d / len) * 0.024
            // The printed stroke must end on this leaf, including its round-off cap.
            // Ink extending into the hinge floats over the dark axle on narrow flaps.
            func onFace(_ p: SIMD2<Float>) -> SIMD2<Float> {
                SIMD2(p.x, min(hiClip, max(loClip, p.y)))
            }
            let p0 = onFace(a - n - cap), p1 = onFace(b - n + cap)
            let p2 = onFace(b + n + cap), p3 = onFace(a + n - cap)
            emitQuad(
                into: &mesh,
                points: [world(p0.x, p0.y, strokeZ), world(p1.x, p1.y, strokeZ),
                         world(p2.x, p2.y, strokeZ), world(p3.x, p3.y, strokeZ)],
                normal: faceNormal, color: HistoryChassis.shadow, emissive: 0, unlit: true
            )
        }
    }

    static func buildStaticBase(digit: Int, center: Point2D, width: Float, height: Float, contrast: Bool) -> Mesh3D {
        var mesh = Mesh3D()
        appendHalfFace(into: &mesh, digit: digit, upper: true, center: center, width: width, height: height,
                       zOffset: 0, mirrorForBackFace: false, contrast: contrast)
        appendHalfFace(into: &mesh, digit: digit, upper: false, center: center, width: width, height: height,
                       zOffset: 0, mirrorForBackFace: false, contrast: contrast)
        // Dark horizontal center hinge groove + twin left/right brass hinge knuckles.
        let grooveZ: Float = 0.024
        emitQuad(
            into: &mesh,
            points: [
                SIMD3(center.x - 0.45 * width, center.y - seamGap * height, grooveZ),
                SIMD3(center.x + 0.45 * width, center.y - seamGap * height, grooveZ),
                SIMD3(center.x + 0.45 * width, center.y + seamGap * height, grooveZ),
                SIMD3(center.x - 0.45 * width, center.y + seamGap * height, grooveZ),
            ],
            normal: SIMD3(0, 0, 1), color: HistoryChassis.iron, emissive: 0, unlit: true
        )
        for sx: Float in [-1, 1] {
            let kx = center.x + sx * 0.42 * width
            let kw = max(1.2, 0.09 * width)
            let kh = max(1.6, 0.09 * height)
            emitQuad(
                into: &mesh,
                points: [
                    SIMD3(kx - kw * 0.5, center.y - kh * 0.5, grooveZ + 0.012),
                    SIMD3(kx + kw * 0.5, center.y - kh * 0.5, grooveZ + 0.012),
                    SIMD3(kx + kw * 0.5, center.y + kh * 0.5, grooveZ + 0.012),
                    SIMD3(kx - kw * 0.5, center.y + kh * 0.5, grooveZ + 0.012),
                ],
                normal: SIMD3(0, 0, 1), color: HistoryMechanism.brass, emissive: 0.2, unlit: false
            )
        }
        return mesh
    }

    static func buildHalfPlate(digit: Int, upper: Bool, center: Point2D, width: Float, height: Float, contrast: Bool) -> Mesh3D {
        var mesh = Mesh3D()
        appendHalfFace(into: &mesh, digit: digit, upper: upper, center: center, width: width, height: height,
                       zOffset: 0, mirrorForBackFace: false, contrast: contrast)
        return mesh
    }

    /// True double-sided falling split-flap leaf pivoting at `y = center.y`:
    /// - Front face (`+z`, visible `0° → -90°`): `frontDigit`'s UPPER half.
    /// - Back face (`-z`, visible `-90° → -180°`): `backDigit`'s LOWER half (reflected so `-π` lands right-side-up!).
    /// Optional `preRotateX` pre-indexes vertices & normals rigidly around the hinge `(center.x, center.y, 0)`.
    /// Appends two unindexed symmetric sentinel vertices so `Mesh3DInstance.modelMatrix` (which pivots around
    /// `mesh.bounds` center for `anchor = (0.5, 0.5, 0)`) ALWAYS pivots at exact `(center.x, center.y, 0)`!
    static func buildFallingLeaf(frontDigit: Int, backDigit: Int, center: Point2D,
                                 width: Float, height: Float, contrast: Bool,
                                 preRotateX: Float = 0) -> Mesh3D {
        var mesh = Mesh3D()
        let halfThickness: Float = 0.035
        appendHalfFace(into: &mesh, digit: frontDigit, upper: true, center: center, width: width, height: height,
                       zOffset: halfThickness, mirrorForBackFace: false, contrast: contrast)
        appendHalfFace(into: &mesh, digit: backDigit, upper: false, center: center, width: width, height: height,
                       zOffset: -halfThickness, mirrorForBackFace: true, contrast: contrast)
        if preRotateX != 0 {
            let c = cos(preRotateX), s = sin(preRotateX)
            for i in mesh.vertices.indices {
                let p = mesh.vertices[i].position
                let dy = p.y - center.y
                let dz = p.z
                mesh.vertices[i].position = SIMD3(p.x, center.y + dy * c - dz * s, dy * s + dz * c)
                let n = mesh.vertices[i].normal
                mesh.vertices[i].normal = SIMD3(n.x, n.y * c - n.z * s, n.y * s + n.z * c)
            }
        }
        let r = max(0.50 * height, 0.45 * width) + halfThickness + 0.05
        var loSentinel = Vertex3D(position: SIMD3(center.x - r, center.y - r, -r), normal: SIMD3(0, 0, 1), color: .clear)
        var hiSentinel = Vertex3D(position: SIMD3(center.x + r, center.y + r, r), normal: SIMD3(0, 0, 1), color: .clear)
        loSentinel.isUnlit = true
        hiSentinel.isUnlit = true
        mesh.vertices.append(loSentinel)
        mesh.vertices.append(hiSentinel)
        return mesh
    }

    /// Dynamic drop shadow quad cast over the lower half-plate as the leaf falls past `20° → 160°`.
    static func buildDropShadow(center: Point2D, width: Float, height: Float) -> Mesh3D {
        var mesh = Mesh3D()
        let x0 = center.x - 0.45 * width, x1 = center.x + 0.45 * width
        let y0 = center.y + seamGap * height, y1 = center.y + 0.50 * height
        emitQuad(
            into: &mesh,
            points: [SIMD3(x0, y0, 0), SIMD3(x1, y0, 0), SIMD3(x1, y1, 0), SIMD3(x0, y1, 0)],
            normal: SIMD3(0, 0, 1), color: ColorRGBA(r: 0.03, g: 0.02, b: 0.01, a: 1),
            emissive: 0, unlit: true
        )
        return mesh
    }

    /// Small brass detent pawl + ruby pivot mounted at the side of an exposed counter bank.
    static func buildDetentPawl(at p: Point2D) -> Mesh3D {
        var mesh = Mesh3D()
        let body = Rect2D(x: p.x - 1.4, y: p.y - 3.6, width: 3.2, height: 6.4)
        mesh.block(body, cut: 0.9, bottom: -0.4, top: 0.9,
                   face: HistoryMechanism.brass, wall: HistoryChassis.iron, rim: HistoryMechanism.ivory)
        let tip = Rect2D(x: p.x - 2.6, y: p.y - 1.2, width: 2.0, height: 2.4)
        mesh.block(tip, cut: 0.5, bottom: 0.1, top: 1.1,
                   face: HistoryChassis.copper, wall: HistoryMechanism.bronze, rim: HistoryMechanism.ivory)
        let pin = Rect2D(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)
        mesh.block(pin, cut: 0.4, bottom: 0.7, top: 1.4,
                   face: HistorySheet.cursor, wall: HistoryMechanism.bronze, rim: HistoryMechanism.ivory)
        return mesh
    }
}

/// Macro-legible Solari housing for one numeric row (`his.fcage.<counter>.<row>`), sized from the
/// card height `h` and pitch `w` so every part reads at `360pt` panel scale.
///
/// Depth ladder (points, `+z` toward the viewer) inside the readout viewport:
/// well floor `wellFloorZ = -2.8` (wall feet, behind the opaque plate) → plate canvas `0` →
/// `his.fbase.*` `0.12` → `his.fbot.*` `0.24` → `his.fshd.*` `0.34` → hinge spindle and knuckle
/// barrels on `hingeZ = 1.58` (the `his.fdrop.*` pivot) → card deck `1.8…2.5` → housing rim
/// `rimZ = 3.0` → stop-comb pawls and hex bolts up to `rimZ + 1.0`.
///
/// Reserved printed area: leaf ink stays inside `|x| ≤ 0.311w, |y| ≤ 0.36h`. Every part here sits at
/// `|x| ≥ 0.32w` (knuckles, deck), `|y| ≥ 0.435h` (pawl tips) or outside the bay (rails, gates), and no
/// vertex is `isUnlit`, so `HistoryContrastTests.isolate(.flap)` still sees only leaf ink.
struct HistoryFlapCage: Identifiable, Sendable {
    struct Bay: Sendable {
        let center: Point2D
        let width, height: Float
        /// Fixed-slot blanking plate: housed and journalled, but carries no card deck or stop comb.
        let blank: Bool
        /// Free plate margin before the first / after the last bay of a plated line (`0` otherwise).
        var leadFree: Float
        var trailFree: Float

        var minX: Float { center.x - width / 2 }
        var maxX: Float { center.x + width / 2 }
    }

    let id: String
    let seat: Rect2D
    let midY: Float
    let faceHeight: Float
    let lineMinX: Float
    var lineMaxX: Float
    let plated: Bool
    var bays: [Bay] = []
    /// Unit shutters (`%`, `°C`, `MB/s`, `KB/s`, `RPM`, `GB`, `B`) carried by brass rack-and-rail gates.
    var gates: [Rect2D] = []

    init(id: String, seat: Rect2D, midY: Float, faceHeight: Float, lineMinX: Float, plated: Bool) {
        self.id = id
        self.seat = seat
        self.midY = midY
        self.faceHeight = faceHeight
        self.lineMinX = lineMinX
        self.lineMaxX = lineMinX
        self.plated = plated
    }

    static let hingeZ: Float = 1.58
    static let rimZ: Float = 3.0
    static let wellFloorZ: Float = -2.8

    /// Housing rail band above/below the cards: `0.505h` (just clear of the leaf) to `0.54h + lip`.
    /// On a plated row the lip never leaves the plate; elsewhere it is capped at `0.06h`.
    var lip: Float {
        let h = faceHeight
        let wanted = min(2.4, max(0.8, 0.06 * h))
        guard plated else { return wanted }
        let room = (seat.maxY - (midY + 0.54 * h)) - 0.15
        return max(0.5, min(wanted, room))
    }

    func mesh(origin: Point2D, contrast: Bool) -> Mesh3D {
        typealias Cast = HistoryNumericCast
        var m = Mesh3D()
        guard faceHeight > 0 else { return m }
        let h = faceHeight, lip = lip
        let cy = origin.y + midY
        let iron = HistoryFoundry.castIron, well = HistoryFoundry.rivetShadow
        let brass = HistoryFoundry.brass, bright = HistoryFoundry.brassBright, dark = HistoryFoundry.brassDark
        let bevel = contrast ? brass : dark
        let glint: Float = contrast ? 0.42 : 0.30
        let rimZ = Self.rimZ, floorZ = Self.wellFloorZ, hingeZ = Self.hingeZ
        let railInner = 0.505 * h, railOuter = 0.54 * h + lip
        let cut = min(1.0, lip * 0.45)
        let gates = self.gates.map { Rect2D(x: origin.x + $0.x, y: origin.y + $0.y, width: $0.width, height: $0.height) }

        // 1. Chamfered cast-iron housing bezel: one rail above and one below the whole line, interrupted
        //    by the brass unit gates. The inner chamfer is the lit lip of the recessed card well.
        var spans: [(Float, Float)] = [(origin.x + lineMinX, origin.x + lineMaxX)]
        for g in gates {
            spans = spans.flatMap { span -> [(Float, Float)] in
                let (a, b) = span
                let g0 = g.x - 0.3, g1 = g.maxX + 0.3
                guard g1 > a && g0 < b else { return [(a, b)] }
                return [(a, min(b, g0)), (max(a, g1), b)].filter { $0.1 - $0.0 > 0.3 }
            }
        }
        for (a, b) in spans {
            for sign: Float in [-1, 1] {
                let inner = cy + sign * railInner, outer = cy + sign * railOuter
                Cast.slab(&m, Rect2D(x: a, y: min(inner, outer), width: b - a, height: abs(outer - inner)),
                          z0: floorZ, z1: rimZ, cut: cut, top: iron, bevel: bevel, wall: well, emissive: glint)
            }
        }
        // Raised brass hex bolts at the four housing corners.
        let boltR = min(1.35, lip * 0.55 + 0.25)
        for x in [origin.x + lineMinX + boltR + 0.4, origin.x + lineMaxX - boltR - 0.4] where lineMaxX - lineMinX > 4 * boltR {
            for sign: Float in [-1, 1] {
                let c = Point2D(x: x, y: cy + sign * (railInner + railOuter) / 2)
                Cast.polarPrism(&m, center: c, z0: rimZ - 0.2, z1: rimZ + 0.75, hub: 0,
                                profile: Cast.ringProfile(sides: 6, radius: boltR, phase: .pi / 6),
                                face: brass, wall: dark, emissive: glint)
                Cast.polarPrism(&m, center: c, z0: rimZ + 0.75, z1: rimZ + 1.0, hub: 0,
                                profile: Cast.ringProfile(sides: 8, radius: boltR * 0.45),
                                face: bright, wall: dark, emissive: glint + 0.1)
            }
        }

        let knuckleR = min(2.75, max(0.6, 0.064 * h))
        let spindleR = min(1.2, max(0.4, 0.028 * h))
        for (index, bay) in bays.enumerated() {
            let cx = origin.x + bay.center.x, w = bay.width
            let gap = min(1.0, 0.045 * w)
            let knuckleW = min(3.2, 0.18 * w - gap - 0.2)
            let contiguousAfter = index + 1 < bays.count && abs(bays[index + 1].minX - bay.maxX) < 0.75
            let contiguousBefore = index > 0 && abs(bays[index - 1].maxX - bay.minX) < 0.75

            // 2. Brass hinge knuckle barrels on both card notches, collared at each end, and the
            //    machined steel spindle running through them across the inter-card gutter.
            for side: Float in [-1, 1] where knuckleW > 0.3 {
                let outer = cx + side * (w / 2 - gap), inner = outer - side * knuckleW
                Cast.cylinderX(&m, y: cy, z: hingeZ, radius: knuckleR, from: inner, to: outer, sides: 16,
                               color: brass, emissive: glint)
                for end in [inner, outer] {
                    let a = end - side * 0.18, b = end + side * 0.18
                    Cast.cylinderX(&m, y: cy, z: hingeZ, radius: knuckleR * 1.1, from: a, to: b, sides: 16,
                                   color: bright, emissive: glint + 0.1)
                }
                let reach: Float = side > 0 ? (contiguousAfter ? w / 2 + 0.01 : w / 2) : (contiguousBefore ? w / 2 + 0.01 : w / 2)
                Cast.cylinderX(&m, y: cy, z: hingeZ, radius: spindleR, from: outer, to: cx + side * reach, sides: 12,
                               color: HistoryNumericCast.steel, emissive: glint)
            }

            // 3. Pillow blocks (and a crown pinion when the plate allows) at free line ends.
            for (free, edge, toward) in [(contiguousBefore ? 0 : bay.leadFree, cx - w / 2, Float(-1)),
                                         (contiguousAfter ? 0 : bay.trailFree, cx + w / 2, Float(1))] where free >= 1.8 {
                let pillowW = min(free - 0.3, free >= 4.2 ? 1.8 : 2.6)
                let halfH = max(1.8, spindleR * 2.4)
                Cast.slab(&m, Rect2D(x: toward < 0 ? edge - pillowW : edge, y: cy - halfH, width: pillowW, height: 2 * halfH),
                          z0: floorZ, z1: hingeZ + spindleR + 0.6, cut: 0.4, top: iron, bevel: bevel, wall: well, emissive: glint)
                Cast.cylinderX(&m, y: cy, z: hingeZ, radius: spindleR, from: edge, to: edge + toward * pillowW,
                               color: HistoryNumericCast.steel, emissive: glint)
                guard free >= 4.2 else { continue }
                let pr = min(1.8, (free - pillowW - 0.4) / 2)
                let px = edge + toward * (pillowW + 0.1 + pr)
                Cast.polarPrism(&m, center: Point2D(x: px, y: cy), z0: 1.1, z1: 2.1, hub: pr * 0.3,
                                profile: Cast.gearProfile(teeth: 8, root: pr * 0.74, tip: pr),
                                face: brass, wall: dark, emissive: glint)
            }
            guard !bay.blank else { continue }

            // 4. Side-cutaway card deck: three stepped card edges per side (brass, ivory, bright brass),
            //    each outlined by a walnut chamfer and fanning outward in Z and length, above and below
            //    the knuckle barrel.
            let deckIn = 0.36 * w, deckOut = w / 2 - 0.15
            let step = (deckOut - deckIn) / 3
            if step > 0.15 {
                let tops = [brass, HistoryFoundry.ivory, bright]
                for side: Float in [-1, 1] {
                    for k in 0..<3 {
                        let a = cx + side * (deckIn + Float(k) * step), b = a + side * step * 0.86
                        let fan = Float(2 - k) * min(0.7, 0.016 * h)
                        let near = knuckleR + 0.45 + fan, far = 0.47 * h - fan
                        guard far > near + 0.3 else { continue }
                        for sy: Float in [-1, 1] {
                            let y0 = cy + sy * near, y1 = cy + sy * far
                            Cast.slab(&m, Rect2D(x: min(a, b), y: min(y0, y1), width: abs(b - a), height: abs(y1 - y0)),
                                      z0: 1.62, z1: 1.8 + Float(k) * 0.35, cut: min(0.24, step * 0.22),
                                      top: tops[k], bevel: HistoryFoundry.walnut, wall: dark, emissive: glint)
                        }
                    }
                }
            }

            // 5. Stop-comb pawl: a burnished brass escapement finger pivoted on the top rail, its tip
            //    projecting down over the card's top lip (bronze band only, tip at `y ≥ -0.435h`).
            let bodyHalf = max(0.9, 0.09 * w), fingerHalf = max(0.55, 0.045 * w)
            let tip = cy - railInner + min(2.7, 0.07 * h)
            let body = Rect2D(x: cx - bodyHalf, y: cy - railOuter + 0.2, width: 2 * bodyHalf, height: railOuter - railInner)
            Cast.slab(&m, body, z0: rimZ - 0.3, z1: rimZ + 0.7, cut: min(0.35, bodyHalf * 0.3),
                      top: brass, bevel: bright, wall: dark, emissive: glint + 0.1)
            Cast.slab(&m, Rect2D(x: cx - fingerHalf, y: body.maxY - 0.2, width: 2 * fingerHalf, height: tip - body.maxY + 0.2),
                      z0: 2.0, z1: rimZ + 0.55, cut: min(0.3, fingerHalf * 0.4), top: brass, bevel: bright, wall: dark,
                      emissive: glint + 0.1)
            Cast.polarPrism(&m, center: Point2D(x: cx, y: body.midY), z0: rimZ + 0.7, z1: rimZ + 1.0, hub: 0,
                            profile: Cast.ringProfile(sides: 6, radius: min(bodyHalf * 0.55, body.height * 0.4)),
                            face: HistoryFoundry.copper, wall: dark, emissive: glint)
        }

        // 6. Unit-gate carrier: brass guide rail above, racked rail below, cast-iron end stops — the
        //    unit plate reads as a machined slide, never as a flipping card.
        for s in gates {
            let topRail = Rect2D(x: s.x - 0.3, y: cy - railOuter, width: s.width + 0.6, height: max(0.6, s.y - 0.1 - (cy - railOuter)))
            let rack = Rect2D(x: s.x - 0.3, y: s.maxY + 0.1, width: s.width + 0.6, height: max(0.6, cy + railOuter - s.maxY - 0.1))
            for rail in [topRail, rack] {
                Cast.slab(&m, rail, z0: floorZ, z1: rimZ, cut: min(0.5, rail.height * 0.3),
                          top: brass, bevel: bright, wall: dark, emissive: glint)
                for x in [rail.x, rail.maxX - 1.0] {
                    Cast.slab(&m, Rect2D(x: x, y: rail.y - 0.15, width: 1.0, height: rail.height + 0.3),
                              z0: floorZ, z1: rimZ + 0.9, cut: 0.25, top: iron, bevel: bevel, wall: well, emissive: glint)
                }
            }
            let pitch: Float = 1.8
            let teeth = Int((rack.width - 2.4) / pitch)
            for i in 0..<max(0, teeth) {
                let x = rack.x + 1.2 + (Float(i) + 0.5) * pitch - 0.45
                Cast.slab(&m, Rect2D(x: x, y: rack.y + rack.height * 0.25, width: 0.9, height: rack.height * 0.5),
                          z0: rimZ - 0.2, z1: rimZ + 0.45, cut: 0.15, top: bright, wall: dark, emissive: glint + 0.1)
            }
        }
        return m
    }
}

/// Flat-shaded extrusion kit for the numeric assemblies. Every facet carries its own unit normal
/// (Swiftal shades two-sided, so winding is free) and no vertex is `isUnlit`, which keeps these
/// solids out of every ink isolation pass.
enum HistoryNumericCast {
    /// Machined spindle steel for shafts and arbors (lit; never part of an ink pass).
    static let steel = RGB(hex: 0x9097A0).rgba

    static func quad(_ m: inout Mesh3D, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                     _ color: ColorRGBA, emissive: Float = 0, normal fixed: SIMD3<Float>? = nil) {
        let normal: SIMD3<Float>
        if let fixed {
            normal = fixed
        } else {
            let n = simd_cross(b - a, d - a)
            let len = simd_length(n)
            guard len > 1e-8 else { return }
            normal = n / len
        }
        let i = UInt32(m.vertices.count)
        for p in [a, b, c, d] { m.vertices.append(Vertex3D(position: p, normal: normal, color: color, emissive: emissive)) }
        m.indices += [i, i + 1, i + 2, i, i + 2, i + 3]
    }

    /// Axis-aligned extrusion with a 45° chamfered cap (`cut`) and four walls (no hidden floor):
    /// `2 + (cut > 0 ? 8 : 0) + 8` triangles.
    static func slab(_ m: inout Mesh3D, _ r: Rect2D, z0: Float, z1: Float, cut: Float = 0,
                     top: ColorRGBA, bevel: ColorRGBA? = nil, wall: ColorRGBA, emissive: Float = 0) {
        guard r.width > 0.05, r.height > 0.05, z1 > z0 else { return }
        let c = max(0, min(cut, r.width * 0.45, r.height * 0.45, (z1 - z0) * 0.9))
        let shoulder = z1 - c
        let o = [SIMD2(r.x, r.y), SIMD2(r.maxX, r.y), SIMD2(r.maxX, r.maxY), SIMD2(r.x, r.maxY)]
        let t = [SIMD2(r.x + c, r.y + c), SIMD2(r.maxX - c, r.y + c), SIMD2(r.maxX - c, r.maxY - c), SIMD2(r.x + c, r.maxY - c)]
        func p(_ q: SIMD2<Float>, _ z: Float) -> SIMD3<Float> { SIMD3(q.x, q.y, z) }
        quad(&m, p(t[0], z1), p(t[1], z1), p(t[2], z1), p(t[3], z1), top, emissive: emissive, normal: SIMD3(0, 0, 1))
        for i in 0..<4 {
            let j = (i + 1) % 4
            if c > 0 {
                quad(&m, p(t[i], z1), p(t[j], z1), p(o[j], shoulder), p(o[i], shoulder), bevel ?? top, emissive: emissive * 0.6)
            }
            quad(&m, p(o[i], shoulder), p(o[j], shoulder), p(o[j], z0), p(o[i], z0), wall)
        }
    }

    /// Smooth-shaded spindle along `X` (radial normals `(0, cos, sin)`), capped ends:
    /// `4 × sides` triangles.
    static func cylinderX(_ m: inout Mesh3D, y: Float, z: Float, radius: Float, from a: Float, to b: Float,
                          sides: Int = 10, color: ColorRGBA, emissive: Float = 0) {
        let x0 = min(a, b), x1 = max(a, b)
        guard x1 - x0 > 0.02, radius > 0 else { return }
        let base = UInt32(m.vertices.count)
        for i in 0..<sides {
            let t = Float(i) / Float(sides) * 2 * .pi
            let n = SIMD3<Float>(0, cos(t), sin(t))
            for x in [x0, x1] {
                m.vertices.append(Vertex3D(position: SIMD3(x, y + n.y * radius, z + n.z * radius), normal: n,
                                           color: color, emissive: emissive))
            }
        }
        for i in 0..<UInt32(sides) {
            let j = (i + 1) % UInt32(sides)
            m.indices += [base + 2 * i, base + 2 * i + 1, base + 2 * j + 1, base + 2 * i, base + 2 * j + 1, base + 2 * j]
        }
        for (x, nx) in [(x0, Float(-1)), (x1, Float(1))] {
            let hub = UInt32(m.vertices.count)
            m.vertices.append(Vertex3D(position: SIMD3(x, y, z), normal: SIMD3(nx, 0, 0), color: color, emissive: emissive))
            for i in 0..<sides {
                let t = Float(i) / Float(sides) * 2 * .pi
                m.vertices.append(Vertex3D(position: SIMD3(x, y + cos(t) * radius, z + sin(t) * radius),
                                           normal: SIMD3(nx, 0, 0), color: color, emissive: emissive))
            }
            for i in 0..<UInt32(sides) { m.indices += [hub, hub + 1 + i, hub + 1 + (i + 1) % UInt32(sides)] }
        }
    }

    /// Extrudes a closed polar outline around `Z` (gear, Geneva wheel, hex bolt): a flat cap strip from
    /// `hub` to `ρ(θ)` plus one flank per outline edge, `4 × profile.count` triangles.
    /// Consecutive samples may share `θ` to cut a radial step (slot wall, tooth flank).
    static func polarPrism(_ m: inout Mesh3D, center: Point2D, z0: Float, z1: Float, hub: Float,
                           profile: [(angle: Float, radius: Float)], face: ColorRGBA, wall: ColorRGBA,
                           emissive: Float = 0) {
        guard profile.count >= 3, z1 > z0 else { return }
        func at(_ angle: Float, _ radius: Float, _ z: Float) -> SIMD3<Float> {
            SIMD3(center.x + cos(angle) * radius, center.y + sin(angle) * radius, z)
        }
        for i in profile.indices {
            let a = profile[i], b = profile[(i + 1) % profile.count]
            if a.angle != b.angle {
                quad(&m, at(a.angle, hub, z1), at(a.angle, a.radius, z1), at(b.angle, b.radius, z1), at(b.angle, hub, z1),
                     face, emissive: emissive, normal: SIMD3(0, 0, 1))
            }
            quad(&m, at(a.angle, a.radius, z1), at(b.angle, b.radius, z1), at(b.angle, b.radius, z0), at(a.angle, a.radius, z0),
                 wall)
        }
    }

    static func ringProfile(sides: Int, radius: Float, phase: Float = 0) -> [(angle: Float, radius: Float)] {
        (0..<sides).map { (phase + Float($0) / Float(sides) * 2 * .pi, radius) }
    }

    /// Trapezoidal involute stand-in: root land, rising flank, tip land, falling flank per tooth.
    static func gearProfile(teeth: Int, root: Float, tip: Float, phase: Float = 0) -> [(angle: Float, radius: Float)] {
        let pitch = 2 * Float.pi / Float(teeth)
        return (0..<teeth).flatMap { k -> [(angle: Float, radius: Float)] in
            let t = phase + Float(k) * pitch
            return [(t, root), (t + 0.22 * pitch, tip), (t + 0.5 * pitch, tip), (t + 0.72 * pitch, root)]
        }
    }

    /// Four-slot Maltese-cross (Geneva) wheel: radial slots to `0.42R`, concave locking arcs between them
    /// (`ρ = R − 0.2R · sin(πt)`), so a quarter turn per carry reads in silhouette.
    static func genevaProfile(radius r: Float, slots: Int = 4, phase: Float = 0) -> [(angle: Float, radius: Float)] {
        let period = 2 * Float.pi / Float(slots)
        let half: Float = 0.16
        var out: [(angle: Float, radius: Float)] = []
        for k in 0..<slots {
            let c = phase + Float(k) * period
            out += [(c - half, r), (c - half, r * 0.42), (c + half, r * 0.42), (c + half, r)]
            for s in 1...5 {
                let t = Float(s) / 6
                out.append((c + half + t * (period - 2 * half), r - 0.2 * r * sin(.pi * t)))
            }
        }
        return out
    }
}

/// Each readout has an independent, orthographic depth range for its leaves.
struct HistoryReadout: SwiftalView {
    let id: String
    let counter: HistoryCounter
    let flat3D: Bool

    init(_ id: String, _ width: Float, _ height: Float, mechanical: Bool = true, fixedIntegerSlots: Int = 0,
         draw: (Rect2D, inout PrimitiveEmitter) -> Void) {
        self.id = id
        self.flat3D = HistoryRenderMode.flat3D
        let size = Size2D(width: width, height: height)
        counter = HistoryCounter(
            id: id, size: size,
            exposed: !id.hasPrefix("history.section."),
            mechanical: mechanical,
            fixedIntegerSlots: fixedIntegerSlots
        ) { ink in draw(ink.bounds, &ink) }
    }

    var body: some SwiftalView {
        let size = counter.size
        if flat3D || (counter.wheels.isEmpty && counter.spindles.isEmpty && counter.pawls.isEmpty && counter.cages.isEmpty) {
            return AnySwiftalView(counter)
        }
        var camera = Camera3D.standard2D(viewport: size)
        camera.orthographic = true
        return AnySwiftalView(Viewport3D(id: "his.window." + id, camera: camera, depthBuffer: .automatic) {
            counter
        }.frame(width: size.width, height: size.height))
    }
}
