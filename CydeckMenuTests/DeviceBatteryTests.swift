import CoreGraphics
import CydeckCore
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor
@Suite struct DeviceBatteryTests {
    private func state(_ battery: DeviceBattery?, width: CGFloat = S.panelWidth) throws -> SwiftalPanelState {
        var screen = try PanelFixtures.screen()
        screen.externalDevices = ExternalDeviceProbe.assemble(.init(
            usb: [.init(name: "iPad", vendor: "Apple Inc.", speedCode: 2, battery: battery), .init(name: "AX88179A", vendor: "ASIX", speedCode: 3)],
            volumes: [.init(name: "medias", path: "/Volumes/medias", totalBytes: 1000, availableBytes: 750)]))
        return SwiftalPanelState(data: PanelData(screen), size: CGSize(width: width, height: S.panelHeight),
                                 anatomyMode: .implants, selectedImplant: .link, implantBlend: 1, pinnedPhase: 0)
    }

    private func scene(_ state: SwiftalPanelState) async -> RenderScene {
        await SwiftalEngine(root: SwiftalMainPanelView(state: state, streams: .init(state.data.screen)),
                            viewport: .init(width: Float(state.size.width), height: Float(state.size.height))).buildScene()
    }

    /// Widths of the filled bars in the cards, from the narrowest.
    private func bars(_ battery: DeviceBattery?) -> [Float] {
        var out = PrimitiveEmitter(bounds: Rect2D(x: 0, y: 0, width: 114, height: 60))
        let summary = ExternalDeviceProbe.assemble(.init(usb: [.init(name: "iPad", speedCode: 2, battery: battery)])).slot(.link)
        SwiftalImplantCell.drawExpanded(&out, frame: Rect2D(x: 0, y: 0, width: 114, height: 60), summary: summary, active: false, focused: false,
                                        theme: Theme(options: .init()), options: .init(), detail: Ink.muted.rgba)
        return out.primitives.filter { $0.frame.height == 3 }.map(\.frame.width).sorted()
    }

    @Test func aCardHasABarOnlyForAMeasuredBattery() {
        #expect(bars(.init(percent: 25, state: .charging)) == [25, 100])
        #expect(bars(.init(percent: 0, state: .notCharging)) == [100])
        #expect(bars(.unknown).isEmpty && bars(nil).isEmpty)
    }

    @Test(arguments: [("en", ["Battery 88% · Charging", "Battery 100% · Full", "Battery 45% · Not charging", "Battery 88%"]),
                      ("ko", ["배터리 88% · 충전 중", "배터리 100% · 완전히 충전됨", "배터리 45% · 충전 중이 아님", "배터리 88%"])])
    func thePanelSaysTheLevelAndTheState(_ language: String, lines: [String]) async throws {
        try await L10n.withLocale(language) {
            let cases: [(DeviceBattery, badge: String, line: String)] = [
                (.init(percent: 88, state: .charging), "88%", lines[0]), (.init(percent: 100, state: .full), "100%", lines[1]),
                (.init(percent: 45, state: .notCharging), "45%", lines[2]), (.init(percent: 88, state: .unknown), "88%", lines[3]),
                (.unknown, "--%", L10n.text("implant.batteryUnknown")),
            ]
            for (battery, badge, line) in cases {
                let scene = await scene(try state(battery)), text = scene.textRuns.map(\.text)
                #expect(text.contains(badge) && text.contains(line), "\(battery)")
                let labels = scene.accessibilityNodes.compactMap(\.label).filter { $0.contains("iPad") }
                #expect(labels.count == 2 && labels.allSatisfy { $0.contains(line) }, "\(labels)")
            }
        }
    }

    @Test(arguments: ["en", "ko", "ja", "de", "fr", "es", "it", "pl", "pt-BR", "zh-Hans", "zh-Hant"])
    func everyLineFits(_ language: String) async throws {
        try await L10n.withLocale(language) {
            for width in [320, 380] as [CGFloat] {
                for battery in [.unknown] + [.charging, .full, .notCharging].map({ DeviceBattery(percent: 100, state: $0) }) {
                    let run = try #require(await scene(try state(battery, width: width)).textRuns.first { $0.text == battery.line })
                    #expect(run.font.width(of: run.text) <= run.frame.width, "\(run.text) \(width): \(run.font.width(of: run.text)) > \(run.frame.width)")
                }
            }
        }
    }
}
