import AppKit
import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized)
struct HistoryCPUEngineTests {
    private func state(width: CGFloat = 360, pinned: Int? = nil, language: L10n.Language = .ko,
                       options: DisplayOptions = .init(), intel: Bool = false, hot: Bool = false) throws -> SwiftalPanelState {
        var (screen, window) = try PanelFixtures.historyRecording()
        var sample = try #require(screen.sample)
        sample.cpu.usagePercent = hot ? 100 : 64.2
        sample.cpu.userPercent = hot ? 80 : 48
        sample.cpu.systemPercent = hot ? 20 : 16.2
        sample.cpu.pCorePercent = intel ? nil : hot ? 100 : 74
        sample.cpu.eCorePercent = intel ? nil : hot ? 100 : 31
        sample.cpu.loadAverage1m = 4.2
        sample.cpu.loadAverage5m = 3.8
        sample.cpu.loadAverage15m = 3.1
        sample.sensors?.cpuTempCelsius = intel ? nil : hot ? 99 : 68
        sample.thermalState = hot ? "critical" : "nominal"
        screen.sample = sample
        return SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                 size: CGSize(width: width, height: S.panelHeight),
                                 history: HistoryDisplay(window: window, pinned: pinned), language: language)
    }

    private func root(_ state: SwiftalPanelState) -> SwiftalMainPanelView {
        SwiftalMainPanelView(state: state, streams: .init(state.data.screen))
    }

    private func scene(_ state: SwiftalPanelState) -> RenderScene {
        SwiftalEngine(root: root(state), viewport: .init(width: Float(state.size.width), height: Float(state.size.height)),
                      scale: 2, clearColor: .clear).buildSceneSync()
    }

    private func mill(_ s: SwiftalPanelState) throws -> HistoryCPUEngine {
        let plot = root(s).makeHistoryPlot(try #require(s.history))
        let page = HistorySheet.pageHeight(Float(s.size.height))
        return root(s).mill(plot, height: HistorySheet.readingHeight(page))
    }

    @Test(arguments: [CGFloat(320), 360, 380], [L10n.Language.ko, .en])
    func liveAndPinnedGeometry(width: CGFloat, language: L10n.Language) throws {
        let live = try state(width: width, language: language)
        let pinned = try state(width: width, pinned: 14, language: language)
        let a = try mill(live), b = try mill(pinned)
        #expect(a.reading == "64.2%" && b.reading == "82.0%")
        #expect(a.split?.user == 48 && a.split?.system == 16.2 && b.split == nil)
        #expect(a.banks.map(\.count) == [8, 4] && a.banks.map(\.percent) == [74, 31])
        for s in [live, pinned] {
            let view = scene(s)
            let nodes = view.accessibilityNodes
            let summary = try #require(nodes.first { $0.identifier == "history.summary" })
            let strip = try #require(nodes.first { $0.identifier == "history.plot" })
            let isLive = s.history?.pinned == nil
            let label = L10n.withLocale(language.rawValue) { L10n.text(isLive ? "history.live" : "history.pinned") }
            #expect(!label.isEmpty && summary.label?.contains(label) == true)
            #expect(summary.label?.contains(isLive ? a.reading : b.reading) == true)
            #expect(summary.frame.width > 0 && summary.frame.height > 0)
            #expect(abs(summary.frame.x - strip.frame.maxX - HistorySheet.gutter) < 0.1)
            #expect(view.meshes3D.filter { $0.id.hasPrefix("his.figure.") }.count == 9)
            #expect(view.meshes3D.filter { $0.id.hasPrefix("his.flap.record.") }.count == 3)
            #expect(view.textRuns.contains { $0.text == "SYS 16%" } == isLive)
            #expect(view.textRuns.contains { $0.text == "USER 48%" } == isLive)
            let f = try mill(s).layout
            let boxes = [f.barrel, f.counter, f.rack, f.drum, f.cards, f.dial]
            for (i, box) in boxes.enumerated() {
                #expect(box.width > 0 && box.height > 0 && box.x >= 0 && box.y >= 0)
                #expect(box.maxX <= summary.frame.width + 0.1 && box.maxY <= summary.frame.height + 0.1)
                for other in boxes.prefix(i) {
                    let overlap = box.intersected(with: other)
                    #expect(overlap.width <= 0 || overlap.height <= 0)
                }
            }
            let runs = view.textRuns.filter { $0.frame.midY >= summary.frame.y && $0.frame.midY < summary.frame.maxY && $0.frame.midX >= summary.frame.x }
            #expect(runs.count >= 9)
            for run in runs {
                #expect(CoreTextMeasurer.shared.measure(run.text, font: run.font).width <= run.frame.width + 0.1, "\(run.text)")
                #expect(run.frame.maxX <= Float(width))
            }
            let shaft = try #require(view.meshes3D.first { $0.id == "his.mill.screw" })
            #expect(shaft.mesh.triangleCount > 0)
            let index = try #require(s.history?.index)
            let carriage = HistoryLeadScrew(height: strip.frame.height, index: index)
            #expect(HistorySheet.index(at: carriage.cursor, height: strip.frame.height) == index)
        }
    }

    @Test func unavailableSensorsAndThermalStop() throws {
        let normal = try mill(state())
        let intel = try mill(state(intel: true))
        let hot = try mill(state(hot: true))
        #expect(normal.temperatureLabel == "68°C" && !normal.cutoff && hot.cutoff && hot.temperatureLabel == "99°C")
        #expect(intel.temperature == nil && intel.temperatureLabel == "—")
        #expect(intel.banks.count == 1 && intel.banks.first?.count == 12 && intel.banks.first?.label == "CPU 64%")
        let view = scene(try state(intel: true))
        #expect(view.textRuns.contains { $0.text == "CPU 64%" })
        #expect(!view.textRuns.contains { $0.text.contains("-CORE") || $0.text == "68°C" })
        var partial = try state()
        var screen = partial.data.screen
        screen.sample?.cpu.eCorePercent = nil
        screen.sample?.thermalState = "serious"
        partial.data = PanelData(screen)
        let degraded = try mill(partial)
        #expect(degraded.banks.count == 1 && degraded.cutoff && degraded.temperatureLabel == "68°C")
    }

    @Test func driveAndLowPower() throws {
        var drive = HistoryDrive()
        let active = scene(try state(hot: true))
        let id = "his.spindle.record.barrel"
        let commands = drive.advance(active, at: 0)
        let moving = try #require(commands.first { $0.id == id })
        #expect(moving.timeline.repeats && moving.timeline.duration > 0 && moving.from != moving.to)
        #expect(commands.contains { $0.id == "his.mill.cams" && $0.timeline.repeats })
        #expect(commands.contains { $0.id == "his.mill.screw" && $0.timeline.repeats })
        #expect(drive.advance(active, at: 0.1).isEmpty)
        let idle = scene(try state(options: .init(pace: 0)))
        let slow = try #require(drive.advance(idle, at: 1).first { $0.id == id })
        #expect(slow.timeline.duration > moving.timeline.duration && slow.timeline.repeats)
        #expect(abs(slow.from.rotationEuler.x - moving.transform(at: 1).rotationEuler.x) < 0.001)
        for options in [DisplayOptions(reduceMotion: true), DisplayOptions(load: .stasis)] {
            _ = drive.advance(active, at: 2)
            let stopped = scene(try state(options: options))
            _ = drive.advance(stopped, at: 3)
            let locked = try #require(drive.flights[id])
            #expect(locked.timeline.duration == 0 && !locked.timeline.repeats && locked.from == locked.to)
        }
        let flat = scene(try state(options: .init(lowPower: true)))
        #expect(!flat.primitives.isEmpty && !flat.accessibilityNodes.isEmpty)
        #expect(flat.meshes3D.isEmpty && flat.spatialLayers.isEmpty && flat.viewports3D.isEmpty)
        #expect(!flat.primitives.contains { $0.motion.isAnimated })
    }

    @Test func metalSnapshots() throws {
        let directory = ProcessInfo.processInfo.environment["CYDECK_CPU_SHOTS"]
        func capture<V: SwiftalView>(_ view: V, _ size: Size2D, _ name: String) throws {
            let shot = try SwiftalSnapshot.render(root: view, viewport: size, scale: 3, clearColor: .clear)
            let bitmap = NSBitmapImageRep(cgImage: shot.image)
            #expect(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0 && !shot.scene.meshes3D.isEmpty)
            #expect(bitmap.colorAt(x: 2, y: 2)?.alphaComponent == 0)
            if let directory {
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("cpu-" + name + ".png"))
            }
        }
        for (name, state) in [("360-live", try state()), ("320-live", try state(width: 320, language: .en)),
                              ("380-live", try state(width: 380)), ("360-pinned", try state(pinned: 14)),
                              ("360-overheat", try state(hot: true)), ("360-intel", try state(intel: true))] {
            try capture(root(state), .init(width: Float(state.size.width), height: Float(state.size.height)), name)
        }
        let hud = SwiftalOverlayState(presentation: .init(screen: try state().data.screen, agentActiveRecently: false,
                                                         options: .init(), panelWidth: 360), theme: Theme(), language: .ko)
        try capture(SwiftalOverlayHUDView(state: hud), hud.viewport, "hud")
    }
}

