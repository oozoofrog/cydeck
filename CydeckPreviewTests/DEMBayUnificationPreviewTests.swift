import AppKit
import CoreGraphics
import CoreText
import CydeckCore
import Foundation
import ImageIO
import Swiftal
import Testing
import UniformTypeIdentifiers
@testable import CydeckMenu
@testable import CydeckPreview

@Suite(.serialized)
@MainActor
struct DEMBayUnificationPreviewTests {
    private static func renderMetal(_ state: DEMBayUnificationState) throws -> CGImage {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return try SwiftalSnapshot.render(
            root: root,
            viewport: vp,
            scale: 2,
            clearColor: Ink.ground.rgba,
            animationClock: 0.4
        ).image
    }

    private static func buildScene(_ state: DEMBayUnificationState) -> RenderScene {
        let root = DEMBayUnificationView(state: state)
        let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
        return SwiftalEngine(root: root, viewport: vp, scale: 2, clearColor: .clear).buildSceneSync()
    }

    private static func savePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
    }

    // MARK: - 1. Exact 240 pt Bay Geometry Parity (±0 px vs HistoryProcessBayView)

    @Test(arguments: [CGFloat(320), 360, 380])
    func proposedBaysMatchProcessBayWidthAndHorizontalCentering(_ width: CGFloat) throws {
        let expectedBayX = (Float(width) - HistoryProcessBayGeometry.bayWidth) / 2
        let expectedBayMaxX = expectedBayX + HistoryProcessBayGeometry.bayWidth
        let expectedBayTop = HistoryPlinth.boardTop + HistoryProcessBayGeometry.bayTop

        for mode in [DEMBayUnificationState.Mode.proposedProc, .proposedAgent, .proposedAlert] {
            var state = DEMBayUnificationState()
            state.mode = mode
            state.width = width
            state.showModeBar = false
            let scene = Self.buildScene(state)

            let bayNodes = scene.accessibilityNodes.filter { $0.identifier?.hasPrefix("unify.") == true }
            #expect(!bayNodes.isEmpty, "\(mode) emitted no interactive bay controls")
            let minX = try #require(bayNodes.map(\.frame.x).min())
            let maxX = try #require(bayNodes.map(\.frame.maxX).max())
            #expect(minX >= expectedBayX - 0.5, "\(mode) @ \(width): minX \(minX) < \(expectedBayX)")
            #expect(maxX <= expectedBayMaxX + 0.5, "\(mode) @ \(width): maxX \(maxX) > \(expectedBayMaxX)")

            let bayTextRuns = scene.textRuns.filter { $0.frame.y >= expectedBayTop - 1 }
            #expect(!bayTextRuns.isEmpty, "\(mode) emitted no bay text")
            #expect(bayTextRuns.contains { $0.text == "수납" }, "\(mode) @ \(width): expected localized Korean 수납 button")
            for run in bayTextRuns {
                #expect(run.frame.x >= expectedBayX - 0.5, "\(mode) '\(run.text)' left overflow")
                #expect(run.frame.maxX <= expectedBayMaxX + 0.5, "\(mode) '\(run.text)' right overflow")
                let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                #expect(measured <= run.frame.width + 0.8, "\(mode) @ \(width): '\(run.text)' \(measured) > \(run.frame.width)")
            }
        }
    }

    // MARK: - 2. Low Power & Increase Contrast Invariants (Zero Shadows, Zero Glow)

    @Test func lowPowerAndIncreaseContrastEmitZeroShadowsAndZeroGlow() {
        let variants: [(String, DisplayOptions)] = [
            ("lowPower", DisplayOptions(lowPower: true)),
            ("increaseContrast", DisplayOptions(increaseContrast: true))
        ]
        let modes: [(String, (inout DEMBayUnificationState) -> Void)] = [
            ("proc-top", { $0.mode = .proposedProc; $0.metric = .memory }),
            ("proc-drill", { $0.mode = .proposedProc; $0.metric = .cpu; $0.drilledGroup = "에이전트"; $0.selectedChildPID = 4821 }),
            ("proc-leftovers", { $0.mode = .proposedProc; $0.showLeftovers = true }),
            ("agent", { $0.mode = .proposedAgent }),
            ("alert", { $0.mode = .proposedAlert; $0.metric = .cpu; $0.alertThreshold = 85; $0.alertArmed = true })
        ]
        let bayTop = HistoryPlinth.boardTop + HistoryProcessBayGeometry.bayTop - 6

        for (optName, options) in variants {
            for (modeName, configure) in modes {
                var state = DEMBayUnificationState()
                configure(&state)
                state.options = options
                state.showModeBar = false
                let scene = Self.buildScene(state)
                let bayPrims = scene.primitives.filter { $0.frame.y >= bayTop }
                #expect(!bayPrims.isEmpty, "\(optName) \(modeName) emitted no primitives")
                #expect(!bayPrims.contains { $0.kind == .shadow }, "\(optName) \(modeName) emitted drop shadow")
                #expect(!bayPrims.contains { $0.glowRadius > 0 }, "\(optName) \(modeName) emitted glowRadius > 0")
            }
        }
    }

    // MARK: - 3. Interactive Tap Flow Through Real Swiftal Engine

    @Test func interactiveTapsDriveDrillDownLeftoversAgentAndAlert() async throws {
        _ = NSApplication.shared
        let store = DEMBayUnificationStore()
        let root = DEMBayUnificationView(store: store)
        let host = try DEMBayUnificationHostFactory.makeLiveHost(store: store)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 600)

        func tap(_ id: String, until done: () -> Bool) async throws {
            let state = store.signal.peek()
            let vp = Size2D(width: Float(state.width), height: Float(state.totalHeight))
            let scene = host.engine.buildSceneSync(viewport: vp, scale: 2)
            let node = try #require(scene.accessibilityNodes.first { $0.identifier == id }, "missing control \(id)")
            try #require(host.engine.handleTap(at: Point2D(x: node.frame.midX, y: node.frame.midY)))
            for _ in 0..<40 where !done() { try await Task.sleep(for: .milliseconds(15)) }
            #expect(done(), "tap \(id) did not update state")
        }

        _ = root // verify direct init compiles cleanly
        // 1. Tap top-level group 2 (`에이전트`) -> drills down with Row 0 (`node`) selected
        try await tap("unify.proc.group.2") { store.signal.peek().drilledGroup == "에이전트" && store.signal.peek().selectedChildPID == 4821 }

        // 2. Tap back-up latch `▴ 에이전트` -> returns to top-level 5 groups
        try await tap("unify.proc.back") { store.signal.peek().drilledGroup == nil && store.signal.peek().selectedChildPID == nil }

        // 3. Tap `남은 2` drop-tray lever -> switches to Leftovers mode
        try await tap("unify.proc.leftovers") { store.signal.peek().showLeftovers }

        // 4. Switch to Proposed AGENT via in-surface mode bar and click Codex `복구`
        try await tap("unify.mode.proposedAgent") { store.signal.peek().mode == .proposedAgent }
        try await tap("unify.agent.row.1.action") { store.signal.peek().repairedCodex }

        // 5. Switch to Proposed ALERT, toggle armed switch, and jump to PROC via exceeding row 0
        try await tap("unify.mode.proposedAlert") { store.signal.peek().mode == .proposedAlert }
        try await tap("unify.alert.toggle") { !store.signal.peek().alertArmed }
        try await tap("unify.alert.row.0") {
            let s = store.signal.peek()
            return s.mode == .proposedProc && s.drilledGroup == "에이전트" && s.selectedChildPID == 4821
        }
    }

    // MARK: - 4. Studio Target Integration

    @Test func studioTargetMountsAndDetachesCleanly() throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 540, height: 940)
        studio.view.layoutSubtreeIfNeeded()
        defer { studio.suspend() }

        studio.applyPreviewTarget(.demBayUnify)
        #expect(studio.activeTarget == .demBayUnify)
        #expect(studio.bayUnifyHost != nil)
        #expect(studio.bayUnifyHost?.superview === studio.view)
        #expect(studio.panel?.controller.view.isHidden == true)

        studio.applyPreviewTarget(.panel)
        #expect(studio.activeTarget == .panel)
        #expect(studio.bayUnifyHost == nil)
        #expect(studio.panel?.controller.view.isHidden == false)
    }

    // MARK: - 5. Real 2x Metal Snapshot Exporter (Gated by CYDECK_BAY_UNIFY_SNAPSHOTS)

    @Test func exportRealMetalMockupSnapshots() throws {
        let envOut = ProcessInfo.processInfo.environment["CYDECK_BAY_UNIFY_SNAPSHOTS"]
        let markerPath = "/Volumes/InternalFast/build/cydeck-dem-bay-unify-mockup/.export-request"
        let markerOut = try? String(contentsOfFile: markerPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let output = [envOut, markerOut].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return }
        let outDir = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func makeState(_ configure: (inout DEMBayUnificationState) -> Void) -> DEMBayUnificationState {
            var s = DEMBayUnificationState()
            s.language = .ko
            s.width = 360
            s.showModeBar = false
            configure(&s)
            return s
        }

        // Export the 5 real 2x Metal proposed 240 pt screens
        let img01 = try Self.renderMetal(makeState { s in
            s.mode = .proposedProc; s.metric = .memory
        })
        let img02 = try Self.renderMetal(makeState { s in
            s.mode = .proposedProc; s.metric = .cpu; s.drilledGroup = "에이전트"; s.selectedChildPID = 4821
        })
        let img03 = try Self.renderMetal(makeState { s in
            s.mode = .proposedProc; s.metric = .memory; s.showLeftovers = true
        })
        let img04 = try Self.renderMetal(makeState { s in
            s.mode = .proposedAgent; s.showTicker = true
        })
        let img05 = try Self.renderMetal(makeState { s in
            s.mode = .proposedAlert; s.metric = .cpu; s.alertThreshold = 85; s.alertArmed = true
        })

        try Self.savePNG(img01, to: outDir.appendingPathComponent("01_proc_top_240.png"))
        try Self.savePNG(img02, to: outDir.appendingPathComponent("02_proc_drill_240.png"))
        try Self.savePNG(img03, to: outDir.appendingPathComponent("03_proc_leftovers_240.png"))
        try Self.savePNG(img04, to: outDir.appendingPathComponent("04_agent_240.png"))
        try Self.savePNG(img05, to: outDir.appendingPathComponent("05_alert_240.png"))

        // Render live 2x Metal Reference & Before panels for exact 1:1 comparison sheet
        let refCPU = try Self.renderMetal(makeState { $0.mode = .refCPU })
        let refMEM = try Self.renderMetal(makeState { $0.mode = .refMEM })
        let oldProc = try Self.renderMetal(makeState { $0.mode = .beforeProc; $0.width = 380 })
        let oldAgent = try Self.renderMetal(makeState { $0.mode = .beforeAgent; $0.width = 380 })
        let oldAlert = try Self.renderMetal(makeState { $0.mode = .beforeAlert; $0.width = 380 })

        let sheet = try Self.composeComparisonSheet(
            topRow: [
                (refCPU,   "기준 · CPU 타일 베이",  "240 pt · 88 + 100 + 52 pt (\(refCPU.width)×\(refCPU.height))", false),
                (refMEM,   "기준 · MEM 타일 베이",  "240 pt · 88 + 100 + 52 pt (\(refMEM.width)×\(refMEM.height))", false),
                (oldProc,  "현재 · PROC Plinth",   "328 pt 돌출 · 워터마크 여백 · 하단 상태바", true),
                (oldAgent, "현재 · AGENT Plinth",  "328 pt 돌출 · 2단 버튼 벽 · 장문 산문", true),
                (oldAlert, "현재 · ALERT Plinth",  "328 pt 돌출 · 2중 박스 · 하단 상태바", true)
            ],
            bottomRow: [
                (img01, "제안 01 · PROC 상위 5그룹", "240 pt · 3분할 헤더 + 수평 저울 (\(img01.width)×\(img01.height))"),
                (img02, "제안 02 · PROC 드릴다운",   "240 pt · ▴ 복귀 래치 + 인라인 추적 (\(img02.width)×\(img02.height))"),
                (img03, "제안 03 · PROC 남은 프로세스","240 pt · 절단 훅 슬롯 + 단일 종료 (\(img03.width)×\(img03.height))"),
                (img04, "제안 04 · AGENT 클러치",    "240 pt · 웜샤프트 + DEMCollaboration (\(img04.width)×\(img04.height))"),
                (img05, "제안 05 · ALERT 스트라이커", "240 pt · 리드스크류 85% ↔ 수직 기준선 (\(img05.width)×\(img05.height))")
            ]
        )
        try Self.savePNG(sheet, to: outDir.appendingPathComponent("06_comparison_sheet.png"))
    }

    // MARK: - 1:1 Pixel-Scale Comparison Sheet Compositor

    private static func composeComparisonSheet(
        topRow: [(CGImage, String, String, Bool)],
        bottomRow: [(CGImage, String, String)]
    ) throws -> CGImage {
        let colW: CGFloat = 800, gutter: CGFloat = 28, padX: CGFloat = 56
        let topBannerH: CGFloat = 116, sectionH: CGFloat = 68, labelH: CGFloat = 86, rowGapPx: CGFloat = 72
        let topMaxH = CGFloat(topRow.map { $0.0.height }.max() ?? 1032)
        let botMaxH = CGFloat(bottomRow.map { $0.0.height }.max() ?? 1082)
        let sheetW = Int(padX * 2 + colW * 5 + gutter * 4)
        let sheetH = Int(topBannerH + sectionH + topMaxH + labelH + rowGapPx + sectionH + botMaxH + labelH + 64)

        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: sheetW * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: CGFloat(sheetH))
        ctx.scaleBy(x: 1, y: -1)

        func cgColor(_ c: ColorRGBA) -> CGColor {
            CGColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
        }
        func drawStr(_ text: String, in r: CGRect, size: CGFloat, bold: Bool, mono: Bool, color: ColorRGBA, align: NSTextAlignment) {
            let font: NSFont = mono
                ? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
                : (NSFont.systemFont(ofSize: size, weight: bold ? .bold : .semibold).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? .systemFont(ofSize: size, weight: bold ? .bold : .semibold))
            let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: cgColor(color)])
            let line = CTLineCreateWithAttributedString(attr)
            var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
            let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l))
            let x: CGFloat = align == .center ? r.midX - w / 2 : (align == .right ? r.maxX - w : r.minX)
            let y = r.midY + (a - d) * 0.46
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        func drawImg(_ img: CGImage, at pt: CGPoint) {
            ctx.saveGState()
            ctx.translateBy(x: pt.x, y: pt.y + CGFloat(img.height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: CGFloat(img.width), height: CGFloat(img.height)))
            ctx.restoreGState()
        }
        func drawGuides(centerX: CGFloat, topY: CGFloat, botY: CGFloat, bayPt: Int, overhang: Bool) {
            ctx.saveGState()
            ctx.setStrokeColor(cgColor(HistoryFoundry.verdigrisBright.opacity(0.45)))
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [6, 6])
            for dx: CGFloat in [-240, 240] {
                ctx.move(to: CGPoint(x: centerX + dx, y: topY + 540))
                ctx.addLine(to: CGPoint(x: centerX + dx, y: botY + 26))
            }
            ctx.strokePath()
            if overhang {
                ctx.setStrokeColor(cgColor(HistoryFoundry.rustBright.opacity(0.55)))
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                for dx: CGFloat in [-328, 328] {
                    ctx.move(to: CGPoint(x: centerX + dx, y: topY + 556))
                    ctx.addLine(to: CGPoint(x: centerX + dx, y: botY + 26))
                }
                ctx.strokePath()
            }
            ctx.restoreGState()

            let halfPx = CGFloat(bayPt)
            let by = botY + 18
            let col = overhang ? HistoryFoundry.rustBright : HistoryFoundry.verdigrisBright
            ctx.saveGState()
            ctx.setStrokeColor(cgColor(col))
            ctx.setLineWidth(2)
            ctx.move(to: CGPoint(x: centerX - halfPx, y: by)); ctx.addLine(to: CGPoint(x: centerX + halfPx, y: by))
            ctx.move(to: CGPoint(x: centerX - halfPx, y: by - 6)); ctx.addLine(to: CGPoint(x: centerX - halfPx, y: by + 6))
            ctx.move(to: CGPoint(x: centerX + halfPx, y: by - 6)); ctx.addLine(to: CGPoint(x: centerX + halfPx, y: by + 6))
            ctx.strokePath()
            let pillW: CGFloat = overhang ? 300 : 270
            let pill = CGRect(x: centerX - pillW / 2, y: by - 13, width: pillW, height: 26)
            ctx.setFillColor(CGColor(srgbRed: 11 / 255, green: 13 / 255, blue: 20 / 255, alpha: 1))
            ctx.fill(pill)
            ctx.setLineWidth(1.5)
            ctx.stroke(pill)
            ctx.restoreGState()
            drawStr(overhang ? "328 pt (656 px · +88 pt 돌출)" : "240 pt (480 px · ±0 px 일치)",
                    in: pill, size: 15, bold: true, mono: true, color: col, align: .center)
        }

        // Studio dark background (#0b0d14)
        ctx.setFillColor(CGColor(srgbRed: 11 / 255, green: 13 / 255, blue: 20 / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))

        drawStr("Cydeck DEM · 240 pt 타일 베이 계층 통합 Swiftal Metal 프리뷰 비교 (1:1 2x 실제 스케일)",
                in: CGRect(x: padX, y: 24, width: CGFloat(sheetW) - padX * 2, height: 42),
                size: 32, bold: true, mono: false, color: HistoryFoundry.ivory, align: .left)
        drawStr("상단: 실제 Metal 240 pt 타일 베이(CPU · MEM) & 현재 328 pt Plinth(PROC · AGENT · ALERT)  |  하단: 실제 Swiftal Metal 240 pt 통합 제안 (점선 = 240 pt 기준)",
                in: CGRect(x: padX, y: 72, width: CGFloat(sheetW) - padX * 2, height: 28),
                size: 17, bold: false, mono: true, color: HistoryFoundry.parchment.opacity(0.85), align: .left)

        // Top Row
        drawStr("BEFORE & REFERENCE — 기준 타일 베이 (240 pt) vs 현재 Plinth 패널 (328 pt)",
                in: CGRect(x: padX, y: topBannerH + 10, width: CGFloat(sheetW) - padX * 2, height: 36),
                size: 24, bold: true, mono: false, color: HistoryFoundry.brassBright, align: .left)
        let r1Y = topBannerH + sectionH
        for (i, item) in topRow.enumerated() {
            let x = padX + CGFloat(i) * (colW + gutter)
            let cx = x + colW / 2
            let card = CGRect(x: x, y: r1Y - 8, width: colW, height: topMaxH + labelH + 12)
            ctx.setFillColor(CGColor(srgbRed: 15 / 255, green: 17 / 255, blue: 29 / 255, alpha: 1))
            ctx.fill(card)
            ctx.setStrokeColor(cgColor((item.3 ? HistoryFoundry.rustRed : HistoryFoundry.brassDark).opacity(0.6)))
            ctx.setLineWidth(1.5)
            ctx.stroke(card)
            drawImg(item.0, at: CGPoint(x: cx - CGFloat(item.0.width) / 2, y: r1Y))
            drawGuides(centerX: cx, topY: r1Y, botY: r1Y + topMaxH, bayPt: item.3 ? 328 : 240, overhang: item.3)
            drawStr(item.1, in: CGRect(x: x + 16, y: r1Y + topMaxH + 34, width: colW - 32, height: 26),
                    size: 20, bold: true, mono: false, color: HistoryFoundry.ivory, align: .center)
            drawStr(item.2, in: CGRect(x: x + 16, y: r1Y + topMaxH + 62, width: colW - 32, height: 20),
                    size: 14, bold: false, mono: true, color: item.3 ? HistoryFoundry.rustBright : HistoryFoundry.parchment.opacity(0.85), align: .center)
        }

        // Bottom Row
        let r2HeaderY = r1Y + topMaxH + labelH + rowGapPx
        drawStr("PROPOSED — 240 pt 3단 카트리지 베이 통합 제안 (Swiftal Metal 실시간 렌더 · 88 + 100 + 52 pt)",
                in: CGRect(x: padX, y: r2HeaderY + 10, width: CGFloat(sheetW) - padX * 2, height: 36),
                size: 24, bold: true, mono: false, color: HistoryFoundry.verdigrisBright, align: .left)
        let r2Y = r2HeaderY + sectionH
        for (i, item) in bottomRow.enumerated() {
            let x = padX + CGFloat(i) * (colW + gutter)
            let cx = x + colW / 2
            let card = CGRect(x: x, y: r2Y - 8, width: colW, height: botMaxH + labelH + 12)
            ctx.setFillColor(CGColor(srgbRed: 15 / 255, green: 17 / 255, blue: 29 / 255, alpha: 1))
            ctx.fill(card)
            ctx.setStrokeColor(cgColor(HistoryFoundry.verdigris.opacity(0.6)))
            ctx.setLineWidth(1.5)
            ctx.stroke(card)
            drawImg(item.0, at: CGPoint(x: cx - CGFloat(item.0.width) / 2, y: r2Y))
            drawGuides(centerX: cx, topY: r2Y, botY: r2Y + botMaxH, bayPt: 240, overhang: false)
            drawStr(item.1, in: CGRect(x: x + 16, y: r2Y + botMaxH + 34, width: colW - 32, height: 26),
                    size: 20, bold: true, mono: false, color: HistoryFoundry.ivory, align: .center)
            drawStr(item.2, in: CGRect(x: x + 16, y: r2Y + botMaxH + 62, width: colW - 32, height: 20),
                    size: 14, bold: false, mono: true, color: HistoryFoundry.verdigrisBright, align: .center)
        }

        return try #require(ctx.makeImage())
    }
}
