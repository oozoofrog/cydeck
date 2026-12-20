import AppKit
import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized)
struct HistoryEngravingTests {
    @Test func defaultPanelFitsWithoutScrolling() throws {
        let screen = try PanelFixtures.processScreen()
        let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: S.panelWidth, height: S.panelHeight),
                                      pinnedPhase: 0)
        let root = SwiftalMainPanelView(state: state, streams: .init(screen))
        let size = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
        let scene = SwiftalEngine(root: root, viewport: size).buildSceneSync()
        let excess = scene.scrollOverflow
        #expect(excess == 0)
    }

    @Test func everyDeviceIsRoutedAndProducesGeometry() {
        let mounted = HistoryMachinery.Circuit.allCases.flatMap { $0.runs.flatMap { $0 } }
        #expect(mounted.sorted() == Array(1...200))
        for id in mounted {
            for level: Float in [0, 1] {
                var out = PrimitiveEmitter(bounds: .init(width: 40, height: 28))
                HistoryEngraving(x: 0, y: 0, level: level, secondary: level).draw(id, &out)
                #expect(!out.primitives.isEmpty, "Device \(id)")
                #expect(out.primitives.allSatisfy { primitive in
                    let f = primitive.frame
                    return f.x.isFinite && f.y.isFinite && f.width.isFinite && f.height.isFinite
                        && f.width > 0 && f.height > 0
                }, "Invalid geometry for device \(id) at \(level)")
            }
        }
    }

    @Test func beltMotionIsIndependentOfFansAndLocksAtRest() throws {
        var (screen, window) = try PanelFixtures.historyRecording()
        screen.sample?.sensors?.fans = []
        for stopped in [false, true] {
            let options = DisplayOptions(reduceMotion: stopped)
            let state = SwiftalPanelState(data: PanelData(screen), theme: Theme(options: options),
                                          size: CGSize(width: S.panelWidth, height: S.panelHeight),
                                          history: HistoryDisplay(window: window, pinned: nil))
            let view = SwiftalMainPanelView(state: state, streams: .init(screen))
            let viewport = Size2D(width: Float(S.panelWidth), height: Float(S.panelHeight))
            let scene = SwiftalEngine(root: view, viewport: viewport).buildSceneSync()
            let moving = scene.primitives.filter { $0.motion.isAnimated }
            #expect(moving.contains { $0.isFlowPoint } == !stopped)
            #expect(moving.contains { $0.isSpinningPoint } == !stopped)
            #expect(moving.allSatisfy { $0.isFlowPoint || $0.isSpinningPoint })
        }
    }

    @Test func recordingInstrumentsRespectSelectionAndMissingSensors() throws {
        var (screen, window) = try PanelFixtures.historyRecording()
        screen.sample?.network.receivedBytesPerSecond = 50_000
        screen.sample?.network.sentBytesPerSecond = 100_000
        screen.sample?.memory.pressure = "warning"
        var meters = HistoryInstruments(screen)
        let inlet = try #require(meters.inlet)
        let outlet = try #require(meters.outlet)
        #expect(inlet > 0 && outlet > inlet)
        #expect(meters.pressure == 0.5)
        screen.sample?.network.sentBytesPerSecond = 50_000
        screen.sample?.sensors?.cpuTempCelsius = nil
        screen.sample?.memory.pressure = "unknown"
        screen.revision &+= 1
        meters = HistoryInstruments(screen)
        #expect(meters.inlet == meters.outlet)
        #expect(meters.temperature == nil && meters.pressure == nil)
        #expect(meters.setting(119).1 == 0 && meters.setting(121).1 == 0)
        #expect(meters.index == 0)
        for i in 1...4 {
            screen.sampleSequence &+= 1
            #expect(HistoryInstruments(screen).index == Float(i % 4) / 3)
        }
        let selection = HistoryDisplay(window: window, pinned: 14)
        let state = SwiftalPanelState(data: PanelData(screen), size: CGSize(width: 360, height: 690), history: selection)
        let cpu = HistoryPlot(selection, metric: .cpu, battery: false, contrast: false, section: .system)
        #expect(HistoryMachinery(panel: state, plot: cpu).instruments.stylus == 0.82)
        let calls = HistoryPlot(selection, metric: .cpu, battery: false, contrast: false, section: .agents)
        #expect(HistoryMachinery(panel: state, plot: calls).instruments.stylus == nil)
    }

    @Test(arguments: [CGFloat(320), 360, 380], [L10n.Language.en, .ko])
    func compactSurfaces(width: CGFloat, language: L10n.Language) throws {
        let (screen, window) = try PanelFixtures.historyRecording()
        let streams = SwiftalPanelChartStreams(screen)
        let size = CGSize(width: width, height: S.panelHeight)
        let viewport = Size2D(width: Float(width), height: Float(size.height))
        let display = HistoryDisplay(window: window, pinned: 14, activity: PanelFixtures.historyActivity(window))
        for page in ["system", "processes", "agents", "memory", "settings"] {
            var state = SwiftalPanelState(data: PanelData(screen), size: size, history: display, language: language)
            switch page {
            case "processes": state.stratum = .processes
            case "agents": state.stratum = .agents
            case "settings": state.showSettingsSheet = true
            case "memory": state.memoryPanel = .details; state.history = nil
            default: break
            }
            let view = SwiftalMainPanelView(state: state, streams: streams)
            let scene = SwiftalEngine(root: view, viewport: viewport, scale: 2, clearColor: .clear).buildSceneSync()
            let nodes = scene.accessibilityNodes
            if page == "system" || page == "processes" || page == "agents" {
                #expect(scene.scrollOverflow == 0, "\(page)")
                #expect(nodes.filter { $0.identifier == "history.plot" && $0.role == .slider }.count == 1)
                #expect(nodes.contains { $0.identifier == "history.summary" })
            }
            for run in scene.textRuns {
                #expect(run.frame.x >= -0.5 && run.frame.maxX <= viewport.width + 0.5, "\(page) \(run.text)")
            }
            if let dir = ProcessInfo.processInfo.environment["CYDECK_HISTORY_SNAPSHOTS"] {
                let renderer = try MetalBackgroundRenderer()
                let image = try renderer.renderOffscreen(scene: scene, animationClock: 2)
                let bitmap = NSBitmapImageRep(cgImage: image)
                #expect(bitmap.colorAt(x: 2, y: 2)?.alphaComponent == 0)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                let name = "compact-\(language.rawValue)-\(Int(width))-\(page).png"
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
        }
    }
}

