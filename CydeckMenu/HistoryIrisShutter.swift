import Foundation
import Swiftal
import simd

/// Layout of the rectilinear louver shutter: the rectangular content stage below the header tabs, the two
/// guide rails that flank it and 12 horizontal slats. It depends on the panel size alone, so the declared
/// poses stay identical across SYS, PROC, AGT, Memory and Settings and an in-flight transition survives a
/// tab switch.
struct HistoryIrisGeometry: Equatable, Sendable {
    let size: Size2D
    /// The stage the closed curtain covers, clear of every outer panel margin and corner.
    let stage: Rect2D
    /// Distance between two trunnion axes.
    let pitch: Float
    /// Height of one slat. It exceeds `pitch`, so adjacent slats overlap like shingles when they close.
    let slatHeight: Float

    init(size: Size2D) {
        self.size = size
        let inset = HistoryIrisShutter.stageInset
        let width = max(40, size.width - 2 * inset.side)
        let height = max(120, size.height - inset.top - inset.bottom)
        stage = Rect2D(x: inset.side, y: inset.top, width: width, height: height)
        pitch = height / (Float(HistoryIrisShutter.bladeCount - 1) + HistoryIrisShutter.overlapRatio)
        slatHeight = pitch * HistoryIrisShutter.overlapRatio
    }

    /// Height of the horizontal trunnion axis of slat `index` (`0` is the top slat).
    func trunnionY(_ index: Int) -> Float {
        stage.minY + slatHeight * 0.5 + Float(index) * pitch
    }

    /// Tilt built into every slat: a closed slat leans its lower lip over the upper lip of the next one,
    /// so the overlapping lips are separate surfaces with a real gap in depth.
    var shingle: Float {
        asin(min(0.2, (HistoryIrisShutter.slatThickness + 0.3) / max(1, pitch)))
    }

    /// Slats reach this far in front of the focal plane while they turn. The camera's near plane sits there.
    var nearReach: Float { slatHeight * 0.5 + HistoryIrisZ.nearMargin }
}

/// Rectilinear 12-slat brass louver shutter over the content stage, in its own top-most viewport
/// `his.shutter.stage`.
///
/// - Guide rails (`his.shutter.rails`): two `4.5 pt` channels that flank the stage on the side spines of
///   the panel, with one pillow boss and one idle pinion per trunnion. They are mounted at all times,
///   hold no flight and cover no reading or control.
/// - `his.iris.ring`: the driving rack bars in both rails. They slide `10 pt` down while the slats close
///   and return while they open. Every touch and live reading ticks them.
/// - `his.iris.blade.0...11`: beveled slats on horizontal trunnions (`rotationEuler.x`). Parked slats are
///   edge-on at `88°` and rest with `opacity == 0`, so no pixel crosses a reading. A flying slat is
///   fully opaque from its first frame to its last.
///
/// Every part is lit `Mesh3D` geometry. All viewports of a scene share one depth attachment, and the
/// deck's own windows (`his.window.*`, `history.isometric`) project orthographically: their readings land
/// near depth `0.05`. The shutter's camera is therefore orthographic too, with a depth range that maps
/// every slat below `0.001`. Nothing in any viewport passes the depth test against a closing slat.
///
/// A flight has one start and one end pose. Each named layer therefore sits in a cam layer on the same
/// axis: the cam layer closes, then the named layer opens. Their motions add up to
/// open → closed → open without a timer.
struct HistoryIrisShutter: SwiftalView {
    let size: Size2D
    var contrast = false

