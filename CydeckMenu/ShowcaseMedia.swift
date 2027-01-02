import AppKit
import CydeckCore
import Swiftal
import UniformTypeIdentifiers

/// Frames of a short film of the panel for release pages (`--render-showcase DIRECTORY [--locale en]`).
/// The film has its own clock. The readings and the agent are scripted. Every movement comes from the same views, drives
/// and flights that `PanelHost` plays, so the film shows nothing that the app does not do.
@MainActor
final class ShowcaseMedia {
    static let fps = 60.0, length = 14.8
    nonisolated static let canvas = CGSize(width: 1200, height: 1500)
    /// Far from the wrap of the GPU clock (256 s).
    private static let origin = 520.0
    /// The camera never comes closer than this, so no picture is enlarged.
    private var pixelScale: Float { screen.panelAppearance == .dem ? 4 : 3 }
    private static let peer = UUID(uuidString: "11111111-2222-3333-4444-555555555551")!
    private static let other = UUID(uuidString: "11111111-2222-3333-4444-555555555552")!
    private static let today = Date(timeIntervalSince1970: 1_767_000_000)

    private let language: L10n.Language
    private let renderer: MetalBackgroundRenderer
    private var now = 0.0
    private var screen: ScreenSnapshot
    private let streams: SwiftalPanelChartStreams

    // What `PanelHost` keeps between two renders.
    private var requests = AgentRequests()
    private var bay: HistoryBayState?
    private var assembly: HistoryAssembly?
    private var shift: ThemeShift?
    private var rotors = FanRotorBank()
    private var trains = HistoryTrains()
    private var figures = HistoryFigures()
    private var pace = LoadPace()
    private var last: SwiftalPanelState?
    private var view: SwiftalMainPanelView?
    private var requestSignature = ""
    private var altPresence: (since: Double, until: Double)?
    private var scene: RenderScene?

    private let glides = HistoryGlideDrive(), movements = HistoryMovementDrive(epoch: origin - 4), clock = HistoryClockDrive(),
                parting = HistoryPartingDrive(), splitCaliber = HistorySplitCaliberDrive(), bayDrive = HistoryProcessBayDrive(),
                plinth = HistoryPlinthDrive(), updateBay = HistoryUpdateBayDrive(), plate = HistoryPlateDrive()

    /// Flights and the places they leave behind, by the rules of Swiftal: a new declared place drops both.
    private var places: [String: (value: Transform3D, declared: Transform3D?)] = [:]
    private var flights: [String: SpatialTransition] = [:]

    private init(language: L10n.Language) throws {
        self.language = language
        renderer = try MetalBackgroundRenderer(context: SwiftalMetalContext.shared())
        screen = try PanelFixtures.screen()
        screen.externalDevices = nil
        screen.orphans = nil
        screen.recentCalls = []
        screen.crtEffectEnabled = true
        screen.panelAppearance = .dem
        screen.registrations = [.claudeCode: .init(state: .installed), .codex: .init(state: .installed),
                                .antigravity: .init(state: .notInstalled), .claudeDesktop: .init(state: .notInstalled),
                                .cursor: .init(state: .notInstalled)]
        func session(_ name: String, _ pid: Int32, _ id: UUID) -> ActivityStore.Presence {
            var session = ActivityStore.Presence(name: name, pid: pid, client: name, connectedAt: Self.today, lastSeen: Self.today)
            session.peerID = id.uuidString
            return session
        }
        func link(_ name: String, _ pid: Int32, _ id: UUID, _ target: AgentTarget) -> PeerLink {
            PeerLink(peerID: id, server: ProcessKey(pid: pid, startToken: "1"), parent: ProcessKey(pid: pid - 100, startToken: "1"),
                     clientName: name, clientVersion: nil, protocolVersion: "2025-06-18", managed: true, phase: .connected,
                     evidence: .healthy, pathMatch: .same, buildMatch: .same, connectedAt: Self.today, lastSeenAt: Self.today,
                     lastToolCallAt: Self.today, reverseReplyAt: nil, target: target.rawValue, lastReplyAt: Self.today)
        }
        screen.agents = [session("claude-code", 4100, Self.peer), session("codex", 4200, Self.other)]
        screen.collaboration = CollaborationSnapshot(bootID: "showcase",
                                                     peers: [link("claude-code", 4100, Self.peer, .claudeCode), link("codex", 4200, Self.other, .codex)],
                                                     activePeerCount: 2)
        streams = SwiftalPanelChartStreams(screen)
    }

