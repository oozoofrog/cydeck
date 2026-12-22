import AppKit
import CryptoKit
import Swiftal
import Testing
import simd
@testable import CydeckMenu

/// Offline QA only. Reuse the shipped bundle, Swiftal renderer, and update
/// artwork. No synthetic stand-ins or GPU work in a hidden app host.
struct AltComparisonTests {
    struct Zone: Decodable {
        let name: String
        let box: [Int]
    }

    struct View: Decodable {
        let id, name, note: String
        let sheet: Int
        let crop: [Int]
        let pivot: SIMD3<Float>
        let at: SIMD2<Float>
        let scale, yaw, pitch: Float
        let zones: [Zone]
        var width: Int { crop[2] }
        var height: Int { crop[3] }
    }

    /// The reference sheets use a light neutral backdrop. Ignore contact
    /// shadows, faint stray hairs and cube highlights. Ignore model lighting
    /// altogether by reading its transparent background.
    struct Mask {
        let width, height: Int
        let pixels: [Bool]
        init(_ image: CGImage, reference: Bool) throws {
            let w = image.width, h = image.height
            width = w
            height = h
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let ctx = try #require(CGContext(data: buffer.baseAddress, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            pixels = stride(from: 0, to: bytes.count, by: 4).map {
                reference ? bytes[$0+1] < 120 : bytes[$0+3] > 127
            }
        }
        subscript(x: Int, y: Int) -> Bool { pixels[y * width + x] }

        func spans(row y: Int) -> [[Int]] {
            var ranges = [[Int]]()
            var start = 0
            for x in 0...width {
                if x < width && self[x,y] { continue }
                if x-start > 3 { ranges.append([start,x-1]) }
                start = x+1
            }
            return ranges
        }

