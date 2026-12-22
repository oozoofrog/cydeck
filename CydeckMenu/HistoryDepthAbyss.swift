import CydeckCore
import Foundation
import Swiftal
import simd

/// Stable `Surface3D` layer IDs and Z-depths for the Deus Ex Machina multi-plane mechanical abyss.
/// All five layers sit directly inside `PanelSpatial.viewportID` (`depthBuffer: .off`), so painter
/// order is declaration order (`abyss` -> `vault` -> `gallery` -> `alcoves` -> `shutter`).
enum HistoryDepthLayerID {
    static let abyss = "his.depth.abyss"
    static let roseWheel = "his.depth.rose"
    static let vault = "his.depth.vault"
    static let flywheel = "his.depth.flywheel"
    static let gallery = "his.depth.gallery"
    static let alcoves = "his.depth.alcoves"
    static let shutter = "his.depth.shutter"

    static let abyssZ: Float = -92
    static let roseWheelZ: Float = -84
    static let vaultZ: Float = -56
    static let flywheelZ: Float = -52
    static let galleryZ: Float = -32
    static let alcovesZ: Float = -10
    static let shutterZ: Float = -4

    static let all: [String] = [abyss, roseWheel, vault, flywheel, gallery, alcoves, shutter]
}

/// Live read-only telemetry projection driving the five recessed mechanical art planes.
/// Contains zero invented readings: unavailable sensors remain `0` or `nil`.
struct HistoryDepthState: Equatable, Sendable {
    let size: Size2D
    let cpuLoad: Double
    let gpuLoad: Double
    let memoryLoad: Double
    let memoryPressure: HistoryWindow.Pressure?
    let diskActivity: Double
    let networkActivity: Double
    let powerLoad: Double
    let thermalHeat: Double
    let strainScore: Int
    let selectedMetric: MetricID
    let stratum: PanelStratum
    let isSettings: Bool
    let isMemory: Bool
    let isPinned: Bool
    let activeAgents: Int
    let pace: Float
    let reduced: Bool
    let highContrast: Bool
    let stripClearanceX: Float

    init(
        size: Size2D,
        cpuLoad: Double = 0,
        gpuLoad: Double = 0,
        memoryLoad: Double = 0,
        memoryPressure: HistoryWindow.Pressure? = nil,
        diskActivity: Double = 0,
        networkActivity: Double = 0,
        powerLoad: Double = 0,
        thermalHeat: Double = 0,
        strainScore: Int = 0,
        selectedMetric: MetricID = .cpu,
        stratum: PanelStratum = .system,
        isSettings: Bool = false,
        isMemory: Bool = false,
        isPinned: Bool = false,
        activeAgents: Int = 0,
        pace: Float = 1,
        reduced: Bool = false,
        highContrast: Bool = false,
        stripClearanceX: Float = 0
    ) {
        self.size = size
        self.cpuLoad = Self.clamp01(cpuLoad)
        self.gpuLoad = Self.clamp01(gpuLoad)
        self.memoryLoad = Self.clamp01(memoryLoad)
        self.memoryPressure = memoryPressure
        self.diskActivity = Self.clamp01(diskActivity)
        self.networkActivity = Self.clamp01(networkActivity)
        self.powerLoad = Self.clamp01(powerLoad)
        self.thermalHeat = Self.clamp01(thermalHeat)
        self.strainScore = max(0, min(100, strainScore))
        self.selectedMetric = selectedMetric
        self.stratum = stratum
        self.isSettings = isSettings
        self.isMemory = isMemory
        self.isPinned = isPinned
        self.activeAgents = max(0, activeAgents)
        self.pace = max(0, pace)
        self.reduced = reduced
        self.highContrast = highContrast
        self.stripClearanceX = max(0, stripClearanceX)
    }

    init(panel state: SwiftalPanelState, plot: HistoryPlot?) {
        let w = Float(state.size.width)
        let h = Float(state.size.height)
        let sample = state.data.screen.sample
        let metrics = state.data.metrics

        func metricLoad(_ id: MetricID) -> Double {
            guard metrics[id]?.available == true, let f = metrics[id]?.fraction else { return 0 }
            return Self.clamp01(f)
        }

        let diskRate: Double
        if let sample, sample.isAvailable("disk"), let disk = sample.disk {
            let total = max(0, disk.readBytesPerSecond ?? 0) + max(0, disk.writeBytesPerSecond ?? 0)
            diskRate = total.isFinite ? Self.clamp01(log1p(total / 1024) / log1p(500_000)) : 0
        } else {
            diskRate = 0
        }

        let netRate: Double
        if let sample, sample.isAvailable("network") {
            let peak = max(sample.network.receivedBytesPerSecond, sample.network.sentBytesPerSecond)
            if peak.isFinite, peak >= 0 {
                netRate = Self.clamp01(log1p(peak / 1024) / log1p(SystemStrain.saturatedNetworkBytesPerSecond / 1024))
            } else {
                netRate = 0
            }
        } else {
            netRate = 0
        }

        let power: Double
        if let watts = state.readings.systemWatts, watts.isFinite, watts >= 0 {
            power = Self.clamp01(watts / 120)
        } else {
            power = 0
        }

        let isSettings = state.showSettingsSheet
        let isMemory = state.memoryPanel != .closed
        let hasStrip = !isSettings && !isMemory && plot != nil
        let clearance = hasStrip
            ? Float(S.panelInset) + HistorySheet.stripWidth(state.contentWidth) + HistorySheet.gutter
            : 0
        let still = state.theme.options.still || state.pinnedPhase != nil

        self.init(
            size: Size2D(width: w, height: h),
            cpuLoad: metricLoad(.cpu),
            gpuLoad: metricLoad(.gpu),
            memoryLoad: metricLoad(.memory),
            memoryPressure: state.data.screen.liveMemoryPressure,
            diskActivity: diskRate,
            networkActivity: netRate,
            powerLoad: power,
            thermalHeat: state.readings.thermalHeat,
            strainScore: state.data.strain.score,
            selectedMetric: state.selectedMetric,
            stratum: state.stratum,
            isSettings: isSettings,
            isMemory: isMemory,
            isPinned: plot?.display.pinned != nil,
            activeAgents: state.data.screen.agents.count,
            pace: still ? 0 : LoadPace.rate(level: state.theme.options.historyPace),
            reduced: still,
            highContrast: state.theme.options.increaseContrast,
            stripClearanceX: clearance
        )
    }

    /// Non-zero only while loops are allowed and drive pace is positive.
    var motionPace: Float { (reduced || pace <= 0) ? 0 : pace }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

// MARK: - Lit horological mesh forge

/// Jewel-and-metal albedos for the recessed watchmaker strata. Kept deliberately deep so that, after
/// Blinn-Phong key/fill/specular lighting and `depthBrightness`, foreground text keeps `>= 4.5:1` contrast.
enum HistoryDepthPalette {
    static let gilt = ColorRGBA(r: 0.78, g: 0.58, b: 0.22)
    static let brass = ColorRGBA(r: 0.60, g: 0.46, b: 0.24)
    static let bronze = ColorRGBA(r: 0.44, g: 0.31, b: 0.17)
    static let copper = ColorRGBA(r: 0.56, g: 0.31, b: 0.15)
    static let iron = ColorRGBA(r: 0.25, g: 0.22, b: 0.20)
    static let stone = ColorRGBA(r: 0.36, g: 0.31, b: 0.26)
    static let steel = ColorRGBA(r: 0.36, g: 0.42, b: 0.50)
    static let ruby = ColorRGBA(r: 0.66, g: 0.05, b: 0.11)
    static let emerald = ColorRGBA(r: 0.06, g: 0.44, b: 0.28)
    static let sapphire = ColorRGBA(r: 0.07, g: 0.19, b: 0.58)
    static let amber = ColorRGBA(r: 0.70, g: 0.40, b: 0.06)
    static let lapis = ColorRGBA(r: 0.09, g: 0.16, b: 0.46)
    static let verdigris = ColorRGBA(r: 0.16, g: 0.44, b: 0.34)
    static let enamelRed = ColorRGBA(r: 0.46, g: 0.10, b: 0.07)
    static let enamelWalnut = ColorRGBA(r: 0.30, g: 0.18, b: 0.10)
    static let came = ColorRGBA(r: 0.07, g: 0.05, b: 0.04)
    static let ivory = ColorRGBA(r: 0.94, g: 0.90, b: 0.82)
    static let burin = ColorRGBA(r: 0.84, g: 0.66, b: 0.34)
}

/// Blinn-Phong lit `Mesh3D` builder for the recessed Deus Ex strata. Every solid carries a real
/// `Vertex3D` normal (chamfers, facet ridges, cabochon crowns) so Swiftal's key/fill/specular lights rake
/// across it; jewels and glass add `emissive`; fine burin work goes to `Mesh3D.lines`. No textures.
struct HistoryDepthForge {
    var mesh = Mesh3D()
    /// Luminance gain: `0.42` under Increase Contrast keeps WCAG text contrast `>= 4.5:1`.
    let gain: Float

    init(gain: Float) {
        self.gain = gain
    }

    func tone(_ c: ColorRGBA, _ k: Float = 1) -> ColorRGBA {
        let g = gain * k
        return ColorRGBA(r: min(1, c.r * g), g: min(1, c.g * g), b: min(1, c.b * g), a: 1)
    }

    @discardableResult
    mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ c: ColorRGBA, glow: Float = 0) -> UInt32 {
        let length = simd_length(n)
        let normal = length > 1e-6 ? n / length : SIMD3<Float>(0, 0, 1)
        mesh.vertices.append(Vertex3D(position: p, normal: normal, color: c, emissive: glow * gain))
        return UInt32(mesh.vertices.count - 1)
    }

    /// Flat-shaded convex facet with an explicit normal.
    mutating func facet(_ pts: [SIMD3<Float>], normal: SIMD3<Float>, _ c: ColorRGBA, glow: Float = 0) {
        guard pts.count >= 3 else { return }
        let base = UInt32(mesh.vertices.count)
        for p in pts { vertex(p, normal, c, glow: glow) }
        for k in 1..<(pts.count - 1) {
            mesh.indices += [base, base + UInt32(k), base + UInt32(k + 1)]
        }
    }

    private mutating func strip(_ a: [UInt32], _ b: [UInt32]) {
        let count = min(a.count, b.count)
        guard count >= 2 else { return }
        for i in 0..<(count - 1) {
            mesh.indices += [a[i], b[i], b[i + 1], a[i], b[i + 1], a[i + 1]]
        }
    }

    /// Chamfered annulus or arc: inner chamfer, polished land, outer chamfer. The chamfer normals tilt
    /// radially, so the key light rakes a specular glint along the upper-left rim of every ring.
    mutating func ring(_ c: SIMD2<Float>, inner r0: Float, outer r1: Float, z: Float = 0, rise: Float = 1.4,
                       from a0: Float = 0, span: Float = 2 * .pi, segments: Int = 48,
                       metal: ColorRGBA, land: ColorRGBA? = nil, glow: Float = 0) {
        guard r1 > r0 + 0.2, segments >= 2 else { return }
        let bevel = min((r1 - r0) * 0.32, 1.8)
        let radii: [Float] = [r0, r0 + bevel, r1 - bevel, r1]
        let heights: [Float] = [z, z + rise, z + rise, z]
        let colors = [tone(metal, 0.70), tone(land ?? metal), tone(metal, 0.86)]
        // Tessellate by arc length (~1.4 pt chords on micro jewels), capped at the requested count.
        let steps = max(6, min(segments, Int((r1 * span / 2.6).rounded(.up))))
        for s in 0..<3 {
            var rowA: [UInt32] = []
            var rowB: [UInt32] = []
            for i in 0...steps {
                let a = a0 + span * Float(i) / Float(steps)
                let dir = SIMD2<Float>(cos(a), sin(a))
                let n: SIMD3<Float>
                switch s {
                case 0: n = SIMD3(-dir.x * rise, -dir.y * rise, bevel)
                case 1: n = SIMD3(0, 0, 1)
                default: n = SIMD3(dir.x * rise, dir.y * rise, bevel)
                }
                rowA.append(vertex(SIMD3(c + dir * radii[s], heights[s]), n, colors[s], glow: glow))
                rowB.append(vertex(SIMD3(c + dir * radii[s + 1], heights[s + 1]), n, colors[s], glow: glow))
            }
            strip(rowA, rowB)
        }
    }