    static let viewportID = "his.shutter.stage"
    static let bladeCount = 12
    /// Stage margins inside the panel: the header tabs end at `86 pt`, the footer starts `34 pt` above
    /// the lower edge and the readings start `12 pt` from either side.
    static let stageInset: (top: Float, bottom: Float, side: Float) = (86, 34, 12)
    static let railWidth: Float = 4.5
    /// Slat height over trunnion pitch: `16 %` of every slat covers its neighbor.
    static let overlapRatio: Float = 1.16
    static let slatThickness: Float = 2.4
    /// Stroke of the rack bars for one closing turn.
    static let rackTravel: Float = 10
    /// Rotation of a parked slat about its trunnion (`88°`). A shut slat is at `0`.
    static let openRadians: Float = 88 * .pi / 180
    /// Pitch radius of a pinion: the rack travels `rackTravel` while the pinion turns `openRadians`.
    static let pinionRadius: Float = rackTravel / openRadians
    static let pinionTeeth = 12
    /// From the start of a cycle until the last slat is shut. Includes the wave of `staggerShare`.
    static let closingDuration: Float = 0.188
    /// All 12 slats stay shut for this long.
    static let lockDuration: Float = 0.06
    /// From the end of the lock until the last slat is parked.
    static let openingDuration: Float = 0.112
    /// Share of a stroke spent on the wave from the first slat to the last: `8 ms` per slat on the way
    /// down, `2 ms` per slat on the way back.
    static let staggerShare: (closing: Float, opening: Float) = (0.088 / 0.188, 0.022 / 0.112)
    /// The mounted rack rests dimmed. A tick or a cycle lifts it to full brass.
    static let ringBrightness: Float = 0.78
    static let slatBrightness: Float = 0.8

    static let ringID = "his.iris.ring"
    static let ringMeshID = "his.iris.ring.rack"
    static let railMeshID = "his.shutter.rails"
    static let camPrefix = "his.shutter.cam."
    static let ringCamID = camPrefix + "ring"
    static func bladeID(_ index: Int) -> String { "his.iris.blade.\(index)" }
    static func leafID(_ index: Int) -> String { "his.iris.leaf.\(index)" }
    static func camID(_ index: Int) -> String { camPrefix + String(index) }
    static var layerIDs: [String] { [ringID] + (0..<bladeCount).map(bladeID) }

    /// True for every layer a shutter flight drives.
    static func owns(_ id: String) -> Bool { id.hasPrefix("his.iris.") || id.hasPrefix(camPrefix) }

    /// The panel camera, orthographic like the deck's own windows: the focal plane still maps 1:1 onto
    /// the panel. Its near plane sits just in front of a turning slat and its far plane `depthSpan` slat
    /// reaches behind, so the whole shutter lands below `2 / depthSpan` in the depth attachment.
    static func camera(_ geo: HistoryIrisGeometry) -> Camera3D {
        var camera = PanelSpatial.panelCamera(geo.size)
        camera.orthographic = true
        camera.near = max(1, camera.distance - geo.nearReach)
        camera.far = camera.near + geo.nearReach * HistoryIrisZ.depthSpan
        return camera
    }

    // MARK: - Rest poses

    static let ringRest = Transform3D(interactive: false, depthBrightness: ringBrightness)
    static let ringCamRest = Transform3D(interactive: false)

    static func bladeRest(_ index: Int, _ geo: HistoryIrisGeometry) -> Transform3D {
        Transform3D(translation: SIMD3(0, 0, HistoryIrisZ.trunnion),
                    rotationEuler: SIMD3(openRadians, 0, 0), anchor: trunnionAnchor(index, geo),
                    opacity: 0, interactive: false, depthBrightness: slatBrightness)
    }

    /// The cam layer turns about the same trunnion, so its rotation adds to the slat's.
    static func camRest(_ index: Int, _ geo: HistoryIrisGeometry) -> Transform3D {
        Transform3D(anchor: trunnionAnchor(index, geo), interactive: false)
    }

    private static func trunnionAnchor(_ index: Int, _ geo: HistoryIrisGeometry) -> SIMD3<Float> {
        SIMD3(0.5, geo.trunnionY(index) / max(1, geo.size.height), 0)
    }

