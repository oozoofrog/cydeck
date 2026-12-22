// Copied into an isolated package by lint-alt-hands.sh. No app-side switches.
import AppKit
import Swiftal
import Testing
import simd
@testable import CydeckMenu

@MainActor struct HandProbe {
    typealias P = SIMD3<Float>
    let time: Double = 250
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CY_HAND"]!)
    let whole = ProcessInfo.processInfo.environment["CY_WHOLE"] == "1"
    func vec(_ a: P) -> [Float] { [a.x,a.y,a.z] }
    func write<T: Encodable>(_ obj: T, _ key: String) throws {
        try JSONEncoder().encode(obj).write(to: folder.appendingPathComponent(key + ".json"))
    }
    func save(_ shot: CGImage, _ name: String) throws {
        let bytes = try #require(NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]))
        try bytes.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @Test func capture() throws {
        let renderer = try MetalBackgroundRenderer()
        let model = try #require(UpdateModel.load())
        if whole {
            let loaded = try Data(contentsOf: #require(UpdateModel.url))
            let expected = try Data(contentsOf: folder.appendingPathComponent("Alt.glb"))
            try #require(loaded == expected)
            // Export the entire indexed model in app pose before projection or clipping.
            var positions = [Float]()
            positions.reserveCapacity(3 * model.vertices.count)
            for vertex in model.vertices {
                let p = UpdateOffering.pose(vertex.p, normal: vertex.normal, part: vertex.part).0
                positions.append(contentsOf: vec(p))
            }
            try positions.withUnsafeBytes { bytes in
                try Data(bytes).write(to: folder.appendingPathComponent("world.f32"))
            }
        }
        let joints = try JSONDecoder().decode([String:[[Float]]].self,
            from: Data(contentsOf: folder.appendingPathComponent("input.json")))
        for side in ["L","R"] {
            try hand(side, model, try #require(joints[side]), renderer)
        }
        for theme in PanelAppearance.allCases where theme.usesAltUpdates {
            var screen = try PanelFixtures.screen()
            screen.panelAppearance = theme
            let notice = UpdateNotice(phase: .ready, release: nil, verifiedAt: time)
            let streams = SwiftalPanelChartStreams(screen)
            func shoot(_ host: SwiftalEngine, _ name: String, _ pose: UpdatePose) throws {
                var scene = host.buildSceneSync()
                #expect(scene.particleAttraction?.foregroundMeshID == UpdateRelief.meshID)
                let i = try #require(scene.meshes3D.firstIndex { $0.id == UpdateRelief.meshID })
                let mesh = scene.meshes3D[i]
                let label = theme.rawValue + "-" + name
                func frame() throws -> CGImage {
                    try renderer.renderOffscreen(scene: scene, streams: [streams.cpu, streams.gpu], animationClock: time + 24)
                }
                let image = try frame()
                try save(image,label)
                let px: Float = 2
                #expect(abs(Float(image.width) - host.viewport.width * px) < 1)
                let factor = UpdateRelief.figureScale(expansion: pose.expansion)
                let scale = pose.spread / 150 * UpdateRelief.assemblyScale * factor
                let h = UpdateCube.prism(pose).side / (2 * scale * UpdateOffering.magnification(at: UpdateOffering.cube.z))
                let rear = UpdateOffering.cube.z - 1.3 * sqrt(Float(3)) * h
                let matrix = mesh.modelMatrix()
                #expect(abs(matrix.columns.0.x * factor - scale) < 0.001)
                #expect(abs(matrix.columns.3.x - pose.focus.x) < 0.005)
                #expect(abs(matrix.columns.3.y - pose.focus.y) < 0.005)
                let values: [Float] = [pose.focus.x,pose.focus.y,scale,px,Float(image.width),Float(image.height),rear]
                try write(values, label)
                // Matched control at the exact same clock. Remove only shadow halos.
                for k in scene.primitives.indices where scene.primitives[k].kind == .shadow {
                    scene.primitives[k].opacity = 0
                }
                try save(frame(),label + "-no-halo")
                scene.meshes3D[i].mesh.reliefInk?.glyphSurfaceOpacity = 0
                try save(frame(),label + "-glyph")
                #expect(!mesh.mesh.vertices.isEmpty && host.layoutPassCount == 1)
            }
            for width: Float in [320,380] {
                let size = Size2D(width: width, height: 760)
                let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: CGFloat(width), height: 760),
                                             standalone: true, softwareUpdate: notice, language: .ko)
                let root = SwiftalMainPanelView(state: state, streams: streams)
                let panel = SwiftalEngine(root: root, viewport: size, scale: 2, clearColor: .clear)
                try shoot(panel, "panel\(Int(width))", UpdatePose.assembly(in: .init(width: width, height: 760)))
            }
            for style in OverlayStyle.allCases {
                screen.overlayOptions.style = style
                let present = OverlayPresentation(screen: screen, agentActiveRecently: true, options: .init(), panelWidth: 320)
                let hud = SwiftalOverlayState(presentation: present, theme: Theme(), update: notice)
                let engine = SwiftalEngine(root: SwiftalOverlayHUDView(state: hud), viewport: hud.viewport,
                                           scale: 2, clearColor: .clear)
                try shoot(engine, style.rawValue, hud.updatePose)
            }
        }
    }

    func hand(_ side: String, _ model: UpdateModel, _ input: [[Float]], _ renderer: MetalBackgroundRenderer) throws {
        let arm = side == "L" ? UpdateOffering.left : UpdateOffering.right
        let sign: Float = side == "L" ? -1 : 1
        let joint = input.map { arm.move(P($0[0],$0[1],$0[2]), [0,1,0]).0 }
        if folder.lastPathComponent == "E" {
            // The released hand is fully posed in the GLB. Its wrist may
            // turn, but a second curl would change the fingertip spacing.
            let tips = model.vertices.filter { $0.fingertip > 0 && $0.p.x * sign > 0 }
            try #require(tips.count == 5)
            let posed = tips.map { UpdateOffering.pose($0.p, normal: $0.normal, part: $0.part).0 }
            for i in tips.indices {
                for j in 0..<i {
                    let rest = simd_distance(tips[i].p, tips[j].p)
                    #expect(abs(simd_distance(posed[i], posed[j]) - rest) < 0.001)
                }
            }
        }
        // Thumb has four landmarks. The other fingers have five each,
        // beginning at the base of the metacarpal, followed by the MCP.
        let x = simd_normalize(joint[10] - arm.wrist)
        let z = simd_normalize(simd_cross(x,joint[5] - joint[19])) * -sign
        let y = simd_cross(z,x)
        var views: [[[Float]]] = []
        let axisX = P(1,0,0), axisY = P(0,1,0), axisZ = P(0,0,1)
        let q = simd_normalize(P(1,0,1)), t = simd_normalize(P(1,0,-1))
        let basis = [[axisX,axisY,axisZ],[-axisZ,axisY,axisX],[axisX,axisZ,-axisY],
                     [q,axisY,-t],[t,axisY,q],[x,y,z],[x,-y,-z],[-z,y,x]]
        let center = (arm.wrist + joint[12]) / 2
        var ids = [Int:UInt32](), skin = [[Float]](), vertices = [Vertex3D]()
        var world = [P]()
        for (index,v) in model.vertices.enumerated() where v.part == .hand && v.p.x * sign > 0 {
            let (p,n) = UpdateOffering.pose(v.p,normal: v.normal,part:v.part)
            if simd_dot(p - arm.wrist,x) < -2.5 { continue }
            ids[index] = UInt32(vertices.count)
            vertices.append(UpdateRelief.offeringVertex(v))
            world.append(p)
            var row: [Float] = [Float(index),Float(v.fingertip)]
            row += vec(v.p)
            row += vec(p)
            row += vec(n)
            row += vec(UpdateOffering.project(p))
            skin.append(row)
        }
        var triangles = [UInt32]()
        for i in stride(from: 0, to: model.indices.count, by: 3) {
            if let a = ids[Int(model.indices[i])], let b = ids[Int(model.indices[i+1])], let c = ids[Int(model.indices[i+2])] {
                triangles += [a,b,c]
            }
        }
        for (k,b) in basis.enumerated() {
            views.append(b.map(vec))
            if whole { continue } // All inspection cameras use the full index buffer.
            let r = simd_float3x3(rows: b)
            #expect(world.allSatisfy { p in
                let v = r * (p - center)
                return max(abs(v.x),abs(v.y)) < 11
            })
            var mesh = Mesh3D(vertices: vertices, indices: triangles)
            for i in vertices.indices {
                mesh.vertices[i].position = P(110,110,0) + (r * (world[i] - center)) * 10
                mesh.vertices[i].normal = r * vertices[i].normal
            }
            mesh.reliefInk = .anchoredGlyphs(center:[110,110],unit:0.75,amount:1,animated:false)
            mesh.reliefInk?.glyphSurfaceOpacity = 0.49
            let fixed = mesh
            let size = Size2D(width: 220,height: 220)
            var cam = Camera3D.standard2D(viewport:size,fovDegrees:12)
            cam.orthographic = true
            let view = Viewport3D(id:"hand",camera:cam,depthBuffer:.enabled) {
                Scene3D(id: "specimen") { _ in fixed }
            }.frame(width: 220, height: 220)
            let scene = SwiftalEngine(root:view,viewport:size,scale:2,clearColor:.clear).buildSceneSync()
            try save(renderer.renderOffscreen(scene:scene,animationClock:time+24),"\(side)-\(k)")
        }
        try write(skin,side+"-skin")
        try write(triangles,side+"-tri")
        try write(views,side+"-views")
        try write(joint.map { vec($0)+vec(UpdateOffering.project($0)) },side+"-joints")
        try write([arm.wrist,arm.elbow,center,UpdateOffering.eye,UpdateOffering.cube].map(vec),side+"-frame")
    }
}