    /// Chamfered bar swept along a polyline (piers, gothic ribs, curved Swiss bridges, spokes).
    mutating func beam(_ pts: [SIMD2<Float>], width: Float, z: Float = 0, rise: Float = 1.2,
                       metal: ColorRGBA, land: ColorRGBA? = nil, glow: Float = 0) {
        guard pts.count >= 2, width > 0.3 else { return }
        let half = width * 0.5
        let bevel = min(half * 0.55, 1.4)
        var perps: [SIMD2<Float>] = []
        perps.reserveCapacity(pts.count)
        for i in pts.indices {
            let prev = pts[max(0, i - 1)]
            let next = pts[min(pts.count - 1, i + 1)]
            let t = next - prev
            let l = simd_length(t)
            let u = l > 1e-5 ? t / l : SIMD2<Float>(1, 0)
            perps.append(SIMD2(-u.y, u.x))
        }
        let offsets: [Float] = [-half, -half + bevel, half - bevel, half]
        let heights: [Float] = [z, z + rise, z + rise, z]
        let colors = [tone(metal, 0.72), tone(land ?? metal), tone(metal, 0.88)]
        for s in 0..<3 {
            var rowA: [UInt32] = []
            var rowB: [UInt32] = []
            for i in pts.indices {
                let p = perps[i]
                let n: SIMD3<Float>
                switch s {
                case 0: n = SIMD3(-p.x * rise, -p.y * rise, bevel)
                case 1: n = SIMD3(0, 0, 1)
                default: n = SIMD3(p.x * rise, p.y * rise, bevel)
                }
                rowA.append(vertex(SIMD3(pts[i] + p * offsets[s], heights[s]), n, colors[s], glow: glow))
                rowB.append(vertex(SIMD3(pts[i] + p * offsets[s + 1], heights[s + 1]), n, colors[s], glow: glow))
            }
            strip(rowA, rowB)
        }
    }

    /// Micro-tooth wheel rim: a chamfered band plus `teeth` ridged tooth crowns whose two flanks face
    /// opposite tangents, so alternating flanks catch the key light like cut watch teeth.
    mutating func gear(_ c: SIMD2<Float>, root: Float, tip: Float, teeth: Int, z: Float = 0, rise: Float = 1.4,
                       phase: Float = 0, band: Float? = nil, metal: ColorRGBA, land: ColorRGBA? = nil) {
        guard teeth >= 6, tip > root + 0.4 else { return }
        ring(c, inner: band ?? root * 0.84, outer: root + 0.3, z: z, rise: rise,
             segments: max(24, teeth * 2), metal: metal, land: land)
        let pitch = 2 * Float.pi / Float(teeth)
        let topZ = z + rise
        let lean: Float = 0.75
        for k in 0..<teeth {
            let a = phase + Float(k) * pitch
            let dir = SIMD2<Float>(cos(a), sin(a))
            let tan = SIMD2<Float>(-dir.y, dir.x)
            func at(_ angle: Float, _ r: Float) -> SIMD3<Float> {
                SIMD3(c + SIMD2(cos(angle), sin(angle)) * r, topZ)
            }
            let rl = at(a - pitch * 0.30, root)
            let tl = at(a - pitch * 0.16, tip)
            let tr = at(a + pitch * 0.16, tip)
            let rr = at(a + pitch * 0.30, root)
            let rm = at(a, root)
            let tm = SIMD3<Float>(c + dir * tip, topZ + rise * 0.3)
            facet([rl, tl, tm, rm], normal: SIMD3(-tan.x * lean, -tan.y * lean, 1), tone(land ?? metal, 0.94))
            facet([rm, tm, tr, rr], normal: SIMD3(tan.x * lean, tan.y * lean, 1), tone(land ?? metal, 1.06))
        }
    }

    /// Faceted cabochon in a gilded chaton: crown facets tilt outward, the table faces the viewer.
    mutating func jewel(_ c: SIMD2<Float>, radius r: Float, z: Float = 0, stone: ColorRGBA,
                        setting: ColorRGBA? = HistoryDepthPalette.gilt, glow: Float = 0.5, facets: Int = 8) {
        guard r > 0.4 else { return }
        if let setting {
            ring(c, inner: r * 0.9, outer: r * 1.45, z: z, rise: 0.3 + r * 0.3,
                 segments: max(12, facets * 2), metal: setting)
        }
        let n = max(6, facets)
        let crownR = r * 0.56
        let apexZ = z + r * 0.78
        let crownZ = z + r * 0.62
        let girdleZ = z + r * 0.16
        for k in 0..<n {
            let a0 = Float(k) * 2 * .pi / Float(n)
            let a1 = Float(k + 1) * 2 * .pi / Float(n)
            let am = (a0 + a1) * 0.5
            let d0 = SIMD2<Float>(cos(a0), sin(a0))
            let d1 = SIMD2<Float>(cos(a1), sin(a1))
            let dm = SIMD2<Float>(cos(am), sin(am))
            let lit: Float = k.isMultiple(of: 2) ? 1.0 : 0.8
            facet([SIMD3(c + d0 * r, girdleZ), SIMD3(c + d1 * r, girdleZ),
                   SIMD3(c + d1 * crownR, crownZ), SIMD3(c + d0 * crownR, crownZ)],
                  normal: SIMD3(dm.x * 0.9, dm.y * 0.9, 1), tone(stone, lit), glow: glow)
            facet([SIMD3(c + d0 * crownR, crownZ), SIMD3(c + d1 * crownR, crownZ), SIMD3(c, apexZ)],
                  normal: SIMD3(dm.x * 0.22, dm.y * 0.22, 1), tone(stone, 1.16), glow: glow)
        }
    }

    /// Eight-facet octahedral plumb-bob. Back facets paint first (the panel viewport has no depth buffer).
    mutating func octahedron(_ c: SIMD3<Float>, rx: Float, ry: Float, rz: Float, metal: ColorRGBA, glow: Float = 0) {
        let top = c + SIMD3<Float>(0, -ry, 0)
        let bottom = c + SIMD3<Float>(0, ry, 0)
        let girdle = [c + SIMD3<Float>(rx, 0, 0), c + SIMD3<Float>(0, 0, rz),
                      c + SIMD3<Float>(-rx, 0, 0), c + SIMD3<Float>(0, 0, -rz)]
        var faces: [([SIMD3<Float>], SIMD3<Float>)] = []
        for k in 0..<4 {
            let a = girdle[k], b = girdle[(k + 1) % 4]
            for apex in [top, bottom] {
                var n = simd_cross(b - a, apex - a)
                if simd_dot(n, (a + b + apex) / 3 - c) < 0 { n = -n }
                faces.append(([a, b, apex], simd_normalize(n)))
            }
        }
        faces.sort { $0.1.z < $1.1.z }
        for (pts, n) in faces {
            facet(pts, normal: n, tone(metal, n.z > 0 ? 1.0 : 0.55), glow: glow)
        }
    }

    // MARK: Burin lines (`Mesh3D.lines`, Pass 2)

    mutating func line(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: ColorRGBA, alpha: Float, width: Float) {
        guard alpha > 0.004 else { return }
        let col = ColorRGBA(r: c.r * gain, g: c.g * gain, b: c.b * gain, a: min(1, alpha))
        mesh.lines.append(Line3DVertex(position: a, color: col, width: width))
        mesh.lines.append(Line3DVertex(position: b, color: col, width: width))
    }

    mutating func polyline(_ pts: [SIMD3<Float>], _ c: ColorRGBA, alpha: Float, width: Float, closed: Bool = false) {
        guard pts.count >= 2 else { return }
        for i in 1..<pts.count { line(pts[i - 1], pts[i], c, alpha: alpha, width: width) }
        if closed, let first = pts.first, let last = pts.last { line(last, first, c, alpha: alpha, width: width) }
    }

    mutating func circle(_ c: SIMD2<Float>, radius r: Float, z: Float = 0, segments: Int = 48,
                         _ color: ColorRGBA, alpha: Float, width: Float) {
        guard r > 0.5, segments >= 3 else { return }
        let pts = (0..<segments).map { i -> SIMD3<Float> in
            let a = Float(i) * 2 * .pi / Float(segments)
            return SIMD3(c.x + cos(a) * r, c.y + sin(a) * r, z)
        }
        polyline(pts, color, alpha: alpha, width: width, closed: true)
    }

    // MARK: Silhouette guard

    /// Drops every triangle and segment with a vertex for which `keep` fails. Used to keep opaque metal
    /// strictly inside the transparent outer silhouette (`(2, 2)` stays `alpha == 0`).
    mutating func clip(_ keep: (SIMD3<Float>) -> Bool) {
        let verts = mesh.vertices
        var indices: [UInt32] = []
        indices.reserveCapacity(mesh.indices.count)
        var i = 0
        while i + 2 < mesh.indices.count {
            let a = mesh.indices[i], b = mesh.indices[i + 1], c = mesh.indices[i + 2]
            if keep(verts[Int(a)].position) && keep(verts[Int(b)].position) && keep(verts[Int(c)].position) {
                indices += [a, b, c]
            }
            i += 3
        }
        mesh.indices = indices
        var lines: [Line3DVertex] = []
        lines.reserveCapacity(mesh.lines.count)
        var j = 0
        while j + 1 < mesh.lines.count {
            if keep(mesh.lines[j].position) && keep(mesh.lines[j + 1].position) {
                lines.append(mesh.lines[j])
                lines.append(mesh.lines[j + 1])
            }
            j += 2
        }
        mesh.lines = lines
    }
}

/// Seven-plane pure-Swiftal recessed horological movement and museum-grade craft gallery for Deus Ex Machina.
///
/// Every recessed plane pairs a Blinn-Phong lit `Scene3D` watchmaker sub-movement (chamfered normals,
/// emissive jewels and glass, `Mesh3D.lines` burin hatching) with a crisp `Canvas` of fine strokes and
/// GPU-only `spinningPoint`/`flowPoint` accents.
///
/// Technical invariants:
/// - Zero `Canvas.rotating(...)` calls (preserves `HistoryViewTests.fansAdvanceCounterclockwiseOnPanelAndHUD`).
/// - Zero `TextRun`s (zero truncation/localization risk at 320pt/380pt EN/KO).
/// - All seven `Surface3D` layers set `interactive: false` and mount directly under `panel.spatial`.
/// - Zero full-bleed backdrop fills or outer bezels: opaque metal is clipped (`HistoryDepthForge.clip`) to the
///   inner margins, so outer edges and `(2, 2)` stay `alpha == 0` at rest and through full rose/flywheel turns.
/// - Only the hub-centered `roseWheel` and `flywheel` rotate (via `HistoryDrive`); `abyss`/`vault` stay anchored.
/// - Zero external textures (`0 B` hidden-host retention); meshes are rebuilt from live state only.
struct HistoryDepthAbyss: SwiftalView {
    let state: HistoryDepthState

    init(state: HistoryDepthState) {
        self.state = state
    }

    init(panel: SwiftalPanelState, plot: HistoryPlot?) {
        self.state = HistoryDepthState(panel: panel, plot: plot)
    }

    /// Mesh IDs (never matched by `HistoryDrive`'s wheel/rack prefixes, so they ride their parent plane only).
    enum MeshID {
        static let abyss = HistoryDepthLayerID.abyss + ".bays"
        static let rose = HistoryDepthLayerID.roseWheel + ".lancets"
        static let vault = HistoryDepthLayerID.vault + ".tourbillon"
        static let flywheel = HistoryDepthLayerID.flywheel + ".ring"
        static let gallery = HistoryDepthLayerID.gallery + ".planisphere"
        static let alcoves = HistoryDepthLayerID.alcoves + ".medallions"
        static let all = [abyss, rose, vault, flywheel, gallery, alcoves]
    }

    private func recessedTransform(z: Float, brightness: Float, pivot: SIMD2<Float>? = nil) -> Transform3D {
        let center = SIMD2(state.size.width * 0.5, state.size.height * 0.5)
        let targetPivot = pivot ?? center
        let anchor = SIMD2(
            targetPivot.x / max(1, state.size.width),
            targetPivot.y / max(1, state.size.height)
        )
        var t = PanelSpatial.plane(
            z: z,
            pivot: targetPivot,
            center: center,
            distance: PanelSpatial.distance(panelHeight: state.size.height),
            anchor: anchor,
            brightness: brightness
        )
        t.interactive = false
        return t
    }

