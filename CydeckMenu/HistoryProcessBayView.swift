import CydeckCore
import Foundation
import Swiftal
import simd

/// The lower Transformer-unfolding mechanical process bay rendered inside `HistoryBoardView`'s unified `Viewport3D`.
/// Composes nested 3D rigid-body `Surface3D` layers (`drop` -> `slide` -> `header` + `row.0..4` -> `left/right` hinged
/// wings + `shutter` top-hinged brass flaps) with exact 1:1 scale and zero opacity fade.
/// Under `still` (`Reduce Motion` / `Low Power`), renders flat settled height layers with zero GPU flight layers.
struct HistoryProcessBayView: SwiftalView {
    let bay: HistoryBayState
    let board: HistoryBoard
    let readings: CutawayReadings
    let snapshot: ZoneProcessSnapshot
    let pressure: Double?
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let onSelectZone: @Sendable (MetricID) -> Void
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
        let useSocketFallback = bay.zone == .network && (snapshot.networkSocketFallback || rows.contains(where: \.isSocketFallback))
        let markerID = HistoryProcessBayDrive.markerID(zone: bay.zone, phase: bay.phase)
        return L10n.withLocale(language.rawValue) {
            let titleText = HistoryProcessBayMechanisms.zoneTitle(bay.zone, hasBattery: readings.hasBattery)
                + " · " + HistoryProcessBayMechanisms.mechanismSubtitle(bay.zone, hasBattery: readings.hasBattery)
            return ZStack(alignment: .topLeading) {
            // Stage 1: Tile bottom-rim brass inspection hatch (flips outward +84°).
            bayLayer(.hatch, g, still: still) { out in
                HistoryProcessBayMechanisms.drawTileHatch(&out, geometry: g, contrast: contrast)
            }
            // Stage 1-2: Twin telescoping vertical brass rails + bevel power-transfer rod from touched tile.
            bayLayer(.link, g, still: still) { out in
                HistoryProcessBayMechanisms.drawCouplingLink(&out, geometry: g, load: load, still: still, contrast: contrast, lowPower: lowPower)
            }
            // Stage 2-4: Hierarchical Transformer assembly (`drop` vertical -> `slide` horizontal -> 5 rows + wings + shutters).
            groupLayer(.drop, g, still: still) {
                groupLayer(.slide, g, still: still) {
                    ZStack(alignment: .topLeading) {
                        // Rows 4 -> 0 emitted bottom-to-top so upper cassettes naturally stand over lower tiers while stacked.
                        ForEach((0..<HistoryProcessBayGeometry.rowCount).reversed(), id: \.self) { index in
                            rowAssembly(index, g: g, still: still, contrast: contrast, lowPower: lowPower,
                                        socketsFallback: useSocketFallback)
                        }
                        // Master Header Bridge (Left & Right wings behind Center Core in ZStack so they tuck invisibly when folded!).
                        bayLayer(.headerLeft, g, still: still) { out in
                            HistoryProcessBayMechanisms.drawHeaderLeft(&out, rect: g.headerLeftRect, zone: bay.zone,
                                                                       hasBattery: readings.hasBattery, contrast: contrast)
                        }
                        bayLayer(.headerRight, g, still: still) { out in
                            HistoryProcessBayMechanisms.drawHeaderRight(&out, rect: g.headerRightRect,
                                                                        focused: focusedID == "history.bay.close",
                                                                        contrast: contrast)
                        }
                        // Center Master Header Core on top in ZStack (covers folded header wings cleanly).
                        stageCanvas { out in
                            HistoryProcessBayMechanisms.drawHeaderCenter(&out, rect: g.headerCenterRect, zone: bay.zone,
                                                                         readings: readings, pressure: pressure,
                                                                         hasBattery: readings.hasBattery, load: load,
                                                                         isPrimed: snapshot.isPrimed, still: still,
                                                                         contrast: contrast, lowPower: lowPower)
                        }
                        // Accessible header marker + clickable center toggle + brass retract latch (`STOW` / `수납`).
                        Canvas(size: Size2D(width: g.headerCenterRect.width, height: g.headerCenterRect.height)) { _, _ in }
                            .frame(width: g.headerCenterRect.width, height: g.headerCenterRect.height)
                            .onTap(onClose)
                            .cursor(.pointingHand)
                            .accessibility(identifier: markerID, label: titleText, role: .group)
                            .padding(EdgeInsets(top: g.headerCenterRect.y, leading: g.headerCenterRect.x))
                        Canvas(size: Size2D(width: g.headerRightRect.width, height: g.headerRightRect.height)) { _, _ in }
                            .frame(width: g.headerRightRect.width, height: g.headerRightRect.height)
                            .onTap(onClose)
                            .focusable(id: "history.bay.close", action: onClose)
                            .cursor(.pointingHand)
                            .accessibility(identifier: "history.bay.close", label: L10n.text("bay.stowLabel"), role: .button)
                            .padding(EdgeInsets(top: g.headerRightRect.y, leading: g.headerRightRect.x))
                    }.frame(width: size.width, height: size.height)
                }
            }
            // Top 6-Key Brass Index Bar (`CPU | MEM | GPU | SSD | NET | BAT`): 1-click direct switching & active-key toggle.
            stageCanvas { out in
                HistoryProcessBayMechanisms.drawIndexBar(&out, geometry: g, activeZone: bay.zone,
                                                         readings: readings, focusedID: focusedID,
                                                         contrast: contrast, lowPower: lowPower)
            }
            ForEach(Array(HistoryProcessBayGeometry.indexOrder.enumerated()), id: \.offset) { idx, zone in
                let kr = g.indexKeyRect(at: idx)
                let keyID = "history.bay.switch." + zone.rawValue
                let selectZone = onSelectZone
                let label = HistoryProcessBayMechanisms.zoneTitle(zone, hasBattery: readings.hasBattery)
                Canvas(size: Size2D(width: kr.width, height: kr.height)) { _, _ in }
                    .frame(width: kr.width, height: kr.height)
                    .onTap { selectZone(zone) }
                    .focusable(id: keyID, action: { selectZone(zone) })
                    .cursor(.pointingHand)
                    .accessibility(identifier: keyID, label: label, role: .button, isSelected: zone == bay.zone)
                    .padding(EdgeInsets(top: kr.y, leading: kr.x))
            }
        }.frame(width: size.width, height: size.height)
        }
    }

    private func rowAssembly(_ index: Int, g: HistoryProcessBayGeometry, still: Bool, contrast: Bool, lowPower: Bool,
                             socketsFallback: Bool) -> AnySwiftalView {
        let row = index < rows.count ? rows[index] : nil
        let size = stageSize
        let zone = bay.zone
        let hasBattery = readings.hasBattery
        let pressure = self.pressure
        let isPrimed = snapshot.isPrimed
        let rowRect = g.rowRect(index)
        let spoken: String = if let row {
            "\(index + 1). \(row.name), PID \(row.pid), \(HistoryProcessBayMechanisms.formattedReading(row, for: zone))"
        } else {
            "\(index + 1). \(L10n.text("metric.unavailable"))"
        }

        return AnySwiftalView(groupLayer(.row(index), g, still: still) {
            ZStack(alignment: .topLeading) {
                // Left Nameplate Wing & Right Counter Wing drawn BEFORE Center Core so when folded (±176°)
                // the opaque Center Core completely hides them — zero backface bleed, zero opacity trick!
                bayLayer(.rowLeft(index), g, still: still) { out in
                    HistoryProcessBayMechanisms.drawRowLeft(&out, rect: g.rowLeftRect(index), rank: index,
                                                            row: row, contrast: contrast)
                }
                bayLayer(.rowRight(index), g, still: still) { out in
                    HistoryProcessBayMechanisms.drawRowRight(&out, rect: g.rowRightRect(index), zone: zone,
                                                             row: row, isPrimed: isPrimed, contrast: contrast)
                }
                // Center Core unbroken bespoke mechanical instrument on top of folded wings,
                // carrying its own telescoping vertical guide rail segment behind the cassette.
                stageCanvas { out in
                    HistoryProcessBayMechanisms.drawRowRailSegment(&out, rect: g.rowCenterRect(index))
                    HistoryProcessBayMechanisms.drawRowCenter(&out, rect: g.rowCenterRect(index), zone: zone,
                                                              rank: index, row: row, hasBattery: hasBattery,
                                                              memoryPressure: pressure, still: still, contrast: contrast,
                                                              lowPower: lowPower, socketsFallback: socketsFallback)
                }
                // Stage 4: Top-hinged front brass inspection shutter (`0°` closed -> `+86°` open hood).
                bayLayer(.shutter(index), g, still: still) { out in
                    HistoryProcessBayMechanisms.drawRowShutter(&out, rect: g.rowShutterRect(index), contrast: contrast)
                }
                Canvas(size: Size2D(width: rowRect.width, height: rowRect.height)) { _, _ in }
                    .frame(width: rowRect.width, height: rowRect.height)
                    .accessibility(identifier: "history.bay.row.\(index)", label: spoken, role: .staticText)
                    .padding(EdgeInsets(top: rowRect.y, leading: rowRect.x))
            }.frame(width: size.width, height: size.height)
        })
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
        let pose = part.transform(in: g, open: true)
        let id = still ? ("history.height.bay." + part.id.dropFirst(HistoryProcessBayLayer.prefix.count)) : part.id
        return AnySwiftalView(Surface3D(id: id, transform: pose) {
            stageCanvas(draw)
        }.frame(width: size.width, height: size.height))
    }

    private func groupLayer<Content: SwiftalView>(_ part: HistoryProcessBayLayer, _ g: HistoryProcessBayGeometry,
                                                  still: Bool, @Swiftal.ViewBuilder _ content: () -> Content) -> AnySwiftalView {
        let size = stageSize
        let pose = part.transform(in: g, open: true)
        let id = still ? ("history.height.bay." + part.id.dropFirst(HistoryProcessBayLayer.prefix.count)) : part.id
        return AnySwiftalView(Surface3D(id: id, transform: pose) {
            content()
        }.frame(width: size.width, height: size.height))
    }
}
