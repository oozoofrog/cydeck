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

/// Five-plane pure-Swiftal recessed mechanical abyss and depth-stratified art gallery for Deus Ex Machina.
///
/// Technical invariants:
/// - Zero `Canvas.rotating(...)` calls (preserves `HistoryViewTests.fansAdvanceCounterclockwiseOnPanelAndHUD`).
/// - Zero `TextRun`s (zero truncation/localization risk at 320pt/380pt EN/KO).
/// - All five `Surface3D` layers set `interactive: false` and mount directly under `panel.spatial`.
/// - Zero full-bleed backdrop fills or outer bezels: outer margins and `(2, 2)` remain `alpha == 0`.
/// - Zero external textures (`0 B` hidden-host retention).
struct HistoryDepthAbyss: SwiftalView {
    let state: HistoryDepthState

    init(state: HistoryDepthState) {
        self.state = state
    }

    init(panel: SwiftalPanelState, plot: HistoryPlot?) {
        self.state = HistoryDepthState(panel: panel, plot: plot)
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
            Surface3D(id: HistoryDepthLayerID.abyss, transform: recessedTransform(z: HistoryDepthLayerID.abyssZ, brightness: 0.72)) {
                Canvas(size: size) { f, out in
                    Self.drawAbyss(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.roseWheel, transform: recessedTransform(z: HistoryDepthLayerID.roseWheelZ, brightness: 0.80, pivot: SIMD2(rosePivot.x, rosePivot.y))) {
                Canvas(size: size) { f, out in
                    Self.drawRoseWheel(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.vault, transform: recessedTransform(z: HistoryDepthLayerID.vaultZ, brightness: 0.68)) {
                Canvas(size: size) { f, out in
                    Self.drawVault(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.flywheel, transform: recessedTransform(z: HistoryDepthLayerID.flywheelZ, brightness: 0.74, pivot: SIMD2(flyPivot.x, flyPivot.y))) {
                Canvas(size: size) { f, out in
                    Self.drawFlywheel(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.gallery, transform: recessedTransform(z: HistoryDepthLayerID.galleryZ, brightness: 0.78)) {
                Canvas(size: size) { f, out in
                    Self.drawGallery(state, in: f, &out)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: HistoryDepthLayerID.alcoves, transform: recessedTransform(z: HistoryDepthLayerID.alcovesZ, brightness: 0.90)) {
                Canvas(size: size) { f, out in
                    Self.drawAlcoves(state, in: f, &out)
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

    private static func roseCenter(_ state: HistoryDepthState, in f: Rect2D) -> Point2D {
        let cx = boardCenterX(state, in: f)
        let cy = f.y + (state.isSettings || state.isMemory ? f.height * 0.44 : min(f.height * 0.36, 252))
        return Point2D(x: cx, y: cy)
    }

    private static func flywheelCenter(_ state: HistoryDepthState, in f: Rect2D) -> Point2D {
        Point2D(x: boardCenterX(state, in: f), y: f.y + min(f.height * 0.34, 232))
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

    private static func strokeArc(
        _ out: inout PrimitiveEmitter,
        center c: Point2D,
        radius r: Float,
        from a0: Float,
        to a1: Float,
        segments: Int,
        color: ColorRGBA,
        width: Float
    ) {
        guard segments >= 1, r > 0.5, color.a > 0.004 else { return }
        let step = (a1 - a0) / Float(segments)
        var prev = Point2D(x: c.x + cos(a0) * r, y: c.y + sin(a0) * r)
        for i in 1...segments {
            let a = a0 + step * Float(i)
            let next = Point2D(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            out.line(from: prev, to: next, color: color, width: width, glow: 0)
            prev = next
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

    // MARK: - Layer 1 · Z = -92 · Tier 1 Art: Anchored Armillary Sphere Horizon & Orbital Orrery

    private static func drawAbyss(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 24
        let center = roseCenter(state, in: f)
        let cx = center.x
        let cy = center.y

        let availW = state.stripClearanceX > 0 ? (f.width - state.stripClearanceX - margin * 1.4) : (f.width - margin * 2.2)
        let availH = f.height - margin * 2.4
        let outerR = max(36, min(availW * 0.48, availH * 0.27, 122))

        let heat = Float(state.thermalHeat)
        let power = Float(state.powerLoad)
        let energy = SwiftalSharedComponents.clamp01(0.45 * heat + 0.55 * power)

        // Structural polar gudgeon axis anchoring the armillary strictly to the chassis (never rotates).
        let topAnchor = Point2D(x: cx, y: max(f.y + margin + 6, cy - outerR * 1.24))
        let botAnchor = Point2D(x: cx, y: min(f.maxY - margin - 6, cy + outerR * 1.24))
        let gudgeonFade = min(edgeFade(at: topAnchor, in: f, margin: margin), edgeFade(at: botAnchor, in: f, margin: margin))
        out.line(from: topAnchor, to: botAnchor,
                 color: HistoryFoundry.brass.opacity(deepAlpha(state, 0.42) * max(0.35, gudgeonFade)),
                 width: 2.0, glow: 0)

        // Major armillary horizon vernier ticks around the stationary meridian cradle.
        for i in 0..<12 {
            let a = Float(i) * (2 * .pi / 12) - .pi / 2
            let dir = SIMD2(cos(a), sin(a))
            let tickIn = Point2D(x: cx + dir.x * (outerR * 0.94), y: cy + dir.y * (outerR * 0.94))
            let tickOut = Point2D(x: cx + dir.x * (outerR * (i % 3 == 0 ? 1.07 : 1.01)),
                                  y: cy + dir.y * (outerR * (i % 3 == 0 ? 1.07 : 1.01)))
            let tickFade = edgeFade(at: tickOut, in: f, margin: margin)
            if tickFade > 0.02 {
                out.line(from: tickIn, to: tickOut,
                         color: HistoryFoundry.brassBright.opacity(deepAlpha(state, i % 3 == 0 ? 0.52 : 0.30) * tickFade),
                         width: i % 3 == 0 ? 1.6 : 0.95, glow: 0)
            }
        }

        // Kinetic Celestial Armillary Sphere meridian & ecliptic rings (tilted 3D ellipses).
        strokeEllipse(&out, center: center, rx: outerR, ry: outerR * 0.38, tilt: 0.41, segments: 28,
                      color: HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.48)), width: 1.7,
                      fadeIn: f, margin: margin)
        strokeEllipse(&out, center: center, rx: outerR * 0.92, ry: outerR * 0.34, tilt: -0.92, segments: 24,
                      color: HistoryFoundry.verdigrisBright.opacity(deepAlpha(state, 0.38)), width: 1.3,
                      fadeIn: f, margin: margin)
        strokeEllipse(&out, center: center, rx: outerR * 0.74, ry: outerR * 0.26, tilt: 0.96, segments: 20,
                      color: blend(HistoryFoundry.copper, HistoryFoundry.amberWarm, energy * 0.55).opacity(deepAlpha(state, 0.40)), width: 1.2,
                      fadeIn: f, margin: margin)

        // Orbital celestial nodes (rigid 3D `spinningPoint` while moving; static brass pearls when still).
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
            let roseR = outerR * 0.80
            let agents = min(4, state.activeAgents)
            for i in 0..<agents {
                let theta = Float(i) * (2 * .pi / Float(max(1, agents)))
                let radius = roseR * 0.46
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

    // MARK: - Layer 1B · Z = -84 · Hub-Centered Rotating Stained-Glass Rose Window

    private static func drawRoseWheel(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 22
        let center = roseCenter(state, in: f)
        let cx = center.x
        let cy = center.y

        // Strictly inscribed inside all four panel margins so full 360° GPU rotation never touches outer edges.
        let maxSafeR = min(min(cx - f.x - margin, f.maxX - cx - margin),
                           min(cy - f.y - margin, f.maxY - cy - margin))
        let availW = state.stripClearanceX > 0 ? (f.width - state.stripClearanceX - margin * 1.4) : (f.width - margin * 2.2)
        let availH = f.height - margin * 2.4
        let outerR = max(32, min(availW * 0.46, availH * 0.25, 114))
        let roseR = max(24, min(outerR * 0.82, maxSafeR))
        guard roseR >= 24 else { return }

        let heat = Float(state.thermalHeat)
        let power = Float(state.powerLoad)
        let energy = SwiftalSharedComponents.clamp01(0.45 * heat + 0.55 * power)
        let pressureTint: ColorRGBA = switch state.memoryPressure {
        case .critical: HistoryFoundry.rustBright
        case .warning: HistoryFoundry.amberWarm
        case .normal, nil: HistoryFoundry.verdigrisBright
        }

        let brassA = deepAlpha(state, 0.46)
        let traceryA = deepAlpha(state, 0.38)
        let glassBase = deepAlpha(state, 0.26 + 0.16 * energy)

        let lancets = 12
        let glassPalette = [
            blend(HistoryFoundry.verdigris, HistoryFoundry.amberWarm, energy * 0.55),
            blend(HistoryFoundry.steamBlue, HistoryFoundry.rustRed, heat * 0.72),
            blend(HistoryFoundry.amber, HistoryFoundry.rustBright, power * 0.50),
            blend(HistoryFoundry.verdigrisBright, pressureTint, state.memoryPressure == nil ? 0 : 0.65)
        ]

        // Concentric open rose tracery rings.
        for (mul, w, c) in [
            (Float(1.00), Float(2.2), HistoryFoundry.brassBright.opacity(brassA)),
            (Float(0.92), Float(1.0), HistoryFoundry.brass.opacity(traceryA)),
            (Float(0.76), Float(1.6), pressureTint.opacity(deepAlpha(state, 0.36))),
            (Float(0.56), Float(1.2), HistoryFoundry.brass.opacity(traceryA)),
            (Float(0.30), Float(1.4), blend(HistoryFoundry.steamBright, HistoryFoundry.amber, energy).opacity(deepAlpha(state, 0.44))),
            (Float(0.14), Float(1.0), HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.46)))
        ] {
            let rr = roseR * mul
            let d = rr * 2
            out.circle(Rect2D(x: cx - rr, y: cy - rr, width: d, height: d), fill: c, ringWidth: w)
        }

        // 12 radial stained-glass mullions + jewel lozenges + outer lancet pearls.
        for i in 0..<lancets {
            let a = Float(i) * (2 * .pi / Float(lancets)) - .pi / 2
            let dir = SIMD2(cos(a), sin(a))
            let innerP = Point2D(x: cx + dir.x * roseR * 0.15, y: cy + dir.y * roseR * 0.15)
            let outerP = Point2D(x: cx + dir.x * roseR, y: cy + dir.y * roseR)
            out.line(from: innerP, to: outerP,
                     color: HistoryFoundry.brass.opacity(traceryA), width: 1.15, glow: 0)

            let midA = a + .pi / Float(lancets)
            let paneC = Point2D(x: cx + cos(midA) * roseR * 0.63, y: cy + sin(midA) * roseR * 0.63)
            let paneTint = glassPalette[i % glassPalette.count]
            let paneR = roseR * 0.125
            diamond(&out, center: paneC, rx: paneR * 0.74, ry: paneR * 1.18,
                    color: paneTint.opacity(min(0.85, glassBase * 1.65)), width: 1.45)
            out.circle(Rect2D(x: paneC.x - paneR * 0.44, y: paneC.y - paneR * 0.44,
                              width: paneR * 0.88, height: paneR * 0.88),
                       fill: paneTint.opacity(min(0.68, glassBase * 1.10)))

            let pearlC = Point2D(x: cx + cos(midA) * roseR * 0.84, y: cy + sin(midA) * roseR * 0.84)
            let pr = roseR * 0.068
            out.circle(Rect2D(x: pearlC.x - pr, y: pearlC.y - pr, width: pr * 2, height: pr * 2),
                       fill: paneTint.opacity(min(0.76, glassBase * 1.50)), ringWidth: 1.1)
        }

        // Inner oculus rosette boss.
        let oculusR = roseR * 0.14
        out.circle(Rect2D(x: cx - oculusR, y: cy - oculusR, width: oculusR * 2, height: oculusR * 2),
                   fill: blend(HistoryFoundry.verdigris, HistoryFoundry.amberWarm, energy).opacity(min(0.70, glassBase * 1.15)))
        out.circle(Rect2D(x: cx - 3.4, y: cy - 3.4, width: 6.8, height: 6.8),
                   fill: HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.62)))
    }

    // MARK: - Layer 2 · Z = -56 · Receding Ironwork Vault, Ring-Gears & Cathedral Truss Arches

    private static func drawVault(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 20
        let leftX = max(f.x + margin, f.x + 14)
        let rightX = min(f.maxX - margin, f.maxX - 16)
        let spine = spineX(state, in: f)
        let bcx = boardCenterX(state, in: f)

        let ironA = deepAlpha(state, 0.36)
        let brassA = deepAlpha(state, 0.28)
        let ribColor = HistoryFoundry.castIron.opacity(ironA)
        let brassRim = HistoryFoundry.brassDark.opacity(brassA)

        // Vertical depth-perspective vanishing chords tied to the chassis side piers and spine.
        let topY = f.y + 42
        let botY = f.maxY - 28
        for x in [leftX + 6, rightX - 6, spine] {
            let inset = (x - f.midX) * 0.08
            let a = Point2D(x: x, y: topY)
            let b = Point2D(x: x - inset * 0.4, y: botY)
            let fade = min(edgeFade(at: a, in: f, margin: margin), edgeFade(at: b, in: f, margin: margin))
            if fade > 0.02 {
                out.line(from: a, to: b, color: ribColor.opacity(ribColor.a * fade), width: 2.2, glow: 0)
            }
        }

        // Twin pointed gothic cathedral truss arches curving cleanly from outer piers toward the spine crown.
        let archBases: [(Float, Float)] = [
            (min(f.maxY - margin - 20, f.y + 215), 96),
            (min(f.maxY - margin - 20, f.y + 485), 118)
        ]
        for (springY, rise) in archBases {
            let apexY = max(f.y + margin + 12, springY - rise)
            let segs = 10
            for side: Float in [-1, 1] {
                let startX = side < 0 ? leftX + 6 : rightX - 6
                let targetX = bcx + side * 6
                var prev = Point2D(x: startX, y: springY)
                for i in 1...segs {
                    let t = Float(i) / Float(segs)
                    // Graceful gothic parabolic profile.
                    let x = startX + (targetX - startX) * t
                    let y = springY - rise * (1 - pow(1 - t, 2.0))
                    let next = Point2D(x: x, y: max(apexY, y))
                    let mid = Point2D(x: (prev.x + next.x) * 0.5, y: (prev.y + next.y) * 0.5)
                    let fade = edgeFade(at: mid, in: f, margin: margin)
                    if fade > 0.02 {
                        out.line(from: prev, to: next, color: ribColor.opacity(ribColor.a * fade), width: 2.4, glow: 0)
                        out.line(from: prev, to: next, color: brassRim.opacity(brassRim.a * fade), width: 0.75, glow: 0)
                    }
                    prev = next
                }
            }
        }

        // Cantilevered X-braced diagonal lattice truss spanning between outer chassis columns and vertical spine.
        let trussStops: [Float] = [101, 210, 325, 404, min(f.maxY - 32, 540)].filter { $0 < f.maxY - margin - 6 }
        for (y0, y1) in zip(trussStops, trussStops.dropFirst()) {
            let spanRight = rightX - 6 - spine
            if spanRight > 64 {
                let a = Point2D(x: spine, y: y0)
                let b = Point2D(x: rightX - 6, y: y1)
                let c = Point2D(x: rightX - 6, y: y0)
                let d = Point2D(x: spine, y: y1)
                out.line(from: a, to: b, color: ribColor.opacity(ribColor.a * 0.72), width: 1.1, glow: 0)
                out.line(from: c, to: d, color: ribColor.opacity(ribColor.a * 0.72), width: 1.1, glow: 0)
                // Central bolted gusset diamond.
                let mid = Point2D(x: (spine + rightX - 6) * 0.5, y: (y0 + y1) * 0.5)
                diamond(&out, center: mid, rx: 4.5, ry: 4.5, color: brassRim, width: 0.9)
            }
        }

        // Lower stationary ring-gear housing in `vault` (upper wheel spins independently on hub-centered `flywheel`).
        let wc = Point2D(x: bcx, y: min(f.height * 0.74, 515))
        let wr = min(f.width * 0.21, 66)
        let speed = Double(state.motionPace)
        let fade = edgeFade(at: wc, in: f, margin: margin)
        if wr >= 26, fade > 0.08 {
            let d = wr * 2
            let inR = wr * 0.74
            out.circle(Rect2D(x: wc.x - wr, y: wc.y - wr, width: d, height: d),
                       fill: ribColor.opacity(ironA * 0.95 * fade), ringWidth: 2.6)
            out.circle(Rect2D(x: wc.x - inR, y: wc.y - inR, width: inR * 2, height: inR * 2),
                       fill: brassRim.opacity(brassA * 1.25 * fade), ringWidth: 1.2)
            for t in 0..<12 {
                let a = Float(t) * (2 * .pi / 12)
                let p0 = Point2D(x: wc.x + cos(a) * wr, y: wc.y + sin(a) * wr)
                let p1 = Point2D(x: wc.x + cos(a) * (wr + 4.2), y: wc.y + sin(a) * (wr + 4.2))
                let tf = edgeFade(at: p1, in: f, margin: margin)
                if tf > 0.04 {
                    out.line(from: p0, to: p1, color: brassRim.opacity(brassA * 1.25 * tf), width: 2.0, glow: 0)
                }
            }
            for s in 0..<6 {
                let a = Float(s) * (.pi / 3)
                out.line(
                    from: Point2D(x: wc.x + cos(a) * 8, y: wc.y + sin(a) * 8),
                    to: Point2D(x: wc.x + cos(a) * inR, y: wc.y + sin(a) * inR),
                    color: ribColor.opacity(ironA * 0.9 * fade),
                    width: 1.9,
                    glow: 0
                )
            }
            out.circle(Rect2D(x: wc.x - 7, y: wc.y - 7, width: 14, height: 14),
                       fill: HistoryFoundry.brass.opacity(deepAlpha(state, 0.42) * fade), ringWidth: 1.3)
            if speed > 0 {
                let rate = speed * 0.12 * (0.55 + 0.45 * state.memoryLoad)
                for p in 0..<2 {
                    let a = Float(p) * .pi
                    out.spinningPoint(
                        SIMD3(cos(a) * wr * 0.86, sin(a) * wr * 0.86, 0),
                        about: wc,
                        axis: SIMD3(0, 0, 1),
                        rate: rate,
                        focalDistance: 500,
                        color: HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.56) * fade),
                        diameter: 2.2
                    )
                }
            }
        }
    }

    // MARK: - Layer 2B · Z = -52 · Hub-Centered Rotating Cathedral Ring-Gear Flywheel

    private static func drawFlywheel(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 22
        let wc = flywheelCenter(state, in: f)
        let maxSafeR = min(min(wc.x - f.x - margin, f.maxX - wc.x - margin),
                           min(wc.y - f.y - margin, f.maxY - wc.y - margin)) - 5
        let wr = max(24, min(f.width * 0.24, 76, maxSafeR))
        guard wr >= 24 else { return }

        let ironA = deepAlpha(state, 0.44)
        let brassA = deepAlpha(state, 0.38)
        let ribColor = HistoryFoundry.castIron.opacity(ironA)
        let brassRim = HistoryFoundry.brass.opacity(brassA)
        let d = wr * 2
        let inR = wr * 0.74
        out.circle(Rect2D(x: wc.x - wr, y: wc.y - wr, width: d, height: d), fill: ribColor, ringWidth: 2.8)
        out.circle(Rect2D(x: wc.x - inR, y: wc.y - inR, width: inR * 2, height: inR * 2), fill: brassRim, ringWidth: 1.3)

        let teeth = 16
        for t in 0..<teeth {
            let a = Float(t) * (2 * .pi / Float(teeth))
            let p0 = Point2D(x: wc.x + cos(a) * wr, y: wc.y + sin(a) * wr)
            let p1 = Point2D(x: wc.x + cos(a) * (wr + 4.4), y: wc.y + sin(a) * (wr + 4.4))
            out.line(from: p0, to: p1, color: brassRim.opacity(min(0.75, brassA * 1.25)), width: 2.2, glow: 0)
        }
        for s in 0..<6 {
            let a = Float(s) * (.pi / 3) + 0.22
            out.line(
                from: Point2D(x: wc.x + cos(a) * 8, y: wc.y + sin(a) * 8),
                to: Point2D(x: wc.x + cos(a) * inR, y: wc.y + sin(a) * inR),
                color: ribColor,
                width: 2.0,
                glow: 0
            )
        }
        out.circle(Rect2D(x: wc.x - 7, y: wc.y - 7, width: 14, height: 14),
                   fill: HistoryFoundry.brassBright.opacity(deepAlpha(state, 0.46)), ringWidth: 1.4)
    }

    // MARK: - Layer 3 · Z = -32 · Tier 2 Art: Copperplate Engravings, Brass Bas-Reliefs & Kinetic Pendulums

    private static func drawGallery(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let margin: Float = 14
        let minX = f.x + max(18, state.stripClearanceX + 8)
        let maxX = f.maxX - 18
        let boardW = maxX - minX
        guard boardW >= 90 else { return }
        let gcx = (minX + maxX) * 0.5
        let tint = metricTint(state.selectedMetric)

        let lineA = deepAlpha(state, 0.40)
        let brightA = deepAlpha(state, 0.52)
        let burin = HistoryFoundry.brass.opacity(lineA)
        let verdigrisLine = HistoryFoundry.verdigrisBright.opacity(deepAlpha(state, 0.34))

        // Vitruvian / Golden-Ratio Astrolabe Engraving centered cleanly in the lower board gallery.
        let astCY = min(f.maxY - 96, f.y + (state.isSettings || state.isMemory ? f.height * 0.52 : 518))
        let astR = min(boardW * 0.34, 72)
        let astC = Point2D(x: gcx, y: astCY)
        let sq = astR * 0.7071

        // Inscribed square & golden-ratio proportion diagonals.
        let sqRect = Rect2D(x: astC.x - sq, y: astC.y - sq, width: sq * 2, height: sq * 2)
        out.chamferRect(sqRect, cut: 2.0, fill: .clear, border: burin.opacity(burin.a * 0.78), borderWidth: 0.9)
        out.line(from: Point2D(x: sqRect.x, y: sqRect.y), to: Point2D(x: sqRect.maxX, y: sqRect.maxY),
                 color: burin.opacity(burin.a * 0.52), width: 0.75, glow: 0)
        out.line(from: Point2D(x: sqRect.maxX, y: sqRect.y), to: Point2D(x: sqRect.x, y: sqRect.maxY),
                 color: burin.opacity(burin.a * 0.52), width: 0.75, glow: 0)

        // Nested phi concentric astrolabe circles.
        let phi: Float = 0.618
        for (r, c, w) in [
            (astR, burin, Float(1.2)),
            (astR * phi, tint.opacity(brightA * 0.75), Float(1.0)),
            (astR * phi * phi, verdigrisLine, Float(0.9))
        ] {
            out.circle(Rect2D(x: astC.x - r, y: astC.y - r, width: r * 2, height: r * 2), fill: c, ringWidth: w)
        }
        // Cardinal vernier crosshairs & copperplate tick marks.
        for i in 0..<16 {
            let a = Float(i) * (2 * .pi / 16)
            let isCard = i.isMultiple(of: 4)
            let inner = astR * (isCard ? 0.80 : 0.90)
            out.line(
                from: Point2D(x: astC.x + cos(a) * inner, y: astC.y + sin(a) * inner),
                to: Point2D(x: astC.x + cos(a) * (astR * 1.03), y: astC.y + sin(a) * (astR * 1.03)),
                color: (isCard ? tint.opacity(brightA * 0.8) : burin),
                width: isCard ? 1.2 : 0.7,
                glow: 0
            )
        }

        // Roman-Industrial spandrel arches tucked beneath the upper cross-girder (`y = 101`) & divider (`y = 404`).
        let girders: [Float] = [101, 404].filter { $0 < f.maxY - 64 }
        for gy in girders {
            let archSpan = min(boardW * 0.44, 118)
            for side: Float in [-1, 1] {
                let startX = gcx + side * (archSpan * 0.16)
                let endX = gcx + side * archSpan
                let p0 = Point2D(x: startX, y: gy + 2)
                let p1 = Point2D(x: endX, y: gy + 2)
                let pMid = Point2D(x: (startX + endX) * 0.5, y: gy + 22)
                if edgeFade(at: p1, in: f, margin: margin) > 0.08 {
                    out.line(from: p0, to: pMid, color: burin.opacity(burin.a * 0.75), width: 0.9, glow: 0)
                    out.line(from: pMid, to: p1, color: burin.opacity(burin.a * 0.75), width: 0.9, glow: 0)
                    // Small engraved brass bas-relief medallion at each spandrel shoulder.
                    let mr: Float = 5.5
                    out.circle(Rect2D(x: pMid.x - mr, y: pMid.y - mr, width: mr * 2, height: mr * 2),
                               fill: burin.opacity(lineA * 0.95), ringWidth: 0.9)
                    out.circle(Rect2D(x: pMid.x - 1.8, y: pMid.y - 1.8, width: 3.6, height: 3.6),
                               fill: tint.opacity(brightA * 0.8))
                }
            }
        }

        // Kinetic polyhedral plumb-bobs / pendulums suspended from actual cross-shafts.
        let bobAnchors: [(Point2D, Float, ColorRGBA)] = [
            (Point2D(x: minX + boardW * 0.14, y: 101), 46, HistoryFoundry.amberWarm),
            (Point2D(x: maxX - boardW * 0.14, y: 101), 54, HistoryFoundry.verdigrisBright),
            (Point2D(x: maxX - boardW * 0.18, y: min(404, f.maxY - 96)), 38, tint)
        ]
        let speed = Double(state.motionPace)
        for (idx, item) in bobAnchors.enumerated() {
            let (pivot, dropLen, accent) = item
            guard pivot.y + dropLen < f.maxY - 24 else { continue }
            let bobC = Point2D(x: pivot.x, y: pivot.y + dropLen)
            out.line(from: pivot, to: Point2D(x: bobC.x, y: bobC.y - 8),
                     color: burin.opacity(burin.a * 0.9), width: 0.9, glow: 0)
            out.circle(Rect2D(x: pivot.x - 2.2, y: pivot.y - 2.2, width: 4.4, height: 4.4),
                       fill: HistoryFoundry.brass.opacity(brightA))
            // Faceted octahedral plumb-bob wireframe.
            diamond(&out, center: bobC, rx: 5.5, ry: 9.0, color: HistoryFoundry.brassBright.opacity(brightA), width: 1.0)
            out.line(from: Point2D(x: bobC.x - 5.5, y: bobC.y), to: Point2D(x: bobC.x + 5.5, y: bobC.y),
                     color: accent.opacity(brightA * 0.9), width: 0.85, glow: 0)
            if speed > 0 {
                // Rotating facet bead + gentle vertical bob sheen (`spinningPoint`/`flowPoint` only).
                out.spinningPoint(
                    SIMD3(5.2, 0, 0),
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

    // MARK: - Layer 4 · Z = -10 · Tier 3 Art: Miniature Cloisonné Enamel Framed Artworks

    private enum EnamelMotif { case astronomical, botanical, geometric, sunburst }

    private static func drawAlcoves(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
        let compact = f.width < 344
        let aScale = alcoveAlpha(state, 1.0)
        let speed = Double(state.motionPace)
        let glintRate = speed * (0.14 + 0.18 * Double(state.strainScore) / 100.0)

        // 1. Top title corner brass bosses (zero text overlap — hug outer corners of top girder).
        let bossSize: Float = compact ? 10 : 12
        drawEnamelPlaque(
            &out,
            Rect2D(x: f.x + 12 - bossSize * 0.5, y: f.y + 66 - bossSize * 0.5, width: bossSize, height: bossSize),
            motif: .astronomical, alpha: aScale, glintRate: glintRate, phase: 0.1
        )
        drawEnamelPlaque(
            &out,
            Rect2D(x: f.maxX - 14 - bossSize * 0.5, y: f.y + 66 - bossSize * 0.5, width: bossSize, height: bossSize),
            motif: .sunburst, alpha: aScale, glintRate: glintRate, phase: 0.35
        )

        // 2. Stage-edge flanking spandrels: vertical cloisonné lancets at >=344pt, compact corner bosses at 320pt.
        if !compact {
            let lancetW: Float = 8.5
            let lancetH: Float = 52
            let sy = f.y + 188
            if sy + lancetH < f.maxY - 80 {
                drawEnamelPlaque(
                    &out, Rect2D(x: f.x + 8, y: sy, width: lancetW, height: lancetH),
                    motif: .botanical, alpha: aScale * 0.92, glintRate: glintRate, phase: 0.2
                )
                drawEnamelPlaque(
                    &out, Rect2D(x: f.maxX - 10 - lancetW, y: sy, width: lancetW, height: lancetH),
                    motif: .geometric, alpha: aScale * 0.92, glintRate: glintRate, phase: 0.65
                )
            }
        } else {
            let cSize: Float = 9
            drawEnamelPlaque(
                &out, Rect2D(x: f.x + 7.5, y: f.y + 101 - cSize * 0.5, width: cSize, height: cSize),
                motif: .botanical, alpha: aScale * 0.88, glintRate: glintRate, phase: 0.2
            )
            drawEnamelPlaque(
                &out, Rect2D(x: f.maxX - 18.5, y: f.y + 101 - cSize * 0.5, width: cSize, height: cSize),
                motif: .geometric, alpha: aScale * 0.88, glintRate: glintRate, phase: 0.65
            )
        }

        // 3. Lower divider medallion anchored cleanly at the spine-to-divider boss (`y = 404`)
        // plus an exposed SYS-visible right-edge enamel escutcheon beside the memory rail (`y = 374`).
        if f.height > 460 {
            let sx = spineX(state, in: f)
            let medR: Float = compact ? 6.5 : 8.0
            drawEnamelPlaque(
                &out, Rect2D(x: sx - medR, y: f.y + 404 - medR, width: medR * 2, height: medR * 2),
                motif: .astronomical, alpha: aScale * 0.96, glintRate: glintRate, phase: 0.48
            )
            if !state.isSettings && !state.isMemory && !compact {
                let badge: Float = 11.5
                drawEnamelPlaque(
                    &out, Rect2D(x: f.maxX - 16 - badge * 0.5, y: f.y + 372 - badge * 0.5, width: badge, height: badge),
                    motif: .sunburst, alpha: aScale * 0.98, glintRate: glintRate, phase: 0.56
                )
            }
        }

        // 4. Footer stop plates along the lower chassis girder (`y = h - 32`).
        let fy = f.maxY - 32
        let fw: Float = compact ? 10 : 12
        drawEnamelPlaque(
            &out, Rect2D(x: f.x + 12 - fw * 0.5, y: fy - fw * 0.5, width: fw, height: fw),
            motif: .geometric, alpha: aScale * 0.92, glintRate: glintRate, phase: 0.72
        )
        drawEnamelPlaque(
            &out, Rect2D(x: f.maxX - 14 - fw * 0.5, y: fy - fw * 0.5, width: fw, height: fw),
            motif: .botanical, alpha: aScale * 0.92, glintRate: glintRate, phase: 0.90
        )
    }

    private static func drawEnamelPlaque(
        _ out: inout PrimitiveEmitter,
        _ rect: Rect2D,
        motif: EnamelMotif,
        alpha: Float,
        glintRate: Double,
        phase: Float
    ) {
        let field: ColorRGBA
        let inlay: ColorRGBA
        let spark: ColorRGBA
        switch motif {
        case .astronomical:
            field = HistoryFoundry.steamBlue
            inlay = HistoryFoundry.brassBright
            spark = HistoryFoundry.ivory
        case .botanical:
            field = HistoryFoundry.verdigris
            inlay = HistoryFoundry.verdigrisBright
            spark = HistoryFoundry.brassBright
        case .geometric:
            field = HistoryFoundry.walnut
            inlay = HistoryFoundry.amberWarm
            spark = HistoryFoundry.brassBright
        case .sunburst:
            field = HistoryFoundry.rustRed
            inlay = HistoryFoundry.amber
            spark = HistoryFoundry.ivory
        }

        // Outer gilded brass escutcheon frame + recessed enamel well.
        out.chamferRect(rect.expanded(0.9), cut: 2.0,
                        fill: HistoryFoundry.sootCharcoal.opacity(0.92 * alpha),
                        border: HistoryFoundry.brassBright.opacity(0.88 * alpha),
                        borderWidth: 1.0)
        let inner = rect.expanded(-1.2)
        guard inner.width >= 3, inner.height >= 3 else { return }
        out.roundedRect(inner, fill: field.opacity(0.82 * alpha), cornerRadius: 1.2,
                        border: HistoryFoundry.brass.opacity(0.55 * alpha), borderWidth: 0.6)

        let c = Point2D(x: inner.midX, y: inner.midY)
        let rx = inner.width * 0.36
        let ry = inner.height * 0.36
        switch motif {
        case .astronomical:
            let cr = min(rx, ry)
            out.circle(Rect2D(x: c.x - cr, y: c.y - cr, width: cr * 2, height: cr * 2),
                       fill: inlay.opacity(0.85 * alpha), ringWidth: 0.85)
            out.circle(Rect2D(x: c.x - 1.1, y: c.y - 1.1, width: 2.2, height: 2.2),
                       fill: spark.opacity(0.92 * alpha))
        case .botanical:
            diamond(&out, center: c, rx: rx * 0.85, ry: ry * 0.95, color: inlay.opacity(0.82 * alpha), width: 0.85)
            out.line(from: Point2D(x: c.x, y: inner.y + 1.5), to: Point2D(x: c.x, y: inner.maxY - 1.5),
                     color: spark.opacity(0.75 * alpha), width: 0.7, glow: 0)
        case .geometric:
            diamond(&out, center: c, rx: rx, ry: ry, color: inlay.opacity(0.88 * alpha), width: 0.9)
            out.circle(Rect2D(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4),
                       fill: spark.opacity(0.84 * alpha))
        case .sunburst:
            for k in 0..<4 {
                let a = Float(k) * (.pi / 4)
                let rr = min(rx, ry) * 1.1
                out.line(
                    from: Point2D(x: c.x - cos(a) * rr, y: c.y - sin(a) * rr),
                    to: Point2D(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr),
                    color: inlay.opacity(0.86 * alpha),
                    width: 0.85,
                    glow: 0
                )
            }
            out.circle(Rect2D(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4),
                       fill: spark.opacity(0.95 * alpha))
        }

        // Glinting enamel glass catch-light (`flowPoint` when animated, crisp static streak when still).
        if glintRate > 0 {
            out.flowPoint(
                at: c,
                travel: SIMD2<Float>(inner.width * 0.45, -inner.height * 0.45),
                rate: Float(glintRate),
                phase: phase,
                color: spark.opacity(0.55 * alpha),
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

    // MARK: - Layer 5 · Z = -4 · Twin Recessed Brass Bridge-Shutter Flanges & Clutch Linkage Bars

    private static func drawShutter(_ state: HistoryDepthState, in f: Rect2D, _ out: inout PrimitiveEmitter) {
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