        func frontEdge(_ y: Int) -> Int? {
            var run = 0
            for x in 0..<width {
                run = self[x,y] ? run + 1 : 0
                if run == 12 { return x - 11 }
            }
            return nil
        }
    }

    struct Metric: Codable {
        let name: String
        let value: Double
        let unit: String
        let limit: Double
        let minRequired: Bool
        var failed: Bool { minRequired ? value < limit : abs(value) > limit }
    }

    static func compare(_ ref: Mask, _ mesh: Mask, _ view: View) throws -> [Metric] {
        var result = [Metric]()
        for zone in view.zones {
            let r = zone.box
            let xRange = r[0]..<(r[0]+r[2]), yRange = r[1]..<(r[1]+r[3])
            try #require(xRange.lowerBound >= 0 && xRange.upperBound <= ref.width)
            try #require(yRange.lowerBound >= 0 && yRange.upperBound <= ref.height)
            var intersection = 0, union = 0, n = 0, m = 0
            var maxStep = 0, previous: Int?
            for y in yRange {
                var span = 0
                for x in xRange {
                    let a = ref[x,y], b = mesh[x,y]
                    if a { n += 1 }
                    if b { m += 1; span += 1 }
                    if a && b { intersection += 1 }
                    if a || b { union += 1 }
                }
                if let previous { maxStep = max(maxStep, abs(previous-span)) }
                previous = span
            }
            try #require(n > 0 && m > 0)
            result.append(Metric(name: zone.name + " 겹침", value: Double(intersection)*100/Double(union),
                                 unit: "%", limit: 85, minRequired: true))
            result.append(Metric(name: zone.name + " 평균 폭 차이", value: Double(m-n)*100/Double(n),
                                 unit: "%", limit: 8, minRequired: false))
            result.append(Metric(name: zone.name + " 최대 폭 변화", value: Double(maxStep),
                                 unit: "px", limit: 4, minRequired: false))
        }
        if view.id == "profile" {
            for (label, row) in [("미간",171), ("코끝",215), ("턱",273)] {
                var delta = [Int]()
                for y in row-2...row+2 {
                    let actual = try #require(mesh.frontEdge(y))
                    let target = try #require(ref.frontEdge(y))
                    delta.append(actual-target)
                }
                result.append(Metric(name: label + " 앞선 차이", value: Double(delta.sorted()[2]),
                                     unit: "px", limit: 5, minRequired: false))
            }
        }
        return result
    }

    @MainActor private func render(_ spec: View, _ model: UpdateModel, isolate: Bool = false) throws -> CGImage {
        let w = Float(spec.width), h = Float(spec.height)
        let size = Size2D(width: w, height: h)
        if spec.id == "light" {
            let pose = UpdatePose(focus: Point2D(x: spec.at.x, y: spec.at.y), spread: spec.scale*150, side: spec.scale*34)
            let echo = try #require(UpdateEcho(.ready, reduceMotion: true))
            let view = UpdateArtwork(echo: echo, pose: pose, size: size, animated: false)
            return try SwiftalSnapshot.render(root: view, viewport: size, scale: 1, clearColor: .clear).image
        }
        let pitch = simd_quatf(angle: spec.pitch * .pi / 180, axis: [1,0,0])
        let yaw = simd_quatf(angle: spec.yaw * .pi / 180, axis: [0,1,0])
        let hand = spec.sheet == 5
        let handCamera = spec.id == "hand" ? simd_quatf(angle: 0.45, axis: [1,0,0]) : pitch
        let turn = hand ? handCamera * UpdateRig.restingHand.inverse : yaw*pitch
        let bareFoot = spec.id == "foot" || spec.id == "toes"
        var camera = Camera3D.standard2D(viewport: size, fovDegrees: 12)
        camera.orthographic = true
        let view = Viewport3D(id: "inspect", camera: camera) {
            Scene3D(id: "solid") { _ in
                var mesh = Mesh3D()
                mesh.vertices.reserveCapacity(model.vertices.count)
                for v in model.vertices {
                    let p = turn.act(v.p-spec.pivot)*spec.scale + SIMD3<Float>(spec.at,0)
                    mesh.vertices.append(v.matteVertex(at: p, normal: turn.act(v.normal)))
                }
                for t in stride(from: 0, to: model.indices.count, by: 3) {
                    let v = model.vertices[Int(model.indices[t])]
                    if isolate && spec.zones.isEmpty && v.part != .outline { continue }
                    if isolate && !spec.zones.isEmpty && v.part == .hair { continue }
                    if spec.sheet == 3 && v.part == .hair { continue }
                    if bareFoot && (v.p.x < 0 || v.p.y < 150) { continue }
                    if hand && (v.part != .hand || v.p.x >= 0) { continue }
                    for j in t...t+2 { mesh.indices.append(UInt32(model.indices[j])) }
                }
                return mesh
            }.frame(width: w, height: h)
        }.frame(width: w, height: h)
        return try SwiftalSnapshot.render(root: view, viewport: size, scale: 1, clearColor: .clear).image
    }

    @Test func identicalMasksMatchAndDistortionFails() throws {
        let data = Data("""
        {"id":"unit","name":"test","sheet":1,"crop":[0,0,30,20],"pivot":[0,0,0],
         "at":[0,0],"scale":1,"yaw":0,"pitch":0,"note":"","zones":[{"name":"test","box":[0,0,30,20]}]}
        """.utf8)
        let view = try JSONDecoder().decode(View.self, from: data)
        func mask(_ width: Int, reference: Bool) throws -> Mask {
            let ctx = try #require(CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8,
                bytesPerRow: 120, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            if reference {
                ctx.setFillColor(CGColor(gray: 0.8, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 20))
            }
            ctx.setFillColor(CGColor(gray: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 2, y: 0, width: width, height: 20))
            return try Mask(#require(ctx.makeImage()), reference: reference)
        }
        let source = try mask(14, reference: true)
        let same = try Self.compare(source, mask(14, reference: false), view)
        let wider = try Self.compare(source, mask(21, reference: false), view)
        #expect(same.allSatisfy { !$0.failed })
        #expect(wider.filter(\.failed).count == 2)
        #expect(wider[1].value == 50)
    }

    @MainActor @Test func renderApprovedViews() throws {
        guard let folder = ProcessInfo.processInfo.environment["CYDECK_ALT_LINT"] else { return }
        let out = URL(fileURLWithPath: folder)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let scripts = repo.appendingPathComponent("scripts/alt-lint")
        let spec = try Data(contentsOf: scripts.appendingPathComponent("views.json"))
        let views = try JSONDecoder().decode([View].self, from: spec)
        try #require(Set(views.map(\.id)).count == 19 && views.count == 19)
        try #require(Set(views.map(\.sheet)) == Set(1...6))
        let model = try #require(UpdateModel.load())
        let source = try Data(contentsOf: repo.appendingPathComponent("Sources/CydeckMenu/Resources/Alt.glb"))
        let bundled = try Data(contentsOf: #require(UpdateModel.url))
        try #require(SHA256.hash(data: source) == SHA256.hash(data: bundled))
        var profiles = [String: [[Int]]]()
        var images = [String: String](), metrics = [String: [Metric]]()
        let sheets = ["01-turnaround", "02-head", "03-suit-and-feet", "04-offering", "05-hands", "06-surface-light"]
        func add(_ key: String, _ image: CGImage) throws {
            let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            if !key.hasSuffix("-ref") && !key.hasSuffix("-only") {
                try bytes.write(to: out.appendingPathComponent(key + ".png"), options: .atomic)
            }
            images[key] = "data:image/png;base64," + bytes.base64EncodedString()
        }
        for v in views {
            let url = repo.appendingPathComponent("docs/design/alt/\(sheets[v.sheet-1]).png")
            let data = try Data(contentsOf: url)
            let sheet = try #require(NSBitmapImageRep(data: data)?.cgImage)
            let rect = CGRect(x: v.crop[0], y: v.crop[1], width: v.width, height: v.height)
            let ref = try #require(sheet.cropping(to: rect))
            let mesh = try render(v, model)
            try #require(mesh.width == ref.width && mesh.height == ref.height)
            try add(v.id + "-ref", ref)
            try add(v.id, mesh)
            let isolated = v.id == "profile" || v.id == "face" || v.id == "bow"
            let legs = !v.zones.isEmpty && v.id != "suit"
            let surface = isolated || legs ? try render(v, model, isolate: true) : mesh
            if isolated || legs { try add(v.id + "-only", surface) }
            let target = try Mask(ref, reference: true), actual = try Mask(surface, reference: false)
            metrics[v.id] = try Self.compare(target, actual, v)
            if !v.zones.isEmpty || v.id == "profile" {
                profiles[v.id] = (0..<v.height).map { y in
                    let a = target.spans(row: y).flatMap { $0 }
                    let b = actual.spans(row: y).flatMap { $0 }
                    return [y] + a + [-1] + b
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        let summary = try encoder.encode(metrics)
        let fingerprint = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        let html = try String(contentsOf: scripts.appendingPathComponent("report.html"), encoding: .utf8)
            .replacingOccurrences(of: "__SHA__", with: fingerprint)
            .replacingOccurrences(of: "__VIEWS__", with: String(decoding: spec, as: UTF8.self))
            .replacingOccurrences(of: "__RESULTS__", with: String(decoding: summary, as: UTF8.self))
            .replacingOccurrences(of: "__IMAGES__", with: String(decoding: try encoder.encode(images), as: UTF8.self))
        try html.write(to: out.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try summary.write(to: out.appendingPathComponent("metrics.json"), options: .atomic)
        try encoder.encode(profiles).write(to: out.appendingPathComponent("profiles.json"), options: .atomic)
        let checks = metrics.values.flatMap { $0 }
        try #require(checks.count == 21)
        let violations = checks.filter(\.failed)
        print("Alt · \(views.count) views · \(violations.count) outside tolerance · \(out.path)/index.html")
        if ProcessInfo.processInfo.environment["CYDECK_ALT_STRICT"] == "1" {
            #expect(violations.isEmpty)
        }
    }
}
