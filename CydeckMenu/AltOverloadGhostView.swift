import Foundation
import Swiftal
import simd

/// High-load Blackwall breach apparition reusing `Alt.glb` (`UpdateRelief.study` / `UpdateRelief.handsUnlit`)
/// strictly on a background depth plane (`z = -18` in Main Panel, behind cutaway in X-Ray HUD).
///
/// Hard boundaries against software-update visuals (`CYDECK_LOAD_VFX_SPEC.md` §7.1):
/// 1. No cube (`update.cube`), no `ParticleAttraction`, no `update.install` hit region, `interactive == false`.
/// 2. Distinct identifiers (`overload.altRelief`, `overload.altGhost`, `overload.altFigure`) — never mounted while
///    an update is active.
/// 3. Void-preserving crimson-only glyph relief (`glyphSurfaceOpacity = nil`, zero blue cube reflection).
/// 4. Background depth plane behind `z = 0` telemetry cards (`z = -18` with `0.65×` hover parallax).
struct AltOverloadGhostView: SwiftalView {
    static let viewportID = "overload.altRelief"
    static let ghostLayerID = "overload.altGhost"
    static let meshID = "overload.altFigure"

    static let hudViewportID = "overload.hudAltRelief"
    static let hudGhostLayerID = "overload.hudAltGhost"
    static let hudMeshID = "overload.hudAltFigure"

    static let panelZ: Float = -18
    static let parallaxScale: Float = 0.65

    let budget: AltGhostBudget
    let size: Size2D
    let options: DisplayOptions
    let animated: Bool
    var compact: Bool = false

    /// Zero-parallax rest transform of the `z = -18` ghost surface in the Main Panel.
    static func panelSurfaceTransform(size: Size2D, opacity: Float,
                                      dx: Float = 0, dy: Float = 0) -> Transform3D {
        let center = SIMD2(size.width, size.height) * 0.5
        let d = PanelSpatial.distance(panelHeight: size.height)
        var t = PanelSpatial.plane(z: panelZ, pivot: center, center: center, distance: d, opacity: opacity)
        t.translation.x += dx
        t.translation.y += dy
        t.interactive = false
        return t
    }

    /// GPU-only `SpatialTransition` driving subliminal flicker, Stage 3 breathing, Stage 4 breach pulse,
    /// or Stage 3/4 → 0/1 upward dissolve (`0` layout passes, `0` main-thread timers).
    static func panelTransition(for budget: AltGhostBudget, size: Size2D,
                                startTime: Double) -> SpatialTransition? {
        guard budget.isMounted else { return nil }
        switch budget.mode {
        case .none:
            return nil
        case .subliminalFlicker:
            // Mode A: 0.40 s flicker from peak opacity + 3 pt horizontal phase shift back to 0.
            let from = panelSurfaceTransform(size: size, opacity: budget.peakOpacity, dx: 3, dy: 0)
            let to = panelSurfaceTransform(size: size, opacity: 0, dx: 0, dy: 0)
            return SpatialTransition(
                id: ghostLayerID, from: from, to: to,
                timeline: GPUTimeline(startTime: startTime, duration: Float(OverloadSpikeEvent.altFlickerDuration),
                                      curve: .easeOut))
        case .deepBleed:
            // Mode B: calm 0.6 Hz GPU breathing (0.10–0.22 scaled by ICE).
            let low = max(0.06, budget.baseOpacity * 0.68)
            let from = panelSurfaceTransform(size: size, opacity: low)
            let to = panelSurfaceTransform(size: size, opacity: budget.peakOpacity)
            return SpatialTransition(
                id: ghostLayerID, from: from, to: to,
                timeline: GPUTimeline(startTime: startTime, duration: 1.67, curve: .easeInOut, repeats: true))
        case .breach:
            // Mode C: 0.60 s entry pulse (`peakOpacity -> baseOpacity`) settling into breach hold.
            let from = panelSurfaceTransform(size: size, opacity: budget.peakOpacity)
            let to = panelSurfaceTransform(size: size, opacity: budget.baseOpacity)
            return SpatialTransition(
                id: ghostLayerID, from: from, to: to,
                timeline: GPUTimeline(startTime: startTime, duration: Float(OverloadSpikeEvent.altBreachPulseDuration),
                                      curve: .easeOut))
        case .dissolving:
            // Echo Dissolve: 1.5 s fade to 0 opacity with -6 pt upward drift.
            let from = panelSurfaceTransform(size: size, opacity: budget.peakOpacity, dx: 0, dy: 0)
            let to = panelSurfaceTransform(size: size, opacity: 0, dx: 0, dy: -6)
            return SpatialTransition(
                id: ghostLayerID, from: from, to: to,
                timeline: GPUTimeline(startTime: startTime, duration: Float(OverloadDynamics.altDissolveDuration),
                                      curve: .easeOut))
        }
    }