    // MARK: - Readings

    /// A Mac mini that builds an app and then comes to rest. Ranks come from `ZoneProcessSampler.build`.
    private func read(_ second: Int) throws {
        let busy: [Double] = [41, 47, 52, 49, 56, 61, 58, 54, 51, 48, 46, 44, 29, 11, 8, 7]
        let gpu: [Double] = [22, 26, 31, 28, 35, 33, 38, 34, 30, 33, 29, 27, 31, 24, 18, 16]
        let index = min(max(0, second), busy.count - 1)
        let wave = Double((second % 5 + 5) % 5) - 2
        let cpu = second < 0 ? busy[0] + wave : busy[index], share = cpu / busy[5]
        // For two seconds the compiler uses the disk more than `node` does.
        let node = (3...4).contains(second) ? 0.3 : 1
        let processes = """
        [{"pid": 4120, "name": "clang", "cpuPercent": \(412 * share), "memoryBytes": 2254857830,
          "readBytesPerSecond": \(8_100_000 * share), "writeBytesPerSecond": \(3_400_000 * share), "energyWatts": \(11.8 * share)},
         {"pid": 812, "name": "Xcode", "cpuPercent": \(38 + 3 * wave), "memoryBytes": 4509715660,
          "readBytesPerSecond": 1800000, "writeBytesPerSecond": 640000, "energyWatts": 2.4},
         {"pid": 173, "name": "WindowServer", "cpuPercent": \(17 + wave), "memoryBytes": 1127428915,
          "readBytesPerSecond": 0, "writeBytesPerSecond": 42000, "energyWatts": 1.3},
         {"pid": 905, "name": "Safari", "cpuPercent": \(11 - wave), "memoryBytes": 1932735283,
          "readBytesPerSecond": 210000, "writeBytesPerSecond": 380000, "energyWatts": 0.7},
         {"pid": 4821, "name": "node", "cpuPercent": \(8 + wave), "memoryBytes": 734003200,
          "readBytesPerSecond": \(14_200_000 * share * node), "writeBytesPerSecond": \(6_300_000 * share * node), "energyWatts": 0.5}]
        """
        let usage = try JSONDecoder().decode([ProcessUsage].self, from: Data(processes.utf8))
        func graphics(_ pid: Int32, _ name: String, _ percent: Double) -> ZoneProcessRow {
            ZoneProcessRow(pid: pid, name: name, fraction: percent / 100, primaryValue: percent)
        }
        func traffic(_ pid: Int32, _ name: String, _ received: Double, _ sent: Double) -> ZoneProcessRow {
            ZoneProcessRow(pid: pid, name: name, fraction: ZoneProcessSampler.logRateLevel(received, floor: 512, ceiling: 64 * 1024 * 1024),
                           secondaryFraction: ZoneProcessSampler.logRateLevel(sent, floor: 512, ceiling: 64 * 1024 * 1024),
                           primaryValue: received + sent, secondaryValue: received, tertiaryValue: sent)
        }
        let load = gpu[index]
        let down = 5_600_000 + 900_000 * wave, up = 240_000 + 30_000 * wave
        screen.zoneProcesses = ZoneProcessSnapshot(
            observedAt: Self.today.addingTimeInterval(Double(second)),
            rows: ZoneProcessSampler.build(from: usage, logicalCores: 12, memoryTotal: 34_359_738_368,
                                           gpu: [graphics(173, "WindowServer", load * 0.62), graphics(905, "Safari", load * 0.25),
                                                 graphics(812, "Xcode", load * 0.1)],
                                           network: [traffic(905, "Safari", down * 0.8, up * 0.5), traffic(4821, "node", down * 0.2, up * 0.5)]),
            isPrimed: true)
        screen.topProcesses = usage
        guard var sample = screen.sample else { return }
        sample.timestamp = Self.today.addingTimeInterval(Double(second))
        sample.battery = nil
        sample.topProcesses = usage
        sample.cpu.usagePercent = cpu
        sample.cpu.userPercent = cpu * 0.8
        sample.cpu.systemPercent = cpu * 0.2
        sample.cpu.pCorePercent = min(96, cpu * 1.25)
        sample.cpu.eCorePercent = cpu * 0.55
        sample.gpu?.usagePercent = load
        sample.memory.usedBytes = UInt64(19_300_000_000 + 160_000_000 * Double(index % 6))
        sample.disk?.availableBytes = 212_000_000_000
        sample.disk?.readBytesPerSecond = 23_600_000 * share
        sample.disk?.writeBytesPerSecond = 10_600_000 * share
        sample.network.receivedBytesPerSecond = down
        sample.network.sentBytesPerSecond = up
        sample.sensors?.cpuTempCelsius = 48 + cpu * 0.35
        sample.sensors?.gpuTempCelsius = 45 + load * 0.3
        sample.sensors?.ssdTempCelsius = 41.5
        sample.sensors?.systemWatts = 9 + cpu * 0.42
        sample.sensors?.cpuWatts = cpu * 0.27
        sample.sensors?.gpuWatts = load * 0.11
        sample.sensors?.fans[0].rpm = 1480 + cpu * 9
        screen.sample = sample
        screen.revision &+= 1
        screen.cpuHistory = Array(screen.cpuHistory.dropFirst()) + [CPUPoint(id: (screen.cpuHistory.last?.id ?? 0) + 1, value: cpu)]
        screen.gpuHistory = Array(screen.gpuHistory.dropFirst()) + [CPUPoint(id: (screen.gpuHistory.last?.id ?? 0) + 1, value: load)]
        streams.update(screen)
    }

