import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders the transformed full-caliber bespoke B2 watch machine (`CPU`, `MEM`, `GPU`, `SSD`, `NET`, `BAT`/`PWR`)
/// in-place inside the fixed `258 × 248 pt` DEM watch stage (`280 pt` window ±0 px).
/// Composes 12 fixed bounded articulated rigid-body `Surface3D` sub-assemblies (`hatch`, `chassis`, `seed`, `busA`,
/// `busB`, `stage(0..4)`, `link`, `crown`) so each subsystem deploys along its own real mechanical tracks with exact
/// `scale == .one`, `opacity == 1`, `rotation == .zero`, zero layout passes, and zero timers.
/// Clicking anywhere on the transformed caliber returns immediately to the main watch with `0 pt` mouse travel.
struct HistoryProcessBayView: SwiftalView {
    let bay: HistoryBayState
    let board: HistoryBoard
    let readings: CutawayReadings
    let snapshot: ZoneProcessSnapshot
    let pressure: Double?
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    var splitCaliber: Bool = false
    var integralBackSkeleton: Bool = false
    let onClose: @Sendable () -> Void

    private var geometry: HistoryProcessBayGeometry {
        HistoryProcessBayGeometry(zone: bay.zone, board: board)
    }

    private var stageSize: Size2D { HistoryProcessBayGeometry.expandedStageSize }
    private var rows: [ZoneProcessRow] { snapshot.rows(for: bay.zone.zoneProcessMetric) }
    private var zoneLoad: Double { HistoryPhysicalLoad.drive(bay.zone, readings) }

