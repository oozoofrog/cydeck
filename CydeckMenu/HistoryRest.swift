import Foundation
import Swiftal
import simd

/// The drive pace travels in layer ids, so `HistoryDrive` learns the Low-Load state from the scene alone:
/// `….shafts` / `….live` run at the nominal speed, `….shafts.pace.<n>` / `….live.pace.<n>` run at the speed
/// of `LoadPace` level `n`, and `….still` is locked.
enum HistoryPace {
    static func id(_ prefix: String, reduced: Bool, pace: Int, live: String) -> String {
        if reduced { return prefix + "still" }
        return pace == LoadPace.nominal ? prefix + live : prefix + live + ".pace." + String(pace)
    }

    /// The id without its pace level, and the level. `nil` for an id that carries none.
    static func pace(_ id: String) -> (key: String, level: Int)? {
        guard let range = id.range(of: ".pace.", options: .backwards),
              let level = Int(id[range.upperBound...]) else { return nil }
        return (String(id[..<range.lowerBound]), level)
    }
}

extension DisplayOptions {
    /// Drive pace level of the Deus Ex works. A locked train carries none.
    var historyPace: Int { still ? LoadPace.nominal : pace }

    var restPose: HistoryRestPawl.Pose { still ? .brake : .lifted }
}

/// Low-Load rest pawl. One brass part gives the locked train a visible mechanical cause:
/// - `lifted`: parked `14°` clear of the teeth while the train runs, at any speed;
/// - `brake`: seated and red-faced under stasis (the `offline` brake language of the update bay).
///
/// The works are procedural and the dies cover most of them, so the pawl mounts on the wheel whose rim is
/// most exposed between the component footprints. Its tooth rests on the upper right of that rim, as a
/// gravity ratchet does.
struct HistoryRestPawl: SwiftalView {
    enum Pose: Equatable, Sendable { case lifted, brake }

    struct Mount: Equatable, Sendable {
        let pivot: Point2D
        /// Reference radius of the pawl mesh in points.
        let scale: Float
        let depth: Float
    }

    static let upID = "dem.rest.up"
    static let meshID = "dem.rest.mesh"
    /// The tooth sits left of its pivot on the upper rim, so a positive turn swings it up and clear.
    static let liftRadians: Float = HistoryPlacement.brakeEngageRadians

    let pose: Pose
    let size: Size2D
    let mount: Mount
    var contrast = false
    /// Scopes the ids inside the Transformer flight, where `HistoryDrive` stands down.
    var idPrefix = ""

    static func mount(wheels: [HistoryGearTrain.Wheel], center c: Point2D, unit: Float, size: Size2D,
                      footprints: [Rect2D]) -> Mount? {
        var best: (score: Int, teeth: Int, mount: Mount)?
        for wheel in wheels {
            let r = unit * (Float(wheel.teeth) + HistoryTooth.tip)
            let scale = max(r, 24)
            let reach = max(14, scale * 0.48) * 0.94
            let hub = Point2D(x: c.x + unit * wheel.center.x, y: c.y + unit * wheel.center.y)
            for degrees in stride(from: Float(-70), through: -10, by: 15) {
                let a = degrees * .pi / 180
                let tip = Point2D(x: hub.x + r * 0.95 * cos(a), y: hub.y + r * 0.95 * sin(a))
                var score = 0
                for step in 0...4 {
                    let point = Point2D(x: tip.x + (reach + 3) * Float(step) / 4, y: tip.y)
                    let inside = point.x > 6 && point.x < size.width - 6 && point.y > 6 && point.y < size.height - 6
                    if inside && !footprints.contains(where: { $0.expanded(3).contains(point) }) { score += 1 }
                }
                if best == nil || (score, wheel.teeth) > (best!.score, best!.teeth) {
                    best = (score, wheel.teeth, Mount(pivot: Point2D(x: tip.x + reach, y: tip.y), scale: scale,
                                                      depth: -43 + wheel.zOffset + 6))
                }
            }
        }
        return best?.mount
    }

    var body: some SwiftalView {
        let pivot = mount.pivot
        let anchor = SIMD3(pivot.x / max(1, size.width), pivot.y / max(1, size.height), 0)
        let open: Float = pose == .lifted ? Self.liftRadians : 0
        let scale = mount.scale, pose = pose, contrast = contrast
        return Surface3D(id: idPrefix + Self.upID, transform: Transform3D(translation: SIMD3(0, 0, mount.depth),
                                                                          rotationEuler: SIMD3(0, 0, open),
                                                                          anchor: anchor, interactive: false)) {
            Scene3D(id: idPrefix + Self.meshID) { f in
                HistoryMechanism.brakePawl(at: Point2D(x: f.x + pivot.x, y: f.y + pivot.y), radius: scale,
                                           engaged: pose == .brake, contrast: contrast)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }
}

extension SwiftalMacSchematic {
    /// Board footprints of every die, fan and core meter: what hides the works behind them.
    func historyFootprints(in size: Size2D) -> [Rect2D] {
        let map = layout.transform(in: CGSize(width: CGFloat(size.width), height: CGFloat(size.height)))
        let dies = MetricID.allCases.compactMap { layout.components[$0]?.first }
        let meters = layout.historyBoard?.clusters ?? []
        return (dies + layout.fans + meters).map { Rect2D($0.applying(map)) }
    }
}