    // MARK: - Agent

    private func ask(_ tool: String, _ detail: String? = nil, waits: Bool = false) {
        let call = ActivityStore.Call(date: Self.today.addingTimeInterval(now - Self.origin), agent: "claude-code", tool: tool, detail: detail,
                                      peer: Self.peer.uuidString)
        let targets = AgentRequestTarget.targets(tool: tool, detail: detail) ?? []
        var request = AgentRequest(call: call, targets: targets, start: now, held: waits, carried: true)
        if !waits { request.answer = request.start + request.arrival + AgentRequest.scan }
        requests.active.insert(request, at: 0)
        for target in targets { requests.traces[target] = call }
        screen.recentCalls.insert(call, at: 0)
    }

    private func answer() {
        for index in requests.active.indices where requests.active[index].answer == nil {
            let request = requests.active[index]
            requests.active[index].answer = max(now, request.start + request.arrival + AgentRequest.scan)
        }
    }

    // MARK: - The host

    private var size: CGSize {
        CGSize(width: S.panelWidth, height: screen.panelAppearance == .dem ? (bay == nil ? HistoryBoard.panelHeight : HistoryProcessBayGeometry.expandedPanelHeight) : S.panelHeight)
    }

    /// `PanelHost.render` with the clock of the film.
    private func render() async {
        var state = SwiftalPanelState(data: PanelData(screen), size: size, bezelless: true, language: language)
        (state.historyBay, state.assembly, state.requests, state.handsReady) = (bay, assembly, requests, UpdateRelief.openHands != nil)
        pace.update(score: state.data.strain.score, at: now)
        state.theme.options.load = .active
        state.theme.options.pace = pace.level ?? LoadPace.nominal
        let dem = state.isHistoryScreen
        rotors.update(fanCount: dem ? state.readings.fans.count : state.anatomyLayout.fans.count, readings: state.readings,
                      allowMotion: state.animated, blades: dem ? HistoryBoard.bladeCount : SwiftalMacSchematic.bladeCount, at: now)
        state.fanRotors = rotors.rotors
        if last == nil { trains.startBeat(at: now) }
        if dem {
            let network = state.data.screen.sample?.network
            let eases = state.isBareBoard && last?.isBareBoard == true && last?.isHistoryScreen == true
            trains.update(HistoryPace(state), level: state.theme.options.pace, power: state.readings.components[.battery]?.fraction,
                          cpu: state.readings.components[.cpu]?.fraction, gpu: state.readings.components[.gpu]?.fraction,
                          mail: [network?.receivedBytesPerSecond, network?.sentBytesPerSecond].map { HistoryPost.level($0 ?? 0) },
                          disk: [state.readings.diskRead, state.readings.diskWrite], fans: state.fanRotors, eases: eases, at: now)
            state.trains = trains
            figures.update(HistoryFigures.current(state.readings, state.data.screen.sample,
                                                  plate: HistoryTopProcessPlate.rows(state.data.screen.zoneProcesses, hasBattery: state.readings.hasBattery)))
            state.figures = figures
            state.looks = eases ? last?.looks ?? [] : []
            if let last, last != state {
                trains.settle(at: now)
                state.trains = trains
                if eases { state.looks = HistoryLook.next(after: last, for: state, at: now) }
            }
        }
        if last != state {
            let root = SwiftalMainPanelView(state: state, streams: streams)
            view = root
            let engine = SwiftalEngine(root: root, viewport: Size2D(width: Float(size.width), height: Float(size.height)),
                                       scale: pixelScale, clearColor: .clear)
            publish(await engine.buildScene())
            last = state
        }
        playRequests(state)
    }

