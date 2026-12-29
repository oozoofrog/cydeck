import CydeckCore
import Foundation
import Swiftal
import simd

/// Renders the **Architecture C ("Split Caliber")** desktop `PWR` prototype directly inside `HistoryBoard.viewportID`:
/// - Subtle `2.0°` breathing stage tilt (`tiltIn` → `tiltOut`, returning to exact `0.0°` before lock),
/// - Live spinning rear brass clockwork gear train (`rearShift` at `z = -48` + `+4π` torque burst),
/// - 9 disjoint double-faced `4 pt` Pass 1 `Scene3D` brass/cast-iron leaves turning around their own cell center axes
///   with coaxial `+8.0%` overshoot slam (`+270° easeOut` + `-90° easeInOut`),
/// - The real closed `HistoryEngine` spoked flywheel (`r14.4`) staying live in the foreground (`z = +64`), cocking back
///   to TDC, rolling without slipping along two perpendicular rack legs (`1.14` CCW + `1.45` CW turns), and docking
///   coaxially as the inner spoked hub of the opened `r22.5` `PWR` flywheel,
/// - Detent lock-in seam sparks (`dockSpark` & `valveSpark`) firing on hub seating & inline valve engagement.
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

    var body: some SwiftalView {
        let size = stage
        let leaves = SC.leaves(for: board)
        let hero = SC.HeroFlywheel(board: board)
        let centerAnchor = SIMD3<Float>(0.5, 0.5, 0)
        let open = !closing
        let contrast = options.increaseContrast
        let lowPower = options.lowPower
        let load = HistoryPhysicalLoad.drive(.battery, readings)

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
        let cockAngle: Float = -32.0 * .pi / 180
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
        let valvePos = Point2D(x: HistoryCaliberMachines.frame.midX + 16.0,
                               y: HistoryCaliberMachines.frame.y + 33.0 + 78.0)
        let valveAnchor = SIMD3<Float>(valvePos.x / size.width, valvePos.y / size.height, 0)
        let dockInPose = open
            ? Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: dockAnchor, opacity: 0.95)
            : Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: dockAnchor, opacity: 0)
        let dockOutPose = Transform3D(rotationEuler: SIMD3(0, 0, 0.55), scale: SIMD3(repeating: 1.25), anchor: dockAnchor, opacity: 0)
        let valveInPose = open
            ? Transform3D(translation: SIMD3(0, 0, 4.0), scale: .one, anchor: valveAnchor, opacity: 0.95)
            : Transform3D(translation: SIMD3(0, 0, 4.0), scale: SIMD3(repeating: 0.25), anchor: valveAnchor, opacity: 0)
        let valveOutPose = Transform3D(rotationEuler: SIMD3(0, 0, -0.55), scale: SIMD3(repeating: 1.25), anchor: valveAnchor, opacity: 0)
        let bayGatePose = open
            ? Transform3D(anchor: centerAnchor)
            : Transform3D(translation: SIMD3(0, 0, -90.0), anchor: centerAnchor)

        return L10n.withLocale(language.rawValue) {
            ZStack(alignment: .topLeading) {
                Surface3D(id: SC.RigLayer.tiltIn.id, transform: tiltInPose) {
                    Surface3D(id: SC.RigLayer.tiltOut.id, transform: tiltOutPose) {
                        ZStack(alignment: .topLeading) {
                            // 1. Live running rear clockwork gear train (exposed through opening leaf gaps during Beat 1!).
                            //    Stationary caseplate + hub-spinning caliber wheels stay inside `rearShift` (0 px overhang),
                            //    while a coaxial `r = 92 pt` mainspring turbine wheel fires the `+4π` torque burst inside `rearBurst`!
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
                                doubleFacedLeaf(leaf, load: load, open: open, contrast: contrast, lowPower: lowPower)
                            }

                            // 3. Opened `PWR` foreground mechanisms (steam cylinder, governor, header, 5 glass columns, crown)
                            //    gated behind the opaque rear case plate (`z = -90`) while leaves turn, then rising onto the chassis.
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
                                    onClose: onClose
                                ).frame(width: size.width, height: size.height)
                            }.frame(width: size.width, height: size.height)

                            // 4. Foreground no-slip rolling Hero Flywheel (`r14.4` -> docks coaxially inside `r22.5` hub!).
                            Surface3D(id: SC.RigLayer.heroLiftZ.id, transform: heroLiftPose) {
                                Surface3D(id: SC.RigLayer.heroDockZ.id, transform: heroDockPose) {
                                    Surface3D(id: SC.RigLayer.heroTranslateX.id, transform: heroTXPose) {
                                        Surface3D(id: SC.RigLayer.heroTranslateY.id, transform: heroTYPose) {
                                            Surface3D(id: SC.RigLayer.heroCockOuter.id, transform: heroCockOuterPose) {
                                                Surface3D(id: SC.RigLayer.heroCockInner.id, transform: heroCockInnerPose) {
                                                    Surface3D(id: SC.RigLayer.heroRoll1.id, transform: heroRoll1Pose) {
                                                        Surface3D(id: SC.RigLayer.heroRoll2.id, transform: heroRoll2Pose) {
                                                            heroFlywheelCanvas(hero: hero, load: load, contrast: contrast)
                                                        }.frame(width: size.width, height: size.height)
                                                    }.frame(width: size.width, height: size.height)
                                                }.frame(width: size.width, height: size.height)
                                            }.frame(width: size.width, height: size.height)
                                        }.frame(width: size.width, height: size.height)
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                            }.frame(width: size.width, height: size.height)

                            // 5. Detent lock-in sparks (nested On/Off gate: invisible until `0.68 s`, crisp flash on lock, gone by `0.84 s`).
                            if !contrast && !lowPower {
                                Surface3D(id: SC.RigLayer.dockSparkIn.id, transform: dockInPose) {
                                    Surface3D(id: SC.RigLayer.dockSparkOut.id, transform: dockOutPose) {
                                        sparkCanvas(at: hero.openedCenter, accent: F.amber)
                                    }.frame(width: size.width, height: size.height)
                                }.frame(width: size.width, height: size.height)
                                Surface3D(id: SC.RigLayer.valveSparkIn.id, transform: valveInPose) {
                                    Surface3D(id: SC.RigLayer.valveSparkOut.id, transform: valveOutPose) {
                                        sparkCanvas(at: valvePos, accent: F.brassBright)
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
                                       role: .button, isSelected: id == bay.zone, isEnabled: false)
                        .padding(EdgeInsets(top: Float(box.minY), leading: Float(box.minX)))
                }
                Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                    .frame(width: 8, height: 8)
                    .accessibility(identifier: SC.markerID(closing: closing, swapping: swapping),
                                   label: "", role: .group)
                Canvas(size: Size2D(width: 8, height: 8)) { _, _ in }
                    .frame(width: 8, height: 8)
                    .accessibility(identifier: HistoryCaliberParting.markerID(target: .zone(bay.zone), closing: closing),
                                   label: "", role: .group)
            }.frame(width: size.width, height: size.height)
        }
    }

    // MARK: - 1. Live Rear Clockwork Gear Train

    private var rearClockworkView: some SwiftalView {
        let size = stage
        let board = self.board
        let trains = self.trains
        let pace = self.pace
        return ZStack(alignment: .topLeading) {
            // Opaque Pass 1 `Scene3D` rear watch-case backplate (`z = -38` inside `rearShift` -> `-86` when sunk)
            // so stowed bay layers at `z = -90` are 100% hardware-occluded behind the roaring brass clockwork gears!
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

    /// Coaxial `r = 90 pt` brass mainspring drive ring centered at `(129, 124)` (`[39..219] × [34..214]`, strictly
    /// inside `HistoryCaliberMachines.frame` at ALL angles `0..4π`) so the `+4π` burst never pokes past the watch bezel.
    private var rearMainspringWheelView: some SwiftalView {
        let size = stage
        let center = Point2D(x: size.width * 0.5, y: size.height * 0.5)
        let r: Float = 88.0
        return Surface3D(id: "history.height.sc.rear.mainspring",
                         transform: Transform3D(translation: SIMD3(0, 0, -26))) {
            Canvas(size: size) { f, out in
                var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
                // 36 outer brass crown gear teeth + inner torque ring + 8 skeletal spokes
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

    private func doubleFacedLeaf(_ leaf: SC.Leaf, load: Double, open: Bool,
                                 contrast: Bool, lowPower: Bool) -> some SwiftalView {
        let size = stage
        let poses = SC.leafTransforms(for: leaf, open: open)
        let backRot = leaf.axis == .x ? SIMD3<Float>(.pi, 0, 0) : SIMD3<Float>(0, .pi, 0)
        return Surface3D(id: leaf.outerID, transform: poses.outer) {
            Surface3D(id: leaf.innerID, transform: poses.inner) {
                ZStack(alignment: .topLeading) {
                    // Pass 1: Double-capped 4 pt opaque brass-edged cast-iron slab (`z: -2.0 ... +2.0`, writes depth32Float on BOTH sides!).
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

                    // Front face (`z = +2.18`): clipped real closed watch dial cell!
                    Surface3D(id: leaf.frontID,
                              transform: Transform3D(translation: SIMD3(0, 0, SC.faceOffsetZ))) {
                        frontCellView(leaf)
                    }.frame(width: size.width, height: size.height, alignment: .topLeading)

                    // Back face (`z = -2.18`, pre-rotated π about leaf center): arrives 0° right-side-up as opened chassis!
                    Surface3D(id: leaf.backID,
                              transform: Transform3D(translation: SIMD3(0, 0, -SC.faceOffsetZ),
                                                     rotationEuler: backRot,
                                                     anchor: leaf.anchor)) {
                        backCellView(leaf, load: load, contrast: contrast, lowPower: lowPower)
                    }.frame(width: size.width, height: size.height, alignment: .topLeading)
                }.frame(width: size.width, height: size.height)
            }.frame(width: size.width, height: size.height)
        }.frame(width: size.width, height: size.height)
    }

    /// Front face of one leaf: real closed watch face clipped cleanly in flat pre-projection space to `leaf.rect`.
    /// On `.pwr`, omits the spoked flywheel because the real spoked flywheel rides live on the foreground Hero Carriage.
    private func frontCellView(_ leaf: SC.Leaf) -> some SwiftalView {
        let r = leaf.rect
        let board = self.board
        let readings = self.readings
        let rotors = self.rotors
        let cores = self.cores
        let clock = self.clock
        let tiles = self.tiles
        let contrast = options.increaseContrast
        let language = self.language
        let load = HistoryPhysicalLoad.drive(.battery, readings)

        let size = stage
        return ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: r.width, height: r.height)) { f, out in
                var full = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: HistoryBoard.size))
                // Dark horological cast-iron watch mainplate bed underneath every cell (matches closed dial frame-0!).
                full.roundedRect(r, fill: F.rivetShadow, cornerRadius: 0)
                L10n.withLocale(language.rawValue) {
                    switch leaf.id {
                    case .b1Left, .b1Center, .b1Right:
                        // Draw subtle rear clockwork silhouette inside B1 well + fan rotors + P/E core movements + clock!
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

                    case .mem, .cpu, .gpu, .ssd, .net:
                        let metric: MetricID = switch leaf.id {
                        case .mem: .memory
                        case .cpu: .cpu
                        case .gpu: .gpu
                        case .ssd: .disk
                        default: .network
                        }
                        if metric == .memory || metric == .cpu || metric == .disk {
                            for pin in board.pins(left: true) + board.pins(left: false) {
                                full.roundedRect(Rect2D(pin), fill: F.brassDark, cornerRadius: 0)
                            }
                        }
                        tiles.face(&full, metric)
                        tiles.drawRegisterDigits(&full, metric)
                        tiles.drawRegisterBezels(&full, metric)
                        if let box = board.packages[metric].map(Rect2D.init) {
                            drawClosedTileOrganPreview(&full, metric: metric, box: box, contrast: contrast)
                        }

                    case .pwr:
                        // Real closed `PWR` tile face + steam cylinder + Watt governor, WITHOUT the spoked flywheel
                        // (which is already alive on the foreground Hero Carriage right at `z = +2.6`!).
                        tiles.face(&full, .battery)
                        tiles.drawRegisterDigits(&full, .battery)
                        tiles.drawRegisterBezels(&full, .battery)
                        if let box = board.packages[.battery].map(Rect2D.init) {
                            let eng = HistoryEngine(frame: box, level: Float(load), hot: load >= 0.8, rotor: GPURotor())
                            eng.drawBase(&full)
                            let cyl = eng.cylinder
                            F.barrel(&full, Rect2D(x: cyl.x - 2, y: cyl.midY - 2.6, width: 3, height: 5.2), F.brass)
                            F.barrel(&full, cyl, F.heated(F.copper, Float(load)), cornerRadius: 1.5)
                            for x in [cyl.x + 0.4, cyl.maxX - 2.2] {
                                F.barrel(&full, Rect2D(x: x, y: cyl.y - 0.8, width: 1.8, height: cyl.height + 1.6), F.brass)
                            }
                            let spX = box.x + 63.5
                            F.rod(&full, Point2D(x: spX, y: box.y + 6), Point2D(x: spX, y: box.maxY - 5), gauge: 2, shadows: false)
                            F.jewel(&full, at: Point2D(x: spX, y: box.y + 6), radius: 1.2)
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

    private func drawClosedTileOrganPreview(_ out: inout PrimitiveEmitter, metric: MetricID,
                                            box: Rect2D, contrast: Bool) {
        let level = Float(HistoryPhysicalLoad.drive(metric, readings))
        switch metric {
        case .cpu:
            let calc = HistoryCalculator(frame: box, level: level, hot: level >= 0.85,
                                         rotor: GPURotor(), blurred: false, still: true)
            let drum = Rect2D(x: calc.run.from - 3, y: calc.drumY - calc.drumRadius + 0.8,
                              width: calc.run.to - calc.run.from + 7, height: 2 * calc.drumRadius - 1.6)
            F.barrel(&out, drum, F.castIron)
            F.rod(&out, Point2D(x: box.x + 7, y: calc.shaftY), Point2D(x: box.maxX - 7, y: calc.shaftY), gauge: 2.6, shadows: false)
        case .memory:
            let cam = HistoryCamStack(frame: box, level: level, hot: level >= 0.85, pressure: pressure, rotor: GPURotor())
            F.rod(&out, Point2D(x: cam.shaftX, y: box.y + 5), Point2D(x: cam.shaftX, y: box.maxY - 15), gauge: 2.2, shadows: false)
            for i in 0..<5 {
                let y = cam.foot - Float(i) * 6.0
                F.hoop(&out, cam.shaftX, y, 11.5, i == 0 ? F.amberWarm : F.copper, width: 4.0)
            }
        case .gpu:
            let proj = HistoryProjector(frame: box, level: level, hot: level >= 0.85, contrast: contrast)
            out.circle(.disk(proj.center, proj.radius), fill: F.brass, ringWidth: 2.6)
            out.circle(.disk(proj.center, proj.radius * 0.55), fill: F.amberWarm)
        case .disk:
            let well = Rect2D(x: box.x + 5, y: box.y + 5, width: box.width - 10, height: box.height - 34)
            out.roundedRect(well, fill: F.rivetShadow, cornerRadius: 1.5, border: F.brassDark, borderWidth: 0.7)
            for c in 0..<6 {
                let x = well.x + 4 + Float(c) * ((well.width - 8) / 5)
                out.line(from: Point2D(x: x, y: well.y + 2), to: Point2D(x: x, y: well.maxY - 2),
                         color: F.brass, width: 1.2, glow: 0)
            }
        case .network:
            let post = HistoryPost(frame: box, inlet: level, outlet: level * 0.6, still: true, belts: [GPURotor(), GPURotor()])
            for tube in 0..<2 {
                let y = post.axis(tube)
                let r = Rect2D(x: post.run.from, y: y - 3.2, width: post.run.to - post.run.from, height: 6.4)
                out.roundedRect(r, fill: F.sootCharcoal, cornerRadius: 1.0, border: F.brassDark, borderWidth: 0.6)
            }
        case .battery:
            break
        }
    }

    /// Back face of one leaf: real machined cast-iron & brass section of the opened `PWR` mainplate chassis,
    /// with bolted brass seam coupling flanges along every internal partition edge (`H2` joint aesthetics).
    private func backCellView(_ leaf: SC.Leaf, load: Double, contrast: Bool, lowPower: Bool) -> some SwiftalView {
        let size = stage
        let r = leaf.rect
        let frame = HistoryCaliberMachines.frame
        return ZStack(alignment: .topLeading) {
            Canvas(size: Size2D(width: r.width, height: r.height)) { f, out in
                var full = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: HistoryBoard.size))
                // Slice the exact opened watch mainplate & recessed horological bed onto this leaf's back face!
                HistoryCaliberMachines.drawCaliberFrame(&full, zone: .battery, load: load,
                                                        contrast: contrast, lowPower: lowPower)
                // Add subtle machined brass coupling flanges along internal cut edges so locked seams read as bolted armor plates.
                if !contrast {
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
                out.emitTranslated(full, dx: f.x - r.x, dy: f.y - r.y)
            }
            .frame(width: r.width, height: r.height)
            .clipped()
            .padding(EdgeInsets(top: r.y, leading: r.x))
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    // MARK: - 4. Foreground No-Slip Rolling Hero Flywheel (`r14.4`)

    private func heroFlywheelCanvas(hero: SC.HeroFlywheel, load: Double, contrast: Bool) -> some SwiftalView {
        let size = stage
        let c = hero.closedCenter
        let r = hero.closedRadius // 14.4 pt
        let heat = contrast ? F.ivory : HistoryPhysicalLoad.temperColor(heat: max(0.38, load), highContrast: contrast)
        let spinRate: Float = options.still ? 0 : Float(0.28 + 1.35 * load)
        return Canvas(size: size) { f, out in
            var local = PrimitiveEmitter(bounds: Rect2D(origin: .zero, size: size))
            // Outer machined rack-pinion teeth (18 teeth) so the user visibly tracks exact no-slip rolling!
            for i in 0..<18 {
                let a = Float(i) * (2 * .pi / 18.0)
                local.line(from: .polar(c, r - 0.5, a), to: .polar(c, r + 1.5, a),
                           color: F.rivetShadow, width: 2.0, glow: 0)
                local.line(from: .polar(c, r - 0.3, a), to: .polar(c, r + 1.2, a),
                           color: contrast ? F.ivory : F.brassBright, width: 1.0, glow: 0)
            }
            // Dark recessed dish + 6 live rotating spokes (composed on top of the carriage's no-slip roll!)
            local.circle(.disk(c, r + 0.6), fill: F.rivetShadow, ringWidth: 3.2)
            let rotor = spinRate > 0 ? GPURotor(rate: spinRate) : GPURotor()
            local.rotating(about: c, rotor: rotor) { emitter in
                for k in 0..<6 {
                    let a = Float(k) * (.pi / 3)
                    emitter.line(from: c, to: .polar(c, r - 1.4, a), color: F.rivetShadow, width: 2.6, glow: 0)
                    emitter.line(from: c, to: .polar(c, r - 1.4, a),
                                 color: contrast ? F.ivory : F.mix(F.castIron, F.brassBright, 0.62), width: 1.5, glow: 0)
                }
                // Steel crank web & ivory crank pin
                emitter.line(from: c, to: .polar(c, 7.2, 0), color: F.rivetShadow, width: 3.6, glow: 0)
                emitter.line(from: c, to: .polar(c, 7.2, 0),
                             color: contrast ? F.ivory : HistoryMovement.steel, width: 2.2, glow: 0)
                let pin = Point2D.polar(c, 7.2, 0)
                emitter.circle(.disk(pin, 1.3), fill: F.ivory)
            }
            // Gleaming `F.lit` brass flywheel rim + central ruby jewel hub
            local.circle(.disk(c, r), fill: heat, ringWidth: 2.5,
                         gradient: contrast ? nil : F.lit(heat, 0.50, 0.58))
            local.circle(.disk(c, 3.4), fill: contrast ? F.ivory : F.brass,
                         gradient: contrast ? nil : F.lit(F.brass, 0.5, 0.4))
            F.jewel(&local, at: c, radius: 1.8)
            out.emitTranslated(local, dx: f.x, dy: f.y)
        }.frame(width: size.width, height: size.height)
    }

    // MARK: - 5. Detent Lock-In Spark Burst (`HistoryAssembly.drawSparks` idiom)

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

        // Front cap (+Z normal)
        let f0 = UInt32(vertices.count)
        for p in frontCap {
            vertices.append(Vertex3D(position: p, normal: SIMD3(0, 0, 1), color: face, emissive: 0.55))
        }
        for i in 1...6 { indices += [f0, f0 + UInt32(i), f0 + UInt32(i + 1)] }

        // Back cap (-Z normal, reversed winding so front-facing after 180° flip!)
        let b0 = UInt32(vertices.count)
        for p in backCap {
            vertices.append(Vertex3D(position: p, normal: SIMD3(0, 0, -1), color: face, emissive: 0.55))
        }
        for i in 1...6 { indices += [b0, b0 + UInt32(i + 1), b0 + UInt32(i)] }

        // Side brass walls + both front & back beveled rims
        for i in 0..<8 {
            let j = (i + 1) % 8
            facet(backShoulder[i], backShoulder[j], frontShoulder[j], frontShoulder[i], wall)
            facet(frontShoulder[i], frontShoulder[j], frontCap[j], frontCap[i], rim)
            facet(backCap[i], backCap[j], backShoulder[j], backShoulder[i], rim)
        }
    }
}
