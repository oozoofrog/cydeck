import AppKit
import Swiftal
import Testing
@testable import CydeckMenu

/// Optional, reproducible desktop stress test. CYDECK_CLUTTER names a JPEG/PNG.
/// The photo is composited only in this test, never in the live view or its renderer.
@MainActor
struct HistoryContrastTests {
    private enum CaptureError: Error { case allocation }
    private enum Mark: String { case text, flap, drum, plot, events }

    /// Keep depth, position, mesh bounds and every other mark fixed. In the
    /// knockout pass remove only the ink triangles, not the hinged metal.
    private func isolate(_ mark: Mark, in input: RenderScene, paint: ColorRGBA?) -> RenderScene {
        var scene = input
        switch mark {
        case .text:
            if let paint {
                for i in scene.textRuns.indices { scene.textRuns[i].color = paint }
            } else { scene.textRuns.removeAll() }
        case .flap, .drum:
            let heads = mark == .drum ? ["his.figure."] : ["his.fbase.", "his.flap.", "his.fbot.", "his.fleaf."]
            let ink = (mark == .drum ? HistorySheet.ink : HistoryChassis.shadow).simd
            for i in scene.meshes3D.indices {
                let id = scene.meshes3D[i].id
                guard heads.contains(where: { id.hasPrefix($0) }) else { continue }
                var mesh = scene.meshes3D[i].mesh
                if mark == .drum && mesh.indices.count == 240 { continue }
                let strokes = mesh.vertices.map { $0.isUnlit && $0.positionEmissive.w == 0 && $0.color == ink }
                if let paint {
                    for j in strokes.indices where strokes[j] { mesh.vertices[j].color = paint.simd }
                } else {
                    var keep: [UInt32] = []
                    for j in stride(from: 0, to: mesh.indices.count, by: 3) {
                        let triangle = mesh.indices[j..<(j+3)]
                        if !triangle.allSatisfy({ strokes[Int($0)] }) { keep.append(contentsOf: triangle) }
                    }
                    mesh.indices = keep
                }
                scene.meshes3D[i].mesh = mesh
            }
        case .plot, .events:
            for i in scene.primitives.indices {
                let p = scene.primitives[i]
                guard p.kind == .lineSegment else { continue }
                if mark == .plot {
                    guard p.fill == HistoryMechanism.ivory, p.borderWidth == 1.25, p.frame.height > 8 else { continue }
                } else {
                    guard p.frame.height >= 2, p.frame.width <= 4,
                          p.fill == HistoryFoundry.verdigrisBright || p.fill == HistoryFoundry.amber else { continue }
                }
                scene.primitives[i].fill = paint ?? .clear
                scene.primitives[i].borderColor = paint ?? .clear
            }
        }
        return scene
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYDECK_CLUTTER"] != nil))
    func busyDesktop() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CYDECK_CLUTTER"])
        let photoURL = URL(fileURLWithPath: path)
        let source = try Data(contentsOf: photoURL)
        let photo = try #require(NSBitmapImageRep(data: source)?.cgImage)
        let dir = photoURL.deletingLastPathComponent()
        let renderer = try MetalBackgroundRenderer()
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let linear = (0...255).map { i -> Double in
            let v = Double(i)/255
            return v <= 0.04045 ? v/12.92 : pow((v+0.055)/1.055, 2.4)
        }
        var csv = "surface,layer,background,core_pixels,p05,median,threshold,pct_at_threshold,cells,equal_cell_pct,worst_cell_pct,x_pt,y_pt\n"

        func canvas(_ w: Int, _ h: Int) throws -> CGContext {
            guard let result = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                         space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw CaptureError.allocation }
            return result
        }