    /// `host.engine.onScenePublished` of `PanelHost`.
    private func publish(_ next: RenderScene) {
        scene = next
        let declared = Dictionary(next.spatialLayers.map { ($0.id, $0.declared) } + next.meshes3D.map { ($0.id, $0.transform) }) { $1 }
        for (id, place) in places {
            guard let fresh = declared[id] else { continue }
            if let old = place.declared, old != fresh {
                (places[id], flights[id]) = (nil, nil)
            } else {
                places[id]?.declared = fresh
            }
        }
        flights = flights.filter { $0.value.timeline.repeats || $0.value.timeline.startTime + Double($0.value.timeline.duration) > now }
        let changes = glides.advance(next, at: now) + HistoryChange.flights(next, at: now) + movements.advance(next, at: now)
            + clock.advance(next, at: now, seconds: (now - Self.origin + 68).truncatingRemainder(dividingBy: 60))
            + parting.advance(next, at: now) + splitCaliber.advance(next, at: now) + bayDrive.advance(next, at: now)
            + plinth.advance(next, at: now) + updateBay.advance(next, at: now) + plate.advance(next, at: now)
        for change in changes { play(change) }
    }

    private func play(_ flight: SpatialTransition) {
        flights[flight.id] = flight
        let declared = scene?.spatialLayers.first { $0.id == flight.id }?.declared ?? scene?.meshes3D.first { $0.id == flight.id }?.transform
        places[flight.id] = (flight.to, declared)
    }

    /// `syncHistoryRequest` and `syncAltRequest` of `PanelHost`.
    private func playRequests(_ state: SwiftalPanelState) {
        if state.isHistoryScreen {
            let marks = state.demRequestMarks, signature = marks.transitionSignature
            defer { requestSignature = signature }
            guard !signature.isEmpty, signature != requestSignature else { return }
            let stage = Size2D(width: Float(size.width), height: min(Float(size.height), Float(HistoryBoard.watchHeight)))
            let pods = HistoryCasePodsLayout(panelWidth: stage.width, panelHeight: stage.height, boardTop: HistoryPlinth.boardTop(state))
            for move in HistoryRequestDrive.transitions(for: marks, board: HistoryBoard(state.data.screen.sample), podLayout: pods, podStageSize: stage) {
                play(move)
            }
            return
        }
        guard state.altCarrier == .hands, let presence = state.requestMarks.presence else { return altPresence = nil }
        guard altPresence?.since != presence.since || altPresence?.until != presence.until else { return }
        altPresence = presence
        for move in state.altTransitions(since: presence.since, until: presence.until) { play(move) }
    }

    // MARK: - Theme change

    private var board: HistoryBoard { HistoryBoard(screen.sample) }
    private var shaft: CGFloat { CGFloat(board.shaft.y) + CGFloat(HistoryPlinth.boardTop) }

    private func leaveDEM() async {
        assembly = HistoryAssembly(stands: true)
        await render()
        for flight in HistoryAssembly.flights(rising: false, board: board, bay: false, at: now) { play(flight) }
        shift = ThemeShift(phase: .leaving, start: now, end: now + HistoryAssembly.foldDuration)
    }

    private func enterCydeck() async {
        assembly = nil
        screen.panelAppearance = .cydeck
        (places, flights) = ([:], [:])
        shift = ThemeShift(phase: .entering, start: now, end: now + ThemeShift.Tube.on)
        await render()
    }

