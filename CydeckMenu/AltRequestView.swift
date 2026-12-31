import Foundation
import Swiftal
import simd

/// Alt's hands on the anatomy stage.
struct AltHands {
    /// The origin of the relief, and points for each relief unit.
    var center: SIMD2<Float>, unit: Float
    /// Between the palms, in relief units.
    var palms: SIMD2<Float>
    var places: [UpdateRelief.LitPlace]

    func point(_ p: SIMD2<Float>) -> SIMD2<Float> { center + p * unit }
    var light: SIMD2<Float> { point(palms) }
}

/// Alt's two open hands below the Mac cutaway while she carries a request (`CYDECK_LOAD_VFX_SPEC.md` §7.3). They stay
/// still. No cube, no tremor and no light of their own.
struct AltRequestView: SwiftalView {
    /// One layer brings her and one takes her away, because the request and its answer often come in one look and a layer
    /// plays one movement at a time.
    static let comesID = "request.altComes", goesID = "request.altGoes", meshID = "request.altHands"
    static let z: Float = -18
    /// The height of the relief origin on the stage.
    private static let height: Float = 132
    /// The hands alone are small, so they are stronger than the figure of the overload. `.damp` dims them as it dims that.
    static func opacity(_ ice: ICEShieldLevel) -> Float { ice == .damp ? 0.42 : 0.55 }

    let alt: UpdateRelief.OpenHands
    let geo: AnatomyStageGeometry
    let distance: Float
    let opacity: Float

    /// Points for each relief unit. In a narrow panel the hands are smaller, so that both wrists end between the cards.
    private static func unit(_ geo: AnatomyStageGeometry) -> Float {
        min(2.8, geo.schematic.width / 2 / UpdateRelief.OpenHands.wrist.upperBound)
    }

    static func hands(_ alt: UpdateRelief.OpenHands, on geo: AnatomyStageGeometry) -> AltHands {
        AltHands(center: SIMD2(geo.schematic.midX, height), unit: unit(geo), palms: SIMD2(UpdateRelief.OpenHands.palms.x, UpdateRelief.OpenHands.palms.y),
                 places: alt.lit)
    }

    /// The hands of the overload ghost, which stands in the panel and not on the stage.
    static func ghostHands(_ alt: UpdateRelief.OpenHands, panel: Size2D) -> AltHands {
        let place = AltOverloadGhostView.placement(panel)
        return AltHands(center: place.focus - SIMD2(Float(S.panelInset), MorphTargets.stageTop), unit: place.scale,
                        palms: SIMD2(UpdateRelief.OpenHands.ghostPalms.x, UpdateRelief.OpenHands.ghostPalms.y), places: alt.ghostLit)
    }

    /// False for a chassis that covers her hands (Mac Pro).
    static func fits(_ geo: AnatomyStageGeometry) -> Bool {
        geo.board.maxY < height + UpdateRelief.OpenHands.palms.y * unit(geo) - 3
    }

    /// Behind the core plane of the cutaway. The size on screen does not change.
    private static func plane(_ geo: AnatomyStageGeometry, distance: Float, opacity: Float) -> Transform3D {
        var plane = PanelSpatial.plane(z: z, pivot: geo.center, center: geo.center, distance: distance, opacity: opacity)
        plane.interactive = false
        return plane
    }

    /// She comes at `since` and goes at `until`, on the GPU clock.
    static func transitions(since: Double, until: Double, geo: AnatomyStageGeometry, distance: Float,
                            opacity: Float) -> [SpatialTransition] {
        let here = plane(geo, distance: distance, opacity: opacity)
        let gone = plane(geo, distance: distance, opacity: until.isFinite ? 0 : opacity)
        let time = Float(AgentRequestMarks.fade)
        return [SpatialTransition(id: comesID, from: Transform3D(opacity: 0, interactive: false), to: Transform3D(interactive: false),
                                  timeline: GPUTimeline(startTime: since, duration: time)),
                SpatialTransition(id: goesID, from: here, to: gone,
                                  timeline: GPUTimeline(startTime: until.isFinite ? until : since, duration: time))]
    }

    var body: some SwiftalView {
        let hands = Self.hands(alt, on: geo), focus = hands.center, unit = hands.unit, flat: Float = 0.1
        let placement = Transform3D(
            translation: SIMD3(focus.x + alt.pivot.x * (unit - 1), focus.y + alt.pivot.y * (unit - 1),
                               alt.pivot.z * (flat - 1)),
            scale: SIMD3(unit, unit, flat), interactive: false)
        return Surface3D(id: Self.goesID, transform: Self.plane(geo, distance: distance, opacity: opacity)) {
            // She is hidden until the host plays `transitions`.
            Surface3D(id: Self.comesID, transform: Transform3D(opacity: 0, interactive: false)) {
                Scene3D(id: Self.meshID, transform: placement) { _ in
                    var mesh = alt.mesh
                    mesh.reliefInk = .anchoredGlyphs(center: focus, unit: 0.75, amount: 0.94, animated: false)
                    mesh.reliefInk?.glyphSurfaceOpacity = 1
                    return mesh
                }
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
    }
}

extension SwiftalPanelState {
    /// What brings Alt in at `since` and takes her out at `until`.
    func altTransitions(since: Double, until: Double) -> [SpatialTransition] {
        AltRequestView.transitions(since: since, until: until, geo: AnatomyStageGeometry(layout: anatomyLayout, width: contentWidth),
                                   distance: PanelSpatial.distance(panelHeight: Float(size.height)),
                                   opacity: AltRequestView.opacity(data.screen.iceShield))
    }
}