        func pixels(_ context: CGContext) throws -> [UInt8] {
            guard let data = context.data else { throw CaptureError.allocation }
            return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                             count: context.bytesPerRow * context.height))
        }

        func layer(_ image: CGImage) throws -> [UInt8] {
            let context = try canvas(image.width, image.height)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return try pixels(context)
        }

        // Each screen position sees all seven gray levels and both polarities
        // of every pattern. Three photo placements also move signs under the trace.
        let patterns = ["photo", "left", "right", "fine", "fine-inverse", "coarse", "coarse-inverse",
                        "noise", "noise-inverse", "0", "48", "96", "128", "160", "208", "255"]
        func backdrop(_ kind: String, _ w: Int, _ h: Int) throws -> CGContext {
            let c = try canvas(w, h)
            if let value = Int(kind) {
                c.setFillColor(gray: CGFloat(value)/255, alpha: 1)
                c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            } else if ["photo", "left", "right"].contains(kind) {
                let factor = max(CGFloat(w)/CGFloat(photo.width), CGFloat(h)/CGFloat(photo.height))
                let pw = CGFloat(photo.width)*factor, ph = CGFloat(photo.height)*factor
                let t: CGFloat = kind == "photo" ? 0.5 : kind == "left" ? 0 : 1
                c.draw(photo, in: CGRect(x: (CGFloat(w)-pw)*t, y: (CGFloat(h)-ph)*t, width: pw, height: ph))
            } else {
                let rgba = try #require(c.data).assumingMemoryBound(to: UInt8.self)
                let noise = kind.hasPrefix("noise")
                let edge = kind.hasPrefix("fine") ? 4 : 24
                let invert: UInt32 = kind.hasSuffix("inverse") ? 255 : 0
                var seed: UInt32 = 7841
                for y in 0..<h {
                    for x in 0..<w {
                        let i = (y*w+x)*4
                        let value: UInt32
                        if noise {
                            seed = 1664525 &* seed &+ 1013904223
                            value = seed
                        } else {
                            value = (x/edge + y/edge).isMultiple(of: 2) ? 0 : .max
                        }
                        rgba[i] = UInt8(truncatingIfNeeded: (value >> 24) ^ invert)
                        rgba[i+1] = UInt8(truncatingIfNeeded: (value >> 16) ^ invert)
                        rgba[i+2] = UInt8(truncatingIfNeeded: (value >> 8) ^ invert)
                        rgba[i+3] = 255
                    }
                }
            }
            return c
        }

        struct Sample {
            let mark: Mark
            let offsets: [Int]
            let underneath: [UInt8]
        }

        func measure<V: SwiftalView>(_ name: String, _ root: V, _ size: Size2D, _ marks: [Mark]) throws {
            let scene = SwiftalEngine(root: root, viewport: size, scale: 2, clearColor: .clear).buildSceneSync()
            let image = try renderer.renderOffscreen(scene: scene, animationClock: 2)
            let normal = try layer(image)
            let w = image.width, h = image.height
            var samples: [Sample] = []
            for mark in marks {
                func pass(_ color: ColorRGBA?) throws -> [UInt8] {
                    let test = isolate(mark, in: scene, paint: color)
                    return try layer(renderer.renderOffscreen(scene: test, animationClock: 2))
                }
                let white = try pass(ColorRGBA(hex: 0xFFFFFF))
                let black = try pass(ColorRGBA(hex: 0))
                var offsets: [Int] = []
                for i in stride(from: 0, to: normal.count, by: 4) where Int(white[i+1])-Int(black[i+1]) >= 230 {
                    offsets.append(i)
                }
                #expect(!offsets.isEmpty, "Empty mask: \(name) \(mark)")
                if !offsets.isEmpty { samples.append(Sample(mark: mark, offsets: offsets, underneath: try pass(nil))) }
            }

            for kind in patterns {
                let c = try backdrop(kind, w, h)
                let bg = try pixels(c)
                do {
                    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                    let composite = try #require(c.makeImage())
                    let data = try #require(NSBitmapImageRep(cgImage: composite).representation(using: .png, properties: [:]))
                    let suffix = kind == "photo" ? "" : "-"+kind
                    try data.write(to: dir.appendingPathComponent(name+suffix+".png"))
                }

                func luminance(_ bytes: [UInt8], _ i: Int) -> Double {
                    // CGContext's premultiplied sRGB source-over composition, in 8-bit channels.
                    let t = 255 - Int(bytes[i+3])
                    func channel(_ j: Int) -> Double {
                        linear[min(255, Int(bytes[j]) + (Int(bg[j])*t + 127)/255)]
                    }
                    return 0.2126*channel(i) + 0.7152*channel(i+1) + 0.0722*channel(i+2)
                }
                for sample in samples {
                    let mark = sample.mark
                    let threshold = mark == .plot || mark == .events ? 3.0 : 4.5
                    var ratios: [Double] = []
                    // Give a small unit suffix and a large headline the same
                    // spatial weight. A 20pt cell needs at least eight core pixels.
                    let cols = (w+39)/40
                    var total = Array(repeating: 0, count: cols*((h+39)/40))
                    var good = total
                    for i in sample.offsets {
                        let a = luminance(normal, i), b = luminance(sample.underneath, i)
                        let ratio = (max(a,b)+0.05)/(min(a,b)+0.05)
                        ratios.append(ratio)
                        let cell = (i/4/w/40)*cols + (i/4%w)/40
                        total[cell] += 1
                        if ratio >= threshold { good[cell] += 1 }
                    }
                    let cells = total.indices.filter { total[$0] >= 8 }
                    func score(_ i: Int) -> Double { 100*Double(good[i])/Double(total[i]) }
                    let worst = try #require(cells.min { score($0) < score($1) })
                    let mean = cells.map(score).reduce(0,+)/Double(cells.count)
                    let pct = 100*Double(good.reduce(0,+))/Double(ratios.count)
                    ratios.sort()
                    if name == "hud" || name == "system" || name.hasPrefix("cpu-") {
                        #expect(ratios[ratios.count/20] >= threshold, "\(name) \(mark) \(kind)")
                    }
                    let values = [ratios[ratios.count/20], ratios[ratios.count/2], threshold, pct,
                                  Double(cells.count), mean, score(worst)]
                    csv += "\(name),\(mark.rawValue),\(kind),\(ratios.count)," + values.map {
                        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0)
                    }.joined(separator: ",") + ",\(worst%cols*20),\(worst/cols*20)\n"
                }
            }
        }

        let fixture = try PanelFixtures.historyRecording()
        var screen = fixture.0
        let window = fixture.1
        screen.overlayOptions.isEnabled = true
        let streams = SwiftalPanelChartStreams(screen)
        let display = HistoryDisplay(window: window, pinned: 14, activity: PanelFixtures.historyActivity(window))
        let size = CGSize(width: S.panelWidth, height: S.panelHeight)
        let viewport = Size2D(width: Float(size.width), height: Float(size.height))
        let standard = SwiftalPanelState(data: PanelData(screen), size: size, history: display, language: .ko)
        let hud = SwiftalOverlayState(presentation: .init(screen: screen, agentActiveRecently: false, options: .init()),
                                      theme: Theme(), language: .ko)
        try measure("hud", SwiftalOverlayHUDView(state: hud), hud.viewport, [.text])
        let release = UpdateRelease(version: "9.2.1", bytes: 23_114_001, digest: "sha256:" + String(repeating: "d1e59fcd", count: 8))
        var notice = UpdateNotice(phase: .verifying, release: release, signalAt: 1)
        notice.inspection = .signature
        let service = SwiftalOverlayState(presentation: hud.presentation, theme: Theme(), update: notice, language: .ko)
        try measure("hud-update", SwiftalOverlayHUDView(state: service), service.viewport, [.text, .flap])
        for name in ["system", "processes", "agents", "memory", "settings", "update", "update-wide"] {
            var state = standard
            var marks: [Mark] = [.text, .flap]
            switch name {
            case "processes": state.stratum = .processes; marks += [.plot, .events]
            case "agents": state.stratum = .agents; marks += [.plot, .events]
            case "settings": state.showSettingsSheet = true; marks = [.text]
            case "memory": state.memoryPanel = .details; state.history = nil
            case "update": state.softwareUpdate = notice; marks += [.drum]
            case "update-wide":
                let wide = UpdateRelease(version: release.version, bytes: .max, digest: release.digest)
                var large = UpdateNotice(phase: .downloading(51), release: wide, signalAt: 1)
                large.receivedBytes = Int64.max / 100 * 51
                state.softwareUpdate = large
                marks += [.drum]
            default: marks += [.plot, .drum]
            }
            try measure(name, SwiftalMainPanelView(state: state, streams: streams), viewport, marks)
        }
        for variant in ["live", "overheat", "intel"] {
            var current = screen
            if variant == "overheat" {
                current.sample?.sensors?.cpuTempCelsius = 99
                current.sample?.thermalState = "critical"
                current.sample?.cpu.usagePercent = 100
            } else if variant == "intel" {
                current.sample?.sensors?.cpuTempCelsius = nil
                current.sample?.cpu.pCorePercent = nil
                current.sample?.cpu.eCorePercent = nil
            }
            let live = SwiftalPanelState(data: PanelData(current), size: size,
                                          history: HistoryDisplay(window: window, pinned: nil), language: .en)
            try measure("cpu-" + variant, SwiftalMainPanelView(state: live, streams: .init(current)),
                        viewport, [.text, .flap, .plot, .drum])
        }
        let panel = SwiftalMainPanelView(state: standard, streams: streams)
        let rect = Rect2D(x: viewport.width - Float(S.panelInset) - standard.historyWidth,
                          y: viewport.height - HistorySheet.stageHeight - 16,
                          width: standard.historyWidth, height: HistorySheet.stageHeight)
        for folding in [true, false] {
            let layer = SwiftalDeckLayer(expansion: folding ? 0.62 : 0.82, hud: hud, hudRectInPanel: rect,
                                         corner: .bottomRight, targets: MorphTargets.extract(from: nil, panelSize: size),
                                         isCollapsing: folding, transformVariant: .init())
            try measure(folding ? "fold" : "unfold", SwiftalDeckView(layer: layer, panel: panel),
                        viewport, [.text, .flap, .drum])
        }
        let sample = Size2D(width: 320, height: 306)
        let calibration = HistoryReadout("calibration", sample.width, sample.height) { f, out in
            let rows = ["0123456789", "0  6  8  9", "−12.5°C   +9.7°F", "0.01%   100.0%   Δ+3 pp",
                        "↓0.01 KiB/s   ↑12.3 MB/s", "10001 RPM   125 W", "1,024 GB   6.4 µs",
                        "09:07:00–09:07:30", "표본 12건   30초   15분"]
            for (i, text) in rows.enumerated() {
                out.sheetText(text, Rect2D(x: f.x + 8, y: f.y + Float(i * 33) + 4, width: f.width - 16, height: 32),
                              FontSpec(size: i < 2 ? 23 : 16, weight: .bold, monospacedDigits: true),
                              HistorySheet.ink, alignment: .center)
            }
        }
        try measure("digits", calibration, sample, [.text, .flap])
        try csv.write(to: dir.appendingPathComponent("contrast.csv"), atomically: true, encoding: .utf8)
    }
}
