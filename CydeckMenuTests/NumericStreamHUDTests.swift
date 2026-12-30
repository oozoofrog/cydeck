import AppKit
import Combine
import CoreGraphics
import CydeckCore
import Foundation
import Metal
import Swiftal
import Testing
@testable import CydeckMenu

private func rgbaBytes(_ image: CGImage) -> [UInt8] {
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    data.withUnsafeMutableBytes { ptr in
        if let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                               bytesPerRow: w * 4, space: cs, bitmapInfo: info) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }
    return data
}

private func mutateSample(
    _ base: Snapshot,
    cpu: Double? = nil,
    gpu: Double? = nil,
    memUsedBytes: UInt64? = nil,
    netDownKB: Double? = nil,
    netUpKB: Double? = nil,
    tempC: Double? = nil,
    systemWatts: Double? = nil,
    topCPU: Double? = nil
) -> Snapshot {
    var next = base
    if let cpu {
        next.cpu.usagePercent = cpu
        next.cpu.userPercent = cpu * 0.7
        next.cpu.systemPercent = cpu * 0.3
    }
    if let gpu {
        next.gpu?.usagePercent = gpu
    }
    if let memUsedBytes {
        next.memory.usedBytes = memUsedBytes
    }
    if let netDownKB {
        next.network.receivedBytesPerSecond = netDownKB * 1024
    }
    if let netUpKB {
        next.network.sentBytesPerSecond = netUpKB * 1024
    }
    if let tempC {
        next.sensors?.cpuTempCelsius = tempC
    }
    if let systemWatts {
        next.sensors?.systemWatts = systemWatts
    }
    if let topCPU, var procs = next.topProcesses, !procs.isEmpty {
        procs[0].cpuPercent = topCPU
        next.topProcesses = procs
    }
    return next
}