    var body: some SwiftalView {
        let size = state.size
        let state = state
        let fullRect = Rect2D(width: size.width, height: size.height)
        let rosePivot = Self.roseCenter(state, in: fullRect)
        let flyPivot = Self.flywheelCenter(state, in: fullRect)
        return ZStack(alignment: .topLeading) {
            Surface3D(id: HistoryDepthLayerID.abyss, transform: recessedTransform(z: HistoryDepthLayerID.abyssZ, brightness: 0.74)) {
                ZStack(alignment: .topLeading) {
                    Scene3D(id: MeshID.abyss) { f in Self.abyssMesh(state, in: f) }
                        .frame(width: size.width, height: size.height)
                    Canvas(size: size) { f, out in
                        Self.drawAbyss(state, in: f, &out)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.roseWheel, transform: recessedTransform(z: HistoryDepthLayerID.roseWheelZ, brightness: 0.80, pivot: SIMD2(rosePivot.x, rosePivot.y))) {
                Scene3D(id: MeshID.rose) { f in Self.roseMesh(state, in: f) }
                    .frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.vault, transform: recessedTransform(z: HistoryDepthLayerID.vaultZ, brightness: 0.72)) {
                ZStack(alignment: .topLeading) {
                    Scene3D(id: MeshID.vault) { f in Self.vaultMesh(state, in: f) }
                        .frame(width: size.width, height: size.height)
                    Canvas(size: size) { f, out in
                        Self.drawVault(state, in: f, &out)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.flywheel, transform: recessedTransform(z: HistoryDepthLayerID.flywheelZ, brightness: 0.78, pivot: SIMD2(flyPivot.x, flyPivot.y))) {
                Scene3D(id: MeshID.flywheel) { f in Self.flywheelMesh(state, in: f) }
                    .frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.gallery, transform: recessedTransform(z: HistoryDepthLayerID.galleryZ, brightness: 0.80)) {
                ZStack(alignment: .topLeading) {
                    Scene3D(id: MeshID.gallery) { f in Self.galleryMesh(state, in: f) }
                        .frame(width: size.width, height: size.height)
                    Canvas(size: size) { f, out in
                        Self.drawGallery(state, in: f, &out)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.alcoves, transform: recessedTransform(z: HistoryDepthLayerID.alcovesZ, brightness: 0.92)) {
                ZStack(alignment: .topLeading) {
                    Scene3D(id: MeshID.alcoves) { f in Self.alcoveMesh(state, in: f) }
                        .frame(width: size.width, height: size.height)
                    Canvas(size: size) { f, out in
                        Self.drawAlcoves(state, in: f, &out)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.shutter, transform: recessedTransform(z: HistoryDepthLayerID.shutterZ, brightness: 0.94)) {
                Canvas(size: size) { f, out in
                    Self.drawShutter(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height).inert(true)
    }

    // MARK: - Helpers

    private static func deepAlpha(_ state: HistoryDepthState, _ base: Float) -> Float {
        base * (state.highContrast ? 0.42 : 1.0)
    }

    private static func alcoveAlpha(_ state: HistoryDepthState, _ base: Float) -> Float {
        base * (state.highContrast ? 0.72 : 1.0)
    }

    /// Mesh luminance gain for the deep strata (`~0.42×` under Increase Contrast).
    static func deepGain(_ state: HistoryDepthState) -> Float {
        state.highContrast ? 0.42 : 1.0
    }

    private static func roseCenter(_ state: HistoryDepthState, in f: Rect2D) -> Point2D {
        let cx = boardCenterX(state, in: f)
        let cy = f.y + (state.isSettings || state.isMemory ? f.height * 0.44 : min(f.height * 0.36, 252))
        return Point2D(x: cx, y: cy)
    }

    private static func flywheelCenter(_ state: HistoryDepthState, in f: Rect2D) -> Point2D {
        Point2D(x: boardCenterX(state, in: f), y: f.y + min(f.height * 0.34, 232))
    }

    /// Largest radius about `c` that stays `margin` inside every panel edge (full 360° rotation safe).
    private static func safeRadius(_ c: Point2D, in f: Rect2D, margin: Float) -> Float {
        min(min(c.x - f.x - margin, f.maxX - c.x - margin), min(c.y - f.y - margin, f.maxY - c.y - margin))
    }

    /// Rest-pose (zero-parallax) screen projection of a vertex authored on a compensated plane at `planeZ`.
    static func restProjection(_ p: SIMD3<Float>, planeZ: Float, in f: Rect2D) -> SIMD2<Float> {
        let d = PanelSpatial.distance(panelHeight: f.height)
        let c = SIMD2(f.midX, f.midY)
        let k = (d - planeZ) / max(1, d - planeZ - p.z)
        return c + (SIMD2(p.x, p.y) - c) * k
    }

    /// Local vertex on the plane at `planeZ` that projects exactly onto flat point `q` of the plane at `targetZ`.
    static func strataPoint(_ q: SIMD2<Float>, planeZ: Float, targetZ: Float, in f: Rect2D) -> SIMD3<Float> {
        let d = PanelSpatial.distance(panelHeight: f.height)
        let c = SIMD2(f.midX, f.midY)
        let xy = c + (q - c) * ((d - targetZ) / max(1, d - planeZ))
        return SIMD3(xy, targetZ - planeZ)
    }

    /// Clip a chassis-anchored mesh to `margin` inside the panel in its rest projection.
    private static func anchoredClip(_ forge: inout HistoryDepthForge, planeZ: Float, in f: Rect2D, margin: Float) {
        let safe = f.expanded(-margin)
        forge.clip { p in
            let s = restProjection(p, planeZ: planeZ, in: f)
            return s.x >= safe.x && s.x <= safe.maxX && s.y >= safe.y && s.y <= safe.maxY
        }
    }

    /// Clip a hub-centered rotating mesh to a disc, so every rotation angle stays inside the margins.
    private static func radialClip(_ forge: inout HistoryDepthForge, pivot: Point2D, radius: Float) {
        let c = SIMD2(pivot.x, pivot.y)
        forge.clip { p in simd_length(SIMD2(p.x, p.y) - c) <= radius }
    }

    /// Smooth outer radial falloff keeping outer viewport edges and pixel `(2, 2)` strictly `alpha == 0`.
    private static func edgeFade(at p: Point2D, in f: Rect2D, margin: Float) -> Float {
        let left = p.x - f.x
        let right = f.maxX - p.x
        let top = p.y - f.y
        let bottom = f.maxY - p.y
        let nearest = min(min(left, right), min(top, bottom))
        return SwiftalSharedComponents.smoothstep(margin, margin + 22, nearest)
    }

    private static func boardCenterX(_ state: HistoryDepthState, in f: Rect2D) -> Float {
        if state.stripClearanceX > 0 {
            return f.x + state.stripClearanceX + max(60, f.width - state.stripClearanceX - 16) * 0.5
        }
        return f.midX
    }

    private static func spineX(_ state: HistoryDepthState, in f: Rect2D) -> Float {
        if state.stripClearanceX > 0 {
            return f.x + state.stripClearanceX - HistorySheet.gutter * 0.5
        }
        return f.midX
    }

    private static func blend(_ a: ColorRGBA, _ b: ColorRGBA, _ t: Float) -> ColorRGBA {
        let u = SwiftalSharedComponents.clamp01(t)
        return ColorRGBA(
            r: a.r + (b.r - a.r) * u,
            g: a.g + (b.g - a.g) * u,
            b: a.b + (b.b - a.b) * u,
            a: a.a + (b.a - a.a) * u
        )
    }

    private static func energy(_ state: HistoryDepthState) -> Float {
        SwiftalSharedComponents.clamp01(0.45 * Float(state.thermalHeat) + 0.55 * Float(state.powerLoad))
    }

    private static func metricTint(_ metric: MetricID) -> ColorRGBA {
        switch metric {
        case .cpu: HistoryFoundry.amberWarm
        case .gpu: HistoryFoundry.steamBright
        case .memory: HistoryFoundry.verdigrisBright
        case .disk: HistoryFoundry.brassBright
        case .network: HistoryFoundry.steamBlue
        case .battery: HistoryFoundry.rustBright
        }
    }

    private static func strokeEllipse(
        _ out: inout PrimitiveEmitter,
        center c: Point2D,
        rx: Float,
        ry: Float,
        tilt: Float,
        segments: Int,
        color: ColorRGBA,
        width: Float,
        fadeIn f: Rect2D,
        margin: Float
    ) {
        guard segments >= 4, rx > 1, ry > 1, color.a > 0.004 else { return }
        let ct = cos(tilt), st = sin(tilt)
        func pt(_ t: Float) -> Point2D {
            let lx = cos(t) * rx, ly = sin(t) * ry
            return Point2D(x: c.x + lx * ct - ly * st, y: c.y + lx * st + ly * ct)
        }
        var prev = pt(0)
        for i in 1...segments {
            let next = pt(Float(i) * (2 * .pi / Float(segments)))
            let mid = Point2D(x: (prev.x + next.x) * 0.5, y: (prev.y + next.y) * 0.5)
            let fade = edgeFade(at: mid, in: f, margin: margin)
            if fade > 0.01 {
                out.line(from: prev, to: next, color: color.opacity(color.a * fade), width: width, glow: 0)
            }
            prev = next
        }
    }

    private static func diamond(
        _ out: inout PrimitiveEmitter,
        center c: Point2D,
        rx: Float,
        ry: Float,
        color: ColorRGBA,
        width: Float
    ) {
        guard color.a > 0.004 else { return }
        let top = Point2D(x: c.x, y: c.y - ry)
        let right = Point2D(x: c.x + rx, y: c.y)
        let bot = Point2D(x: c.x, y: c.y + ry)
        let left = Point2D(x: c.x - rx, y: c.y)
        out.line(from: top, to: right, color: color, width: width, glow: 0)
        out.line(from: right, to: bot, color: color, width: width, glow: 0)
        out.line(from: bot, to: left, color: color, width: width, glow: 0)
        out.line(from: left, to: top, color: color, width: width, glow: 0)
    }

    private static func quadBezier(_ a: SIMD2<Float>, _ ctrl: SIMD2<Float>, _ b: SIMD2<Float>, segments: Int) -> [SIMD2<Float>] {
        (0...segments).map { i in
            let t = Float(i) / Float(segments), u = 1 - t
            return a * (u * u) + ctrl * (2 * u * t) + b * (t * t)
        }
    }
}

// MARK: - Layer 1 · Z = -92 · Receding Gothic-Horological Vault Bays & Swiss Cutaway Bridges

extension HistoryDepthAbyss {
    /// Chassis-anchored arcade: chamfered cast piers, tiers of pointed gothic arch ribs with cusped
    /// oculi, curved Swiss cutaway brass bridges on jeweled ruby bearings, and true 3D flying buttress
    /// beams receding from `z = -92` to the case spine at `z = -8`. Only ribs: open air between them.
    static func abyssMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        typealias P = HistoryDepthPalette
        var forge = HistoryDepthForge(gain: deepGain(state))
        let planeZ = HistoryDepthLayerID.abyssZ
        let margin: Float = 22
        let left = f.x + (state.stripClearanceX > 0 ? state.stripClearanceX + 6 : margin + 6)
        let right = f.maxX - margin - 6
        let top = f.y + 46
        let bottom = f.maxY - 44
        guard right - left > 90, bottom - top > 160 else { return forge.mesh }

        let bays = (right - left) > 210 ? 3 : 2
        let span = (right - left) / Float(bays)
        let piers = (0...bays).map { left + span * Float($0) }

        // 1. Chamfered cast piers with bronze lands.
        for x in piers {
            forge.beam([SIMD2(x, top), SIMD2(x, bottom)], width: 4.6, rise: 1.8, metal: P.iron, land: P.bronze)
        }

        // 2. Pointed (drop) gothic arch tiers springing from the piers.
        var tiers: [Float] = []
        var spring = top + span * 0.78 + 10
        while spring < bottom - 24 {
            tiers.append(spring)
            spring += 176
        }
        let radiusRatio: Float = 0.8
        for (ti, sy) in tiers.enumerated() {
            for b in 0..<bays {
                let xL = piers[b], xR = piers[b + 1]
                let w = xR - xL
                let r = w * radiusRatio
                let mid = (xL + xR) * 0.5
                let rise = (r * r - (r - w * 0.5) * (r - w * 0.5)).squareRoot()
                let theta = acos((w * 0.5 - r) / r)
                var leftArc: [SIMD2<Float>] = []
                var rightArc: [SIMD2<Float>] = []
                for i in 0...12 {
                    let a = Float.pi + (theta - Float.pi) * Float(i) / 12
                    leftArc.append(SIMD2(xL + r + cos(a) * r, sy - sin(a) * r))
                    rightArc.append(SIMD2(xR - r - cos(a) * r, sy - sin(a) * r))
                }
                forge.beam(leftArc, width: 2.8, rise: 1.4, metal: P.bronze, land: P.brass)
                forge.beam(rightArc, width: 2.8, rise: 1.4, metal: P.bronze, land: P.brass)
                // Inner cusped tracery rib (thinner) for the double-order gothic profile.
                let inner = leftArc.enumerated().map { i, p in
                    p + SIMD2<Float>(3.2, 3.0 * (1 - Float(i) / 12))
                }
                forge.beam(inner, width: 1.2, rise: 0.8, metal: P.bronze)
                let innerR = rightArc.enumerated().map { i, p in
                    p + SIMD2<Float>(-3.2, 3.0 * (1 - Float(i) / 12))
                }
                forge.beam(innerR, width: 1.2, rise: 0.8, metal: P.bronze)

                // Cusped oculus in the tympanum with a sapphire boss.
                let oc = SIMD2<Float>(mid, sy - rise * 0.44)
                let or = max(4, w * 0.12)
                forge.ring(oc, inner: or * 0.72, outer: or, rise: 1.0, segments: 28, metal: P.bronze, land: P.brass)
                for k in 0..<3 {
                    let a = -Float.pi / 2 + Float(k) * 2 * .pi / 3
                    let fc = oc + SIMD2(cos(a), sin(a)) * or * 0.44
                    forge.ring(fc, inner: or * 0.20, outer: or * 0.30, z: 0.2, rise: 0.6, segments: 14, metal: P.brass)
                }
                forge.jewel(oc, radius: max(1.3, or * 0.18), stone: ti.isMultiple(of: 2) ? P.sapphire : P.emerald,
                            glow: 0.5, facets: 8)
                // Keystone ruby at the apex.
                forge.jewel(SIMD2(mid, sy - rise), radius: 2.0, z: 1.2, stone: P.ruby, glow: 0.55)

                // Curved Swiss cutaway bridge between tiers, alternately bowed, on a jeweled bearing.
                let by = sy + 88
                if by < bottom - 16 {
                    let bow: Float = (b + ti).isMultiple(of: 2) ? 16 : -14
                    let a = SIMD2<Float>(xL + 2.6, by), e = SIMD2<Float>(xR - 2.6, by)
                    let path = quadBezier(a, SIMD2(mid, by + bow), e, segments: 14)
                    forge.beam(path, width: 4.8, rise: 1.6, metal: P.brass, land: P.gilt)
                    let bearing = path[7]
                    forge.ring(bearing, inner: 3.4, outer: 5.6, z: 0.4, rise: 1.4, segments: 28, metal: P.brass, land: P.gilt)
                    forge.jewel(bearing, radius: 2.3, z: 1.0, stone: P.ruby, setting: nil, glow: 0.6)
                    for end in [path[1], path[13]] {
                        forge.jewel(end, radius: 1.3, z: 1.2, stone: P.steel, setting: P.brass, glow: 0.1, facets: 6)
                    }
                    // Engine-turned perlage burin arcs along the bridge land.
                    for k in stride(from: 2, to: 13, by: 2) {
                        let p = path[k]
                        forge.line(SIMD3(p.x - 1.2, p.y - 1.4, 1.8), SIMD3(p.x + 1.2, p.y + 1.4, 1.8),
                                   P.ivory, alpha: 0.28, width: 0.45)
                    }
                }
            }
            // Ruby springer bearings on every pier.
            for x in piers {
                forge.jewel(SIMD2(x, sy), radius: 2.5, z: 1.6, stone: P.ruby, glow: 0.55)
            }
        }

        // 3. Longitudinal perspective beams: true 3D flying buttresses from the deep outer piers forward to
        // the case spine / tie-bars at `z = -8`. Their parallax is real, not drawn.
        let frontLeft = state.stripClearanceX > 0 ? spineX(state, in: f) : f.x + 12
        let frontRight = f.maxX - 14
        for sy in tiers {
            let pairs: [(SIMD2<Float>, SIMD2<Float>)] = [
                (SIMD2(piers[0], sy), SIMD2(frontLeft, sy - 30)),
                (SIMD2(piers[bays], sy), SIMD2(frontRight, sy - 30))
            ]
            for (deep, front) in pairs {
                let a = SIMD3<Float>(deep, 1.8)
                let b = strataPoint(front, planeZ: planeZ, targetZ: -8, in: f)
                forge.line(a, b, P.iron, alpha: 0.75, width: 2.0)
                forge.line(a, b, P.burin, alpha: 0.55, width: 0.6)
                // A mid-strata collar where the beam pierces the vault plane (`z = -56`).
                let t: Float = (HistoryDepthLayerID.vaultZ - planeZ) / max(1, b.z)
                let m = a + (b - a) * t
                forge.line(m - SIMD3(2.4, 0, 0), m + SIMD3(2.4, 0, 0), P.gilt, alpha: 0.7, width: 1.1)
            }
        }
        // Receding keel beam down the central pier line toward the vault ring-gear housing.
        if bays >= 2 {
            let cx = piers[bays / 2]
            for y in [top + 10, bottom - 10] {
                let b = strataPoint(SIMD2(cx, y), planeZ: planeZ, targetZ: HistoryDepthLayerID.vaultZ, in: f)
                forge.line(SIMD3(cx, y, 1.8), b, P.burin, alpha: 0.4, width: 0.5)
            }
        }

        anchoredClip(&forge, planeZ: planeZ, in: f, margin: 20)
        return forge.mesh
    }

    /// Fine Canvas armillary on the deep plane: anchored polar gudgeon, horizon vernier, tilted
    /// meridian/ecliptic ellipses, and orbital `spinningPoint` nodes (static pearls when still).
    static func drawAbyss(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 24
        let center = roseCenter(state, in: f)
        let cx = center.x
        let cy = center.y

        let availW = state.stripClearanceX > 0 ? (f.width - state.stripClearanceX - margin * 1.4) : (f.width - margin * 2.2)
        let availH = f.height - margin * 2.4
        let outerR = max(36, min(availW * 0.48, availH * 0.27, 122))
        let energy = energy(state)

        let topAnchor = Point2D(x: cx, y: max(f.y + margin + 6, cy - outerR * 1.24))
        let botAnchor = Point2D(x: cx, y: min(f.maxY - margin - 6, cy + outerR * 1.24))
        let gudgeonFade = min(edgeFade(at: topAnchor, in: f, margin: margin), edgeFade(at: botAnchor, in: f, margin: margin))
        out.line(from: topAnchor, to: botAnchor,
                 color: HistoryFoundry.brass.opacity(deepAlpha(state, 0.42) * max(0.35, gudgeonFade)),
                 width: 2.0, glow: 0)

        for i in 0..<36 {
            let a = Float(i) * (2 * .pi / 36) - .pi / 2
            let dir = SIMD2(cos(a), sin(a))
            let major = i.isMultiple(of: 3)
            let tickIn = Point2D(x: cx + dir.x * (outerR * 0.96), y: cy + dir.y * (outerR * 0.96))
            let reach: Float = i.isMultiple(of: 9) ? 1.08 : (major ? 1.03 : 1.0)
            let tickOut = Point2D(x: cx + dir.x * (outerR * reach), y: cy + dir.y * (outerR * reach))
            let tickFade = edgeFade(at: tickOut, in: f, margin: margin)
            if tickFade > 0.02 {
                out.line(from: tickIn, to: tickOut,
                         color: HistoryFoundry.brassBright.opacity(deepAlpha(state, major ? 0.52 : 0.28) * tickFade),
                         width: major ? 1.3 : 0.6, glow: 0)
            }
        }

        strokeEllipse(&out, center: center, rx: outerR, ry: outerR * 0.38, tilt: 0.41, segments: 36,
                      color: HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.50)), width: 1.6,
                      fadeIn: f, margin: margin)
        strokeEllipse(&out, center: center, rx: outerR * 0.92, ry: outerR * 0.34, tilt: -0.92, segments: 32,
                      color: HistoryFoundry.verdigrisBright.opacity(deepAlpha(state, 0.40)), width: 1.2,
                      fadeIn: f, margin: margin)
        strokeEllipse(&out, center: center, rx: outerR * 0.74, ry: outerR * 0.26, tilt: 0.96, segments: 28,
                      color: blend(HistoryFoundry.copper, HistoryFoundry.amberWarm, energy * 0.55).opacity(deepAlpha(state, 0.42)), width: 1.1,
                      fadeIn: f, margin: margin)

        let speed = Double(state.motionPace)
        let loadFactor = 0.45 + 0.55 * max(state.cpuLoad, state.gpuLoad)
        let innerNodes: [(SIMD3<Float>, ColorRGBA, Float)] = [
            (SIMD3(outerR * 0.88, 0, 0), HistoryFoundry.amber, 3.1),
            (SIMD3(-outerR * 0.74, 0, outerR * 0.14), HistoryFoundry.verdigrisBright, 2.7),
            (SIMD3(0, 0, outerR * 0.62), HistoryFoundry.steamBright, 2.6),
            (SIMD3(outerR * 0.52, outerR * 0.12, -outerR * 0.32), HistoryFoundry.rustBright, 2.4)
        ]
        if speed > 0 {
            let eclipticAxis = simd_normalize(SIMD3<Float>(0.34, 0.91, 0.24))
            let horizonAxis = simd_normalize(SIMD3<Float>(-0.56, 0.74, 0.37))
            for (idx, node) in innerNodes.enumerated() {
                let rate = speed * loadFactor * (idx.isMultiple(of: 2) ? 0.11 : -0.078) * (1 + Double(idx) * 0.14)
                out.spinningPoint(
                    node.0,
                    about: center,
                    axis: idx < 2 ? eclipticAxis : horizonAxis,
                    rate: rate,
                    focalDistance: 420,
                    color: node.1.opacity(deepAlpha(state, 0.84)),
                    diameter: node.2
                )
            }
            let agents = min(4, state.activeAgents)
            for i in 0..<agents {
                let theta = Float(i) * (2 * .pi / Float(max(1, agents)))
                let radius = outerR * 0.80 * 0.46
                out.spinningPoint(
                    SIMD3(cos(theta) * radius, 0, sin(theta) * radius),
                    about: center,
                    axis: simd_normalize(SIMD3<Float>(0.18, 0.96, -0.22)),
                    rate: speed * 0.19,
                    focalDistance: 360,
                    color: HistoryFoundry.steamBright.opacity(deepAlpha(state, 0.78)),
                    diameter: 2.3
                )
            }
        } else {
            for (idx, node) in innerNodes.enumerated() {
                let p = Point2D(x: cx + node.0.x * 0.85, y: cy + sin(Float(idx) * 1.4 - 0.5) * outerR * 0.28)
                if edgeFade(at: p, in: f, margin: margin) > 0.1 {
                    let r = node.2 * 0.65
                    out.circle(Rect2D(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2),
                               fill: node.1.opacity(deepAlpha(state, 0.64)))
                }
            }
        }
    }
}

// MARK: - Layer 1B · Z = -84 · Tier 1 Art: 36-Lancet Backlit Gothic Stained-Glass Rose Window

extension HistoryDepthAbyss {
    /// Hub-centered (rotated by `HistoryDrive`) 3D rose window: 12 inner + 24 outer pointed lancets of
    /// faceted emissive glass in emerald verdigris, Chartres sapphire, gaslamp amber and ruby crimson,
    /// sculpted chamfered stone/brass mullions and tracery rings, cusped gilt bosses, lead came, and a
    /// gilded oculus. Strictly inscribed inside the `22pt` margins for every rotation angle.
    static func roseMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        typealias P = HistoryDepthPalette
        let margin: Float = 22
        let center = roseCenter(state, in: f)
        let c = SIMD2(center.x, center.y)
        let maxSafeR = safeRadius(center, in: f, margin: margin)
        let availW = state.stripClearanceX > 0 ? (f.width - state.stripClearanceX - margin * 1.4) : (f.width - margin * 2.2)
        let availH = f.height - margin * 2.4
        let outerR = max(32, min(availW * 0.46, availH * 0.25, 114))
        let roseR = min(outerR * 0.86, maxSafeR - 1)
        var forge = HistoryDepthForge(gain: deepGain(state))
        guard roseR >= 24 else { return forge.mesh }

        let heat = Float(state.thermalHeat)
        let energy = energy(state)
        let pressureGlass: ColorRGBA = switch state.memoryPressure {
        case .critical: P.ruby
        case .warning: P.amber
        case .normal, nil: P.emerald
        }
        let palette: [ColorRGBA] = [
            blend(P.emerald, pressureGlass, state.memoryPressure == nil ? 0 : 0.55),
            P.sapphire,
            blend(P.amber, P.ruby, heat * 0.35),
            P.ruby
        ]
        let glow: Float = 0.30 + 0.24 * energy

        // 1. Faceted glass lancets (painted first; tracery sits over the leading).
        let innerCount = 12, outerCount = 24
        for k in 0..<innerCount {
            let a = Float(k) * 2 * .pi / Float(innerCount) - .pi / 2 + .pi / Float(innerCount)
            lancet(&forge, c, angle: a, r0: roseR * 0.225, r1: roseR * 0.545,
                   halfAngle: .pi / Float(innerCount) * 0.70, glass: palette[k % 4], glow: glow)
        }
        for k in 0..<outerCount {
            let a = Float(k) * 2 * .pi / Float(outerCount) - .pi / 2 + .pi / Float(outerCount)
            lancet(&forge, c, angle: a, r0: roseR * 0.635, r1: roseR * 0.895,
                   halfAngle: .pi / Float(outerCount) * 0.74, glass: palette[(k + 1) % 4], glow: glow)
        }

        // 2. Sculpted stone/brass tracery rings and radial mullions.
        forge.ring(c, inner: roseR * 0.155, outer: roseR * 0.225, rise: 1.6, segments: 48, metal: P.stone, land: P.brass)
        forge.ring(c, inner: roseR * 0.545, outer: roseR * 0.635, rise: 1.8, segments: 72, metal: P.stone, land: P.brass)
        forge.ring(c, inner: roseR * 0.895, outer: roseR, rise: 2.0, segments: 96, metal: P.stone, land: P.gilt)
        let mullionW = max(1.3, roseR * 0.026)
        for k in 0..<innerCount {
            let a = Float(k) * 2 * .pi / Float(innerCount) - .pi / 2
            let d = SIMD2(cos(a), sin(a))
            forge.beam([c + d * roseR * 0.215, c + d * roseR * 0.55], width: mullionW, z: 0.2, rise: 1.4,
                       metal: P.stone, land: P.brass)
        }
        for k in 0..<outerCount {
            let a = Float(k) * 2 * .pi / Float(outerCount) - .pi / 2
            let d = SIMD2(cos(a), sin(a))
            forge.beam([c + d * roseR * 0.63, c + d * roseR * 0.90], width: mullionW * 0.85, z: 0.2, rise: 1.2,
                       metal: P.stone, land: P.brass)
            // Cusped gilt boss where each outer mullion meets the rim.
            forge.jewel(c + d * roseR * 0.90, radius: max(1.0, roseR * 0.022), z: 1.6, stone: P.gilt,
                        setting: nil, glow: 0.12, facets: 6)
        }
        for k in 0..<innerCount {
            let a = Float(k) * 2 * .pi / Float(innerCount) - .pi / 2
            let d = SIMD2(cos(a), sin(a))
            forge.jewel(c + d * roseR * 0.59, radius: max(1.1, roseR * 0.03), z: 1.8, stone: palette[(k + 2) % 4],
                        setting: P.gilt, glow: 0.45, facets: 6)
        }

        // 3. Gilded central oculus with a ruby arbor jewel.
        forge.jewel(c, radius: roseR * 0.13, z: 1.0, stone: P.gilt, setting: P.brass, glow: 0.16, facets: 12)
        forge.jewel(c, radius: max(1.4, roseR * 0.045), z: 1.0 + roseR * 0.1, stone: P.ruby, setting: nil, glow: 0.6)

        radialClip(&forge, pivot: center, radius: maxSafeR - 0.5)
        return forge.mesh
    }

    /// One pointed lancet: two faceted glass halves (mirrored normals) plus lead came outline and saddle bar.
    private static func lancet(_ forge: inout HistoryDepthForge, _ c: SIMD2<Float>, angle a: Float,
                               r0: Float, r1: Float, halfAngle: Float, glass: ColorRGBA, glow: Float) {
        typealias P = HistoryDepthPalette
        let dir = SIMD2<Float>(cos(a), sin(a))
        let tan = SIMD2<Float>(-dir.y, dir.x)
        func at(_ r: Float, _ off: Float, _ z: Float = 0) -> SIMD3<Float> {
            SIMD3(c + SIMD2(cos(a + off), sin(a + off)) * r, z)
        }
        let shoulder = r0 + (r1 - r0) * 0.62
        let crown = r0 + (r1 - r0) * 0.86
        let axisBase = at(r0, 0, 0.3)
        let tip = at(r1, 0, 0.5)
        let left = [axisBase, at(r0, -halfAngle * 0.8), at(shoulder, -halfAngle), at(crown, -halfAngle * 0.6), tip]
        let right = [axisBase, tip, at(crown, halfAngle * 0.6), at(shoulder, halfAngle), at(r0, halfAngle * 0.8)]
        let tilt: Float = 0.28
        forge.facet(left, normal: SIMD3(-tan.x * tilt + dir.x * 0.08, -tan.y * tilt + dir.y * 0.08, 1),
                    forge.tone(glass, 0.9), glow: glow)
        forge.facet(right, normal: SIMD3(tan.x * tilt + dir.x * 0.08, tan.y * tilt + dir.y * 0.08, 1),
                    forge.tone(glass, 1.08), glow: glow)
        // Lead came outline, central came and a saddle bar (thin dark lit beams, not glowing lines).
        func flat(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2(p.x, p.y) }
        let outline = [at(r0, -halfAngle * 0.8), at(shoulder, -halfAngle), at(crown, -halfAngle * 0.6),
                       at(r1, 0), at(crown, halfAngle * 0.6), at(shoulder, halfAngle), at(r0, halfAngle * 0.8)].map(flat)
        forge.beam(outline, width: 0.8, z: 0.5, rise: 0.4, metal: P.came, land: P.bronze)
        forge.beam([flat(at(r0, 0)), flat(at(crown, 0))], width: 0.5, z: 0.5, rise: 0.3, metal: P.came)
        let bar = r0 + (r1 - r0) * 0.42
        forge.beam([flat(at(bar, -halfAngle * 0.95)), flat(at(bar, halfAngle * 0.95))], width: 0.6, z: 0.6, rise: 0.3,
                   metal: P.came, land: P.bronze)
    }
}

// MARK: - Layer 2 · Z = -56 · Stationary Watchmaker Vault: Ring-Gear Housing, Tourbillon & Micro-Gear Arbors

extension HistoryDepthAbyss {
    private static func vaultArches(_ f: Rect2D, margin: Float) -> [(spring: Float, rise: Float)] {
        [
            (min(f.maxY - margin - 20, f.y + 215), 96),
            (min(f.maxY - margin - 20, f.y + 485), 118)
        ]
    }

    /// Chassis-anchored (never rotates): chamfered perspective chords and gothic truss arches, a 36-tooth
    /// stationary ring-gear housing around a tourbillon carriage with balance wheel, hairspring, curved
    /// balance bridge and ruby cap jewel, plus two-tier micro-gear arbors seated at the arch springers.
    static func vaultMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        typealias P = HistoryDepthPalette
        var forge = HistoryDepthForge(gain: deepGain(state))
        let margin: Float = 20
        let leftX = f.x + margin
        let rightX = f.maxX - margin
        let spine = spineX(state, in: f)
        let bcx = boardCenterX(state, in: f)
        let topY = f.y + 42
        let botY = f.maxY - 28

        // 1. Chamfered vertical perspective chords on the side piers and spine.
        for x in [leftX + 6, rightX - 6, spine] {
            let inset = (x - f.midX) * 0.08
            forge.beam([SIMD2(x, topY), SIMD2(x - inset * 0.4, botY)], width: 3.4, rise: 1.4,
                       metal: P.iron, land: P.bronze)
        }

        // 2. Twin pointed gothic truss arches (parabolic ribs) from the outer piers to the board crown.
        for (springY, rise) in vaultArches(f, margin: margin) {
            let apexY = max(f.y + margin + 12, springY - rise)
            for side: Float in [-1, 1] {
                let startX = side < 0 ? leftX + 6 : rightX - 6
                let targetX = bcx + side * 6
                let pts = (0...14).map { i -> SIMD2<Float> in
                    let t = Float(i) / 14
                    let y = springY - rise * (1 - pow(1 - t, 2.0))
                    return SIMD2(startX + (targetX - startX) * t, max(apexY, y))
                }
                forge.beam(pts, width: 3.0, rise: 1.4, metal: P.iron, land: P.brass)
                // Multi-tier micro-gear arbor seated just inboard of each springer.
                let inboard = side < 0 && state.stripClearanceX > 0 ? spine + 24 : startX - side * 20
                let arbor = SIMD2<Float>(inboard, springY - 10)
                microArbor(&forge, arbor, scale: f.width < 344 ? 0.82 : 1, phase: side * 0.3 + springY * 0.01)
            }
            forge.jewel(SIMD2(bcx, apexY), radius: 2.4, z: 1.4, stone: P.ruby, glow: 0.55)
        }

        // 3. Lattice gussets (the X-braces themselves stay razor-fine Canvas strokes).
        for (y0, y1) in zip(vaultTrussStops(f, margin: margin), vaultTrussStops(f, margin: margin).dropFirst()) {
            if rightX - 6 - spine > 64 {
                let mid = SIMD2<Float>((spine + rightX - 6) * 0.5, (y0 + y1) * 0.5)
                forge.jewel(mid, radius: 1.8, stone: P.steel, setting: P.brass, glow: 0.12, facets: 6)
            }
        }

        // 4. Stationary 36-tooth ring-gear housing around a tourbillon carriage.
        let wc = SIMD2<Float>(bcx, min(f.height * 0.74, 515))
        let wr = min(f.width * 0.21, 66)
        if wr >= 26, wc.y + wr + 8 < f.maxY - margin {
            forge.gear(wc, root: wr, tip: wr + 3.6, teeth: 36, rise: 1.6, band: wr * 0.86, metal: P.bronze, land: P.brass)
            let inR = wr * 0.74
            forge.ring(wc, inner: inR - 2.2, outer: inR, rise: 1.2, segments: 64, metal: P.iron, land: P.bronze)
            // Six chamfered housing spokes.
            for s in 0..<6 {
                let a = Float(s) * .pi / 3 + .pi / 6
                let d = SIMD2(cos(a), sin(a))
                forge.beam([wc + d * (inR - 1), wc + d * (wr * 0.87)], width: 2.4, rise: 1.0, metal: P.iron, land: P.bronze)
            }
            // Tourbillon carriage: triangular cage of three arms with gilt arc rims.
            let cageR = inR * 0.86
            for k in 0..<3 {
                let a = Float(k) * 2 * .pi / 3 - .pi / 2
                let d = SIMD2(cos(a), sin(a))
                forge.beam([wc + d * 6, wc + d * cageR], width: 2.6, z: 0.6, rise: 1.2, metal: P.steel, land: P.brass)
                forge.ring(wc, inner: cageR - 1.6, outer: cageR, z: 0.6, rise: 1.0,
                           from: a + 0.24, span: 2 * .pi / 3 - 0.48, segments: 16, metal: P.brass, land: P.gilt)
                forge.jewel(wc + d * cageR, radius: 1.5, z: 1.6, stone: P.ruby, setting: P.gilt, glow: 0.5, facets: 6)
            }
            // Balance wheel with four arms, timing screws, and a blued hairspring.
            let balR = inR * 0.56
            forge.ring(wc, inner: balR - 1.8, outer: balR, z: 1.4, rise: 1.2, segments: 48, metal: P.brass, land: P.gilt)
            for k in 0..<4 {
                let a = Float(k) * .pi / 2 + .pi / 4
                let d = SIMD2(cos(a), sin(a))
                forge.beam([wc + d * 3.5, wc + d * (balR - 1.2)], width: 1.4, z: 1.4, rise: 0.8, metal: P.brass, land: P.gilt)
            }
            for k in 0..<8 {
                let a = Float(k) * .pi / 4
                forge.jewel(wc + SIMD2(cos(a), sin(a)) * (balR + 1.2), radius: 0.9, z: 1.8, stone: P.steel,
                            setting: nil, glow: 0.05, facets: 6)
            }
            let spiral = (0...40).map { i -> SIMD3<Float> in
                let t = Float(i) / 40
                let a = t * 5 * .pi
                let r = 3.2 + (balR * 0.72 - 3.2) * t
                return SIMD3(wc.x + cos(a) * r, wc.y + sin(a) * r, 2.6)
            }
            forge.polyline(spiral, P.steel, alpha: 0.85, width: 0.55)
            // Curved balance bridge sweeping over the carriage on two screw feet.
            let bridge = quadBezier(wc + SIMD2(-inR * 0.92, inR * 0.30), wc + SIMD2(0, -inR * 0.38),
                                    wc + SIMD2(inR * 0.92, inR * 0.30), segments: 16)
            forge.beam(bridge, width: 4.2, z: 2.4, rise: 1.6, metal: P.brass, land: P.gilt)
            for foot in [bridge[1], bridge[15]] {
                forge.jewel(foot, radius: 1.5, z: 3.6, stone: P.steel, setting: P.brass, glow: 0.1, facets: 6)
            }
            forge.jewel(wc, radius: 3.2, z: 3.4, stone: P.ruby, setting: P.gilt, glow: 0.65, facets: 10)
            // Burin witness lines: graduated outer scale.
            for k in 0..<72 {
                let a = Float(k) * 2 * .pi / 72
                let d = SIMD2(cos(a), sin(a))
                let r0 = wr + 4.6, r1 = wr + (k.isMultiple(of: 6) ? 7.4 : 5.8)
                forge.line(SIMD3(wc + d * r0, 0.4), SIMD3(wc + d * r1, 0.4), P.burin,
                           alpha: k.isMultiple(of: 6) ? 0.40 : 0.20, width: 0.4)
            }
        }

        anchoredClip(&forge, planeZ: HistoryDepthLayerID.vaultZ, in: f, margin: 18)
        return forge.mesh
    }

    private static func vaultTrussStops(_ f: Rect2D, margin: Float) -> [Float] {
        [101, 210, 325, 404, min(f.maxY - 32, 540)].map { f.y + $0 }.filter { $0 < f.maxY - margin - 6 }
    }

    /// Two-tier watch arbor: a 16-tooth wheel with a coaxial 8-leaf pinion on a jeweled cap.
    private static func microArbor(_ forge: inout HistoryDepthForge, _ c: SIMD2<Float>, scale s: Float, phase: Float) {
        typealias P = HistoryDepthPalette
        forge.gear(c, root: 7.0 * s, tip: 8.6 * s, teeth: 16, rise: 1.2, phase: phase, band: 5.2 * s,
                   metal: P.brass, land: P.gilt)
        for k in 0..<4 {
            let a = phase + Float(k) * .pi / 2
            let d = SIMD2(cos(a), sin(a))
            forge.beam([c + d * 2.2 * s, c + d * 5.4 * s], width: 1.1, z: 0.2, rise: 0.8, metal: P.brass)
        }
        forge.gear(c, root: 3.0 * s, tip: 4.1 * s, teeth: 8, z: 1.6, rise: 1.0, phase: -phase, band: 1.8 * s,
                   metal: P.steel, land: P.ivory)
        forge.jewel(c, radius: 1.3 * s, z: 2.8, stone: P.ruby, setting: nil, glow: 0.55, facets: 6)
    }

    /// Razor-fine X-braced lattice truss and `spinningPoint` escapement ticks on the tourbillon.
    static func drawVault(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 20
        let rightX = f.maxX - margin
        let spine = spineX(state, in: f)
        let bcx = boardCenterX(state, in: f)
        let ribColor = HistoryFoundry.castIron.opacity(deepAlpha(state, 0.40))
        let brassRim = HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.30))

        let stops = vaultTrussStops(f, margin: margin)
        for (y0, y1) in zip(stops, stops.dropFirst()) {
            if rightX - 6 - spine > 64 {
                let a = Point2D(x: spine, y: y0)
                let b = Point2D(x: rightX - 6, y: y1)
                let c = Point2D(x: rightX - 6, y: y0)
                let d = Point2D(x: spine, y: y1)
                out.line(from: a, to: b, color: ribColor, width: 1.1, glow: 0)
                out.line(from: c, to: d, color: ribColor, width: 1.1, glow: 0)
                out.line(from: a, to: b, color: brassRim, width: 0.4, glow: 0)
                out.line(from: c, to: d, color: brassRim, width: 0.4, glow: 0)
            }
        }

        let wc = Point2D(x: bcx, y: min(f.height * 0.74, 515))
        let wr = min(f.width * 0.21, 66)
        let speed = Double(state.motionPace)
        if speed > 0, wr >= 26, edgeFade(at: wc, in: f, margin: margin) > 0.08 {
            let rate = speed * 0.12 * (0.55 + 0.45 * state.memoryLoad)
            let inR = wr * 0.74
            for p in 0..<3 {
                let a = Float(p) * 2 * .pi / 3 - .pi / 2
                out.spinningPoint(
                    SIMD3(cos(a) * inR * 0.86, sin(a) * inR * 0.86, 0),
                    about: wc,
                    axis: SIMD3(0, 0, 1),
                    rate: rate,
                    focalDistance: 500,
                    color: HistoryFoundry.rustBright.opacity(deepAlpha(state, 0.72)),
                    diameter: 2.2
                )
            }
            // Escapement tick: a jewel glint tracing the balance rim at the beat rate.
            out.spinningPoint(
                SIMD3(inR * 0.56, 0, 0),
                about: wc,
                axis: SIMD3(0, 0, 1),
                rate: -speed * 0.5,
                focalDistance: 500,
                color: HistoryFoundry.ivory.opacity(deepAlpha(state, 0.62)),
                diameter: 1.6
            )
        }
    }
}

// MARK: - Layer 2B · Z = -52 · Hub-Centered 36-Tooth Spoked Cathedral Ring-Gear Flywheel

extension HistoryDepthAbyss {
    /// Rotated about its hub by `HistoryDrive`: 36 ridged micro-teeth inside the safe radius, six
    /// ogee gothic spokes, three planetary pinions, a Geneva (Maltese) cross escapement and a ruby hub.
    /// Open air between spokes keeps the rose window visible behind it.
    static func flywheelMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        typealias P = HistoryDepthPalette
        var forge = HistoryDepthForge(gain: deepGain(state))
        let margin: Float = 22
        let hub = flywheelCenter(state, in: f)
        let c = SIMD2(hub.x, hub.y)
        let maxSafeR = safeRadius(hub, in: f, margin: margin) - 5
        let wr = min(f.width * 0.24, 80, maxSafeR)
        guard wr >= 24 else { return forge.mesh }

        let root = wr - 4.0
        forge.gear(c, root: root, tip: wr, teeth: 36, rise: 1.8, band: root - 3.6, metal: P.iron, land: P.brass)
        let inR = wr * 0.70
        forge.ring(c, inner: inR - 2.4, outer: inR, rise: 1.4, segments: 72, metal: P.bronze, land: P.gilt)

        // Six ogee gothic spokes from the hub boss to the rim band.
        for s in 0..<6 {
            let a = Float(s) * .pi / 3 + 0.22
            let pts = (0...10).map { i -> SIMD2<Float> in
                let t = Float(i) / 10
                let r = 9 + (root - 3.4 - 9) * t
                let sweep = 0.32 * sin(t * .pi)
                return c + SIMD2(cos(a + sweep), sin(a + sweep)) * r
            }
            forge.beam(pts, width: 3.2, z: 0.2, rise: 1.4, metal: P.iron, land: P.brass)
        }
        // Three planetary pinions between spokes on the inner ring.
        for k in 0..<3 {
            let a = Float(k) * 2 * .pi / 3 + 0.22 + .pi / 6
            let pc = c + SIMD2(cos(a), sin(a)) * (inR - 1.2)
            let pr = max(4.2, wr * 0.10)
            forge.gear(pc, root: pr, tip: pr + 1.4, teeth: 12, z: 1.4, rise: 1.0, phase: a, band: pr * 0.5,
                       metal: P.steel, land: P.brass)
            forge.jewel(pc, radius: max(1.1, pr * 0.32), z: 2.6, stone: P.ruby, setting: nil, glow: 0.55, facets: 6)
        }
        // Geneva / Maltese cross escapement: four slotted arms around the hub.
        let genevaR = max(12, wr * 0.30)
        forge.ring(c, inner: 6.2, outer: 9.0, z: 1.0, rise: 1.2, segments: 32, metal: P.brass, land: P.gilt)
        for k in 0..<4 {
            let a = Float(k) * .pi / 2 + .pi / 4
            let d = SIMD2(cos(a), sin(a))
            let tn = SIMD2(-d.y, d.x)
            forge.beam([c + d * 8.4 - tn * 2.2, c + d * genevaR - tn * 2.2], width: 1.8, z: 1.2, rise: 1.0,
                       metal: P.steel, land: P.ivory)
            forge.beam([c + d * 8.4 + tn * 2.2, c + d * genevaR + tn * 2.2], width: 1.8, z: 1.2, rise: 1.0,
                       metal: P.steel, land: P.ivory)
            forge.beam([c + d * 9.4, c + d * (genevaR - 1)], width: 1.0, z: 2.2, rise: 0.3, metal: P.came)
        }
        forge.jewel(c, radius: 3.6, z: 2.4, stone: P.ruby, setting: P.gilt, glow: 0.7, facets: 10)

        // Burin pitch circle and 36 tooth witness hairlines.
        forge.circle(c, radius: root - 1.8, z: 2.0, segments: 72, P.burin, alpha: 0.28, width: 0.35)
        for k in 0..<36 {
            let a = Float(k) * 2 * .pi / 36 + .pi / 36
            let d = SIMD2(cos(a), sin(a))
            forge.line(SIMD3(c + d * (inR + 0.6), 1.6), SIMD3(c + d * (root - 3.8), 1.6), P.burin, alpha: 0.14, width: 0.3)
        }

        radialClip(&forge, pivot: hub, radius: maxSafeR + 4.5)
        return forge.mesh
    }
}

// MARK: - Layer 3 · Z = -32 · Tier 2 Art: Celestial Planisphere, Guilloché Rosette & Vitruvian Copperplate

extension HistoryDepthAbyss {
    private struct GalleryFrame {
        let minX: Float
        let maxX: Float
        let center: Point2D
        let radius: Float
        var boardW: Float { maxX - minX }
    }

    private static func galleryFrame(_ state: HistoryDepthState, in f: Rect2D) -> GalleryFrame? {
        let minX = f.x + max(18, state.stripClearanceX + 8)
        let maxX = f.maxX - 18
        guard maxX - minX >= 90 else { return nil }
        let astCY = min(f.maxY - 96, f.y + (state.isSettings || state.isMemory ? f.height * 0.52 : 518))
        let astR = min((maxX - minX) * 0.34, 72)
        return GalleryFrame(minX: minX, maxX: maxX, center: Point2D(x: (minX + maxX) * 0.5, y: astCY), radius: astR)
    }

    private static func pendulums(_ state: HistoryDepthState, _ g: GalleryFrame, in f: Rect2D) -> [(Point2D, Float, ColorRGBA)] {
        let tint = metricTint(state.selectedMetric)
        return [
            (Point2D(x: g.minX + g.boardW * 0.14, y: f.y + 101), 46, HistoryFoundry.amberWarm),
            (Point2D(x: g.maxX - g.boardW * 0.14, y: f.y + 101), 54, HistoryFoundry.verdigrisBright),
            (Point2D(x: g.maxX - g.boardW * 0.18, y: f.y + min(404, f.height - 96)), 38, tint)
        ].filter { $0.0.y + $0.1 < f.maxY - 24 }
    }

    /// Lit 3D gallery: gilt planisphere limb with graduated degree scale, engine-turned guilloché rosette
    /// (`Mesh3D.lines` burin cuts), a star-map rete, spandrel bas-relief bosses, and articulated
    /// octahedral plumb-bobs hung from the cross-girders.
    static func galleryMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        typealias P = HistoryDepthPalette
        var forge = HistoryDepthForge(gain: deepGain(state))
        guard let g = galleryFrame(state, in: f) else { return forge.mesh }
        let c = SIMD2(g.center.x, g.center.y)
        let r = g.radius

        // 1. Planisphere limb: gilt chamfered mater ring and inner throne ring.
        forge.ring(c, inner: r * 1.015, outer: r * 1.10, rise: 1.6, segments: 96, metal: P.bronze, land: P.gilt)
        forge.ring(c, inner: r * 0.60, outer: r * 0.645, z: 0.2, rise: 1.0, segments: 72, metal: P.bronze, land: P.brass)
        // Graduated degree scale (5°) with 30° zodiac houses marked by jewel studs.
        for k in 0..<72 {
            let a = Float(k) * 2 * .pi / 72
            let d = SIMD2(cos(a), sin(a))
            let major = k.isMultiple(of: 6)
            forge.line(SIMD3(c + d * r * (major ? 0.90 : 0.94), 0.6), SIMD3(c + d * r * 1.0, 0.6),
                       P.burin, alpha: major ? 0.40 : 0.20, width: major ? 0.5 : 0.32)
        }
        let zodiac: [ColorRGBA] = [P.ruby, P.amber, P.emerald, P.sapphire]
        for k in 0..<12 {
            let a = Float(k) * .pi / 6 + .pi / 12
            forge.jewel(c + SIMD2(cos(a), sin(a)) * r * 1.0575, radius: max(0.9, r * 0.018), z: 1.4,
                        stone: zodiac[k % 4], setting: nil, glow: 0.5, facets: 6)
        }

        // 2. Engine-turned barleycorn wave bands (the rose-engine rosette itself is crisp Canvas burin work).
        for j in 0..<4 {
            let base = r * (0.70 + Float(j) * 0.045)
            let pts = (0..<144).map { i -> SIMD3<Float> in
                let t = Float(i) * 2 * .pi / 144
                let rr = base + r * 0.016 * sin(18 * t + Float(j) * 0.9)
                return SIMD3(c.x + cos(t) * rr, c.y + sin(t) * rr, 0.3)
            }
            forge.polyline(pts, j.isMultiple(of: 2) ? P.verdigris : P.burin, alpha: 0.15, width: 0.32, closed: true)
        }

        // 3. Star-map rete: seeded constellations on the throne band, joined by burin lines.
        var seed: UInt32 = 0x9E37_79B9
        func rnd() -> Float {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(seed >> 8) / Float(1 << 24)
        }
        for group in 0..<6 {
            let ga = Float(group) * .pi / 3 + 0.3
            var stars: [SIMD3<Float>] = []
            for _ in 0..<4 {
                let a = ga + (rnd() - 0.5) * 0.7
                let rr = r * (0.66 + rnd() * 0.22)
                stars.append(SIMD3(c.x + cos(a) * rr, c.y + sin(a) * rr, 0.9))
            }
            forge.polyline(stars, P.ivory, alpha: 0.14, width: 0.3)
            for s in stars {
                let k = max(0.9, r * 0.014)
                forge.line(s - SIMD3(k, 0, 0), s + SIMD3(k, 0, 0), P.ivory, alpha: 0.38, width: 0.35)
                forge.line(s - SIMD3(0, k, 0), s + SIMD3(0, k, 0), P.ivory, alpha: 0.38, width: 0.35)
            }
        }
        // Rete pointer (alidade) with gilt counterweight and ruby pivot.
        let alidade = SIMD2<Float>(cos(-0.62), sin(-0.62))
        forge.beam([c - alidade * r * 0.5, c + alidade * r * 0.92], width: 2.2, z: 1.2, rise: 1.0, metal: P.brass, land: P.gilt)
        forge.jewel(c, radius: max(1.6, r * 0.05), z: 2.2, stone: P.ruby, setting: P.gilt, glow: 0.6)

        // 4. Spandrel bas-relief bosses tucked beneath the upper cross-girder and divider.
        let girders: [Float] = [101, 404].map { f.y + $0 }.filter { $0 < f.maxY - 64 }
        let archSpan = min(g.boardW * 0.44, 118)
        for gy in girders {
            for side: Float in [-1, 1] {
                let startX = g.center.x + side * (archSpan * 0.16)
                let endX = g.center.x + side * archSpan
                let mid = SIMD2<Float>((startX + endX) * 0.5, gy + 22)
                forge.ring(mid, inner: 3.2, outer: 5.8, rise: 1.2, segments: 24, metal: P.bronze, land: P.gilt)
                forge.jewel(mid, radius: 2.0, z: 0.6, stone: side < 0 ? P.verdigris : P.lapis, setting: nil, glow: 0.4)
            }
        }

        // 5. Articulated octahedral plumb-bobs: brass rods, jeweled pivots, faceted lit bobs.
        for (pivot, drop, accent) in pendulums(state, g, in: f) {
            let p = SIMD2(pivot.x, pivot.y)
            let bob = p + SIMD2<Float>(0, drop)
            forge.beam([p, bob - SIMD2<Float>(0, 9)], width: 1.3, rise: 0.8, metal: P.brass, land: P.gilt)
            forge.jewel(p, radius: 1.8, z: 0.6, stone: P.ruby, setting: P.gilt, glow: 0.5, facets: 6)
            forge.octahedron(SIMD3(bob, 2), rx: 5.6, ry: 9.2, rz: 5.6, metal: blend(P.gilt, accent, 0.18))
        }

        anchoredClip(&forge, planeZ: HistoryDepthLayerID.galleryZ, in: f, margin: 12)
        return forge.mesh
    }

    /// Crisp copperplate engraving: Vitruvian square and golden-ratio diagonals, phi circles, cardinal
    /// vernier, Roman-industrial spandrel arches, pendulum strings, and GPU-only bob glints.
    static func drawGallery(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 14
        guard let g = galleryFrame(state, in: f) else { return }
        let tint = metricTint(state.selectedMetric)
        let lineA = deepAlpha(state, 0.42)
        let brightA = deepAlpha(state, 0.54)
        let burin = HistoryFoundry.brass.opacity(lineA)
        let verdigrisLine = HistoryFoundry.verdigrisBright.opacity(deepAlpha(state, 0.34))
        let astC = g.center
        let astR = g.radius
        let sq = astR * 0.7071

        let sqRect = Rect2D(x: astC.x - sq, y: astC.y - sq, width: sq * 2, height: sq * 2)
        out.chamferRect(sqRect, cut: 2.0, fill: .clear, border: burin.opacity(burin.a * 0.78), borderWidth: 0.8)
        out.line(from: Point2D(x: sqRect.x, y: sqRect.y), to: Point2D(x: sqRect.maxX, y: sqRect.maxY),
                 color: burin.opacity(burin.a * 0.52), width: 0.6, glow: 0)
        out.line(from: Point2D(x: sqRect.maxX, y: sqRect.y), to: Point2D(x: sqRect.x, y: sqRect.maxY),
                 color: burin.opacity(burin.a * 0.52), width: 0.6, glow: 0)
        // Vitruvian figure-ground: inscribed equilateral triangle and golden spiral quarter arcs.
        for k in 0..<3 {
            let a0 = -Float.pi / 2 + Float(k) * 2 * .pi / 3
            let a1 = a0 + 2 * .pi / 3
            out.line(from: Point2D(x: astC.x + cos(a0) * astR * 0.618, y: astC.y + sin(a0) * astR * 0.618),
                     to: Point2D(x: astC.x + cos(a1) * astR * 0.618, y: astC.y + sin(a1) * astR * 0.618),
                     color: burin.opacity(burin.a * 0.55), width: 0.5, glow: 0)
        }

        // Engine-turned guilloché rosette: overlapping rose-engine burin circles (crisp, no glow).
        let roseCount = 24
        for k in 0..<roseCount {
            let a = Float(k) * 2 * .pi / Float(roseCount)
            let rr = astR * 0.29
            let oc = Point2D(x: astC.x + cos(a) * astR * 0.21, y: astC.y + sin(a) * astR * 0.21)
            out.circle(Rect2D(x: oc.x - rr, y: oc.y - rr, width: rr * 2, height: rr * 2),
                       fill: (k.isMultiple(of: 2) ? HistoryFoundry.brassBright : HistoryFoundry.verdigrisBright)
                           .opacity(deepAlpha(state, 0.20)),
                       ringWidth: 0.35)
        }

        let phi: Float = 0.618
        for (r, c, w) in [
            (astR, burin, Float(1.0)),
            (astR * phi, tint.opacity(brightA * 0.75), Float(0.9)),
            (astR * phi * phi, verdigrisLine, Float(0.8))
        ] {
            out.circle(Rect2D(x: astC.x - r, y: astC.y - r, width: r * 2, height: r * 2), fill: c, ringWidth: w)
        }
        for i in 0..<16 {
            let a = Float(i) * (2 * .pi / 16)
            let isCard = i.isMultiple(of: 4)
            let inner = astR * (isCard ? 0.80 : 0.90)
            out.line(
                from: Point2D(x: astC.x + cos(a) * inner, y: astC.y + sin(a) * inner),
                to: Point2D(x: astC.x + cos(a) * (astR * 1.03), y: astC.y + sin(a) * (astR * 1.03)),
                color: (isCard ? tint.opacity(brightA * 0.8) : burin),
                width: isCard ? 1.1 : 0.6,
                glow: 0
            )
        }

        let girders: [Float] = [101, 404].map { f.y + $0 }.filter { $0 < f.maxY - 64 }
        for gy in girders {
            let archSpan = min(g.boardW * 0.44, 118)
            for side: Float in [-1, 1] {
                let startX = astC.x + side * (archSpan * 0.16)
                let endX = astC.x + side * archSpan
                let p0 = Point2D(x: startX, y: gy + 2)
                let p1 = Point2D(x: endX, y: gy + 2)
                let pMid = Point2D(x: (startX + endX) * 0.5, y: gy + 22)
                if edgeFade(at: p1, in: f, margin: margin) > 0.08 {
                    out.line(from: p0, to: pMid, color: burin.opacity(burin.a * 0.75), width: 0.9, glow: 0)
                    out.line(from: pMid, to: p1, color: burin.opacity(burin.a * 0.75), width: 0.9, glow: 0)
                    // Copperplate hatching inside the spandrel triangle.
                    for h in 1..<5 {
                        let t = Float(h) / 5
                        let a = Point2D(x: p0.x + (pMid.x - p0.x) * t, y: p0.y + (pMid.y - p0.y) * t)
                        let b = Point2D(x: p1.x + (pMid.x - p1.x) * t, y: p1.y + (pMid.y - p1.y) * t)
                        out.line(from: a, to: b, color: burin.opacity(burin.a * 0.32), width: 0.4, glow: 0)
                    }
                }
            }
        }

        let speed = Double(state.motionPace)
        for (idx, item) in pendulums(state, g, in: f).enumerated() {
            let (pivot, dropLen, accent) = item
            let bobC = Point2D(x: pivot.x, y: pivot.y + dropLen)
            if speed > 0 {
                out.spinningPoint(
                    SIMD3(5.4, 0, 0),
                    about: bobC,
                    axis: simd_normalize(SIMD3<Float>(0.25, 0.94, 0.22)),
                    rate: speed * (idx.isMultiple(of: 2) ? 0.22 : -0.18) * (0.6 + 0.4 * state.cpuLoad),
                    focalDistance: 160,
                    color: accent.opacity(deepAlpha(state, 0.72)),
                    diameter: 1.6
                )
                out.flowPoint(
                    at: Point2D(x: bobC.x, y: bobC.y - 2),
                    travel: SIMD2<Float>(0, 4.5),
                    rate: Float(speed * 0.26),
                    phase: Float(idx) * 0.33,
                    color: HistoryFoundry.ivory.opacity(deepAlpha(state, 0.44)),
                    diameter: 1.4,
                    trail: 0.14
                )
            }
        }
    }
}

// MARK: - Layer 4 · Z = -10 · Tier 3 Art: Sculpted Bronze & Gold Bas-Relief Cloisonné Medallions

extension HistoryDepthAbyss {
    enum EnamelMotif { case astronomical, botanical, geometric, sunburst }

    struct AlcovePlaque {
        let rect: Rect2D
        let motif: EnamelMotif
        let strength: Float
        let phase: Float
    }

    /// Zero-text structural spandrels and spine bosses (identical footprints on SYS/PROC/AGT/Memory/Settings).
    static func alcovePlaques(_ state: HistoryDepthState, in f: Rect2D) -> [AlcovePlaque] {
        let compact = f.width < 344
        var plaques: [AlcovePlaque] = []
        let bossSize: Float = compact ? 10 : 12
        plaques.append(.init(rect: Rect2D(x: f.x + 12 - bossSize * 0.5, y: f.y + 66 - bossSize * 0.5, width: bossSize, height: bossSize),
                             motif: .astronomical, strength: 1, phase: 0.1))
        plaques.append(.init(rect: Rect2D(x: f.maxX - 14 - bossSize * 0.5, y: f.y + 66 - bossSize * 0.5, width: bossSize, height: bossSize),
                             motif: .sunburst, strength: 1, phase: 0.35))
        if !compact {
            let lancetW: Float = 8.5
            let lancetH: Float = 52
            let sy = f.y + 188
            if sy + lancetH < f.maxY - 80 {
                plaques.append(.init(rect: Rect2D(x: f.x + 8, y: sy, width: lancetW, height: lancetH),
                                     motif: .botanical, strength: 0.92, phase: 0.2))
                plaques.append(.init(rect: Rect2D(x: f.maxX - 10 - lancetW, y: sy, width: lancetW, height: lancetH),
                                     motif: .geometric, strength: 0.92, phase: 0.65))
            }
        } else {
            let cSize: Float = 9
            plaques.append(.init(rect: Rect2D(x: f.x + 7.5, y: f.y + 101 - cSize * 0.5, width: cSize, height: cSize),
                                 motif: .botanical, strength: 0.88, phase: 0.2))
            plaques.append(.init(rect: Rect2D(x: f.maxX - 18.5, y: f.y + 101 - cSize * 0.5, width: cSize, height: cSize),
                                 motif: .geometric, strength: 0.88, phase: 0.65))
        }
        if f.height > 460 {
            let sx = spineX(state, in: f)
            let medR: Float = compact ? 6.5 : 8.0
            plaques.append(.init(rect: Rect2D(x: sx - medR, y: f.y + 404 - medR, width: medR * 2, height: medR * 2),
                                 motif: .astronomical, strength: 0.96, phase: 0.48))
            if !state.isSettings && !state.isMemory && !compact {
                let badge: Float = 11.5
                plaques.append(.init(rect: Rect2D(x: f.maxX - 16 - badge * 0.5, y: f.y + 372 - badge * 0.5, width: badge, height: badge),
                                     motif: .sunburst, strength: 0.98, phase: 0.56))
            }
        }
        let fy = f.maxY - 32
        let fw: Float = compact ? 10 : 12
        plaques.append(.init(rect: Rect2D(x: f.x + 12 - fw * 0.5, y: fy - fw * 0.5, width: fw, height: fw),
                             motif: .geometric, strength: 0.92, phase: 0.72))
        plaques.append(.init(rect: Rect2D(x: f.maxX - 14 - fw * 0.5, y: fy - fw * 0.5, width: fw, height: fw),
                             motif: .botanical, strength: 0.92, phase: 0.90))
        return plaques
    }

    /// Real faceted relief medallions: extruded chamfered gilt frames, recessed lapis/verdigris/rouge/walnut
    /// cloisonné wells, and sculpted reliefs (astrolabe star, laurel wreath, Da Vinci polyhedron, sunburst crest).
    static func alcoveMesh(_ state: HistoryDepthState, in f: Rect2D) -> Mesh3D {
        var forge = HistoryDepthForge(gain: state.highContrast ? 0.72 : 1.0)
        for plaque in alcovePlaques(state, in: f) {
            medallion(&forge, plaque)
        }
        anchoredClip(&forge, planeZ: HistoryDepthLayerID.alcovesZ, in: f, margin: 3)
        return forge.mesh
    }

    private static func medallion(_ forge: inout HistoryDepthForge, _ plaque: AlcovePlaque) {
        typealias P = HistoryDepthPalette
        let rect = plaque.rect
        let k = plaque.strength
        let field: ColorRGBA
        let relief: ColorRGBA
        let stone: ColorRGBA
        switch plaque.motif {
        case .astronomical: (field, relief, stone) = (P.lapis, P.gilt, P.ivory)
        case .botanical: (field, relief, stone) = (P.verdigris, P.gilt, P.emerald)
        case .geometric: (field, relief, stone) = (P.enamelWalnut, P.gilt, P.amber)
        case .sunburst: (field, relief, stone) = (P.enamelRed, P.gilt, P.amber)
        }
        // Extruded chamfered gilt frame (closed beam loop with cut corners).
        let o = rect.expanded(0.4)
        let cut: Float = min(2.0, min(o.width, o.height) * 0.22)
        let loop: [SIMD2<Float>] = [
            SIMD2(o.x + cut, o.y), SIMD2(o.maxX - cut, o.y), SIMD2(o.maxX, o.y + cut), SIMD2(o.maxX, o.maxY - cut),
            SIMD2(o.maxX - cut, o.maxY), SIMD2(o.x + cut, o.maxY), SIMD2(o.x, o.maxY - cut), SIMD2(o.x, o.y + cut),
            SIMD2(o.x + cut, o.y)
        ]
        let well = rect.expanded(-1.0)
        guard well.width >= 3, well.height >= 3 else { return }
        var cavity = Mesh3D.recessedWell(rect: well, topZ: 1.2, depth: 1.6,
                                         wallColor: forge.tone(P.bronze, 0.55 * k), floorColor: forge.tone(field, k))
        cavity.vertices = cavity.vertices.map { v in
            var copy = v
            copy.emissive = 0.10 * forge.gain
            return copy
        }
        forge.mesh.append(cavity)
        forge.beam(loop, width: 1.7, z: 0.6, rise: 1.2, metal: blend(P.bronze, P.gilt, 0.4), land: P.gilt)

        // Tall lancets tile their motif in square cells.
        let side = min(well.width, well.height)
        let cells = max(1, Int((well.height / max(1, well.width)).rounded(.down)))
        let tall = well.height > well.width * 1.6
        let count = tall ? cells : 1
        let cellH = tall ? well.height / Float(count) : well.height
        for i in 0..<count {
            let cy = well.y + cellH * (Float(i) + 0.5)
            let c = SIMD2<Float>(well.midX, tall ? cy : well.midY)
            let r = side * 0.42
            reliefMotif(&forge, plaque.motif, c, r, relief: relief, stone: stone, k: k, index: i)
        }
    }

    private static func reliefMotif(_ forge: inout HistoryDepthForge, _ motif: EnamelMotif, _ c: SIMD2<Float>,
                                    _ r: Float, relief: ColorRGBA, stone: ColorRGBA, k: Float, index: Int) {
        typealias P = HistoryDepthPalette
        let floorZ: Float = -0.4
        let up = SIMD3<Float>(0, 0, 1)
        switch motif {
        case .astronomical:
            // Astrolabe star: 8 ridged rays around a raised limb ring and an ivory pearl.
            forge.ring(c, inner: r * 0.70, outer: r * 0.95, z: floorZ, rise: 1.0, segments: 24, metal: relief)
            for n in 0..<8 {
                let a = Float(n) * .pi / 4
                let d = SIMD2(cos(a), sin(a)), t = SIMD2(-d.y, d.x)
                let len: Float = n.isMultiple(of: 2) ? 0.68 : 0.46
                let base = SIMD3<Float>(c, floorZ + 0.9)
                let tip = SIMD3<Float>(c + d * r * len, floorZ + 0.3)
                let l = SIMD3<Float>(c + t * r * 0.14, floorZ + 0.3)
                let rr = SIMD3<Float>(c - t * r * 0.14, floorZ + 0.3)
                forge.facet([base, l, tip], normal: SIMD3(t.x * 0.8, t.y * 0.8, 1), forge.tone(relief, 0.85 * k))
                forge.facet([base, tip, rr], normal: SIMD3(-t.x * 0.8, -t.y * 0.8, 1), forge.tone(relief, 1.05 * k))
            }
            forge.jewel(c, radius: max(0.6, r * 0.2), z: floorZ + 0.8, stone: stone, setting: nil, glow: 0.4, facets: 6)
        case .botanical:
            // Laurel wreath: paired ridged leaves along both arcs, gilt berry at the crown.
            for s: Float in [-1, 1] {
                for n in 0..<4 {
                    let a = Float.pi / 2 + s * (0.45 + Float(n) * 0.62)
                    let p = c + SIMD2(cos(a), sin(a)) * r * 0.72
                    let along = SIMD2(-sin(a), cos(a)) * s
                    let across = SIMD2(cos(a), sin(a))
                    let half = r * 0.30, wide = r * 0.13
                    let p0 = SIMD3<Float>(p - along * half, floorZ + 0.4)
                    let p1 = SIMD3<Float>(p + along * half, floorZ + 0.4)
                    let ridge0 = SIMD3<Float>(p - along * half * 0.2, floorZ + 1.0)
                    let lo = SIMD3<Float>(p - across * wide, floorZ + 0.4)
                    let hi = SIMD3<Float>(p + across * wide, floorZ + 0.4)
                    forge.facet([p0, lo, p1, ridge0], normal: SIMD3(-across.x * 0.8, -across.y * 0.8, 1), forge.tone(relief, 0.82 * k))
                    forge.facet([p0, ridge0, p1, hi], normal: SIMD3(across.x * 0.8, across.y * 0.8, 1), forge.tone(relief, 1.06 * k))
                }
            }
            forge.jewel(c + SIMD2(0, -r * 0.05), radius: max(0.6, r * 0.22), z: floorZ + 0.6, stone: stone,
                        setting: nil, glow: 0.4, facets: 6)
        case .geometric:
            // Da Vinci polyhedron relief: a cuboctahedral hexagon of tilted triangular facets with burin edges.
            let hexR = r * 0.86
            let apex = SIMD3<Float>(c, floorZ + 1.6)
            let rot = Float(index) * 0.26
            for n in 0..<6 {
                let a0 = rot + Float(n) * .pi / 3, a1 = a0 + .pi / 3
                let p0 = SIMD3<Float>(c + SIMD2(cos(a0), sin(a0)) * hexR, floorZ + 0.3)
                let p1 = SIMD3<Float>(c + SIMD2(cos(a1), sin(a1)) * hexR, floorZ + 0.3)
                let mid = (a0 + a1) * 0.5
                let shade: Float = n.isMultiple(of: 2) ? 1.08 : 0.78
                forge.facet([p0, p1, apex], normal: SIMD3(cos(mid) * 0.9, sin(mid) * 0.9, 1), forge.tone(relief, shade * k))
                forge.line(p0 + up * 0.2, apex + up * 0.2, P.ivory, alpha: 0.32, width: 0.28)
            }
            forge.jewel(c, radius: max(0.5, r * 0.16), z: floorZ + 1.6, stone: stone, setting: nil, glow: 0.45, facets: 6)
        case .sunburst:
            // Sunburst crest: 12 ridged flame rays around a domed amber boss.
            for n in 0..<12 {
                let a = Float(n) * .pi / 6
                let d = SIMD2(cos(a), sin(a)), t = SIMD2(-d.y, d.x)
                let len: Float = n.isMultiple(of: 2) ? 0.95 : 0.70
                let b0 = SIMD3<Float>(c + d * r * 0.32 + t * r * 0.13, floorZ + 0.5)
                let b1 = SIMD3<Float>(c + d * r * 0.32 - t * r * 0.13, floorZ + 0.5)
                let ridge = SIMD3<Float>(c + d * r * 0.36, floorZ + 1.1)
                let tip = SIMD3<Float>(c + d * r * len, floorZ + 0.3)
                forge.facet([b0, ridge, tip], normal: SIMD3(t.x * 0.8, t.y * 0.8, 1), forge.tone(relief, 1.06 * k))
                forge.facet([ridge, b1, tip], normal: SIMD3(-t.x * 0.8, -t.y * 0.8, 1), forge.tone(relief, 0.8 * k))
            }
            forge.jewel(c, radius: max(0.7, r * 0.32), z: floorZ + 0.6, stone: stone, setting: nil, glow: 0.5, facets: 8)
        }
    }

    /// Glinting enamel catch-lights (`flowPoint` while animated, a crisp static streak when still).
    static func drawAlcoves(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let aScale = alcoveAlpha(state, 1.0)
        let speed = Double(state.motionPace)
        let glintRate = speed * (0.14 + 0.18 * Double(state.strainScore) / 100.0)
        for plaque in alcovePlaques(state, in: f) {
            let inner = plaque.rect.expanded(-1.2)
            guard inner.width >= 3, inner.height >= 3 else { continue }
            let alpha = aScale * plaque.strength
            if glintRate > 0 {
                out.flowPoint(
                    at: Point2D(x: inner.midX, y: inner.midY),
                    travel: SIMD2<Float>(inner.width * 0.45, -min(inner.height, inner.width * 1.6) * 0.45),
                    rate: Float(glintRate),
                    phase: plaque.phase,
                    color: HistoryFoundry.ivory.opacity(0.55 * alpha),
                    diameter: 1.35,
                    trail: 0.16
                )
            } else {
                out.line(
                    from: Point2D(x: inner.x + 1, y: inner.y + min(inner.height - 1, 3.2)),
                    to: Point2D(x: inner.x + min(inner.width - 1, 3.2), y: inner.y + 1),
                    color: HistoryFoundry.ivory.opacity(0.45 * alpha),
                    width: 0.7,
                    glow: 0
                )
            }
        }
    }
}

// MARK: - Layer 5 · Z = -4 · Twin Recessed Brass Bridge-Shutter Flanges & Clutch Linkage Bars

extension HistoryDepthAbyss {
    static func drawShutter(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let a = alcoveAlpha(state, 0.82)
        let leafW: Float = f.width < 344 ? 4.5 : 6.0
        let topY = f.y + 114
        let botY = f.maxY - 46
        guard botY - topY > 80 else { return }

        // Parked neatly along the outer vertical chassis rails, clear of all foreground readouts.
        let leftRect = Rect2D(x: f.x + 5, y: topY, width: leafW, height: botY - topY)
        let rightRect = Rect2D(x: f.maxX - 7 - leafW, y: topY, width: leafW, height: botY - topY)

        for (side, rect) in [(-1, leftRect), (1, rightRect)] {
            out.chamferRect(rect, cut: 1.8,
                            fill: HistoryFoundry.sootCharcoal.opacity(0.76 * a),
                            border: HistoryFoundry.brass.opacity(0.78 * a),
                            borderWidth: 0.85)
            // Inner brass locking teeth along the facing edge of each shutter leaf.
            let lipX = side < 0 ? rect.maxX : rect.x
            let toothDir: Float = side < 0 ? 1 : -1
            let step: Float = 26
            var y = rect.y + 16
            while y < rect.maxY - 12 {
                out.line(
                    from: Point2D(x: lipX, y: y),
                    to: Point2D(x: lipX + toothDir * 2.4, y: y),
                    color: HistoryFoundry.brassBright.opacity(0.62 * a),
                    width: 1.5,
                    glow: 0
                )
                y += step
            }
            // Twin horizontal clutch linkage stub bars joining shutter flanges toward the chassis girders.
            for anchorY: Float in [rect.y + 8, rect.maxY - 8] {
                let targetX = side < 0 ? rect.maxX + 6 : rect.x - 6
                out.line(from: Point2D(x: lipX, y: anchorY), to: Point2D(x: targetX, y: anchorY),
                         color: HistoryFoundry.castIron.opacity(0.9 * a), width: 2.8, glow: 0)
                out.line(from: Point2D(x: lipX, y: anchorY), to: Point2D(x: targetX, y: anchorY),
                         color: HistoryFoundry.copper.opacity(0.75 * a), width: 1.1, glow: 0)
                HistoryFoundry.rivet(&out, at: Point2D(x: rect.midX, y: anchorY), radius: 1.4, cap: HistoryFoundry.brass)
            }
        }
    }
}