    var body: some SwiftalView {
        let w = size.width, h = size.height
        let geo = HistoryIrisGeometry(size: size)
        let contrast = contrast
        return Viewport3D(id: Self.viewportID, camera: Self.camera(geo), depthBuffer: .automatic) {
            ZStack(alignment: .topLeading) {
                Scene3D(id: Self.railMeshID) { f in
                    Self.rails(geometry: geo, origin: SIMD2(f.x, f.y), contrast: contrast)
                }.frame(width: w, height: h)
                Surface3D(id: Self.ringCamID, transform: Self.ringCamRest) {
                    Surface3D(id: Self.ringID, transform: Self.ringRest) {
                        Scene3D(id: Self.ringMeshID) { f in
                            Self.rack(geometry: geo, origin: SIMD2(f.x, f.y), contrast: contrast)
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }.frame(width: w, height: h)
                ForEach(0..<Self.bladeCount, id: \.self) { i in
                    Surface3D(id: Self.camID(i), transform: Self.camRest(i, geo)) {
                        Surface3D(id: Self.bladeID(i), transform: Self.bladeRest(i, geo)) {
                            Scene3D(id: Self.leafID(i)) { f in
                                Self.slat(i, geometry: geo, origin: SIMD2(f.x, f.y), contrast: contrast)
                            }.frame(width: w, height: h)
                        }.frame(width: w, height: h)
                    }.frame(width: w, height: h)
                }
            }.frame(width: w, height: h)
        }.frame(width: w, height: h).inert(true)
    }

    // MARK: - Meshes

    private static func tone(_ a: ColorRGBA, _ b: ColorRGBA, _ t: Float) -> ColorRGBA {
        let u = min(1, max(0, t))
        return ColorRGBA(r: a.r + (b.r - a.r) * u, g: a.g + (b.g - a.g) * u, b: a.b + (b.b - a.b) * u, a: 1)
    }

    /// Share of self-illumination in the directional Metal lighting of every facet added since `first`.
    /// The lit term of a mesh adds a cool rim light at a grazing angle. A slat turns through that angle,
    /// so its metal keeps a high floor and stays brass from edge-on to shut. `Increase Contrast` raises
    /// the floor further. `jewels` keeps the glow of the stud caps marked for it.
    private static func light(_ mesh: inout Mesh3D, from first: Int = 0, floor: Float, contrast: Bool,
                              jewels: Bool = false) {
        let floor = contrast ? max(floor, 0.86) : floor
        for i in first..<mesh.vertices.count {
            mesh.vertices[i].emissive = jewels && mesh.vertices[i].emissive > 0.9 ? 0.9 : floor
        }
    }

    /// A small truncated pyramid on the stage plane: rivet head, bearing cheek or index pin.
    /// `jewel` marks its cap for the glow that `light` keeps.
    private static func stud(_ mesh: inout Mesh3D, _ rect: Rect2D, bottom: Float, top: Float, face: ColorRGBA,
                             wall: ColorRGBA, jewel: Bool = false) {
        let inset = min(rect.width, rect.height) * 0.28
        let foot = [SIMD3(rect.minX, rect.minY, bottom), SIMD3(rect.maxX, rect.minY, bottom),
                    SIMD3(rect.maxX, rect.maxY, bottom), SIMD3(rect.minX, rect.maxY, bottom)]
        let cap = [SIMD3(rect.minX + inset, rect.minY + inset, top), SIMD3(rect.maxX - inset, rect.minY + inset, top),
                   SIMD3(rect.maxX - inset, rect.maxY - inset, top), SIMD3(rect.minX + inset, rect.maxY - inset, top)]
        for k in 0..<4 {
            let n = (k + 1) % 4
            mesh.facet(foot[k], foot[n], cap[n], cap[k], wall)
        }
        mesh.facet(cap[0], cap[1], cap[2], cap[3], face)
        if jewel {
            for v in mesh.vertices.count - 4..<mesh.vertices.count { mesh.vertices[v].emissive = 1 }
        }
    }

    /// Slots of one rail, from its outer edge toward the stage: clearance, rack bar, clearance, pinion,
    /// clearance. The rail ends where the stage starts (`inner`), so it stays on the panel's side spine.
    private static func slots(_ geo: HistoryIrisGeometry, right: Bool,
                              originX: Float) -> (rail: ClosedRange<Float>, rack: ClosedRange<Float>,
                                                  pinion: ClosedRange<Float>, inner: Float) {
        func x(_ offset: Float) -> Float {
            originX + (right ? geo.stage.maxX + railWidth - offset : geo.stage.minX - railWidth + offset)
        }
        func span(_ a: Float, _ b: Float) -> ClosedRange<Float> { min(x(a), x(b))...max(x(a), x(b)) }
        return (span(0, railWidth), span(0.4, 2.2), span(2.5, 4.3), x(railWidth))
    }

    /// A toothed drum on a horizontal shaft through `(y, z = 0)`: a 12-point star prism over `xs`, closed
    /// by a cap on the side that faces the stage. `phase` is the angle of the first tooth.
    private static func drum(_ mesh: inout Mesh3D, xs: ClosedRange<Float>, capX: Float, y: Float, radius: Float,
                             phase: Float) {
        let steps = pinionTeeth * 2
        func rim(_ s: Int, _ x: Float) -> SIMD3<Float> {
            let a = phase + Float(s) * (2 * .pi / Float(steps))
            let r = s.isMultiple(of: 2) ? radius : radius * 0.8
            return SIMD3(x, y + cos(a) * r, sin(a) * r)
        }
        let hub = SIMD3(capX, y, 0)
        for s in 0..<steps {
            let flank = s.isMultiple(of: 2) ? HistoryFoundry.brassBright : HistoryFoundry.brassDark
            mesh.facet(rim(s, xs.lowerBound), rim(s, xs.upperBound), rim(s + 1, xs.upperBound),
                       rim(s + 1, xs.lowerBound), flank)
            mesh.facet(hub, rim(s, capX), rim(s + 1, capX), rim(s + 1, capX), HistoryFoundry.brass)
        }
    }

    /// One slat, closed, in the stage plane: a cast-iron core plate between two beveled brass lips with
    /// a recessed stiffener rib along its trunnion axis, and one pinion on each trunnion end.
    /// The plate leans by `shingle` about the axis.
    static func slat(_ index: Int, geometry geo: HistoryIrisGeometry, origin: SIMD2<Float> = .zero,
                     contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let y0 = geo.trunnionY(index) + origin.y
        let left = slots(geo, right: false, originX: origin.x), right = slots(geo, right: true, originX: origin.x)
        let x0 = left.inner, x1 = right.inner
        let hh = geo.slatHeight * 0.5
        let (s, c) = (sin(geo.shingle), cos(geo.shingle))
        /// `v` runs down the slat from its axis, `z` out of its face.
        func point(_ x: Float, _ v: Float, _ z: Float) -> SIMD3<Float> {
            SIMD3(x, y0 + v * c - z * s, v * s + z * c)
        }
        let half = slatThickness * 0.5
        let lip = min(8, hh * 0.3), rib = min(1.3, hh * 0.05)
        let iron = tone(HistoryFoundry.rivetShadow, HistoryFoundry.castIron, index.isMultiple(of: 2) ? 0.72 : 0.56)
        let groove = tone(HistoryFoundry.rivetShadow, HistoryFoundry.castIron, 0.25)
        // Top lip, upper core, rib groove with a brass inlay, lower core, bottom lip. A shut slat shows its
        // bottom lip over the next slat's top lip, with a dark under-bevel as the shingle shadow.
        let profile: [(v: Float, z: Float, color: ColorRGBA)] = [
            (-hh, -0.5, HistoryFoundry.brassBright),
            (-hh + lip * 0.4, half, HistoryFoundry.brass),
            (-hh + lip, 0.45, iron),
            (-rib - 1.2, 0.45, groove),
            (-rib, -0.25, HistoryFoundry.brassDark),
            (rib, -0.25, groove),
            (rib + 1.2, 0.45, iron),
            (hh - lip, 0.45, tone(HistoryFoundry.brass, HistoryFoundry.brassBright, 0.45)),
            (hh - lip * 0.4, half, HistoryFoundry.brassDark),
            (hh, -0.5, HistoryFoundry.brass)
        ]
        for j in 0..<profile.count - 1 {
            let a = profile[j], b = profile[j + 1]
            mesh.facet(point(x0, a.v, a.z), point(x1, a.v, a.z), point(x1, b.v, b.z), point(x0, b.v, b.z), a.color)
        }
        // Back plate and the two long edges. A parked slat shows the camera little more than its lower edge.
        mesh.facet(point(x0, -hh, -half), point(x1, -hh, -half), point(x1, hh, -half), point(x0, hh, -half),
                   tone(HistoryFoundry.rivetShadow, HistoryFoundry.castIron, 0.5))
        mesh.facet(point(x0, -hh, -half), point(x1, -hh, -half), point(x1, -hh, -0.5), point(x0, -hh, -0.5),
                   HistoryFoundry.brassDark)
        mesh.facet(point(x0, hh, -0.5), point(x1, hh, -0.5), point(x1, hh, -half), point(x0, hh, -half),
                   HistoryFoundry.brass)
        light(&mesh, floor: 0.74, contrast: contrast)
        // Brass rivets pin the core plate to its frame on both sides of the rib.
        let studs = mesh.vertices.count
        let rivets = max(4, Int((x1 - x0) / 42))
        for row in [-1, 1] {
            let v = Float(row) * (rib + 1.2 + (hh - lip - rib - 1.2) * 0.5)
            for k in 0..<rivets {
                let p = point(x0 + (Float(k) + 0.5) * (x1 - x0) / Float(rivets), v, 0.45)
                stud(&mesh, Rect2D(x: p.x - 2, y: p.y - 2, width: 4, height: 4), bottom: p.z - 0.2,
                     top: p.z + 1.3, face: HistoryFoundry.brass, wall: HistoryFoundry.brassDark)
            }
        }
        for slot in [left, right] {
            drum(&mesh, xs: slot.pinion, capX: slot.inner, y: y0, radius: pinionRadius, phase: 0)
        }
        light(&mesh, from: studs, floor: 0.7, contrast: contrast)
        return mesh
    }

    /// Guide rails, mounted beside the stage: a cast-iron channel with brass flanges, and per trunnion a
    /// pillow boss with an idle pinion. The idle pinion fills the seat of a parked slat's own pinion, so
    /// the rail looks the same with the slats parked and in flight.
    static func rails(geometry geo: HistoryIrisGeometry, origin: SIMD2<Float> = .zero,
                      contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let top = geo.stage.minY + origin.y, bottom = geo.stage.maxY + origin.y
        for side in [false, true] {
            let slot = slots(geo, right: side, originX: origin.x)
            let (xa, xb) = (slot.rail.lowerBound, slot.rail.upperBound)
            func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(x, y, z) }
            // Channel floor between two raised flanges.
            mesh.facet(p(xa, top, 0.9), p(xa + 0.5, top, 0.9), p(xa + 0.5, bottom, 0.9), p(xa, bottom, 0.9),
                       HistoryFoundry.brassDark)
            mesh.facet(p(xa + 0.5, top, 0.9), p(xa + 0.9, top, 0.3), p(xa + 0.9, bottom, 0.3),
                       p(xa + 0.5, bottom, 0.9), HistoryFoundry.brass)
            mesh.facet(p(xa + 0.9, top, 0.3), p(xb - 0.9, top, 0.3), p(xb - 0.9, bottom, 0.3),
                       p(xa + 0.9, bottom, 0.3), tone(HistoryFoundry.castIron, HistoryFoundry.rivetShadow, 0.3))
            mesh.facet(p(xb - 0.9, top, 0.3), p(xb - 0.5, top, 0.9), p(xb - 0.5, bottom, 0.9),
                       p(xb - 0.9, bottom, 0.3), HistoryFoundry.brass)
            mesh.facet(p(xb - 0.5, top, 0.9), p(xb, top, 0.9), p(xb, bottom, 0.9), p(xb - 0.5, bottom, 0.9),
                       HistoryFoundry.brassDark)
            let (pa, pb) = (slot.pinion.lowerBound, slot.pinion.upperBound)
            for i in 0..<bladeCount {
                let y = geo.trunnionY(i) + origin.y
                // Pillow boss: two bearing cheeks that clamp the trunnion above and below its pinion.
                for cheek in [-1, 1] as [Float] {
                    let cy = y + cheek * (pinionRadius + 1.9)
                    stud(&mesh, Rect2D(x: pa - 0.2, y: cy - 1.4, width: pb - pa + 0.4, height: 2.8), bottom: 0.3,
                         top: 2.6, face: HistoryFoundry.brass, wall: HistoryFoundry.brassDark)
                }
                drum(&mesh, xs: slot.pinion, capX: slot.inner, y: y, radius: pinionRadius * 0.95,
                     phase: openRadians)
            }
        }
        light(&mesh, floor: 0.7, contrast: contrast)
        return mesh
    }

    /// The driving rack: one toothed bar in each rail at the pinions' tooth pitch, with a ruby index
    /// pin beside every pinion. It stops `rackTravel` short of both stage ends, so its stroke stays inside.
    static func rack(geometry geo: HistoryIrisGeometry, origin: SIMD2<Float> = .zero,
                     contrast: Bool = false) -> Mesh3D {
        var mesh = Mesh3D()
        let top = geo.stage.minY + rackTravel + 2 + origin.y
        let bottom = geo.stage.maxY - rackTravel - 2 + origin.y
        let toothPitch = 2 * Float.pi * pinionRadius / Float(pinionTeeth)
        let count = max(1, Int((bottom - top) / toothPitch))
        for side in [false, true] {
            let slot = slots(geo, right: side, originX: origin.x)
            let (xa, xb) = (slot.rack.lowerBound, slot.rack.upperBound)
            for t in 0..<count {
                let y = top + Float(t) * toothPitch
                // Saw teeth: the flank that faces up catches the key light, the other one stays dark.
                mesh.facet(SIMD3(xa, y, 0.8), SIMD3(xb, y, 0.8), SIMD3(xb, y + toothPitch * 0.5, 2.1),
                           SIMD3(xa, y + toothPitch * 0.5, 2.1), HistoryFoundry.brass)
                mesh.facet(SIMD3(xa, y + toothPitch * 0.5, 2.1), SIMD3(xb, y + toothPitch * 0.5, 2.1),
                           SIMD3(xb, y + toothPitch, 0.8), SIMD3(xa, y + toothPitch, 0.8), HistoryFoundry.brassDark)
            }
            for i in 0..<bladeCount {
                let y = geo.trunnionY(i) + origin.y
                guard y - 1.6 > top, y + 1.6 < bottom else { continue }
                stud(&mesh, Rect2D(x: xa - 0.1, y: y - 1.6, width: xb - xa + 0.2, height: 3.2), bottom: 1.4,
                     top: 3.4, face: HistoryFoundry.rustRed, wall: HistoryFoundry.brassDark, jewel: true)
            }
        }
        light(&mesh, floor: 0.7, contrast: contrast, jewels: true)
        return mesh
    }

    // MARK: - Transition

    /// Flights of one shutter cycle starting at `now`. The rack slides down for `closing` seconds and
    /// turns the 12 slats shut one after another, from the top for a positive `direction` and from the
    /// bottom for a negative one. The curtain stays locked for `lockDuration`. Then the rack returns and
    /// the slats open within `opening` seconds and park.
    ///
    /// The result is a pure function of the scene and the clock. Live transitions play it on the engine, and a
    /// frame-by-frame capture passes it to the renderer with its own clock. `continuing` carries the flights of
    /// a cycle still in the air: the new cycle starts from the pose they show at `now`, so a second tab
    /// click retargets the shutter and never snaps it open.
    ///
    /// Empty under `reduced`, and for a scene without the shutter (Low Power, Transformer flight).
    static func bladeTransitions(opening: Float = openingDuration, closing: Float = closingDuration,
                                 direction: Float = 1, reduced: Bool = false,
                                 continuing: [SpatialTransition] = [],
                                 in scene: RenderScene?, at now: Double) -> [SpatialTransition] {
        guard !reduced, let scene, opening > 0, closing > 0 else { return [] }
        var declared: [String: Transform3D] = [:]
        for layer in scene.spatialLayers where owns(layer.id) { declared[layer.id] = layer.declared }
        guard let ring = declared[ringID], let ringCam = declared[ringCamID] else { return [] }
        var live: [String: Transform3D] = [:]
        for flight in continuing where flight.timeline.startTime + Double(flight.timeline.duration) > now {
            live[flight.id] = flight.transform(at: now)
        }
        /// Angle between slat `i` and its closed pose now, and the same angle parked.
        func angle(_ i: Int) -> (now: Float, open: Float)? {
            guard let rest = declared[bladeID(i)], let cam = declared[camID(i)] else { return nil }
            let turned = (live[camID(i)] ?? cam).rotationEuler.x - cam.rotationEuler.x
            return (turned + (live[bladeID(i)] ?? rest).rotationEuler.x, rest.rotationEuler.x)
        }
        // A cycle that restarts near the peak has little left to close: its strokes and its wave shrink.
        let widest = (0..<bladeCount).compactMap(angle).map { $0.now / max(0.01, $0.open) }.max() ?? 1
        let left = min(1, max(0.35, widest))
        let wave = closing * staggerShare.closing * left / Float(bladeCount - 1)
        let stroke = closing * (1 - staggerShare.closing) * left
        let close = wave * Float(bladeCount - 1) + stroke
        let reopen = now + Double(close + lockDuration)
        let openWave = opening * staggerShare.opening / Float(bladeCount - 1)
        let openStroke = opening * (1 - staggerShare.opening)
        var out: [SpatialTransition] = []
        // The rack slides for the whole wave and returns with the slats.
        var racked = ring
        racked.translation.y += rackTravel
        racked.depthBrightness = 1
        var sliding = ringCam
        sliding.depthBrightness = ring.depthBrightness
        sliding.translation.y += (live[ringCamID] ?? ringCam).translation.y - ringCam.translation.y
            + (live[ringID] ?? ring).translation.y - ring.translation.y - rackTravel
        out.append(SpatialTransition(id: ringCamID, from: sliding, to: ringCam,
                                     timeline: GPUTimeline(startTime: now, duration: close, curve: .easeInOut,
                                                           repeats: false)))
        out.append(SpatialTransition(id: ringID, from: racked, to: ring,
                                     timeline: GPUTimeline(startTime: reopen, duration: opening, curve: .easeInOut,
                                                           repeats: false)))
        for i in 0..<bladeCount {
            guard let rest = declared[bladeID(i)], let cam = declared[camID(i)], let turn = angle(i) else { continue }
            let order = Float(direction < 0 ? bladeCount - 1 - i : i)
            // The slat layer holds the closed pose until the lock ends, then opens. The cam layer supplies
            // the difference to the current pose, so the sum starts where the slat is and ends shut.
            var shut = rest
            shut.rotationEuler.x = 0
            shut.opacity = 1
            shut.depthBrightness = 1
            var lead = cam
            lead.rotationEuler.x += turn.now
            // The curtain brightens toward the lock and dims again while it opens.
            lead.depthBrightness = rest.depthBrightness
            out.append(SpatialTransition(
                id: camID(i), from: lead, to: cam,
                timeline: GPUTimeline(startTime: now + Double(order * wave), duration: stroke, curve: .easeInOut,
                                      repeats: false)))
            out.append(SpatialTransition(
                id: bladeID(i), from: shut, to: rest,
                timeline: GPUTimeline(startTime: reopen + Double(order * openWave), duration: openStroke,
                                      curve: .easeInOut, repeats: false)))
        }
        return out
    }

    /// Clock time at which the cycle in `flights` starts to open. All 12 slats are shut for `lockDuration`
    /// before it. `nil` without a cycle.
    static func openingTime(of flights: [SpatialTransition]) -> Double? {
        flights.first { $0.id == ringID }?.timeline.startTime
    }

    /// The same cycle, opening at `start`: the rack and the slats hold their shut pose until then.
    static func reopening(_ flights: [SpatialTransition], at start: Double) -> [SpatialTransition] {
        guard let planned = openingTime(of: flights) else { return flights }
        return flights.map { flight in
            guard !flight.id.hasPrefix(camPrefix) else { return flight }
            var moved = flight
            moved.timeline.startTime += start - planned
            return moved
        }
    }

    /// Shutter closure `0...1` that `flights` show at `time`: `0` with every slat parked, `1` with all 12
    /// shut. The widest slat decides, so `1` means an unbroken curtain.
    static func closure(of flights: [SpatialTransition], at time: Double) -> Float {
        var lowest: Float = 1
        for i in 0..<bladeCount {
            guard let cam = flights.first(where: { $0.id == camID(i) }),
                  let blade = flights.first(where: { $0.id == bladeID(i) }) else { return 0 }
            let open = blade.to.rotationEuler.x - blade.from.rotationEuler.x
            let turned = cam.transform(at: time).rotationEuler.x - cam.to.rotationEuler.x
                + blade.transform(at: time).rotationEuler.x - blade.from.rotationEuler.x
            lowest = min(lowest, 1 - turned / max(0.01, open))
        }
        return min(1, max(0, lowest))
    }

    /// Closure `0...1` of a fresh cycle `elapsed` seconds after it started: the curves of `bladeTransitions`.
    static func closure(elapsed: Double, opening: Float = openingDuration, closing: Float = closingDuration) -> Float {
        guard elapsed > 0, opening > 0, closing > 0 else { return 0 }
        func ease(_ t: Float) -> Float {
            let u = min(1, max(0, t))
            return u * u * (3 - 2 * u)
        }
        let t = Float(elapsed)
        if t <= closing {
            // The last slat of the wave is the widest one.
            let stroke = closing * (1 - staggerShare.closing)
            return ease((t - closing * staggerShare.closing) / stroke)
        }
        let back = t - closing - lockDuration
        // The first slat to open is the widest one.
        return 1 - ease(back / (opening * (1 - staggerShare.opening)))
    }
}
