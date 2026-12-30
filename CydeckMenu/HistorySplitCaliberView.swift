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
        let leaves = SC.leaves(for: board, zone: zone)
        let hero = SC.HeroKinematics(zone: zone, board: board, hasBattery: hasBattery)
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

                            // 4. Foreground zone-specific Hero Organ lifting off the clicked closed tile and docking coaxially!
                            Surface3D(id: SC.RigLayer.heroLiftZ.id, transform: heroLiftPose) {
                                Surface3D(id: SC.RigLayer.heroDockZ.id, transform: heroDockPose) {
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
                                                           closing: closing, swapping: swapping),
                                   label: "", role: .group)
                Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                    .frame(width: 8, height: 8)
                    .accessibility(identifier: HistoryCaliberParting.markerID(target: .zone(zone), closing: closing),
                                   label: "", role: .group)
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
                    var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
                    let caliber = HistoryCaliber(board)
                    for w in caliber.wheels where w.isLarge {
                        let burstRate: Float = w.forward ? 2.4 : -2.4
                        F.wheel(&local, w, rotor: GPURotor(rate: burstRate),
                                blurred: pace.rear == .runaway, gloss: 0.55, shadows: false)
                    }
                    out.emitTranslated(local, dx: f.x, dy: f.y)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)

            Surface3D(id: "history.height.sc.rear.small",
                      transform: Transform3D(translation: SIMD3(0, 0, -18))) {
                Canvas(size: size) { f, out in
                    var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
                    let caliber = HistoryCaliber(board)
                    for w in caliber.wheels where !w.isLarge {
                        let burstRate: Float = w.forward ? 3.6 : -3.6
                        F.wheel(&local, w, rotor: GPURotor(rate: burstRate),
                                blurred: pace.rear == .runaway, gloss: 0.55, shadows: false)
                    }
                    for bridge in caliber.bridges { F.bridge(&local, bridge.points, width: bridge.width) }
                    for w in caliber.hubs { F.jewel(&local, at: w.center, radius: w.r > 12 ? 1.6 : 1.2) }
                    out.emitTranslated(local, dx: f.x, dy: f.y)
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
                var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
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
                out.emitTranslated(local, dx: f.x, dy: f.y)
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
                            F.wheel(&full, w, rotor: GPURotor(), blurred: false, gloss: 0.3, shadows: false)
                        }
                        for (i, frame) in board.rotors.enumerated() {
                            let rect = Rect2D(frame)
                            let radius = min(rect.width, rect.height) / 2
                            let well = radius - 3
                            full.circle(.disk(rect.center, well), fill: F.rivetShadow)
                            let known = i < readings.fans.count && readings.fans[i].isKnown
                            let blade = contrast ? F.ivory : (known ? F.brass : F.brassDark)
                            let rotor = i < rotors.count ? rotors[i] : GPURotor()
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
                out.emitTranslated(full, dx: f.x - r.x, dy: f.y - r.y)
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
            // Keep upper pinion rail on the tile; omit the Leibniz stepped drum when CPU is the active Hero Organ!
            F.rod(&out, Point2D(x: box.x + 7, y: calc.shaftY), Point2D(x: box.maxX - 7, y: calc.shaftY), gauge: 2.2, shadows: false)
            if !omitHero {
                let drum = Rect2D(x: calc.run.from - 3, y: calc.drumY - calc.drumRadius + 0.8,
                                  width: calc.run.to - calc.run.from + 7, height: 2 * calc.drumRadius - 1.6)
                F.barrel(&out, drum, F.castIron)
            }

        case .memory:
            let cam = HistoryCamStack(frame: box, level: level, hot: level >= 0.85, pressure: pressure, rotor: GPURotor())
            F.rod(&out, Point2D(x: cam.shaftX, y: box.y + 5), Point2D(x: cam.shaftX, y: box.maxY - 15), gauge: 2.2, shadows: false)
            if !omitHero {
                for i in 0..<5 {
                    let y = cam.foot - Float(i) * 6.0
                    F.hoop(&out, cam.shaftX, y, 11.5, i == 0 ? F.amberWarm : F.copper, width: 4.0)
                }
            }

        case .gpu:
            let proj = HistoryProjector(frame: box, level: level, hot: level >= 0.85, contrast: contrast)
            out.circle(.disk(proj.center, proj.radius + 1.2), fill: F.rivetShadow)
            if !omitHero {
                out.circle(.disk(proj.center, proj.radius), fill: F.brass, ringWidth: 2.6)
                out.circle(.disk(proj.center, proj.radius * 0.55), fill: F.amberWarm)
            }

        case .disk:
            let well = Rect2D(x: box.x + 5, y: box.y + 5, width: box.width - 10, height: box.height - 34)
            out.roundedRect(well, fill: F.rivetShadow, cornerRadius: 1.5, border: F.brassDark, borderWidth: 0.7)
            if !omitHero {
                for c in 0..<6 {
                    let x = well.x + 4 + Float(c) * ((well.width - 8) / 5)
                    out.line(from: Point2D(x: x, y: well.y + 2), to: Point2D(x: x, y: well.maxY - 2),
                             color: F.brass, width: 1.2, glow: 0)
                }
            }

        case .network:
            let post = HistoryPost(frame: box, inlet: level, outlet: level * 0.6, still: true, belts: [GPURotor(), GPURotor()])
            for tube in 0..<2 {
                let y = post.axis(tube)
                let r = Rect2D(x: post.run.from, y: y - 3.2, width: post.run.to - post.run.from, height: 6.4)
                out.roundedRect(r, fill: F.sootCharcoal, cornerRadius: 1.0, border: F.brassDark, borderWidth: 0.6)
            }

        case .battery:
            let eng = HistoryEngine(frame: box, level: level, hot: level >= 0.8, rotor: GPURotor())
            eng.drawBase(&out)
            let cyl = eng.cylinder
            F.barrel(&out, Rect2D(x: cyl.x - 2, y: cyl.midY - 2.6, width: 3, height: 5.2), F.brass)
            F.barrel(&out, cyl, F.heated(F.copper, level), cornerRadius: 1.5)
            for x in [cyl.x + 0.4, cyl.maxX - 2.2] {
                F.barrel(&out, Rect2D(x: x, y: cyl.y - 0.8, width: 1.8, height: cyl.height + 1.6), F.brass)
            }
            let spX = box.x + 63.5
            F.rod(&out, Point2D(x: spX, y: box.y + 6), Point2D(x: spX, y: box.maxY - 5), gauge: 2, shadows: false)
            F.jewel(&out, at: Point2D(x: spX, y: box.y + 6), radius: 1.2)
            if !omitHero {
                let c = eng.wheel.center
                let r = eng.wheel.radius
                out.circle(.disk(c, r), fill: F.brass, ringWidth: 2.2)
                for k in 0..<6 {
                    let a = Float(k) * (.pi / 3)
                    out.line(from: c, to: .polar(c, r - 1.5, a), color: F.brassDark, width: 1.4, glow: 0)
                }
                F.jewel(&out, at: c, radius: 1.6)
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
        let readings = self.readings
        let pressureVal = self.pressure
        let rows = zoneProcesses.rows(for: zone.zoneProcessMetric)
        let isPrimed = zoneProcesses.isPrimed
        let socketsFallback = zoneProcesses.networkSocketFallback
        let still = options.still
        let language = self.language
        let focusedCrown = focusedID == "history.bay.close"
        return ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: r.width, height: r.height)) { f, out in
                var full = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: HistoryBoard.size))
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
                        for part: HistoryCaliberMachines.Part in [.busB, .busA, .seed] {
                            HistoryCaliberMachines.drawPart(
                                &full, part: part, zone: zone, rows: rows, readings: readings,
                                pressure: pressureVal, isPrimed: isPrimed, socketsFallback: socketsFallback,
                                still: still, contrast: contrast, lowPower: lowPower, splitCaliber: true
                            )
                        }
                        HistoryCaliberMachines.drawCrownHeader(
                            &full, zone: zone, readings: readings, pressure: pressureVal,
                            focused: focusedCrown, contrast: contrast, lowPower: lowPower
                        )
                    }
                }
                out.emitTranslated(full, dx: f.x - r.x, dy: f.y - r.y)
            }
            .frame(width: r.width, height: r.height)
            .clipped()
            .padding(EdgeInsets(top: r.y, leading: r.x))
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: - 3b. Physical L-Shaped Brass Transfer Rack Rail (`closedCenter -> corner -> openedCenter`)

    private func transferRailCanvas(hero: SC.HeroKinematics, contrast: Bool) -> some SwiftalView {
        let size = stage
        let p0 = hero.closedCenter
        let corner = Point2D(x: hero.openedCenter.x, y: hero.closedCenter.y)
        let p1 = hero.openedCenter
        let metal = contrast ? F.ivory : F.brass
        let bright = contrast ? F.ivory : F.brassBright
        return Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
            // 1. Machined cast-iron & brass L-shaped transfer rail spine
            let railPts = [p0, corner, p1]
            local.path(railPts, color: F.rivetShadow, width: 7.4)
            local.path(railPts, color: contrast ? F.sootCharcoal : F.castIron, width: 5.4)
            local.path(railPts, color: metal, width: 2.2)
            local.path(railPts, color: bright.opacity(0.75), width: 0.8)

            // 2. Machined rack-and-pinion teeth along Leg 1 (horizontal) meshing with the Hero Organ!
            let dx = corner.x - p0.x
            let hSteps = max(2, Int(abs(dx) / 3.6))
            for i in 1..<hSteps {
                let tx = p0.x + dx * Float(i) / Float(hSteps)
                local.line(from: Point2D(x: tx, y: p0.y - 4.4), to: Point2D(x: tx, y: p0.y - 2.2),
                           color: bright, width: 1.15, glow: 0)
            }

            // 3. Machined vertical rack-and-pinion teeth along Leg 2 (vertical climb) meshing with the 16-tooth Hero wheel!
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

            // Open-jaw docking fork cradling `openedCenter`
            local.circle(.disk(p1, 5.4), fill: F.rivetShadow)
            local.circle(.disk(p1, 4.4), fill: bright, ringWidth: 1.5)
            F.jewel(&local, at: p1, radius: 1.5)

            out.emitTranslated(local, dx: f.x, dy: f.y)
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
            var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
            switch hero.zone {
            case .cpu:
                // Turned cast-iron Leibniz stepped drum (`w = 123, h = 27`, matching opened `drawCPUPart` pillow-block span!)
                // with 3D live rotating stepped brass teeth & turned brass end flanges!
                let drumW: Float = 114.0
                let drumR: Float = 13.5
                let cyl = Rect2D(x: c.x - drumW * 0.5, y: c.y - drumR, width: drumW, height: drumR * 2)
                local.roundedRect(cyl.expanded(1.2), fill: F.rivetShadow, cornerRadius: 2.0)
                if contrast {
                    local.roundedRect(cyl, fill: F.sootCharcoal, cornerRadius: 1.4, border: F.ivory, borderWidth: 0.9)
                } else {
                    F.barrel(&local, cyl, F.castIron, cornerRadius: 1.4)
                }
                let engaged = Int((min(1, max(0, load)) * 9.0).rounded())
                let brightTooth = contrast ? F.ivory : F.mix(heat, F.ivory, 0.35)
                let idleTooth = contrast ? F.ivory.opacity(0.32) : F.mix(F.brassDark, F.castIron, 0.45)
                let rate: Float = still ? 0 : Float(0.24 + 1.25 * load)
                if still {
                    for step in 1...9 {
                        let frac = Float(step) / 9.0
                        let sy = cyl.y + 2.5 + Float(step - 1) * ((cyl.height - 5.0) / 8.0)
                        let startX = cyl.x + 3.0 + (cyl.width - 7.0) * (1.0 - frac) * 0.78
                        let lit = step <= max(1, engaged)
                        local.line(from: Point2D(x: startX, y: sy), to: Point2D(x: cyl.maxX - 3.0, y: sy),
                                   color: lit ? brightTooth : idleTooth, width: lit ? 1.55 : 0.9, glow: 0)
                    }
                } else {
                    for k in 1...9 {
                        let fromX = cyl.x + 3.5 + (cyl.width - 7.0) * (Float(k) - 0.5) / 9.0
                        let toX = cyl.maxX - 3.0
                        let col = k <= max(1, engaged) ? brightTooth : idleTooth
                        let count = max(2, Int((toX - fromX) / 3.4))
                        let a = Float(k) / 10.0 * 2 * .pi
                        for i in 0...count {
                            let tx = fromX + (toX - fromX) * Float(i) / Float(count)
                            local.spinningPoint(SIMD3(0, (drumR - 1.2) * sin(a), (drumR - 1.2) * cos(a)),
                                                about: Point2D(x: tx, y: c.y), axis: SIMD3(1, 0, 0),
                                                rate: Double(rate), phase: 0, focalDistance: drumR * 4.2,
                                                color: col, diameter: 2.1)
                        }
                    }
                }
                for fx in [cyl.x, cyl.maxX] {
                    let fl = Rect2D(x: fx - 1.5, y: cyl.y - 1.2, width: 3.0, height: cyl.height + 2.4)
                    if contrast {
                        local.roundedRect(fl, fill: F.sootCharcoal, cornerRadius: 0.5, border: F.ivory, borderWidth: 0.7)
                    } else {
                        F.barrel(&local, fl, F.brassBright, cornerRadius: 0.5)
                    }
                }
                F.jewel(&local, at: Point2D(x: cyl.x + 4.0, y: c.y), radius: 1.4)
                F.jewel(&local, at: Point2D(x: cyl.maxX - 4.0, y: c.y), radius: 1.4)

            case .memory:
                // Knurled bronze cam-press compression handwheel & stacked bronze compression core (`r = 13.5`)
                // turning a full 360° as it climbs into the twin-baluster screw-press head at `(58, 73)`!
                let springCol: ColorRGBA = contrast ? F.ivory
                    : (pressureVal ?? 0) >= 0.9 ? F.rustBright
                    : (pressureVal ?? 0) >= 0.4 ? F.amberWarm : F.verdigrisBright
                let r: Float = 13.2
                for i in 0..<16 {
                    let a = Float(i) * (2 * .pi / 16.0)
                    local.line(from: .polar(c, r - 0.5, a), to: .polar(c, r + 1.6, a),
                               color: F.rivetShadow, width: 2.1, glow: 0)
                    local.line(from: .polar(c, r - 0.2, a), to: .polar(c, r + 1.3, a),
                               color: contrast ? F.ivory : F.brassBright, width: 1.0, glow: 0)
                }
                local.circle(.disk(c, r + 0.6), fill: F.rivetShadow)
                local.circle(.disk(c, r), fill: contrast ? F.sootCharcoal : F.copper,
                             gradient: contrast ? nil : F.lit(F.copper, 0.42, 0.55))
                local.circle(.disk(c, r * 0.72), fill: contrast ? F.sootCharcoal : F.amberWarm,
                             gradient: contrast ? nil : F.lit(F.amberWarm, 0.40, 0.50))
                local.circle(.disk(c, r * 0.42), fill: F.rivetShadow)
                for k in 0..<4 {
                    let a = Float(k) * (.pi / 2)
                    local.line(from: .polar(c, 3.0, a), to: .polar(c, r - 1.5, a),
                               color: contrast ? F.ivory : F.brassBright, width: 1.6, glow: 0)
                }
                local.circle(.disk(c, r), fill: contrast ? F.ivory : springCol, ringWidth: 2.0)
                F.jewel(&local, at: c, radius: 2.1)

            case .gpu:
                // True 8-blade Leica curved metallic iris ring (`r = 25.0`, hollow center so live GPU % shines through!)
                // twisting 360° into the opened `r = 34.0` graduated brass projector lens barrel at `(129, 86)`!
                let fLoad = Float(min(1, max(0, load)))
                let outerR: Float = 26.2
                let aperture: Float = 10.5 + fLoad * 5.0
                local.circle(.disk(c, outerR + 1.2), fill: F.rivetShadow, ringWidth: 4.5)
                for k in 0..<8 {
                    let a0 = Float(k) * (2 * .pi / 8) + fLoad * 0.46
                    let pts = (0...6).map { step -> Point2D in
                        let t = Float(step) / 6.0
                        let rad = aperture + (outerR - 2.6 - aperture) * t
                        let ang = a0 + t * 0.72
                        return .polar(c, rad, ang)
                    }
                    let metal = contrast ? F.sootCharcoal : F.mix(HistoryMovement.steel, F.castIron, k.isMultiple(of: 2) ? 0.25 : 0.46)
                    local.path(pts, color: F.rivetShadow, width: 5.8)
                    local.path(pts, color: metal, width: 4.6)
                    local.path(pts, color: contrast ? F.ivory.opacity(0.8) : F.mix(HistoryMovement.steel, F.ivory, 0.45), width: 0.65)
                }
                // Bayonet outer brass index lugs (4 tabs) + knurled brass collar
                for k in 0..<4 {
                    let a = Float(k) * (.pi / 2) + .pi / 4
                    local.line(from: .polar(c, outerR - 0.5, a), to: .polar(c, outerR + 2.6, a),
                               color: contrast ? F.ivory : F.brassBright, width: 3.0, glow: 0)
                }
                local.circle(.disk(c, outerR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 2.8,
                             gradient: contrast ? nil : F.lit(F.brassBright, 0.5, 0.55))
                local.circle(.disk(c, aperture), fill: contrast ? F.ivory : heat, ringWidth: 1.2)

            case .disk:
                // Vertical brass louver shutter cartridge (`w = 18, h = 44`) that physically pivots `-90°` to lock
                // horizontally onto the opened `SSD` crossbar upper shutter shaft at `(129, 56.5)`!
                let body = Rect2D(x: c.x - 9.0, y: c.y - 26.0, width: 18.0, height: 52.0)
                local.roundedRect(body.expanded(1.0), fill: F.rivetShadow, cornerRadius: 2.0)
                local.roundedRect(body, fill: contrast ? F.sootCharcoal : F.castIron, cornerRadius: 1.6,
                                  border: contrast ? F.ivory : F.brassBright, borderWidth: 1.0)
                // Central rocker arbor running along the tall axis (becomes horizontal shaft after -90° pivot!)
                F.rod(&local, Point2D(x: c.x, y: body.y + 2), Point2D(x: c.x, y: body.maxY - 2), gauge: 2.2, shadows: false)
                let slats = 8
                let used = Int((diskFrac * Float(slats)).rounded())
                for i in 0..<slats {
                    let sy = body.y + 5.5 + Float(i) * ((body.height - 11.0) / Float(slats - 1))
                    let isUsed = i < used
                    let col: ColorRGBA = contrast ? (isUsed ? F.ivory : F.sootCharcoal)
                        : (isUsed ? F.amberWarm : F.verdigrisBright)
                    local.line(from: Point2D(x: body.x + 3.0, y: sy), to: Point2D(x: body.maxX - 3.0, y: sy),
                               color: F.rivetShadow, width: 3.4, glow: 0)
                    local.line(from: Point2D(x: body.x + 3.0, y: sy), to: Point2D(x: body.maxX - 3.0, y: sy),
                               color: col, width: 2.2, glow: 0)
                }
                F.jewel(&local, at: Point2D(x: c.x, y: body.y + 3.5), radius: 1.3)
                F.jewel(&local, at: Point2D(x: c.x, y: body.maxY - 3.5), radius: 1.3)

            case .network:
                // Precision Bourdon pressure dial gauge (`r = 13.5`, with 16 outer brass gear teeth for no-slip vertical climb!)
                // rolling up the left supply header & locking upright into `(42.0, 61.0)`!
                let dialR: Float = 13.5
                for i in 0..<16 {
                    let a = Float(i) * (2 * .pi / 16.0)
                    local.line(from: .polar(c, dialR - 0.5, a), to: .polar(c, dialR + 1.5, a),
                               color: F.rivetShadow, width: 1.9, glow: 0)
                    local.line(from: .polar(c, dialR - 0.2, a), to: .polar(c, dialR + 1.2, a),
                               color: contrast ? F.ivory : F.brass, width: 0.95, glow: 0)
                }
                local.circle(.disk(c, dialR + 1.2), fill: F.rivetShadow)
                local.circle(.disk(c, dialR), fill: F.sootCharcoal,
                             gradient: contrast ? nil : F.hollow(F.rivetShadow, 0.35))
                local.circle(.disk(c, dialR - 2.6), fill: contrast ? F.ivory.opacity(0.35) : F.parchment.opacity(0.22), ringWidth: 0.7)
                local.circle(.disk(c, dialR), fill: contrast ? F.ivory : F.brassBright, ringWidth: 1.9,
                             gradient: contrast ? nil : F.lit(F.brassBright, 0.48, 0.55))
                for tick in 0...8 {
                    let a = (-140.0 + Float(tick) * (280.0 / 8.0)) * .pi / 180 - .pi / 2
                    let major = tick.isMultiple(of: 2)
                    local.line(from: .polar(c, dialR - (major ? 4.2 : 3.0), a), to: .polar(c, dialR - 1.5, a),
                               color: tick >= 7 && !contrast ? F.rustBright : (contrast ? F.ivory : F.parchment),
                               width: major ? 0.75 : 0.45, glow: 0)
                }
                let needleA = (-140.0 + Float(min(1, max(0, load))) * 280.0) * .pi / 180 - .pi / 2
                local.line(from: c, to: .polar(c, dialR - 3.2, needleA),
                           color: contrast ? F.ivory : F.verdigrisBright, width: 1.5, glow: 0)
                if !contrast {
                    local.line(from: Point2D(x: c.x - 5.5, y: c.y - 6.0), to: Point2D(x: c.x - 1.0, y: c.y - 8.5),
                               color: F.ivory.opacity(0.35), width: 1.0, glow: 0)
                }
                F.rivet(&local, at: c, radius: 1.7, cap: F.copper)

            case .battery:
                // Desktop `PWR` spoked rack-pinion flywheel (`r = 14.4`) OR Laptop `BAT` Fusee Great Wheel (`r = 14.4`)
                let r = hero.closedRadius
                let spinRate: Float = still ? 0 : Float(0.28 + 1.35 * load)
                let teeth = hero.hasBattery ? 24 : 18
                for i in 0..<teeth {
                    let a = Float(i) * (2 * .pi / Float(teeth))
                    local.line(from: .polar(c, r - 0.5, a), to: .polar(c, r + 1.5, a),
                               color: F.rivetShadow, width: 2.0, glow: 0)
                    local.line(from: .polar(c, r - 0.3, a), to: .polar(c, r + 1.2, a),
                               color: contrast ? F.ivory : F.brassBright, width: 1.0, glow: 0)
                }
                local.circle(.disk(c, r + 0.6), fill: F.rivetShadow, ringWidth: 3.2)
                let rotor = spinRate > 0 ? GPURotor(rate: spinRate) : GPURotor()
                local.rotating(about: c, rotor: rotor) { emitter in
                    for k in 0..<6 {
                        let a = Float(k) * (.pi / 3)
                        emitter.line(from: c, to: .polar(c, r - 1.4, a), color: F.rivetShadow, width: 2.6, glow: 0)
                        emitter.line(from: c, to: .polar(c, r - 1.4, a),
                                     color: contrast ? F.ivory : F.mix(F.castIron, F.brassBright, 0.62), width: 1.5, glow: 0)
                    }
                    emitter.line(from: c, to: .polar(c, 7.2, 0), color: F.rivetShadow, width: 3.6, glow: 0)
                    emitter.line(from: c, to: .polar(c, 7.2, 0),
                                 color: contrast ? F.ivory : HistoryMovement.steel, width: 2.2, glow: 0)
                    let pin = Point2D.polar(c, 7.2, 0)
                    emitter.circle(.disk(pin, 1.3), fill: F.ivory)
                }
                local.circle(.disk(c, r), fill: heat, ringWidth: 2.5,
                             gradient: contrast ? nil : F.lit(heat, 0.50, 0.58))
                local.circle(.disk(c, 3.4), fill: contrast ? F.ivory : F.brass,
                             gradient: contrast ? nil : F.lit(F.brass, 0.5, 0.4))
                F.jewel(&local, at: c, radius: 1.8)
            }
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 5. Detent Lock-In Spark Burst

    private func sparkCanvas(at center: Point2D, accent: ColorRGBA) -> some SwiftalView {
        let size = stage
        return Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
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
            out.emitTranslated(local, dx: f.x, dy: f.y)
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