@Suite(.serialized)
struct NumericStreamHUDTests {
    @MainActor @Test func lowPowerHUDNumericUpdatesCostZeroLayoutsAndZeroShaping() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)

        var overlay = OverlayHUDOptions()
        overlay.isEnabled = true
        overlay.style = .strip
        overlay.save(to: defaults)

        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .cydeck
        screen.overlayOptions = overlay
        let baseSample = try #require(screen.sample)
        screen.sample = mutateSample(baseSample, cpu: 22, memUsedBytes: 10 * 1_073_741_824)
        let model = AppModel(
            directory: directory,
            defaults: defaults,
            lanes: .init(fast: { [screen] in screen.sample! }, processes: { _ in .init() }),
            activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in })
        )
        let theme = Theme(options: DisplayOptions(reduceMotion: true, lowPower: true))
        let panelHost = PanelHost(id: "lp-hud-test", model: model, theme: theme, standalone: true,
                                  context: try SwiftalMetalContext(device: device), confirm: { _, _ in })
        panelHost.lowPower = true
        defer { panelHost.retireSurface() }

        let host = try #require(panelHost.attachCompactSurface())
        let options = DisplayOptions(reduceMotion: true, lowPower: true)
        let pres1 = OverlayPresentation(screen: screen, agentActiveRecently: false, options: options)
        let hud1 = SwiftalOverlayState(presentation: pres1, theme: theme, availableWidth: pres1.estimatedSize().width)
        panelHost.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud1, corner: .bottomRight))
        await host.engine.waitUntilIdle()

        let initialScene = try #require(host.engine.latestScene)
        #expect(initialScene.numericTextSlots.count == 3)
        let img1 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        let layoutsBefore = host.engine.layoutPassCount
        for _ in 0..<3 { _ = try await host.metalView.renderer.measureSubmittedFrame() }
        let baseline = await host.metalView.renderer.metrics

        // 20 live telemetry ticks in Low-Power HUD must trigger 0 layout passes & 0 CoreText shapes.
        for tick in 1...20 {
            var nextScreen = screen
            nextScreen.sample = mutateSample(
                baseSample,
                cpu: 20 + Double(tick * 2),
                memUsedBytes: UInt64(10 + (tick % 5)) * 1_073_741_824
            )
            let pres = OverlayPresentation(screen: nextScreen, agentActiveRecently: false, options: options)
            let hud = SwiftalOverlayState(presentation: pres, theme: theme, availableWidth: pres.estimatedSize().width)
            panelHost.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud, corner: .bottomRight))
            await host.engine.waitUntilIdle()
            _ = try await host.metalView.renderer.measureSubmittedFrame()
        }

        let after = await host.metalView.renderer.metrics
        let img2 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        #expect(host.engine.layoutPassCount == layoutsBefore)
        #expect(after.shapedLineMisses == baseline.shapedLineMisses)
        #expect(after.glyphRasterMisses == baseline.glyphRasterMisses)
        #expect(after.slotRebuilds == baseline.slotRebuilds)
        #expect(rgbaBytes(img1) != rgbaBytes(img2))

        // Escalating to critical fault MUST invalidate layout once to update border/dot chrome.
        var hotScreen = screen
        var hotSample = mutateSample(baseSample, cpu: 97, memUsedBytes: 31 * 1_073_741_824)
        hotSample.memory.pressure = "critical"
        hotScreen.sample = hotSample
        let hotPres = OverlayPresentation(screen: hotScreen, agentActiveRecently: false, options: options)
        let hotHud = SwiftalOverlayState(presentation: hotPres, theme: theme, availableWidth: hotPres.estimatedSize().width)
        panelHost.setDeck(SwiftalDeckLayer(expansion: 0, hud: hotHud, corner: .bottomRight))
        await host.engine.waitUntilIdle()
        #expect(host.engine.layoutPassCount == layoutsBefore + 1)

        // Retiring surface releases GPU resources to 0 bytes.
        await host.releaseResources(.allRecreatable)
        let released = await host.resourceSnapshot()
        #expect(released.glyphBufferBytes == 0)
        #expect(released.atlasBytes == 0)
    }

    @MainActor @Test func compactStripHUDNumericUpdatesCostZeroLayoutsAndZeroShaping() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)

        var overlay = OverlayHUDOptions()
        overlay.isEnabled = true
        overlay.style = .strip
        overlay.save(to: defaults)

        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .cydeck
        screen.overlayOptions = overlay
        let baseSample = try #require(screen.sample)
        screen.sample = mutateSample(baseSample, cpu: 23, gpu: 24, memUsedBytes: 10 * 1_073_741_824)
        let model = AppModel(
            directory: directory,
            defaults: defaults,
            lanes: .init(fast: { [screen] in screen.sample! }, processes: { _ in .init() }),
            activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in })
        )
        let theme = Theme(options: DisplayOptions(reduceMotion: true, lowPower: false))
        let panelHost = PanelHost(id: "compact-hud-test", model: model, theme: theme, standalone: true,
                                  context: try SwiftalMetalContext(device: device), confirm: { _, _ in })
        defer { panelHost.retireSurface() }

        let host = try #require(panelHost.attachCompactSurface())
        let options = DisplayOptions(reduceMotion: true, lowPower: false)
        let pres1 = OverlayPresentation(screen: screen, agentActiveRecently: false, options: options)
        let hud1 = SwiftalOverlayState(presentation: pres1, theme: theme, availableWidth: pres1.estimatedSize().width)
        panelHost.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud1, corner: .bottomRight))
        await host.engine.waitUntilIdle()

        let initialScene = try #require(host.engine.latestScene)
        #expect(initialScene.numericTextSlots.count >= pres1.cells.count)
        let img1 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        let layoutsBefore = host.engine.layoutPassCount
        for _ in 0..<3 { _ = try await host.metalView.renderer.measureSubmittedFrame() }
        let baseline = await host.metalView.renderer.metrics

        // Steady-state numeric ticks within the same 5-segment & 7-segment bucket must run 0 layout passes.
        for tick in 1...12 {
            var nextScreen = screen
            nextScreen.sample = mutateSample(
                baseSample,
                cpu: 23 + Double(tick % 10),
                gpu: 24 + Double((tick * 2) % 10),
                memUsedBytes: UInt64((10.0 + Double(tick % 4) * 0.2) * 1_073_741_824)
            )
            let pres = OverlayPresentation(screen: nextScreen, agentActiveRecently: false, options: options)
            let hud = SwiftalOverlayState(presentation: pres, theme: theme, availableWidth: pres.estimatedSize().width)
            panelHost.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud, corner: .bottomRight))
            await host.engine.waitUntilIdle()
            _ = try await host.metalView.renderer.measureSubmittedFrame()
        }

        let after = await host.metalView.renderer.metrics
        let img2 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        #expect(host.engine.layoutPassCount == layoutsBefore)
        #expect(after.shapedLineMisses == baseline.shapedLineMisses)
        #expect(after.glyphRasterMisses == baseline.glyphRasterMisses)
        #expect(after.slotRebuilds == baseline.slotRebuilds)
        #expect(rgbaBytes(img1) != rgbaBytes(img2))
    }

    @MainActor @Test func lowPowerMainPanelNumericUpdatesCostZeroLayoutsAndZeroShaping() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: CyberSoundPlayer.defaultsKey)

        var screen1 = try PanelFixtures.screen()
        let baseSample = try #require(screen1.sample)
        screen1.sample = mutateSample(
            baseSample,
            cpu: 24.0, gpu: 14.0, memUsedBytes: 10 * 1_073_741_824,
            netDownKB: 500, netUpKB: 120, tempC: 52, systemWatts: 14, topCPU: 12.1
        )
        screen1.topProcesses = screen1.sample?.topProcesses ?? screen1.topProcesses
        let subject = CurrentValueSubject<ScreenSnapshot, Never>(screen1)
        let model = AppModel(
            directory: directory,
            defaults: defaults,
            lanes: .init(fast: { [screen1] in screen1.sample! }, processes: { _ in .init() }),
            activityLease: ActivityLease(acquire: { NSObject() }, release: { _ in })
        )
        let theme = Theme(options: DisplayOptions(reduceMotion: true, lowPower: true))
        let panelHost = PanelHost(id: "lp-panel-test", model: model, theme: theme, standalone: true,
                                  context: try SwiftalMetalContext(device: device), confirm: { _, _ in })
        panelHost.lowPower = true
        defer { panelHost.retireSurface() }

        panelHost.open(on: nil, suppressCRTTransition: true)
        panelHost.attachExposedContent(from: subject.eraseToAnyPublisher())
        let host = try #require(panelHost.swiftalHostView)
        await host.engine.waitUntilIdle()

        let initialScene = try #require(host.engine.latestScene)
        #expect(initialScene.numericTextSlots.count >= 8)
        let img1 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        let layoutsBefore = host.engine.layoutPassCount
        for _ in 0..<3 { _ = try await host.metalView.renderer.measureSubmittedFrame() }
        let baseline = await host.metalView.renderer.metrics

        // Numeric ticks where bar pixel widths & process identities stay identical (telemetry temp, net KB/s, top process CPU).
        for tick in 1...15 {
            var nextScreen = screen1
            let nextSample = mutateSample(
                baseSample,
                cpu: 24.0, gpu: 14.0, memUsedBytes: 10 * 1_073_741_824,
                netDownKB: 500 + Double(tick * 37),
                netUpKB: 120 + Double(tick * 19),
                tempC: 52 + Double(tick % 6),
                systemWatts: 14.0,
                topCPU: 12.1 + Double(tick) * 0.4
            )
            nextScreen.sample = nextSample
            nextScreen.topProcesses = nextSample.topProcesses ?? nextScreen.topProcesses
            subject.send(nextScreen)
            await host.engine.waitUntilIdle()
            _ = try await host.metalView.renderer.measureSubmittedFrame()
        }

        let after = await host.metalView.renderer.metrics
        let img2 = try await host.metalView.renderer.renderOffscreen(scene: initialScene)
        #expect(host.engine.layoutPassCount == layoutsBefore)
        #expect(after.shapedLineMisses == baseline.shapedLineMisses)
        #expect(after.glyphRasterMisses == baseline.glyphRasterMisses)
        #expect(after.slotRebuilds == baseline.slotRebuilds)
        #expect(rgbaBytes(img1) != rgbaBytes(img2))

        await host.releaseResources(.allRecreatable)
        let released = await host.resourceSnapshot()
        #expect(released.glyphBufferBytes == 0)
        #expect(released.atlasBytes == 0)
    }
}