    var body: some SwiftalView {
        let g = geometry
        let size = stageSize
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let still = options.still
        let load = zoneLoad
        let zone = bay.zone
        let machineRows = rows
        let hasBattery = readings.hasBattery
        let readings = self.readings
        let pressure = self.pressure
        let isPrimed = snapshot.isPrimed
        let focused = focusedID == "history.bay.close"
        let useSocketFallback = zone == .network && (snapshot.networkSocketFallback || machineRows.contains(where: \.isSocketFallback))
        let markerID = HistoryProcessBayDrive.markerID(zone: zone, phase: bay.phase)
        let frame = HistoryCaliberMachines.frame
        let crown = HistoryCaliberMachines.crownRect

        let splitCaliber = self.splitCaliber
        let integralBackSkeleton = self.integralBackSkeleton

        func draw(_ part: HistoryCaliberMachines.Part) -> @Sendable (inout PrimitiveEmitter) -> Void {
            if integralBackSkeleton {
                switch part {
                case .busB, .busA, .seed:
                    return { _ in }
                case .chassis, .stage:
                    break
                }
            }
            return { out in
                HistoryCaliberMachines.drawPart(
                    &out,
                    part: part,
                    zone: zone,
                    rows: machineRows,
                    readings: readings,
                    pressure: pressure,
                    isPrimed: isPrimed,
                    socketsFallback: useSocketFallback,
                    still: still,
                    contrast: contrast,
                    lowPower: lowPower,
                    splitCaliber: splitCaliber
                )
            }
        }

        return L10n.withLocale(language.rawValue) {
            let titleText = HistoryProcessBayMechanisms.zoneTitle(zone, hasBattery: hasBattery)
                + " · " + HistoryProcessBayMechanisms.mechanismSubtitle(zone, hasBattery: hasBattery)
            return ZStack(alignment: .topLeading) {
                // 1. 9 o'clock & 3 o'clock Gimbal Cradle trunnion locking clamps behind the mainplate.
                bayLayer(.link, g, still: still) { out in
                    HistoryCaliberMachines.drawCaliberClamps(&out, zone: zone, load: load,
                                                             contrast: contrast, lowPower: lowPower)
                }
                // 2. Recessed octagonal watch mainplate & movement cavity.
                bayLayer(.chassis, g, still: still, draw(.chassis))
                // 3. Secondary structural anchor / right mechanical wing (already bolted to leaf backs when integralBackSkeleton).
                bayLayer(.busB, g, still: still, draw(.busB))
                // 4. Primary transmission / left mechanical wing (already bolted to leaf backs when integralBackSkeleton).
                bayLayer(.busA, g, still: still, draw(.busA))
                // 5. Prime-mover seed (already bolted to leaf backs when integralBackSkeleton).
                bayLayer(.seed, g, still: still, draw(.seed))
                // 6. Five independent articulated process sub-assemblies cascading along their true kinematic axes.
                ForEach(0..<HistoryProcessBayGeometry.rowCount, id: \.self) { index in
                    bayLayer(.stage(index), g, still: still, draw(.stage(index)))
                }
                // 7. Four corner brass Z-elevator bayonet lock collars.
                bayLayer(.hatch, g, still: still) { out in
                    HistoryProcessBayMechanisms.drawTileHatch(&out, geometry: g, contrast: contrast)
                }
                // 8. Top engraved hardware nameplate & live reading bridge (already bolted to leaf backs when integralBackSkeleton).
                bayLayer(.crown, g, still: still) { out in
                    guard !integralBackSkeleton else { return }
                    HistoryCaliberMachines.drawCrownHeader(
                        &out,
                        zone: zone,
                        readings: readings,
                        pressure: pressure,
                        focused: focused,
                        contrast: contrast,
                        lowPower: lowPower
                    )
                }
                // VoiceOver staticText nodes for the 5 process slots.
                ForEach(0..<HistoryProcessBayGeometry.rowCount, id: \.self) { index in
                    let row = index < machineRows.count ? machineRows[index] : nil
                    let spoken: String = if let row {
                        "\(index + 1). \(row.name), PID \(row.pid), \(HistoryProcessBayMechanisms.formattedReading(row, for: zone))"
                    } else {
                        "\(index + 1). \(L10n.text("metric.unavailable"))"
                    }
                    let rowRect = g.rowRect(index)
                    Canvas(size: Size2D(width: rowRect.width, height: rowRect.height)) { _, _ in }
                        .frame(width: rowRect.width, height: rowRect.height)
                        .accessibility(identifier: "history.bay.row.\(index)", label: spoken, role: .staticText)
                        .padding(EdgeInsets(top: rowRect.y, leading: rowRect.x))
                }
                // Accessible phase marker on the top crown plaque.
                Canvas(size: Size2D(width: crown.width, height: crown.height)) { _, _ in }
                    .frame(width: crown.width, height: crown.height)
                    .accessibility(identifier: markerID, label: titleText, role: .group)
                    .padding(EdgeInsets(top: crown.y, leading: crown.x))
                // Full-caliber 0-pt click-to-return overlay covering the entire transformed caliber.
                Canvas(size: Size2D(width: frame.width, height: frame.height)) { _, _ in }
                    .frame(width: frame.width, height: frame.height)
                    .onTap(onClose)
                    .focusable(id: "history.bay.close", action: onClose)
                    .cursor(.pointingHand)
                    .accessibility(identifier: "history.bay.close", label: L10n.text("bay.stowLabel"), role: .button)
                    .padding(EdgeInsets(top: frame.y, leading: frame.x))
            }.frame(width: size.width, height: size.height)
        }
    }

    private func stageCanvas(_ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> some SwiftalView {
        let size = stageSize, language = language
        return Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(width: size.width, height: size.height))
            L10n.withLocale(language.rawValue) { draw(&local) }
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }.frame(width: size.width, height: size.height)
    }

    /// Emits a fixed-ID `Surface3D` for animated GPU flights, or a static `history.height.*` layer when `still`.
    private func bayLayer(_ part: HistoryProcessBayLayer, _ g: HistoryProcessBayGeometry, still: Bool,
                          _ draw: @escaping @Sendable (inout PrimitiveEmitter) -> Void) -> AnySwiftalView {
        let size = stageSize
        let pose = part.transform(in: g, open: true, splitCaliber: splitCaliber)
        let id = still ? ("history.height.bay." + part.id.dropFirst(HistoryProcessBayLayer.prefix.count)) : part.id
        return AnySwiftalView(Surface3D(id: id, transform: pose) {
            stageCanvas(draw)
        }.frame(width: size.width, height: size.height))
    }
}
