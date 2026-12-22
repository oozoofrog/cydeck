import AppKit
import Metal
import Swiftal
import Testing

@testable import CydeckMenu

/// Offline study only. Resolve the actual sculpture's depth before sampling
/// glyphs, so an empty cell can never expose the hair behind the face.
@MainActor
struct AltGlyphStudyTests {
    private let width = 1280
    private let height = 1600

    private func densityPlane() throws -> CGContext {
        let size = Size2D(width: 320, height: 400)
        let pose = UpdatePose(focus: .init(x: 160, y: 221), spread: 604, side: 153)
        let echo = try #require(UpdateEcho(.ready, reduceMotion: false))
        let view = UpdateRelief(echo: echo, pose: pose, size: size, animated: false)
        let engine = SwiftalEngine(root: view, viewport: size, scale: 4, clearColor: .clear)
        var scene = engine.buildSceneSync()
        let index = try #require(scene.meshes3D.firstIndex { $0.id == "update.figure" })
        var mesh = scene.meshes3D[index].mesh
        mesh.reliefInk = nil
        for i in mesh.vertices.indices {
            let v = mesh.vertices[i]
            let probability = v.emissive * v.color.w
            mesh.vertices[i].color = [probability, probability, probability, 1]
        }
        scene.meshes3D[index].mesh = mesh
        let renderer = try MetalBackgroundRenderer()
        let image = try renderer.renderOffscreen(scene: scene, animationClock: 0)
        try #require(image.width == width && image.height == height)
        let bitmap = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func renderBoard(in directory: URL) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        let state = SwiftalPanelState(data: PanelData(screen), size: .init(width: 320, height: 760),
                                      pinnedPhase: 0, language: .ko)
        let root = SwiftalMainPanelView(state: state, streams: SwiftalPanelChartStreams(screen))
        let shot = try SwiftalSnapshot.render(root: root, viewport: .init(width: 320, height: 760),
                                              scale: 4, clearColor: Ink.ground.rgba)
        let board = try #require(shot.image.cropping(to: CGRect(x: 286, y: 240, width: 960, height: 1200)))
        let data = try #require(NSBitmapImageRep(cgImage: board).representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("dem.png"))
    }

    // Titles are outside the artwork, in the comparison movie only.
    private func writeTitles(in directory: URL) throws {
        let strip = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 88, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: strip)
        NSColor(srgbRed: 0.035, green: 0.047, blue: 0.078, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 1920, height: 88).fill()
        let names = ["연속 이동", "한 칸씩 이동", "제자리 점멸"]
        for (index, name) in names.enumerated() {
            let title = NSMutableAttributedString(
                string: ["A", "B", "C"][index] + "   ",
                attributes: [.font: NSFont.monospacedSystemFont(ofSize: 30, weight: .bold),
                             .foregroundColor: NSColor(srgbRed: 1, green: 0.31, blue: 0.4, alpha: 1)])
            title.append(NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: 30, weight: .medium),
                .foregroundColor: NSColor.white
            ]))
            let center = CGFloat(index) * 640 + 320
            title.draw(at: .init(x: center - title.size().width / 2, y: (88 - title.size().height) / 2))
        }
        let data = try #require(strip.representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("titles.png"))
    }

    @Test func renderGlyphStudies() throws {
        guard let path = ProcessInfo.processInfo.environment["ALT_GLYPH_STUDIES"] else { return }
        let directory = URL(fileURLWithPath: path)
        try writeTitles(in: directory)
        try renderBoard(in: directory)
        let plane = try densityPlane()
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let library = try device.makeLibrary(URL: directory.appendingPathComponent("Glyphs.metallib"))
        let kernel = try #require(library.makeFunction(name: "glyphStudy"))
        let pipeline = try device.makeComputePipelineState(function: kernel)
        let pixels = try #require(plane.data)
        let input = try #require(device.makeBuffer(bytes: pixels, length: width * height * 4, options: .storageModeShared))
        let output = try #require(device.makeBuffer(length: width * height, options: .storageModeShared))
        let frames = 300
        for (variant, name) in ["smooth", "step", "relay"].enumerated() {
            let url = directory.appendingPathComponent(name + ".gray")
            try Data().write(to: url)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            for frame in 0..<frames {
                try autoreleasepool {
                    let commands = try #require(queue.makeCommandBuffer())
                    let clear = try #require(commands.makeBlitCommandEncoder())
                    clear.fill(buffer: output, range: 0..<output.length, value: 0)
                    clear.endEncoding()
                    let pass = try #require(commands.makeComputeCommandEncoder())
                    pass.setComputePipelineState(pipeline)
                    pass.setBuffer(input, offset: 0, index: 0)
                    pass.setBuffer(output, offset: 0, index: 1)
                    var config = SIMD4<UInt32>(UInt32(width), UInt32(height), UInt32(frame), UInt32(variant))
                    pass.setBytes(&config, length: MemoryLayout.size(ofValue: config), index: 2)
                    pass.dispatchThreads(.init(width: (width + 14) / 7, height: (height + 8) / 9, depth: 1),
                                         threadsPerThreadgroup: .init(width: 8, height: 8, depth: 1))
                    pass.endEncoding()
                    commands.commit()
                    commands.waitUntilCompleted()
                    try #require(commands.status == .completed)
                    let alpha = Data(bytesNoCopy: output.contents(), count: output.length, deallocator: .none)
                    try file.write(contentsOf: alpha)
                }
            }
            print("Glyph study \(name) · \(frames) frames")
        }
    }
}