extension HistoryCPUEngineTests {
    @Test func millFramesAndHundredRetirements() async throws {
        try await SharedGPUBaseline.exclusive {
            let context = try SwiftalMetalContext.shared()
            let fixture = try state(hot: true)
            for _ in 0..<300 where context.resourceSnapshot().activeRendererCount > 0 {
                try await Task.sleep(for: .milliseconds(10))
            }
            let baseline = context.resourceSnapshot()
            try #require(baseline.activeRendererCount == 0 && baseline.atlasBytes == 0)
            for cycle in 0..<100 {
                let host = try SwiftalHostView(root: root(fixture), clearColor: .clear, context: context)
                host.frame.size = fixture.size
                host.frameRatePolicy = .capped(Int(Motion.loopFPS))
                await host.engine.waitUntilIdle()
                let scene = try #require(host.engine.latestScene)
                let passes = host.engine.layoutPassCount
                var drive = HistoryDrive()
                let flights = drive.advance(scene, at: 0).filter { $0.id == "his.spindle.record.barrel" }
                try #require(flights.count == 1 && flights[0].timeline.repeats)
                let renderer = host.metalView.renderer
                let frame = try renderer.renderOffscreen(scene: scene, animationClock: 0, spatialTransitions: flights)
                try #require(host.resourceSnapshot().meshBufferBytes > 0)
                if cycle == 0 {
                    let second = try renderer.renderOffscreen(scene: scene, animationClock: 0.15, spatialTransitions: flights)
                    let firstPixels = try #require(frame.dataProvider?.data) as Data
                    let nextPixels = try #require(second.dataProvider?.data) as Data
                    #expect(!firstPixels.isEmpty && firstPixels != nextPixels)
                    #expect(host.engine.layoutPassCount == passes && Motion.loopFPS == 60)
                }
                host.animationSuspended = true
                host.removeFromSuperview()
                await host.releaseResources(.allRecreatable)
                let settled = host.resourceSnapshot()
                let bytes = settled.geometryBufferBytes + settled.glyphBufferBytes + settled.meshBufferBytes
                    + settled.streamBufferBytes + settled.depthTextureBytes + settled.intermediateTextureBytes + settled.atlasBytes
                try #require(bytes == 0, "retirement \(cycle) retained \(bytes) bytes")
            }
            print("CPU mill, 100 Metal host retirements, 0 B per retirement")
        }
    }
}
