import AppKit
import Swiftal
import Testing
@testable import CydeckMenu
@testable import CydeckPreview

@Suite(.serialized) @MainActor
struct EmbeddedMenuTests {
    @Test(arguments: [320, Int(S.panelWidth), 380], [L10n.Language.en, .ko])
    func remoteSurfaceReceivesMenuTaps(width: Int, language: L10n.Language) async throws {
        _ = NSApplication.shared
        let preview = L10n.withLocale(language.rawValue) { CydeckStudioController() }
        preview.view.frame = NSRect(x: 0, y: 0, width: width + 12, height: 920)
        preview.view.layoutSubtreeIfNeeded()
        try preview.selectPreviewWidth(width)
        preview.resume()
        defer { preview.suspend() }

        let panel = try #require(preview.panel)
        let host = try #require(panel.swiftalHostView)
        #expect(host.bounds.width == CGFloat(width))
        #expect(preview.mode == .lowLoad)
        #expect(preview.source.lowLoadHold == .cycle)

        func tap(_ row: Int, _ index: Int, until applied: () -> Bool) async throws {
            preview.view.layoutSubtreeIfNeeded()
            await host.engine.waitUntilIdle()
            let scene = await host.engine.buildScene()
            let control = try #require(scene.accessibilityNodes.first {
                $0.identifier == "embedded.choice.\(row).\(index)"
            })
            #expect(control.frame.minX >= 0)
            #expect(control.frame.maxX <= Float(host.bounds.width))
            #expect(control.frame.maxY <= Float(host.bounds.height))
            try #require(host.engine.handleTap(at: Point2D(x: control.frame.midX, y: control.frame.midY)))
            // Source changes publish asynchronously. A fixed sleep races Metal
            // layout when the preview and a remote viewer render concurrently.
            for _ in 0..<100 {
                if applied() { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(applied(), "Preview choice \(row).\(index) did not settle")
            #expect(panel.swiftalHostView === host)
        }

        try await tap(0, 1) { preview.mode == .recorded }
        try await tap(1, StudioLowLoad.Hold.medium.rawValue) { preview.source.lowLoadStage?.phase == .medium }
        try await tap(2, 1) { panel.appearance == .cydeck }
        try await tap(2, 2) { panel.deck.isCompact }
        #expect(host.bounds.width >= EmbeddedBar.minimumWidth)
        try await tap(1, StudioLowLoad.Hold.lowPower.rawValue) {
            panel.deck.hud?.theme.options.load == .stasis
                && panel.deck.hud?.presentation.isLowPower == true
                && panel.deck.hud?.viewport == Size2D(width: 248, height: 32)
                && host.frameRatePolicy == .onDemand
        }
        try await tap(1, StudioLowLoad.Hold.idle.rawValue) {
            panel.deck.hud?.theme.options.load == .active
                && panel.deck.hud?.presentation.isLowPower == false
        }
        try await tap(2, 2) { !panel.deck.isCompact }
        try await tap(2, 2) { panel.deck.isCompact }
        // DEM has no HUD: choosing it unfolds the panel and takes the fold button away.
        try await tap(2, 0) { panel.appearance == .dem && !panel.deck.isCompact }
        await host.engine.waitUntilIdle()
        let dem = await host.engine.buildScene()
        #expect(dem.accessibilityNodes.contains { $0.identifier == "history.b1" })
        #expect(!dem.accessibilityNodes.contains { $0.identifier == "embedded.choice.2.2" })
        if let directory = ProcessInfo.processInfo.environment["CYDECK_PREVIEW_SNAPSHOTS"] {
            let bar = try #require(panel.embeddedBar)
            let shot = try await SwiftalSnapshot.render(
                root: SwiftalEmbeddedBar(bar: bar, width: Float(width), onChoose: { _, _ in }),
                viewport: .init(width: Float(width), height: Float(bar.height)), scale: 2, clearColor: .clear
            )
            let png = try #require(NSBitmapImageRep(cgImage: shot.image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(language.rawValue)-\(width)-menu.png"))
        }
    }
}