    /// The point between the two screens (`ThemeShift.HotPoint`).
    private func point(_ shift: ThemeShift, at time: Double) -> CGFloat {
        let fading = ThemeShift.HotPoint.fading
        return shift.phase == .leaving ? min(1, max(0, (time - (shift.end - fading)) / fading))
            : 1 - min(1, max(0, (time - shift.start - ThemeShift.HotPoint.handover) / fading))
    }

    // MARK: - Pictures

    private struct Picture: @unchecked Sendable {
        let panel: CGImage
        let size: CGSize
        let slide: CGFloat
        let point: CGFloat
        let shaft: CGFloat
        let camera: Camera
    }

    /// `scale` is pixels for each point and `origin` the top left corner of the panel on the canvas.
    struct Camera: Sendable {
        var scale: CGFloat, origin: CGPoint

        static func centered(_ size: CGSize, scale: CGFloat) -> Camera {
            Camera(scale: scale, origin: CGPoint(x: (ShowcaseMedia.canvas.width - size.width * scale) / 2,
                                                 y: (ShowcaseMedia.canvas.height - size.height * scale) / 2))
        }

        func toward(_ other: Camera, _ t: Double) -> Camera {
            let u = min(1, max(0, t)), k = CGFloat(u * u * u * (u * (u * 6 - 15) + 10))
            return Camera(scale: scale + (other.scale - scale) * k,
                          origin: CGPoint(x: origin.x + (other.origin.x - origin.x) * k, y: origin.y + (other.origin.y - origin.y) * k))
        }
    }

    private func picture(camera: Camera) async throws -> Picture {
        guard let scene else { throw CocoaError(.fileWriteUnknown) }
        let cydeck = screen.panelAppearance == .cydeck
        var effect = CRTScreenEffect.off, transition: CRTTransition?, slide: CGFloat = 0, light: CGFloat = 0
        if let shift {
            light = point(shift, at: now)
            if cydeck {
                transition = ThemeShift.Tube.transition(shift)
                let sliding = ThemeShift.Tube.sliding, x = (shift.light(at: now) - sliding.lowerBound) / (sliding.upperBound - sliding.lowerBound)
                let u = CGFloat(min(1, max(0, x)))
                slide = (size.height / 2 - shaft) * (1 - u * u * (3 - 2 * u))
            }
        }
        if cydeck, let state = last {
            effect = .panel(options: state.theme.options, launching: false, overdrive: false, strain: shift == nil ? state.data.strain : nil,
                            tearRect: PanelHost.schematicTearRect(scene: scene, size: size, scrollOffset: 0), ice: screen.iceShield)
            if shift != nil { effect.reduceMotion = true }
        }
        let resting = places.filter { flights[$0.key] == nil }.mapValues(\.value)
        let image = try await renderer.renderOffscreen(scene: scene, streams: [streams.cpu, streams.gpu], screenEffect: effect, transition: transition,
                                                       animationClock: now, spatialTransforms: resting, spatialTransitions: Array(flights.values))
        return Picture(panel: image, size: size, slide: slide, point: light, shaft: shaft, camera: camera)
    }