extension HistoryEngravingTests {
    @Test func hingeDoesNotEraseMiddleBars() {
        for upper in [true, false] {
            for digit in [0, 6, 8, 9] {
                let face = HistoryCounter.buildHalfPlate(digit: digit, upper: upper, center: .zero,
                                                         width: 20, height: 30, contrast: false)
                let ink = face.vertices.filter { $0.isUnlit && $0.color == HistoryChassis.shadow.simd }
                #expect(!ink.isEmpty)
                #expect(ink.allSatisfy { upper ? $0.position.y < 0 : $0.position.y > 0 })
                // A middle bar spans the centre, unlike the side strokes of a zero.
                let bar = stride(from: 0, to: ink.count, by: 4).contains { i in
                    let quad = ink[i..<(i + 4)]
                    return quad.allSatisfy { abs($0.position.y) < 2.2 }
                        && quad.contains { $0.position.x < 0 } && quad.contains { $0.position.x > 0 }
                }
                #expect(bar == (digit != 0))
            }
        }
    }

    @Test func decimalWheelsFollowValueAndLiteralsRemainIntact() throws {
        func sample(_ text: String, width: Float = 154) -> HistoryCounter {
            let size = Size2D(width: width, height: 19)
            return HistoryCounter(id: "bench", size: size) { ink in
                ink.sheetText(text, .init(width: width, height: size.height),
                              FontSpec(size: 15, weight: .bold), HistorySheet.ink, alignment: .trailing)
            }
        }
        #expect(sample("9 B").wheels.map(\.place) == [3])
        #expect(sample("10 MB/s").wheels.map(\.place) == [4, 3])
        #expect(sample("99.9°C").wheels.map(\.place) == [4, 3, 2])
        #expect(sample("100.00%").wheels.map(\.place) == [5, 4, 3, 2, 1])
        #expect(sample("1,234.5 RPM").wheels.map(\.place) == [6, 5, 4, 3, 2])
        #expect(sample("09:07:30").wheels.map(\.place) == [4, 3, -996, -997, -1996, -1997])
        for text in ["−0.01 KiB/s", "↑129.2 MB/s", "↓11.5 kB/s", "99.9%", "101°C", "10001 RPM", "123.4 W",
                     "50.0 GHz", "6.4 µs", "−12.23 mV", "0.1 kg·m/s²", "+9.7 °F", "34개 · 89회", "0.1–9.8초", "—",
                     "0123456789", "١٢٣ 누적"] {
            let counter = sample(text, width: 90)
            let legends = counter.plate.textRuns
            let fixed = text.filter { !($0.isASCII && $0.isNumber) }
            #expect(legends.map(\.text).joined() == fixed)
            #expect(counter.wheels.map(\.number) == text.filter(\.isASCII).compactMap(\.wholeNumberValue))
            #expect(Set(counter.wheels.map(\.id)).count == counter.wheels.count)
            for w in counter.wheels {
                #expect(w.center.x >= w.width / 2 - 0.01 && w.center.x + w.width / 2 <= 90.01)
            }
            for label in legends {
                #expect(label.frame.maxX <= 90.01 && label.frame.x >= -0.01)
                #expect(CoreTextMeasurer.shared.measure(label.text, font: label.font).width <= label.frame.width + 0.01)
            }
        }
    }

    @Test func byteRegisterSupportsTheFullSignedStorageRange() throws {
        for total: Int64 in [1, 999_999_999, 1_000_000_000, .max] {
            let received = total - 1
            let ledger = HistoryRegister(total: total, received: received)
            #expect(ledger.columns.count == max(9, String(total).count))
            #expect(ledger.columns.reduce(Int64(0)) { 10 * $0 + Int64($1.received ?? -1) } == received)
            #expect(ledger.columns.reduce(Int64(0)) { 10 * $0 + Int64($1.left ?? -1) } == 1)
            #expect(ledger.columns.reduce(Int64(0)) { 10 * $0 + Int64($1.total ?? -1) } == total)
            let release = UpdateRelease(version: "1.2.3", bytes: total, digest: "")
            var notice = UpdateNotice(phase: .downloading(99), release: release)
            notice.receivedBytes = received
            let size = Size2D(width: 320, height: 690)
            let bank = HistoryFigureBank(notice: notice, size: size, language: .ko)
            let scene = SwiftalEngine(root: bank, viewport: size).buildSceneSync()
            let label = try #require(scene.accessibilityNodes.first { $0.identifier == "update.bytes" }?.label)
            #expect(label.contains("\(total) B") && label.contains("\(received) B"))
            #expect(scene.textRuns.filter { $0.text.trimmingCharacters(in: .whitespaces) == "B" }.count == 3)
            #expect(scene.meshes3D.count { $0.id.hasPrefix("his.figure.") } == ledger.columns.count * 3)
            #expect(!scene.meshes3D.contains { $0.id.hasPrefix("his.flap.update.bytes.") })
        }
    }
}
