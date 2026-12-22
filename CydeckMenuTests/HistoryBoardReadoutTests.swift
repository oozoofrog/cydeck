import Foundation
import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized)
struct HistoryBoardReadoutTests {
    @Test(arguments: [CGFloat(320), 360, 380])
    func ratesAndUnitsFitTheSharedBoard(_ width: CGFloat) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        screen.sample?.network.receivedBytesPerSecond = 99.5 * 1_048_576
        screen.sample?.network.sentBytesPerSecond = 11.5 * 1024
        screen.sample?.disk?.availableBytes = 99 * 1_073_741_824
        screen.sample?.sensors?.cpuTempCelsius = 101
        screen.sample?.battery = nil
        screen.sample?.sensors?.systemWatts = 125
        for available in [true, false] {
            screen.sample?.unavailable = available ? [] : ["network"]
            let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false,
                                                   options: .init(), panelWidth: width)
            let layout = MacAnatomyLayout(presentation.formFactor, historyBoard: presentation.historyBoard)
            let view = SwiftalMacSchematic(layout: layout, readings: presentation.cutaway,
                                          selection: .cpu, options: .init(), phase: nil)
            let size = presentation.estimatedSize()
            let transform = layout.transform(in: size)
            for id in MetricID.allCases {
                let frame = try #require(layout.components[id]?.first).applying(transform)
                var out = PrimitiveEmitter(bounds: Rect2D(frame))
                view.packages(&out, transform: transform, miniature: false, scale: 1, only: id)
                let labels = out.textRuns.map(\.text)
                if id == .network {
                    let values = Array(labels.dropFirst())
                    #expect(values == (available ? ["↓99.5MB/s", "↑11.5KB/s"] : ["—"]))
                }
                if id == .disk { #expect(labels.contains("GB") && labels.contains("99.0")) }
                if id == .cpu { #expect(labels == ["CPU", "101°C", "23%"]) }
                if id == .battery { #expect(labels.contains("125W")) }
                for run in out.textRuns {
                    let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
                    #expect(measured <= run.frame.width + 0.1, "\(run.text) at \(width)")
                    #expect(run.frame.x >= Float(frame.minX) && run.frame.maxX <= Float(frame.maxX))
                    #expect(run.frame.y >= Float(frame.minY) && run.frame.maxY <= Float(frame.maxY))
                }
            }
        }
    }

    @Test(arguments: [1, 5, 10])
    func narrowBanksKeepEachFansOwnReading(_ count: Int) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        let fan = try #require(screen.sample?.sensors?.fans.first)
        screen.sample?.sensors?.fans = (0..<count).map { i in
            var entry = fan
            entry.rpm = i == 0 ? 0 : 10000 + Double(i)
            return entry
        }
        let presentation = OverlayPresentation(screen: screen, agentActiveRecently: false, options: .init(), panelWidth: 320)
        let layout = MacAnatomyLayout(presentation.formFactor, historyBoard: presentation.historyBoard)
        let view = SwiftalMacSchematic(layout: layout, readings: presentation.cutaway, selection: .cpu,
                                      options: .init(), phase: nil)
        let size = presentation.estimatedSize()
        let transform = layout.transform(in: size)
        var out = PrimitiveEmitter(bounds: Rect2D(CGRect(origin: .zero, size: size)))
        for (i, rotor) in layout.fans.enumerated() {
            let rect = rotor.applying(transform).insetBy(dx: 2, dy: 2)
            view.fanAssembly(&out, rect, index: i, scale: 1)
        }
        let expected = (0..<count).flatMap { i in [String(i == 0 ? 0 : 10000 + i), "RPM"] }
        #expect(out.textRuns.map(\.text) == expected)
        for (index, run) in out.textRuns.enumerated() {
            let measured = CoreTextMeasurer.shared.measure(run.text, font: run.font).width
            #expect(measured <= run.frame.width + 0.1)
            for other in out.textRuns.prefix(index) {
                let common = run.frame.intersected(with: other.frame)
                #expect(common.width <= 0.01 || common.height <= 0.01)
            }
        }
    }
}

extension HistoryBoardReadoutTests {
    @Test(arguments: [CGFloat(320), 360, 380])
    func updateHUDEveryReadoutClearsItsNeighbours(_ width: CGFloat) throws {
        var screen = try PanelFixtures.screen()
        screen.panelAppearance = .dem
        let fan = try #require(screen.sample?.sensors?.fans.first)
        for count in [0, 1, 2, 5, 10] {
            screen.sample?.sensors?.fans = Array(repeating: fan, count: count)
            for clusters in [true, false] {
                screen.sample?.cpu.pCorePercent = clusters ? 25 : nil
                screen.sample?.cpu.eCorePercent = clusters ? 14 : nil
                let hud = OverlayPresentation(screen: screen, agentActiveRecently: false, options: .init(), panelWidth: width)
                let board = try #require(hud.historyBoard)
                let area = hud.estimatedSize()
                let size = Size2D(width: Float(area.width), height: Float(area.height))
                let map = MacAnatomyLayout(hud.formFactor, historyBoard: board).transform(in: area)
                for percent in stride(from: 0, through: 100, by: 5) {
                    let notice = UpdateNotice(phase: .downloading(percent), release: nil)
                    let pose = HistoryPlacement(notice, compact: true, size: size, board: board)
                    var faces: [Rect2D] = []
                    func add(_ part: HistoryPart, _ box: CGRect) {
                        var f = Rect2D(box.applying(map))
                        let motion = pose.transform(part, f)
                        f.x += motion.translation.x
                        f.y += motion.translation.y + pose.boardCenter.y - size.height / 2
                        #expect(f.x >= 0 && f.y >= 0 && f.maxX <= size.width && f.maxY <= size.height - 28)
                        for prior in faces {
                            let overlap = f.intersected(with: prior)
                            #expect(overlap.width <= 0.01 || overlap.height <= 0.01)
                        }
                        faces.append(f)
                        if percent >= 50 {
                            let dx = max(f.x - pose.center.x, 0, pose.center.x - f.maxX)
                            let dy = max(f.y - pose.center.y, 0, pose.center.y - f.maxY)
                            #expect(hypot(dx, dy) >= pose.radius)
                        }
                    }
                    for (metric, slots) in board.packages {
                        for slot in slots { add(.chip(metric), slot) }
                    }
                    for (i, f) in board.rotors.enumerated() { add(.fan(i), f) }
                    for (i, f) in board.clusters.enumerated() { add(.cluster(i), f) }
                }
            }
        }
    }
}