    var body: some SwiftalView {
        if compact {
            return AnySwiftalView(hudBody)
        }
        return AnySwiftalView(panelBody)
    }

    /// Frames Alt behind the hardware cutaway so her crimson glyph crown looms above/beside the chassis
    /// and her face/neck read crisply through the translucent glass corridor between cutaway and inspector.
    static func placement(_ size: Size2D) -> (focus: SIMD2<Float>, spread: Float, scale: Float) {
        let spread = min(size.width * 1.48, size.height * 0.78)
        return (SIMD2(size.width * 0.5, size.height * 0.40), spread, max(0.5, spread / 150))
    }

    private var panelBody: some SwiftalView {
        let geometry = UpdateRelief.overloadStudyGeometry
        let (focus, spread, scale) = Self.placement(size)
        // Compress Z relief depth so the entire bust stays strictly inside `z ∈ [-22, -15]` behind `anatomy.core`
        // (`z = -12`) and `panel.focal` (`z = 0`), preserving hair/shoulder depth ordering while never occluding cards.
        let zScale: Float = 0.10
        let placement = Transform3D(
            translation: SIMD3<Float>(focus.x + geometry.pivot.x * (scale - 1),
                                      focus.y + geometry.pivot.y * (scale - 1),
                                      geometry.pivot.z * (zScale - 1)),
            scale: SIMD3<Float>(scale, scale, zScale), interactive: false)
        // Exact same perspective `near/far` as `PanelSpatial.panelCamera(size)` so depth buffer values strictly satisfy:
        // `panel.focal` (z = 0, ~0.9524) < `anatomy.core` (z = -12, ~0.9530) < `overload.altFigure` (z <= -15, >= 0.9531).
        let camera = PanelSpatial.panelCamera(size)
        let initialOpacity: Float = budget.mode == .subliminalFlicker ? 0 : budget.baseOpacity
        let surfaceTransform = Self.panelSurfaceTransform(size: size, opacity: initialOpacity)
        let density = budget.glyphDensity
        let tremorActivity = budget.tremorActivity
        let tremorIntensity = budget.tremorIntensity
        let runMotion = animated && !options.reduceMotion
        return Viewport3D(id: Self.viewportID, camera: camera, depthBuffer: .enabled) {
            Surface3D(id: Self.ghostLayerID, transform: surfaceTransform) {
                Scene3D(id: Self.meshID, transform: placement) { _ in
                    var mesh = geometry.mesh
                    mesh.reliefInk = .anchoredGlyphs(
                        center: focus,
                        unit: max(1.12, spread * (1.50 / 604)) * 0.5,
                        amount: density,
                        animated: runMotion)
                    // Void-preserving: 100% transparent gaps between red glyphs (no update surface backing).
                    mesh.reliefInk?.glyphSurfaceOpacity = nil
                    mesh.reliefInk?.glyphMotion = .tremor(activity: tremorActivity, intensity: tremorIntensity)
                    return mesh
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var hudBody: some SwiftalView {
        let geometry = UpdateRelief.overloadHandsGeometry
        let spread = min(size.width, size.height) * 1.42
        let scale = max(0.25, spread / 150)
        let focus = SIMD2<Float>(size.width * 0.5, size.height * 0.48)
        let placement = Transform3D(
            translation: SIMD3<Float>(focus.x, focus.y, 0) + geometry.pivot * (scale - 1),
            scale: .init(repeating: scale), interactive: false)
        var camera = Camera3D.standard2D(viewport: size, fovDegrees: 12)
        camera.orthographic = true
        camera.near = max(0.1, camera.distance - geometry.depth.upperBound * scale - 1)
        camera.far = camera.distance - geometry.depth.lowerBound * scale + 1
        let surfaceTransform = Transform3D(opacity: budget.hudOpacity, interactive: false)
        let density = budget.glyphDensity
        let tremorActivity = budget.tremorActivity
        let tremorIntensity = budget.tremorIntensity
        let runMotion = animated && !options.reduceMotion
        return Viewport3D(id: Self.hudViewportID, camera: camera, depthBuffer: .enabled) {
            Surface3D(id: Self.hudGhostLayerID, transform: surfaceTransform) {
                Scene3D(id: Self.hudMeshID, transform: placement) { _ in
                    var mesh = geometry.mesh
                    mesh.reliefInk = .anchoredGlyphs(
                        center: focus,
                        unit: max(1.0, spread * (1.42 / 604)) * 0.5,
                        amount: density,
                        animated: runMotion)
                    mesh.reliefInk?.glyphSurfaceOpacity = nil
                    mesh.reliefInk?.glyphMotion = .tremor(activity: tremorActivity, intensity: tremorIntensity)
                    return mesh
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
