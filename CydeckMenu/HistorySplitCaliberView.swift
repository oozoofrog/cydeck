import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders **Architecture C ("Split Caliber" + Hero Organ Continuity)** for all 6 DEM B2 zones (`CPU`, `MEM`, `GPU`,
/// `SSD`, `NET`, desktop `PWR`, and laptop `BAT`) directly inside `HistoryBoard.viewportID`:
/// - Subtle `2.0°` breathing stage tilt (`tiltIn` → `tiltOut`, returning to exact `0.0°` before lock),
/// - Live spinning rear brass clockwork gear train (`rearShift` at `z = -48` + coaxial `r = 88 pt` mainspring `+4π` burst),
/// - 9 disjoint double-faced `4 pt` Pass 1 `Scene3D` double-capped brass/cast-iron leaves turning around their own
///   cell center axes with zone-unique 3-stroke waves & coaxial `+8.0%` overshoot slam (`+270° easeOut` + `-90° easeInOut`),
/// - Each zone's real closed Hero Organ staying live in the foreground (`z = +64`), cocking back (`-10.2%`), traveling
///   along its mechanical trajectory (no-slip rack rolling, bayonet iris turn, 90° vertical→horizontal louver pivot,
///   screw-press calibration turn, or lathe carriage rise), and docking coaxially into its opened machine cradle (`z = +3.10`),
/// - Detent lock-in seam sparks (`dockSparkIn/Out` & `valveSparkIn/Out`) firing exclusively on mechanical seating.
struct HistorySplitCaliberView: SwiftalView {
    private typealias F = HistoryFoundry
    private typealias SC = HistorySplitCaliber

    let bay: HistoryBayState
    let board: HistoryBoard
    let data: PanelData
    let readings: CutawayReadings
    let rotors: [GPURotor]
    let trains: HistoryTrains
    let figures: HistoryFigures
    let pace: HistoryPace
    let cores: [HistoryMovement]
    let clock: HistoryClock
    let zoneProcesses: ZoneProcessSnapshot
    let options: DisplayOptions
    let focusedID: String?
    let language: L10n.Language
    let demRequests: HistoryRequestMarks
    let onClose: @Sendable () -> Void

    private var stage: Size2D { HistoryBoard.size }
    private var closing: Bool { bay.phase != .open }
    private var swapping: Bool { bay.phase == .swapping }

    private var pressure: Double? {
        switch data.screen.sample?.memory.pressure {
        case "critical": 0.9
        case "warn": 0.5
        case "normal": 0.1
        default: nil
        }
    }

    private var tiles: HistoryDieTiles {
        .init(board: board, readings: readings, sample: data.screen.sample,
              options: options, trains: trains, turns: figures, gait: pace.rear)
    }

    private var primarySparkAccent: ColorRGBA {
        switch bay.zone {
        case .cpu, .gpu, .battery: F.amber
        case .memory: F.amberWarm
        case .disk, .network: F.verdigrisBright
        }
    }

    var body: some SwiftalView {
        let size = stage
        let zone = bay.zone
        let hasBattery = readings.hasBattery
        let memLevel = Float(HistoryPhysicalLoad.drive(zone == .disk ? .disk : .memory, readings))
        let leaves = SC.leaves(for: board, zone: zone)
        let hero = SC.HeroKinematics(zone: zone, board: board, hasBattery: hasBattery, memoryLevel: memLevel)
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let open = !closing
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let load = HistoryPhysicalLoad.drive(zone, readings)

        // Declared settled poses (exact `0°` net stage tilt at both open and closed).
        let tiltInPose = open
            ? Transform3D(rotationEuler: SIMD3(SC.maxTiltPitch, SC.maxTiltYaw, 0), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)
        let tiltOutPose = open
            ? Transform3D(rotationEuler: SIMD3(-SC.maxTiltPitch, -SC.maxTiltYaw, 0), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)
        let rearShiftPose = open
            ? Transform3D(translation: SIMD3(0, 0, SC.rearSunkDeltaZ), anchor: centerAnchor, depthBrightness: 0.85)
            : Transform3D(anchor: centerAnchor)
        let rearBurstPose = open
            ? Transform3D(rotationEuler: SIMD3(0, 0, 4.0 * .pi), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)

        let heroAnchor = hero.closedAnchor
        let cockAngle = hero.cockAngleRadians
        let heroLiftPose = open
            ? Transform3D(translation: SIMD3(0, 0, SC.heroCarriageZ), anchor: centerAnchor)
            : Transform3D(translation: SIMD3(0, 0, 2.6), anchor: centerAnchor)
        let heroDockPose = open
            ? Transform3D(translation: SIMD3(0, 0, SC.heroDockedZ - SC.heroCarriageZ), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)
        let heroTXPose = open
            ? Transform3D(translation: SIMD3(hero.leg1DeltaX, 0, 0), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)
        let heroTYPose = open
            ? Transform3D(translation: SIMD3(0, hero.leg2DeltaY, 0), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)
        let heroCockOuterPose = open
            ? Transform3D(rotationEuler: SIMD3(0, 0, cockAngle * 1.5), anchor: heroAnchor)
            : Transform3D(anchor: heroAnchor)
        let heroCockInnerPose = open
            ? Transform3D(rotationEuler: SIMD3(0, 0, -cockAngle * 1.5), anchor: heroAnchor)
            : Transform3D(anchor: heroAnchor)
        let heroRoll1Pose = open
            ? Transform3D(rotationEuler: SIMD3(0, 0, hero.roll1Radians), anchor: heroAnchor)
            : Transform3D(anchor: heroAnchor)
        let heroRoll2Pose = open
            ? Transform3D(rotationEuler: SIMD3(0, 0, hero.roll2Radians), anchor: heroAnchor)
            : Transform3D(anchor: heroAnchor)

        let dockAnchor = SIMD3<Float>(hero.openedCenter.x / size.width, hero.openedCenter.y / size.height, 0)
        let secPos = hero.secondarySparkCenter
        let secAnchor = SIMD3<Float>(secPos.x / size.width, secPos.y / size.height, 0)
        let dockInPose = open
            ? Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: dockAnchor, opacity: 0.95)
            : Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: dockAnchor, opacity: 0)
        let dockOutPose = Transform3D(rotationEuler: SIMD3(0, 0, 0.55), scale: SIMD3(repeating: 1.25), anchor: dockAnchor, opacity: 0)
        let secInPose = open
            ? Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: secAnchor, opacity: 0.95)
            : Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: secAnchor, opacity: 0)
        let secOutPose = Transform3D(rotationEuler: SIMD3(0, 0, -0.55), scale: SIMD3(repeating: 1.25), anchor: secAnchor, opacity: 0)
        let bayGatePose = open
            ? Transform3D(anchor: centerAnchor)
            : Transform3D(translation: SIMD3(0, 0, -90.0), anchor: centerAnchor)
        let integralBack = SC.hasIntegralBackSkeleton(zone: zone)
        let railDeployPose = open
            ? Transform3D(translation: SIMD3(0, 0, SC.transferRailZ), anchor: centerAnchor)
            : Transform3D(translation: SIMD3(0, 0, SC.transferRailStowedZ), anchor: centerAnchor)
        let railRetractPose = open
            ? Transform3D(translation: SIMD3(0, 0, SC.transferRailStowedZ - SC.transferRailZ), anchor: centerAnchor)
            : Transform3D(anchor: centerAnchor)

        return L10n.withLocale(language.rawValue) {
            ZStack(alignment: .topLeading) {
                Surface3D(id: SC.RigLayer.tiltIn.id, transform: tiltInPose) {
                    Surface3D(id: SC.RigLayer.tiltOut.id, transform: tiltOutPose) {
                        ZStack(alignment: .topLeading) {
                            // 1. Live running rear clockwork gear train (exposed through opening leaf gaps during Beats 1–2!).
                            Surface3D(id: SC.RigLayer.rearShift.id, transform: rearShiftPose) {
                                ZStack(alignment: .topLeading) {
                                    rearClockworkView
                                    Surface3D(id: SC.RigLayer.rearBurst.id, transform: rearBurstPose) {
                                        rearMainspringWheelView
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                            }.frame(width: size.width, height: size.height)

                            // 2. Nine disjoint 4 pt double-faced Pass 1 `Scene3D` leaves that turn in-cell and become the chassis.
                            ForEach(leaves, id: \.id) { leaf in
                                doubleFacedLeaf(leaf, zone: zone, load: load, open: open, contrast: contrast, lowPower: lowPower)
                            }

                            // 3. Opened zone foreground mechanisms gated behind the opaque rear case plate (`z = -90`)
                            //    while leaves turn, then rising cleanly onto the 9-plate bolted chassis.
                            //    When `integralBack` is true (`MEM`), static skeleton parts are already bolted to leaf
                            //    back faces, so only dynamic 5-row gauges & outer gimbal clamps activate post-dock!
                            Surface3D(id: SC.RigLayer.bayGate.id, transform: bayGatePose) {
                                HistoryProcessBayView(
                                    bay: bay,
                                    board: board,
                                    readings: readings,
                                    snapshot: zoneProcesses,
                                    pressure: pressure,
                                    options: options,
                                    focusedID: focusedID,
                                    language: language,
                                    splitCaliber: true,
                                    integralBackSkeleton: integralBack,
                                    onClose: onClose
                                ).frame(width: size.width, height: size.height)
                            }.frame(width: size.width, height: size.height)

                            // 3b. Physical L-shaped brass transfer rack rail (`z = +62.0` during transit, stowed inside
                            //     solid 4 pt slabs at `-1.5` at rest) physically linking closed shaft -> opened cradle!
                            if integralBack {
                                Surface3D(id: SC.RigLayer.transferRailDeploy.id, transform: railDeployPose) {
                                    Surface3D(id: SC.RigLayer.transferRailRetract.id, transform: railRetractPose) {
                                        transferRailCanvas(hero: hero, contrast: contrast)
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                            }

                            // 4. Foreground zone-specific Hero Organ (or `.disk`/`.network` telescoping assemblies!)
                            Surface3D(id: SC.RigLayer.heroLiftZ.id, transform: heroLiftPose) {
                                Surface3D(id: SC.RigLayer.heroDockZ.id, transform: heroDockPose) {
                                    if zone == .disk {
                                        ssdTelescopingLatticeView(open: open, contrast: contrast)
                                    } else if zone == .network {
                                        netTelescopingTrunksView(open: open, contrast: contrast)
                                    } else {
                                        ZStack(alignment: .topLeading) {
                                            Surface3D(id: SC.RigLayer.heroTranslateX.id, transform: heroTXPose) {
                                                Surface3D(id: SC.RigLayer.heroTranslateY.id, transform: heroTYPose) {
                                                    Surface3D(id: SC.RigLayer.heroCockOuter.id, transform: heroCockOuterPose) {
                                                        Surface3D(id: SC.RigLayer.heroCockInner.id, transform: heroCockInnerPose) {
                                                            Surface3D(id: SC.RigLayer.heroRoll1.id, transform: heroRoll1Pose) {
                                                                Surface3D(id: SC.RigLayer.heroRoll2.id, transform: heroRoll2Pose) {
                                                                    heroOrganCanvas(hero: hero, load: load, contrast: contrast)
                                                                }.frame(width: size.width, height: size.height)
                                                            }.frame(width: size.width, height: size.height)
                                                        }.frame(width: size.width, height: size.height)
                                                    }.frame(width: size.width, height: size.height)
                                                }.frame(width: size.width, height: size.height)
                                            }.frame(width: size.width, height: size.height)
                                            if zone == .battery {
                                                pwrSecondaryCoHeroView(hasBattery: hasBattery, load: load, open: open, contrast: contrast)
                                            }
                                        }.frame(width: size.width, height: size.height)
                                    }
                                }.frame(width: size.width, height: size.height)
                            }.frame(width: size.width, height: size.height)

                            // 5. Detent lock-in sparks (nested On/Off gate: invisible until `0.64 s`, crisp flash on lock, gone by `0.84 s`).
                            if !contrast && !lowPower {
                                Surface3D(id: SC.RigLayer.dockSparkIn.id, transform: dockInPose) {
                                    Surface3D(id: SC.RigLayer.dockSparkOut.id, transform: dockOutPose) {
                                        sparkCanvas(at: hero.openedCenter, accent: primarySparkAccent)
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                                Surface3D(id: SC.RigLayer.valveSparkIn.id, transform: secInPose) {
                                    Surface3D(id: SC.RigLayer.valveSparkOut.id, transform: secOutPose) {
                                        sparkCanvas(at: secPos, accent: F.brassBright)
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                            }
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)

                // Non-interactive `history.b2.*` geometry nodes + split/parting markers for drives and accessibility.
                ForEach(MetricID.allCases, id: \.self) { id in
                    let box = board.packages[id] ?? .zero
                    Canvas(size: Size2D(width: Float(box.width), height: Float(box.height))) { _, _ in }
                        .frame(width: Float(box.width), height: Float(box.height))
                        .accessibility(identifier: "history.b2." + id.rawValue,
                                       label: tiles.spokenReading(id, data),
                                       role: .button, isSelected: id == zone, isEnabled: false)
                        .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
                }
                Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                    .frame(width: 8, height: 8)
                    .accessibility(identifier: SC.markerID(zone: zone, hasBattery: hasBattery,
                                                           memoryLevel: memLevel,
                                                           closing: closing, swapping: swapping),
                                   label: "", role: .group)
                Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                    .frame(width: 8, height: 8)
                    .accessibility(identifier: HistoryCaliberParting.markerID(target: .zone(zone), closing: closing),
                                   label: "", role: .group)
                HistorySplitCaliberRequestOverlay(zone: zone, marks: demRequests, options: options)
            }.frame(width: size.width, height: size.height)
        }
    }

    // MARK: - 1. Live Rear Clockwork Gear Train

    private var rearClockworkView: some SwiftalView {
        let size = stage
        let board = self.board
        let pace = self.pace
        return ZStack(alignment: .topLeading) {
            Scene3D(id: "history.sc.rear.caseplate") { frame in
                var mesh = Mesh3D()
                let r = Rect2D(x: frame.x + HistoryCaliberMachines.frame.x,
                               y: frame.y + HistoryCaliberMachines.frame.y,
                               width: HistoryCaliberMachines.frame.width,
                               height: HistoryCaliberMachines.frame.height)
                mesh.block(r, cut: 4.0, bottom: -40.0, top: -38.0,
                           face: F.rivetShadow, wall: F.sootCharcoal, rim: F.sootCharcoal)
                return mesh.bakedLight()
            }.frame(width: size.width, height: size.height)

            Surface3D(id: "history.height.sc.rear.large",
                      transform: Transform3D(translation: SIMD3(0, 0, -34), depthBrightness: 0.85)) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        let caliber = HistoryCaliber(board)
                        for w in caliber.wheels where w.isLarge {
                            let burstRate: Float = w.forward ? 2.4 : -2.4
                            F.wheel(&local, w, rotor: GPURotor(rate: burstRate),
                                    blurred: pace.rear == .runaway, gloss: 0.55, shadows: false)
                        }
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: "history.height.sc.rear.small",
                      transform: Transform3D(translation: SIMD3(0, 0, -18))) {
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        let caliber = HistoryCaliber(board)
                        for w in caliber.wheels where !w.isLarge {
                            let burstRate: Float = w.forward ? 3.6 : -3.6
                            F.wheel(&local, w, rotor: GPURotor(rate: burstRate),
                                    blurred: pace.rear == .runaway, gloss: 0.55, shadows: false)
                        }
                        for bridge in caliber.bridges { F.bridge(&local, bridge.points, width: bridge.width) }
                        for w in caliber.hubs { F.jewel(&local, at: w.center, radius: w.r > 12 ? 1.6 : 1.2) }
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    /// Coaxial `r = 88 pt` brass mainspring drive ring centered at `(129, 124)` (`[41..217] × [36..212]`, strictly
    /// inside `HistoryCaliberMachines.frame` at ALL angles `0..4π`) so the `+4π` burst never pokes past the watch bezel.
    private var rearMainspringWheelView: some SwiftalView {
        let size = stage
        let center = Point2D(x: size.width * 0.5, y: size.height * 0.5)
        let r: Float = 88.0
        return Surface3D(id: "history.height.sc.rear.mainspring",
                         transform: Transform3D(translation: SIMD3(0, 0, -26))) {
            Canvas(size: size) { f, out in
                out.translated(by: f.origin) { local in
                    for i in 0..<36 {
                        let a = Float(i) * (2 * .pi / 36.0)
                        local.line(from: .polar(center, r - 1.0, a), to: .polar(center, r + 3.0, a),
                                   color: F.brassDark, width: 2.2, glow: 0)
                    }
                    local.circle(.disk(center, r), fill: F.brass, ringWidth: 3.4, gradient: F.lit(F.brass, 0.45, 0.5))
                    local.circle(.disk(center, r - 12.0), fill: F.brassDark, ringWidth: 1.6)
                    for k in 0..<8 {
                        let a = Float(k) * (.pi / 4.0)
                        local.line(from: .polar(center, 18.0, a), to: .polar(center, r - 3.0, a),
                                   color: F.brassDark, width: 3.0, glow: 0)
                        local.line(from: .polar(center, 18.0, a), to: .polar(center, r - 3.0, a),
                                   color: F.brass.opacity(0.85), width: 1.4, glow: 0)
                    }
                    local.circle(.disk(center, 18.0), fill: F.copper, ringWidth: 2.2)
                    F.jewel(&local, at: center, radius: 3.2)
                }
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 2. Double-Faced 4 pt Pass 1 `Scene3D` Leaf

    private func doubleFacedLeaf(_ leaf: SC.Leaf, zone: MetricID, load: Double, open: Bool,
                                 contrast: Bool, lowPower: Bool) -> some SwiftalView {
        let size = stage
        let poses = SC.leafTransforms(for: leaf, open: open)
        let backRot = leaf.axis == .x ? SIMD3<Float>(.pi, 0, 0) : SIMD3<Float>(0, .pi, 0)
        return Surface3D(id: leaf.outerID, transform: poses.outer) {
            Surface3D(id: leaf.innerID, transform: poses.inner) {
                ZStack(alignment: .topLeading) {
                    Scene3D(id: leaf.slabID) { frame in
                        var mesh = Mesh3D()
                        let r = Rect2D(x: frame.x + leaf.rect.x, y: frame.y + leaf.rect.y,
                                       width: leaf.rect.width, height: leaf.rect.height)
                        let rim = contrast ? F.ivory : F.brassDark
                        let wall = contrast ? F.ivory : F.brass
                        mesh.doubleSidedSlab(r, cut: 1.6, halfDepth: SC.slabHalfDepth,
                                             face: F.sootCharcoal, wall: wall, rim: rim)
                        return mesh.bakedLight()
                    }.frame(width: size.width, height: size.height)

                    Surface3D(id: leaf.frontID,
                              transform: Transform3D(translation: SIMD3(0, 0, SC.faceOffsetZ))) {
                        frontCellView(leaf, activeZone: zone)
                    }.frame(width: size.width, height: size.height, alignment: .topLeading)

                    Surface3D(id: leaf.backID,
                              transform: Transform3D(translation: SIMD3(0, 0, -SC.faceOffsetZ),
                                                     rotationEuler: backRot,
                                                     anchor: leaf.anchor)) {
                        backCellView(leaf, zone: zone, load: load, contrast: contrast, lowPower: lowPower)
                    }.frame(width: size.width, height: size.height, alignment: .topLeading)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    /// Front face of one leaf: real closed watch face clipped cleanly in flat pre-projection space to `leaf.rect`.
    /// For the currently clicked `activeZone`, omits that zone's Hero Organ because it is already alive on the
    /// foreground Hero Carriage (`z = +2.6 -> +64.0`), ensuring zero visual duplication.
    private func frontCellView(_ leaf: SC.Leaf, activeZone: MetricID) -> some SwiftalView {
        let size = stage
        let r = leaf.rect
        let board = self.board
        let readings = self.readings
        let rotors = self.rotors
        let cores = self.cores
        let clock = self.clock
        let tiles = self.tiles
        let contrast = options.increaseContrast
        let language = self.language

        return ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: r.width, height: r.height)) { f, out in
                var full = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: HistoryBoard.size))
                full.roundedRect(r, fill: F.rivetShadow, cornerRadius: 0)
                L10n.withLocale(language.rawValue) {
                    switch leaf.id {
                    case .b1Left, .b1Center, .b1Right:
                        let caliber = HistoryCaliber(board)
                        for w in caliber.wheels where !w.isLarge {
                            F.wheel(&full, w, rotor: trains.wheel(.rear, teeth: w.teeth, forward: w.forward), blurred: false, gloss: 0.3, shadows: false)
                        }
                        for (i, frame) in board.rotors.enumerated() {
                            let rect = Rect2D(frame)
                            let radius = min(rect.width, rect.height) / 2
                            let well = radius - 3
                            full.circle(.disk(rect.center, well), fill: F.rivetShadow)
                            let known = i < readings.fans.count && readings.fans[i].isKnown
                            let blade = contrast ? F.ivory : (known ? F.brass : F.brassDark)
                            let rotor = i < trains.blades.count ? trains.blades[i] : i < rotors.count ? rotors[i] : GPURotor()
                            full.rotating(about: rect.center, rotor: rotor) { emitter in
                                for b in 0..<HistoryBoard.bladeCount {
                                    let a = Float(b) * 2 * .pi / Float(HistoryBoard.bladeCount)
                                    emitter.line(from: .polar(rect.center, 4, a), to: .polar(rect.center, well - 1.5, a),
                                                 color: blade, width: 2.6, glow: 0)
                                }
                            }
                            full.circle(.disk(rect.center, radius), fill: contrast ? F.ivory : F.brass, ringWidth: 2.2)
                            F.jewel(&full, at: rect.center, radius: 1.8)
                        }
                        for core in cores {
                            core.drawTrain(&full)
                            core.drawBridges(&full)
                            core.drawFace(&full)
                        }
                        clock.drawCase(&full)
                        clock.drawPin(&full)

                    case .mem, .cpu, .gpu, .ssd, .net, .pwr:
                        guard let metric = leaf.id.metric else { return }
                        if metric == .memory || metric == .cpu || metric == .disk {
                            for pin in board.pins(left: true) + board.pins(left: false) {
                                full.roundedRect(Rect2D(pin), fill: F.brassDark, cornerRadius: 0)
                            }
                        }
                        tiles.face(&full, metric)
                        tiles.drawRegisterDigits(&full, metric)
                        tiles.drawRegisterBezels(&full, metric)
                        if let box = board.packages[metric].map(Rect2D.init) {
                            drawClosedTileOrgan(&full, metric: metric, box: box,
                                                omitHero: metric == activeZone, contrast: contrast)
                        }
                    }
                }
                out.emit(full, at: Point2D(x: f.x - r.x, y: f.y - r.y))
            }
            .frame(width: r.width, height: r.height)
            .clipped()
            .padding(EdgeInsets(top: r.y, leading: r.x))
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func drawClosedTileOrgan(_ out: inout PrimitiveEmitter, metric: MetricID,
                                     box: Rect2D, omitHero: Bool, contrast: Bool) {
        let level = Float(HistoryPhysicalLoad.drive(metric, readings))
        switch metric {
        case .cpu:
            let calc = HistoryCalculator(frame: box, level: level, hot: level >= 0.85,
                                         rotor: GPURotor(), blurred: false, still: true)
            calc.drawStaticSnapshot(&out, includeDrum: !omitHero)

        case .memory:
            let cam = HistoryCamStack(frame: box, level: level, hot: level >= 0.85, pressure: pressure, rotor: GPURotor())
            cam.drawStaticSnapshot(&out, includeWheel: !omitHero)

        case .gpu:
            let proj = HistoryProjector(frame: box, level: level, hot: level >= 0.85, contrast: contrast)
            proj.drawStaticSnapshot(&out, includeIris: !omitHero)

        case .disk:
            let diskMetric = readings.components[.disk]
            let known = (diskMetric?.available == true) ? diskMetric?.fraction.map(Float.init) : nil
            let diskHot = (known ?? 0) >= 0.78
            let cb = HistoryCrossbar(frame: box, level: known, hot: diskHot,
                                     read: readings.diskRead, write: readings.diskWrite, still: true)
            cb.drawStaticSnapshot(&out, includeLattice: !omitHero)

        case .network:
            let sample = data.screen.sample
            let net = sample?.isAvailable("network") == true ? sample?.network : nil
            let inlet = net.map { HistoryPost.level($0.receivedBytesPerSecond) }
            let outlet = net.map { HistoryPost.level($0.sentBytesPerSecond) }
            let post = HistoryPost(frame: box, inlet: inlet, outlet: outlet, still: true, belts: [GPURotor(), GPURotor()])
            post.drawStaticSnapshot(&out, includeTubes: !omitHero, contrast: contrast)

        case .battery:
            if readings.hasBattery {
                let pct = Float(readings.components[.battery]?.fraction ?? 0.5)
                let fusee = HistoryFusee(frame: box, level: pct, hot: pct <= 0.15, rotor: GPURotor(), blurred: false)
                fusee.drawStaticSnapshot(&out, includeGreatWheel: !omitHero, includeBarrel: !omitHero, contrast: contrast)
            } else {
                let pwrMetric = readings.components[.battery]
                let known = (pwrMetric?.available == true) ? pwrMetric?.fraction.map(Float.init) : nil
                let eng = HistoryEngine(frame: box, level: known ?? level, hot: (known ?? level) >= 0.92, rotor: GPURotor())
                eng.drawStaticSnapshot(&out, includeFlywheel: !omitHero, includeGovernor: !omitHero, contrast: contrast)
            }
        }
    }

    /// Back face of one leaf: real machined cast-iron & brass section of the opened watch mainplate chassis.
    /// When `SC.hasIntegralBackSkeleton(zone:)` is active (`MEM`), the opened machine's actual bolted structural
    /// skeleton (`busB` ledger cabinet, `busA` fulcrum post, `seed` screw-press tower, `crown` plaque) is mounted
    /// directly onto the reverse side of the 9 leaves so flipping the leaves physically assembles the machine!
    private func backCellView(_ leaf: SC.Leaf, zone: MetricID, load: Double, contrast: Bool, lowPower: Bool) -> some SwiftalView {
        let size = stage
        let r = leaf.rect
        let frame = HistoryCaliberMachines.frame
        let integralBack = SC.hasIntegralBackSkeleton(zone: zone)
        let language = self.language
        return ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: r.width, height: r.height)) { f, out in
                out.translated(by: Point2D(x: f.x - r.x, y: f.y - r.y)) { full in
                    L10n.withLocale(language.rawValue) {
                        HistoryCaliberMachines.drawCaliberFrame(&full, zone: zone, load: load,
                                                                contrast: contrast, lowPower: lowPower)
                        if !contrast {
                            // Machined brass coupling flanges & rivets on the cast-iron watch mainplate UNDER the mounted mechanisms
                            // so plate joints stay crisp without crossing over foreground plaques or process labels.
                            let inset = Rect2D(x: r.x + 0.5, y: r.y + 0.5, width: r.width - 1.0, height: r.height - 1.0)
                            if r.x > frame.x + 2 {
                                full.line(from: Point2D(x: inset.x, y: inset.y + 3), to: Point2D(x: inset.x, y: inset.maxY - 3),
                                          color: F.brassDark.opacity(0.65), width: 0.85, glow: 0)
                                F.rivet(&full, at: Point2D(x: inset.x + 2.5, y: inset.midY), radius: 0.9, cap: F.brass)
                            }
                            if r.maxX < frame.maxX - 2 {
                                full.line(from: Point2D(x: inset.maxX, y: inset.y + 3), to: Point2D(x: inset.maxX, y: inset.maxY - 3),
                                          color: F.brassDark.opacity(0.65), width: 0.85, glow: 0)
                                F.rivet(&full, at: Point2D(x: inset.maxX - 2.5, y: inset.midY), radius: 0.9, cap: F.brass)
                            }
                            if r.y > frame.y + 2 {
                                full.line(from: Point2D(x: inset.x + 3, y: inset.y), to: Point2D(x: inset.maxX - 3, y: inset.y),
                                          color: F.brassDark.opacity(0.65), width: 0.85, glow: 0)
                            }
                            if r.maxY < frame.maxY - 2 {
                                full.line(from: Point2D(x: inset.x + 3, y: inset.maxY), to: Point2D(x: inset.maxX - 3, y: inset.maxY),
                                          color: F.brassDark.opacity(0.65), width: 0.85, glow: 0)
                            }
                        }
                        if integralBack {
                            // Mount the structural cast-iron & brass watch sub-chassis directly on the 9 turning leaves
                            // (zero blank black box during flip!), while continuous foreground watch bridges (`busB`, `busA`,
                            // `seed`, `crown`) seat over the locked seams post-turn so zero inter-leaf gaps ever slice text!
                            switch zone {
                            case .memory:
                                HistoryCaliberMachines.drawMEMBackSkeleton(&full, load: load, contrast: contrast)
                            case .cpu:
                                HistoryCaliberMachines.drawCPUBackSkeleton(&full, contrast: contrast)
                            case .gpu:
                                HistoryCaliberMachines.drawGPUBackSkeleton(&full, contrast: contrast)
                            case .disk:
                                HistoryCaliberMachines.drawSSDBackSkeleton(&full, contrast: contrast)
                            case .network:
                                HistoryCaliberMachines.drawNETBackSkeleton(&full, contrast: contrast)
                            case .battery:
                                HistoryCaliberMachines.drawPWRBackSkeleton(&full, contrast: contrast)
                            default:
                                break
                            }
                        }
                    }
                }
            }
            .frame(width: r.width, height: r.height)
            .clipped()
            .padding(EdgeInsets(top: r.y, leading: r.x))
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: - 3b. Physical Brass Transfer Rack / Elevator Hoist Rail (`closedCenter -> openedCenter`)

    private func transferRailCanvas(hero: SC.HeroKinematics, contrast: Bool) -> some SwiftalView {
        let size = stage
        let p0 = hero.closedCenter
        let corner = Point2D(x: hero.openedCenter.x, y: hero.closedCenter.y)
        let p1 = hero.openedCenter
        let metal = contrast ? F.ivory : F.brass
        let bright = contrast ? F.ivory : F.brassBright
        let cpuBox = board.packages[.cpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5)
        let cpuL = HistoryCaliberMachines.cpuLayout(closedBox: cpuBox)
        return Canvas(size: size) { f, out in
            out.translated(by: f.origin) { local in
                if hero.zone == .disk {
                    // Orthogonal top & bottom machined brass slide tracks guiding the 6 vertical column bars strictly
                    // along X while they telescope vertically (`0°` rigid cross-axis slide — zero floating diagonals!).
                    let ssdBox = board.packages[.disk].map(Rect2D.init) ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
                    let cb = HistoryCrossbar(frame: ssdBox, level: 0.5, hot: false)
                    let s = HistoryCaliberMachines.ssdLayout(closedBox: ssdBox)
                    let railX0 = s.rowBarX0 - 2.0
                    let railX1 = max(s.rowBarX1 + 2.0, cb.well.maxX)
                    for gy in [s.colBarTopY, s.colBarBotY] {
                        local.line(from: Point2D(x: railX0, y: gy), to: Point2D(x: railX1, y: gy),
                                   color: F.rivetShadow, width: 4.2, glow: 0)
                        local.line(from: Point2D(x: railX0, y: gy), to: Point2D(x: railX1, y: gy),
                                   color: contrast ? F.sootCharcoal : F.castIron, width: 2.8, glow: 0)
                        local.line(from: Point2D(x: railX0, y: gy), to: Point2D(x: railX1, y: gy),
                                   color: metal, width: 1.2, glow: 0)
                        // Fine horizontal rack ticks along the column expansion slide rails
                        let steps = max(4, Int((railX1 - railX0) / 5.0))
                        for i in 1..<steps {
                            let tx = railX0 + (railX1 - railX0) * Float(i) / Float(steps)
                            local.line(from: Point2D(x: tx, y: gy - 2.2), to: Point2D(x: tx, y: gy - 0.9),
                                       color: bright.opacity(0.85), width: 0.8, glow: 0)
                        }
                        for ex in [railX0, railX1] {
                            let stop = Rect2D(x: ex - 2.6, y: gy - 2.6, width: 5.2, height: 5.2)
                            local.chamferRect(stop, cut: 0.9, fill: contrast ? F.sootCharcoal : F.castIron,
                                              border: bright, borderWidth: 0.8)
                            F.jewel(&local, at: Point2D(x: ex, y: gy), radius: 1.0)
                        }
                    }
                } else if hero.zone == .network {
                    // Twin vertical machined brass pneumatic trunk elevator rails flanking the expanding Receive/Send trunks!
                    let n = HistoryCaliberMachines.netLayout()
                    let topY = n.topTrunkY
                    let botY = n.botTrunkY
                    for rx in [n.trunkX0, n.trunkX1] {
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: F.rivetShadow, width: 4.2, glow: 0)
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: contrast ? F.sootCharcoal : F.castIron, width: 2.8, glow: 0)
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: metal, width: 1.2, glow: 0)
                        let steps = max(6, Int((botY - topY) / 6.0))
                        let sign: Float = rx == n.trunkX0 ? -1 : 1
                        for i in 1..<steps {
                            let ty = topY + (botY - topY) * Float(i) / Float(steps)
                            local.line(from: Point2D(x: rx + sign * 1.1, y: ty), to: Point2D(x: rx + sign * 2.5, y: ty),
                                       color: bright.opacity(0.85), width: 0.8, glow: 0)
                        }
                        for ey in [topY, botY] {
                            let stop = Rect2D(x: rx - 2.8, y: ey - 2.8, width: 5.6, height: 5.6)
                            local.chamferRect(stop, cut: 0.9, fill: contrast ? F.sootCharcoal : F.castIron,
                                              border: bright, borderWidth: 0.8)
                            F.jewel(&local, at: Point2D(x: rx, y: ey), radius: 1.0)
                        }
                    }
                } else if hero.zone == .cpu {
                    // Twin vertical machined brass lead-screw elevator hoist columns flanking the exact 65.8 pt Leibniz drum!
                    let leftX = cpuL.drumLeft - 2.6
                    let rightX = cpuL.drumRight + 2.6
                    let topY = min(p0.y, p1.y) - 6.0
                    let botY = max(p0.y, p1.y) + 6.0
                    // Cross-tie gantry beam connecting left & right elevator columns at top & bottom
                    for gy in [p1.y, p0.y] {
                        local.line(from: Point2D(x: leftX, y: gy), to: Point2D(x: rightX, y: gy),
                                   color: F.rivetShadow, width: 4.8, glow: 0)
                        local.line(from: Point2D(x: leftX, y: gy), to: Point2D(x: rightX, y: gy),
                                   color: contrast ? F.sootCharcoal : F.castIron, width: 3.2, glow: 0)
                        local.line(from: Point2D(x: leftX, y: gy), to: Point2D(x: rightX, y: gy),
                                   color: metal.opacity(0.85), width: 1.1, glow: 0)
                    }
                    for rx in [leftX, rightX] {
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: F.rivetShadow, width: 6.4, glow: 0)
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: contrast ? F.sootCharcoal : F.castIron, width: 4.6, glow: 0)
                        local.line(from: Point2D(x: rx, y: topY), to: Point2D(x: rx, y: botY),
                                   color: metal, width: 2.0, glow: 0)
                        // Vertical lead-screw rack teeth along both elevator columns
                        let steps = max(4, Int((botY - topY) / 4.2))
                        for i in 1..<steps {
                            let ty = topY + (botY - topY) * Float(i) / Float(steps)
                            let sign: Float = rx == leftX ? -1 : 1
                            local.line(from: Point2D(x: rx + sign * 1.8, y: ty), to: Point2D(x: rx + sign * 4.2, y: ty),
                                       color: bright, width: 1.1, glow: 0)
                        }
                        // Top chuck-centering fork & bottom pickup collar with ruby jewels
                        for cy in [p1.y, p0.y] {
                            let box = Rect2D(x: rx - 4.0, y: cy - 4.0, width: 8.0, height: 8.0)
                            local.chamferRect(box.expanded(0.4), cut: 1.2, fill: F.rivetShadow)
                            local.chamferRect(box, cut: 1.0, fill: contrast ? F.sootCharcoal : F.castIron,
                                              border: bright, borderWidth: 0.85)
                            F.jewel(&local, at: Point2D(x: rx, y: cy), radius: 1.4)
                        }
                    }
                } else {
                    // 1. Machined cast-iron & brass L-shaped transfer rail spine
                    let railPts = [p0, corner, p1]
                    local.polyline(railPts, color: F.rivetShadow, width: 7.4, glow: 0)
                    local.polyline(railPts, color: contrast ? F.sootCharcoal : F.castIron, width: 5.4, glow: 0)
                    local.polyline(railPts, color: metal, width: 2.2, glow: 0)
                    local.polyline(railPts, color: bright.opacity(0.75), width: 0.8, glow: 0)

                    // 2. Machined rack-and-pinion teeth along Leg 1 (horizontal) meshing with the Hero Organ!
                    let dx = corner.x - p0.x
                    let hSteps = max(2, Int(abs(dx) / 3.6))
                    for i in 1..<hSteps {
                        let tx = p0.x + dx * Float(i) / Float(hSteps)
                        local.line(from: Point2D(x: tx, y: p0.y - 4.4), to: Point2D(x: tx, y: p0.y - 2.2),
                                   color: bright, width: 1.15, glow: 0)
                    }

                    // 3. Machined vertical rack-and-pinion teeth along Leg 2 (vertical climb) meshing with the 12-tooth Hero wheel!
                    let dy = p1.y - corner.y
                    let vSteps = max(3, Int(abs(dy) / 3.6))
                    for i in 1..<vSteps {
                        let ty = corner.y + dy * Float(i) / Float(vSteps)
                        local.line(from: Point2D(x: corner.x - 4.4, y: ty), to: Point2D(x: corner.x - 2.2, y: ty),
                                   color: bright, width: 1.15, glow: 0)
                        local.line(from: Point2D(x: corner.x + 2.2, y: ty), to: Point2D(x: corner.x + 4.4, y: ty),
                                   color: metal.opacity(0.85), width: 1.0, glow: 0)
                    }

                    // 4. Start clutch collar (`closedCenter`), ruby-jeweled corner miter pivot (`corner`), and docking fork (`openedCenter`)
                    local.circle(.disk(p0, 4.6), fill: F.rivetShadow)
                    local.circle(.disk(p0, 3.6), fill: metal, ringWidth: 1.4)
                    F.jewel(&local, at: p0, radius: 1.3)

                    let elbowBox = Rect2D(x: corner.x - 4.4, y: corner.y - 4.4, width: 8.8, height: 8.8)
                    local.chamferRect(elbowBox.expanded(0.4), cut: 1.4, fill: F.rivetShadow)
                    local.chamferRect(elbowBox, cut: 1.2, fill: contrast ? F.sootCharcoal : F.castIron,
                                      border: bright, borderWidth: 0.9)
                    F.jewel(&local, at: corner, radius: 1.6)

                    local.circle(.disk(p1, 5.4), fill: F.rivetShadow)
                    local.circle(.disk(p1, 4.4), fill: bright, ringWidth: 1.5)
                    F.jewel(&local, at: p1, radius: 1.5)
                    if hero.zone == .gpu {
                        // 4-lug PL-mount bayonet docking ring awaiting the ascending 1:1 Leica 8-blade iris barrel!
                        let ringR = hero.closedRadius + 1.5
                        local.circle(.disk(p1, ringR + 0.8), fill: F.rivetShadow, ringWidth: 2.4)
                        local.circle(.disk(p1, ringR), fill: bright, ringWidth: 1.5)
                        for k in 0..<4 {
                            let a = Float(k) * (.pi / 2) + .pi / 4
                            local.line(from: .polar(p1, ringR - 0.5, a), to: .polar(p1, ringR + 2.8, a),
                                       color: bright, width: 2.2, glow: 0)
                        }
                    } else if hero.zone == .battery && !hero.hasBattery {
                        // Secondary right-side vertical brass governor elevator guide column for desktop `PWR` dual-organ lift!
                        let pwrBox = board.packages[.battery].map(Rect2D.init) ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
                        let eng = HistoryEngine(frame: pwrBox, level: 0.5, hot: false, rotor: GPURotor())
                        let p = HistoryCaliberMachines.pwrLayout()
                        let gStart = Point2D(x: eng.governorSpindleTop.x, y: pwrBox.midY)
                        let gElbow = Point2D(x: p.govX, y: pwrBox.midY)
                        let gEnd = Point2D(x: p.govX, y: p.govTopY)
                        let gPts = [gStart, gElbow, gEnd]
                        local.polyline(gPts, color: F.rivetShadow, width: 5.0, glow: 0)
                        local.polyline(gPts, color: contrast ? F.sootCharcoal : F.castIron, width: 3.4, glow: 0)
                        local.polyline(gPts, color: metal, width: 1.4, glow: 0)
                        let gSteps = max(4, Int(abs(gEnd.y - gElbow.y) / 6.0))
                        for i in 1..<gSteps {
                            let ty = gElbow.y + (gEnd.y - gElbow.y) * Float(i) / Float(gSteps)
                            local.line(from: Point2D(x: p.govX + 1.5, y: ty), to: Point2D(x: p.govX + 3.2, y: ty),
                                       color: bright.opacity(0.85), width: 0.9, glow: 0)
                        }
                        F.jewel(&local, at: gStart, radius: 1.1)
                        F.jewel(&local, at: gElbow, radius: 1.2)
                        F.jewel(&local, at: gEnd, radius: 1.3)
                    }
                }
            }
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 4. Foreground Zone-Specific Hero Organs (Drawn at `hero.closedCenter`, Docked at `hero.openedCenter`)

    private func heroOrganCanvas(hero: SC.HeroKinematics, load: Double, contrast: Bool) -> some SwiftalView {
        let size = stage
        let c = hero.closedCenter
        let still = options.still
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        let diskFrac = Float(readings.components[.disk]?.fraction ?? 0.5)
        let pressureVal = self.pressure

        return Canvas(size: size) { f, out in
            out.translated(by: f.origin) { local in
                switch hero.zone {
                case .cpu:
                    // Exact 1:1 rigid `HistoryCalculator` Leibniz stepped drum (`65.8 × 16.2 pt`, `scale == .one`, `0 px`
                    // Frame-0 size jump!) lifting straight off the closed `CPU` tile up the twin brass lead-screw elevator
                    // columns and bayoneting between the opened lathe headstock & tailstock brass chucks!
                    let cpuBox = board.packages[.cpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 102.2, width: 96.8, height: 41.5)
                    // A state without a host has no drum that turns.
                    let rotor = trains.drum.isSpinning ? trains.drum : GPURotor(rate: Float(HistoryCalculator.speed(load)))
                    let calc = HistoryCalculator(frame: cpuBox, level: Float(load), hot: load >= 0.85,
                                                 rotor: still ? GPURotor() : rotor,
                                                 blurred: false, still: still)
                    calc.drawHeroDrum(&local, at: c, radius: calc.drumRadius, width: calc.drumWidth, contrast: contrast)

                case .memory:
                    // Exact 1:1 rigid knurled bronze press-head wheel (`r = 9.2 pt`, matching `HistoryCamStack.pressWheelRadius`!)
                    // lifting directly off the Main Panel twin-baluster screw press, turning 360° up the toothed brass
                    // transfer rail, and bayoneting coaxially into the full-scale opened screw-press head at `(58, 73)`!
                    let cam = HistoryCamStack(frame: Rect2D(x: c.x - 20, y: c.y - 30, width: 49.6, height: 78.3),
                                              level: Float(load), hot: load >= 0.85, pressure: pressureVal, rotor: GPURotor())
                    cam.drawPressWheel(&local, at: c, radius: HistoryCamStack.pressWheelRadius, rotating: false)

                case .gpu:
                    // Exact 1:1 rigid `HistoryProjector` 8-blade Leica optical iris cartridge (`r = proj.radius ~ 13.4 pt`,
                    // `scale == .one`, `0 px` Frame-0 jump!) twisting 360° up the optical focus rail and bayonet-locking
                    // coaxially into the opened `GPU` condenser turret (`innerMountR = 14.8 pt`)!
                    let gpuBox = board.packages[.gpu].map(Rect2D.init) ?? Rect2D(x: 80.6, y: 149.8, width: 96.8, height: 30.8)
                    let proj = HistoryProjector(frame: gpuBox, level: Float(load), hot: load >= 0.85, contrast: contrast)
                    proj.drawHeroIris(&local, at: c, radius: proj.radius)

                case .disk:
                    // Handled directly by `ssdTelescopingLatticeView` (6 telescoping vertical columns × 6 horizontal rows).
                    break

                case .network:
                    // Handled directly by `netTelescopingTrunksView` (upper Receive `↓` & lower Send `↑` telescoping trunks).
                    break

                case .battery:
                    // Exact 1:1 rigid `HistoryEngine` 6-spoked brass flywheel (`r = 14.4`) with steel crank web, OR
                    // laptop `HistoryFusee` 24-tooth brass great wheel (`r = 9.6`), `scale == .one`, `0.00 px` Frame-0 match!
                    let pwrBox = board.packages[.battery].map(Rect2D.init) ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
                    let spinRate: Float = still ? 0 : Float(HistoryEngine.speed(load))
                    let spin = still ? GPURotor() : GPURotor(rate: spinRate)
                    if hero.hasBattery {
                        let pct = Float(readings.components[.battery]?.fraction ?? 0.5)
                        let fusee = HistoryFusee(frame: pwrBox, level: pct, hot: pct <= 0.15, rotor: spin, blurred: false)
                        fusee.drawHeroGreatWheel(&local, at: c, contrast: contrast, still: still)
                    } else {
                        let pwrMetric = readings.components[.battery]
                        let known = (pwrMetric?.available == true) ? pwrMetric?.fraction.map(Float.init) : nil
                        let eng = HistoryEngine(frame: pwrBox, level: known ?? Float(load),
                                                hot: (known ?? Float(load)) >= 0.92, rotor: spin)
                        eng.drawHeroFlywheel(&local, at: c, contrast: contrast, still: still)
                    }
                }
            }
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 4b. `SSD` 2-Axis Telescoping Crossbar Lattice (6 Vertical Columns × 6 Horizontal Rows, `scale == .one`)

    private func ssdTelescopingLatticeView(open: Bool, contrast: Bool) -> some SwiftalView {
        let size = stage
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let ssdBox = board.packages[.disk].map(Rect2D.init) ?? Rect2D(x: 189.1, y: 102.2, width: 49.6, height: 78.3)
        let diskMetric = readings.components[.disk]
        let known = (diskMetric?.available == true) ? diskMetric?.fraction.map(Float.init) : nil
        let cb = HistoryCrossbar(frame: ssdBox, level: known, hot: (known ?? 0) >= 0.78,
                                 read: readings.diskRead, write: readings.diskWrite, still: true)
        let s = HistoryCaliberMachines.ssdLayout(closedBox: ssdBox)
        let colCenterDY = s.colMidY - cb.well.midY
        let colTeleDY: Float = 38.5
        let rowCenterDX = s.rowBarMidX - cb.well.midX
        let rowTeleDX: Float = 27.0
        let colY0 = cb.well.y + 0.8
        let colY1 = cb.well.maxY - 0.8
        let colInnerY0 = cb.well.y + 1.8
        let colInnerY1 = cb.well.maxY - 1.8
        let rowX0 = cb.well.x + 0.8
        let rowX1 = cb.well.maxX - 0.8
        let rowInnerX0 = cb.well.x + 2.8
        let rowInnerX1 = cb.well.maxX - 2.8
        let brassMain = contrast ? F.ivory : F.mix(F.brass, F.rivetShadow, 0.28)
        let brassHi = contrast ? F.ivory : F.mix(F.brass, F.ivory, 0.40)
        let innerMetal = contrast ? F.ivory : F.mix(F.brassBright, F.brassDark, 0.35)

        return ZStack(alignment: .topLeading) {
            // 1. Six vertical brass column bars fanning out along X while telescoping upper & lower inner rods along Y!
            ForEach(0..<HistoryCrossbar.columns, id: \.self) { c in
                let cx = cb.columnX(c)
                let dx = s.colPostX[c] - cx
                let colPose = open ? Transform3D(translation: SIMD3(dx, colCenterDY, 0), anchor: centerAnchor)
                                   : Transform3D(anchor: centerAnchor)
                let upPose = open ? Transform3D(translation: SIMD3(0, -colTeleDY, 0), anchor: centerAnchor)
                                  : Transform3D(anchor: centerAnchor)
                let dnPose = open ? Transform3D(translation: SIMD3(0, colTeleDY, 0), anchor: centerAnchor)
                                  : Transform3D(anchor: centerAnchor)
                Surface3D(id: SC.RigLayer.ssdCol(c).id, transform: colPose) {
                    ZStack(alignment: .topLeading) {
                        // Upper telescoping inner brass rod (100% stowed inside center sleeve at `t = 0`)
                        Surface3D(id: SC.RigLayer.ssdColUp(c).id, transform: upPose) {
                            Canvas(size: size) { f, out in
                                out.line(from: Point2D(x: f.x + cx, y: f.y + colInnerY0),
                                         to: Point2D(x: f.x + cx, y: f.y + colInnerY1),
                                         color: innerMetal, width: 1.35, glow: 0)
                                out.line(from: Point2D(x: f.x + cx - 0.3, y: f.y + colInnerY0),
                                         to: Point2D(x: f.x + cx - 0.3, y: f.y + colInnerY1),
                                         color: brassHi, width: 0.4, glow: 0)
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // Lower telescoping inner brass rod (100% stowed inside center sleeve at `t = 0`)
                        Surface3D(id: SC.RigLayer.ssdColDn(c).id, transform: dnPose) {
                            Canvas(size: size) { f, out in
                                out.line(from: Point2D(x: f.x + cx, y: f.y + colInnerY0),
                                         to: Point2D(x: f.x + cx, y: f.y + colInnerY1),
                                         color: innerMetal, width: 1.35, glow: 0)
                                out.line(from: Point2D(x: f.x + cx - 0.3, y: f.y + colInnerY0),
                                         to: Point2D(x: f.x + cx - 0.3, y: f.y + colInnerY1),
                                         color: brassHi, width: 0.4, glow: 0)
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // Outer rigid column bar sleeve (exact `HistoryCrossbar.drawBase` geometry at `t = 0`!)
                        Canvas(size: size) { f, out in
                            out.line(from: Point2D(x: f.x + cx, y: f.y + colY0),
                                     to: Point2D(x: f.x + cx, y: f.y + colY1),
                                     color: brassMain, width: 1.8, glow: 0)
                            out.line(from: Point2D(x: f.x + cx - 0.4, y: f.y + colY0),
                                     to: Point2D(x: f.x + cx - 0.4, y: f.y + colY1),
                                     color: brassHi, width: 0.55, glow: 0)
                            // Machined brass telescoping collar rings at sleeve ends
                            for gy in [colY0 + 0.8, colY1 - 0.8] {
                                out.roundedRect(Rect2D(x: f.x + cx - 1.3, y: f.y + gy - 0.9, width: 2.6, height: 1.8),
                                                fill: brassHi, cornerRadius: 0.35)
                            }
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }

            // 2. Six horizontal brass row bars fanning out along Y while telescoping left & right inner rods along X!
            ForEach(0..<6, id: \.self) { r in
                let rowIdx = cb.bloomRowIndex(r)
                let ry = cb.rowBarY(rowIdx)
                let dy = s.rowDividerY[r] - ry
                let rowPose = open ? Transform3D(translation: SIMD3(rowCenterDX, dy, 0), anchor: centerAnchor)
                                   : Transform3D(anchor: centerAnchor)
                let leftPose = open ? Transform3D(translation: SIMD3(-rowTeleDX, 0, 0), anchor: centerAnchor)
                                    : Transform3D(anchor: centerAnchor)
                let rightPose = open ? Transform3D(translation: SIMD3(rowTeleDX, 0, 0), anchor: centerAnchor)
                                     : Transform3D(anchor: centerAnchor)
                let closedTint = contrast ? F.ivory : cb.rowBarColor(rowIdx)
                let settledTint = contrast ? F.ivory : F.mix(F.brass, F.rivetShadow, 0.32)
                let barColor = open ? settledTint : closedTint
                Surface3D(id: SC.RigLayer.ssdRow(r).id, transform: rowPose) {
                    ZStack(alignment: .topLeading) {
                        // Left telescoping inner bar (100% stowed inside center sleeve at `t = 0`)
                        Surface3D(id: SC.RigLayer.ssdRowL(r).id, transform: leftPose) {
                            Canvas(size: size) { f, out in
                                out.line(from: Point2D(x: f.x + rowInnerX0, y: f.y + ry + 0.6),
                                         to: Point2D(x: f.x + rowInnerX1, y: f.y + ry + 0.6),
                                         color: ColorRGBA.black.opacity(0.55), width: 1.7, glow: 0)
                                out.line(from: Point2D(x: f.x + rowInnerX0, y: f.y + ry),
                                         to: Point2D(x: f.x + rowInnerX1, y: f.y + ry),
                                         color: innerMetal, width: 1.15, glow: 0)
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // Right telescoping inner bar (100% stowed inside center sleeve at `t = 0`)
                        Surface3D(id: SC.RigLayer.ssdRowR(r).id, transform: rightPose) {
                            Canvas(size: size) { f, out in
                                out.line(from: Point2D(x: f.x + rowInnerX0, y: f.y + ry + 0.6),
                                         to: Point2D(x: f.x + rowInnerX1, y: f.y + ry + 0.6),
                                         color: ColorRGBA.black.opacity(0.55), width: 1.7, glow: 0)
                                out.line(from: Point2D(x: f.x + rowInnerX0, y: f.y + ry),
                                         to: Point2D(x: f.x + rowInnerX1, y: f.y + ry),
                                         color: innerMetal, width: 1.15, glow: 0)
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // Center rigid row bar sleeve (exact `HistoryCrossbar.drawBars` geometry at `t = 0`!)
                        Canvas(size: size) { f, out in
                            out.line(from: Point2D(x: f.x + rowX0, y: f.y + ry + 0.7),
                                     to: Point2D(x: f.x + rowX1, y: f.y + ry + 0.7),
                                     color: ColorRGBA.black.opacity(0.6), width: 2.0, glow: 0)
                            out.line(from: Point2D(x: f.x + rowX0, y: f.y + ry),
                                     to: Point2D(x: f.x + rowX1, y: f.y + ry),
                                     color: barColor, width: 1.5, glow: 0)
                            // Machined brass sleeve collars at both ends
                            for gx in [rowX0 + 0.8, rowX1 - 0.8] {
                                out.roundedRect(Rect2D(x: f.x + gx - 0.9, y: f.y + ry - 1.25, width: 1.8, height: 2.5),
                                                fill: brassHi, cornerRadius: 0.35)
                            }
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 4c. `NET` 2-Tube Telescoping Pneumatic Trunks (Upper Receive `↓` Cyan + Lower Send `↑` Amber, `scale == .one`)

    private func netTelescopingTrunksView(open: Bool, contrast: Bool) -> some SwiftalView {
        let size = stage
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let netBox = board.packages[.network].map(Rect2D.init) ?? Rect2D(x: 24.0, y: 188.0, width: 99.1, height: 39.0)
        let sample = data.screen.sample
        let net = sample?.isAvailable("network") == true ? sample?.network : nil
        let inlet = net.map { HistoryPost.level($0.receivedBytesPerSecond) }
        let outlet = net.map { HistoryPost.level($0.sentBytesPerSecond) }
        let post = HistoryPost(frame: netBox, inlet: inlet, outlet: outlet, still: options.still, belts: [GPURotor(), GPURotor()])
        let n = HistoryCaliberMachines.netLayout()
        let (a, b) = post.run
        let closedW = b - a // 67.6 pt
        let closedMidX = (a + b) * 0.5
        let dxCenter = n.trunkMidX - closedMidX
        let teleHalf = ((n.trunkX1 - n.trunkX0) - closedW) * 0.5 // +43.7 pt per side
        let innerSpan: Float = 58.0 // 100% stowed inside `[a, b]` at `t = 0`, 14.3 pt solid overlap at `t = 0.68`!
        let r = HistoryPost.bore / 2
        let still = options.still
        let targetsY: [Float] = [n.topTrunkY, n.botTrunkY]
        let rates: [Float] = [inlet ?? 0, outlet ?? 0]
        let tints: [ColorRGBA] = [F.steamBright, F.amber]

        return ZStack(alignment: .topLeading) {
            ForEach(0..<2, id: \.self) { tube in
                let y = post.axis(tube)
                let dy = targetsY[tube] - y
                let tint = contrast ? F.ivory : tints[tube]
                let rate = rates[tube]
                let count = HistoryPost.capsules(rate)
                let way: Float = tube == 0 ? 1 : -1

                let tubePose = open ? Transform3D(translation: SIMD3(dxCenter, dy, 0), anchor: centerAnchor)
                                    : Transform3D(anchor: centerAnchor)
                let leftPose = open ? Transform3D(translation: SIMD3(-teleHalf, 0, 0), anchor: centerAnchor)
                                    : Transform3D(anchor: centerAnchor)
                let rightPose = open ? Transform3D(translation: SIMD3(teleHalf, 0, 0), anchor: centerAnchor)
                                     : Transform3D(anchor: centerAnchor)

                Surface3D(id: SC.RigLayer.netTube(tube).id, transform: tubePose) {
                    ZStack(alignment: .topLeading) {
                        // 1. Left telescoping inner glass tube + flared brass mouth (100% stowed inside `[a, b]` at `t = 0`)
                        Surface3D(id: SC.RigLayer.netTubeL(tube).id, transform: leftPose) {
                            Canvas(size: size) { f, out in
                                HistoryPost.drawGlassSegment(&out, x0: f.x + a - 0.5, x1: f.x + a + innerSpan,
                                                             y: f.y + y, bore: HistoryPost.bore - 0.6, contrast: contrast)
                                HistoryPost.drawFlaredMouth(&out, at: f.x + a, y: f.y + y, contrast: contrast)
                                // Left sleeve coupling band
                                let bx = f.x + a + innerSpan - 6.0
                                if contrast {
                                    out.roundedRect(Rect2D(x: bx - 0.8, y: f.y + y - r - 0.4, width: 1.6, height: 2 * r + 0.8),
                                                    fill: F.sootCharcoal, cornerRadius: 0.3, border: F.ivory, borderWidth: 0.5)
                                } else {
                                    F.barrel(&out, Rect2D(x: bx - 0.8, y: f.y + y - r - 0.4, width: 1.6, height: 2 * r + 0.8), F.brass)
                                }
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // 2. Right telescoping inner glass tube + riveted brass flange (100% stowed inside `[a, b]` at `t = 0`)
                        Surface3D(id: SC.RigLayer.netTubeR(tube).id, transform: rightPose) {
                            Canvas(size: size) { f, out in
                                HistoryPost.drawGlassSegment(&out, x0: f.x + b - innerSpan, x1: f.x + b + 0.5,
                                                             y: f.y + y, bore: HistoryPost.bore - 0.6, contrast: contrast)
                                HistoryPost.drawEndFlange(&out, at: f.x + b, y: f.y + y, contrast: contrast)
                                // Right sleeve coupling band
                                let bx = f.x + b - innerSpan + 6.0
                                if contrast {
                                    out.roundedRect(Rect2D(x: bx - 0.8, y: f.y + y - r - 0.4, width: 1.6, height: 2 * r + 0.8),
                                                    fill: F.sootCharcoal, cornerRadius: 0.3, border: F.ivory, borderWidth: 0.5)
                                } else {
                                    F.barrel(&out, Rect2D(x: bx - 0.8, y: f.y + y - r - 0.4, width: 1.6, height: 2 * r + 0.8), F.brass)
                                }
                            }.frame(width: size.width, height: size.height)
                        }.frame(width: size.width, height: size.height)

                        // 3. Center rigid glass pneumatic tube sleeve + live leather-and-felt capsules + brass bands
                        Canvas(size: size) { f, out in
                            HistoryPost.drawGlassSegment(&out, x0: f.x + a - 1.0, x1: f.x + b + 1.0,
                                                         y: f.y + y, bore: HistoryPost.bore, contrast: contrast)
                            // Live directional pneumatic capsules (`↓` cyan left->right, `↑` amber right->left)
                            let capCount = still ? min(1, count) : min(3, count)
                            let pace = still ? Float(0) : HistoryPost.pace(rate)
                            for i in 0..<capCount {
                                for (diameter, trail, col) in [(Float(5.4), Float(0.08), F.walnut),
                                                               (4.0, 0.08, tint),
                                                               (1.5, 0.06, F.mix(tint, F.ivory, 0.6))] {
                                    out.flowPoint(at: Point2D(x: f.x + closedMidX, y: f.y + y),
                                                  travel: SIMD2(way * (closedW - 6.0), 0),
                                                  rate: pace,
                                                  phase: HistoryPost.places[i],
                                                  color: col, diameter: diameter, trail: trail)
                                }
                            }
                            // Specular glass highlight + exact `HistoryPost` 2 center brass clamping bands + outer sleeve collars
                            if !contrast {
                                out.line(from: Point2D(x: f.x + a, y: f.y + y - r + 1.1),
                                         to: Point2D(x: f.x + b, y: f.y + y - r + 1.1),
                                         color: F.ivory.opacity(0.36), width: 0.7, glow: 0)
                            }
                            for bx in [a + 1.2, a + closedW * 0.36, a + closedW * 0.68, b - 1.2] {
                                let band = Rect2D(x: f.x + bx - 0.85, y: f.y + y - r - 0.6, width: 1.7, height: 2 * r + 1.2)
                                if contrast {
                                    out.roundedRect(band, fill: F.sootCharcoal, cornerRadius: 0.3, border: F.ivory, borderWidth: 0.5)
                                } else {
                                    F.barrel(&out, band, F.brass)
                                }
                            }
                        }.frame(width: size.width, height: size.height)
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)
            }
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 4d. `PWR` / `BAT` Secondary Co-Hero Organ (Watt Centrifugal Governor / Mainspring Barrel, `scale == .one`)

    private func pwrSecondaryCoHeroView(hasBattery: Bool, load: Double, open: Bool, contrast: Bool) -> some SwiftalView {
        let size = stage
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let pwrBox = board.packages[.battery].map(Rect2D.init) ?? Rect2D(x: 134.9, y: 188.0, width: 99.1, height: 39.0)
        let p = HistoryCaliberMachines.pwrLayout()
        let still = options.still
        let spinRate: Float = still ? 0 : Float(HistoryEngine.speed(load))
        let spin = still ? GPURotor() : GPURotor(rate: spinRate)
        let pwrMetric = readings.components[.battery]
        let known = (pwrMetric?.available == true) ? pwrMetric?.fraction.map(Float.init) : nil
        let pct = Float(readings.components[.battery]?.fraction ?? 0.5)

        let engine = HistoryEngine(frame: pwrBox, level: known ?? Float(load),
                                   hot: (known ?? Float(load)) >= 0.92, rotor: spin)
        let fusee = HistoryFusee(frame: pwrBox, level: pct, hot: pct <= 0.15, rotor: spin, blurred: false)

        let coOpen: Transform3D = hasBattery
            ? Transform3D(translation: SIMD3(p.barrelX - fusee.barrelCenter.x, p.barrelMidY - fusee.barrelCenter.y, 0),
                          anchor: centerAnchor)
            : Transform3D(translation: SIMD3(p.govX - engine.governorSpindleTop.x, p.govTopY - engine.governorSpindleTop.y, 0),
                          anchor: centerAnchor)
        let stemOpen = Transform3D(translation: SIMD3(0, hasBattery ? 14.0 : 26.0, 0), anchor: centerAnchor)
        let coPose = open ? coOpen : Transform3D(anchor: centerAnchor)
        let stemPose = open ? stemOpen : Transform3D(anchor: centerAnchor)

        return Surface3D(id: SC.RigLayer.pwrCoHero.id, transform: coPose) {
            ZStack(alignment: .topLeading) {
                // Telescoping lower steel drive stem / arbor pin (100% stowed inside the closed spindle at `t = 0`!)
                Surface3D(id: SC.RigLayer.pwrCoStem.id, transform: stemPose) {
                    Canvas(size: size) { f, out in
                        out.translated(by: f.origin) { local in
                            if hasBattery {
                                let bx = fusee.barrel.x
                                F.rod(&local, Point2D(x: bx, y: fusee.plates.top + 3.0),
                                      Point2D(x: bx, y: fusee.plates.bottom - 2.0), gauge: 2.0, shadows: false)
                            } else {
                                let gx = engine.governorSpindleTop.x
                                F.rod(&local, Point2D(x: gx, y: engine.governorSpindleTop.y + 3.0),
                                      Point2D(x: gx, y: engine.governorSpindleBottom.y - 1.0), gauge: 2.1, shadows: false)
                                // Brass collar ring at lower stem tip that seats inside the opened bevel gearbox
                                local.roundedRect(Rect2D(x: gx - 2.2, y: engine.governorSpindleBottom.y - 3.2, width: 4.4, height: 2.4),
                                                  fill: contrast ? F.ivory : F.brassBright, cornerRadius: 0.4)
                            }
                        }
                    }.frame(width: size.width, height: size.height)
                }.frame(width: size.width, height: size.height)

                // Exact 1:1 rigid Watt Centrifugal Flyball Governor (desktop) OR Mainspring Barrel (laptop)
                Canvas(size: size) { f, out in
                    out.translated(by: f.origin) { local in
                        if hasBattery {
                            fusee.drawHeroBarrel(&local, contrast: contrast)
                        } else {
                            engine.drawHeroGovernor(&local, top: engine.governorSpindleTop, contrast: contrast, still: still)
                        }
                    }
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 5. Detent Lock-In Spark Burst

    private func sparkCanvas(at center: Point2D, accent: ColorRGBA) -> some SwiftalView {
        let size = stage
        return Canvas(size: size) { f, out in
            out.translated(by: f.origin) { local in
                for i in 0..<8 {
                    let a = Float(i) * .pi / 4 + 0.18
                    let reach: Float = i.isMultiple(of: 2) ? 14.0 : 9.0
                    local.line(from: .polar(center, 2.5, a), to: .polar(center, reach, a),
                               color: accent, width: i.isMultiple(of: 2) ? 1.5 : 1.0, glow: 0)
                    local.line(from: .polar(center, 2.5, a), to: .polar(center, reach * 0.55, a),
                               color: F.ivory, width: 0.75, glow: 0)
                }
                local.circle(.disk(center, 4.5), fill: accent.opacity(0.45))
                local.circle(.disk(center, 2.2), fill: F.ivory.opacity(0.9))
            }
        }.frame(width: size.width, height: size.height)
    }
}

private extension Mesh3D {
    /// Emits a solid double-capped 3D horological slab (`z in [-halfDepth, +halfDepth]`) with beveled rims on BOTH
    /// front and back faces so Pass 1 `depth32Float` cleanly occludes the reverse face at every angle `0°..194.4°`.
    mutating func doubleSidedSlab(_ rect: Rect2D, cut: Float, halfDepth: Float,
                                  face: ColorRGBA, wall: ColorRGBA, rim: ColorRGBA) {
        let bevel: Float = min(0.8, halfDepth * 0.45)
        let frontCap = rect.expanded(-bevel).corners(max(0.4, cut - 0.5), z: halfDepth)
        let frontShoulder = rect.corners(cut, z: halfDepth - bevel)
        let backShoulder = rect.corners(cut, z: -halfDepth + bevel)
        let backCap = rect.expanded(-bevel).corners(max(0.4, cut - 0.5), z: -halfDepth)

        let f0 = UInt32(vertices.count)
        for p in frontCap {
            vertices.append(Vertex3D(position: p, normal: SIMD3(0, 0, 1), color: face, emissive: 0.55))
        }
        for i in 1...6 { indices += [f0, f0 + UInt32(i), f0 + UInt32(i + 1)] }

        let b0 = UInt32(vertices.count)
        for p in backCap {
            vertices.append(Vertex3D(position: p, normal: SIMD3(0, 0, -1), color: face, emissive: 0.55))
        }
        for i in 1...6 { indices += [b0, b0 + UInt32(i + 1), b0 + UInt32(i)] }

        for i in 0..<8 {
            let j = (i + 1) % 8
            facet(backShoulder[i], backShoulder[j], frontShoulder[j], frontShoulder[i], wall)
            facet(frontShoulder[i], frontShoulder[j], frontCap[j], frontCap[i], rim)
            facet(backCap[i], backCap[j], backShoulder[j], backShoulder[i], rim)
        }
    }
}