    nonisolated private static func compose(_ picture: Picture) throws -> CGImage {
        let w = Int(canvas.width), h = Int(canvas.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        context.setFillColor(CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .high
        let camera = picture.camera, scale = camera.scale
        let window = CGRect(x: camera.origin.x, y: canvas.height - camera.origin.y - picture.size.height * scale,
                            width: picture.size.width * scale, height: picture.size.height * scale)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14), blur: 46, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        let radius = CydeckDeckPanel.cornerRadius * scale
        context.addPath(CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(picture.panel, in: window.offsetBy(dx: 0, dy: picture.slide * scale))
        context.endTransparencyLayer()
        context.restoreGState()
        if picture.point > 0 {
            let ivory = HistoryFoundry.ivory, cool = RGB(hex: 0x35F6FF).rgba, warm = RGB(hex: 0xFFA83E).rgba
            let colors = [ivory, ivory, cool.opacity(0.35), warm.opacity(0.2), warm.opacity(0)].map {
                CGColor(srgbRed: CGFloat($0.r), green: CGFloat($0.g), blue: CGFloat($0.b), alpha: CGFloat($0.a) * picture.point)
            }
            let center = CGPoint(x: window.midX, y: window.maxY - picture.shaft * scale)
            if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.1, 0.17, 0.42, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: 24 * scale, options: [])
            }
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    nonisolated private static func write(_ image: CGImage, to file: URL) throws {
        guard let sink = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(sink, image, nil)
        guard CGImageDestinationFinalize(sink) else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: - Script

    private enum Cue { case read(Int), ask(String, String?), wait(String), answer, open(MetricID), close, closed, leave, enter, entered }

    private static var script: [(time: Double, cue: Cue)] {
        let fold = 8.15, rise = fold + HistoryAssembly.foldDuration + 0.06
        var cues: [(time: Double, cue: Cue)] = (-3...14).map { (Double($0), .read($0)) }
        cues += [(0.6, .ask("get_top_processes", "cpu 5")),
                 (2.35, .ask("get_system_stats", nil)),
                 (4.35, .open(.cpu)), (7.35, .close), (7.35 + Double(HistorySplitCaliber.closeDuration) + 0.02, .closed),
                 (fold, .leave), (rise, .enter), (rise + ThemeShift.Tube.on, .entered),
                 (9.75, .ask("get_developer_storage", nil)),
                 (11.45, .wait("cpu_idle")), (13.55, .answer)]
        return cues.sorted { $0.time < $1.time }
    }

    private func run(_ cue: Cue) async throws {
        switch cue {
        case .read(let second): try read(second)
        case .ask(let tool, let detail): ask(tool, detail)
        case .wait(let detail): ask("wait_for", detail, waits: true)
        case .answer: answer()
        case .open(let zone): bay = HistoryBayState(zone: zone, phase: .open, generation: 1)
        case .close: bay = bay.map { HistoryBayState(zone: $0.zone, phase: .closing, generation: 2) }
        case .closed: bay = nil
        case .leave: return await leaveDEM()
        case .enter: return await enterCydeck()
        case .entered: shift = nil
        }
        await render()
    }

    private static func camera(at time: Double) -> Camera {
        let dem = Camera.centered(CGSize(width: S.panelWidth, height: HistoryBoard.panelHeight), scale: 3)
        let cydeck = Camera.centered(CGSize(width: S.panelWidth, height: S.panelHeight), scale: 2)
        // Closer to the tabs and the cutaway, where Alt carries the requests.
        let hands = Camera(scale: 3, origin: CGPoint(x: dem.origin.x, y: 60))
        guard time > 7.5 else {
            // Closer to the open bay (240 pt wide on the board).
            let center = CGPoint(x: S.panelWidth / 2, y: CGFloat(HistoryPlinth.boardTop + HistoryBoard.size.height / 2))
            let bay = Camera(scale: 4, origin: CGPoint(x: canvas.width / 2 - center.x * 4, y: canvas.height / 2 - center.y * 4))
            return dem.toward(bay, (time - 5.1) / 0.6).toward(dem, (time - 6.9) / 0.5)
        }
        return dem.toward(cydeck, (time - 8.45) / 0.55).toward(hands, (time - 9.3) / 0.7)
    }

    /// `frames` picks single frames, for stills and trials.
    static func render(to directory: URL, language: L10n.Language, frames: Set<Int>? = nil) async throws {
        _ = PanelFonts.shared
        _ = await Task.detached { UpdateRelief.openHands != nil }.value
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let film = try ShowcaseMedia(language: language)
        var cues = script[...]
        let count = Int(length * fps)
        try await withThrowingTaskGroup(of: Void.self) { group in
            var running = 0
            for frame in 0..<count {
                let time = Double(frame) / fps
                while let next = cues.first, next.time <= time + 1e-9 {
                    cues.removeFirst()
                    film.now = origin + next.time
                    film.requests.active.removeAll { $0.end <= film.now }
                    try await film.run(next.cue)
                }
                film.now = origin + time
                if film.requests.active.contains(where: { $0.end <= film.now }) {
                    film.requests.active.removeAll { $0.end <= film.now }
                    await film.render()
                }
                guard frames?.contains(frame) ?? true else { continue }
                let picture = try await film.picture(camera: camera(at: time))
                let file = directory.appendingPathComponent(String(format: "frame_%04d.png", frame))
                if running >= 8 { try await group.next(); running -= 1 }
                group.addTask { try write(compose(picture), to: file) }
                running += 1
            }
            try await group.waitForAll()
        }
    }
}
