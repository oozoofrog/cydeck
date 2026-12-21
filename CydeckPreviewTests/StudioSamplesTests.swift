import CydeckCore
import Foundation
import Testing
@testable import CydeckMenu
@testable import CydeckPreview

@MainActor @Suite(.serialized) struct StudioSamplesTests {
    @Test(arguments: [StudioSamples.Mode.recorded, .pressure])
    func selectableExamplesShareAClockAndCoverBothSpans(_ mode: StudioSamples.Mode) throws {
        let source = StudioSamples()
        var delivery: (ScreenSnapshot, [HistoryPoint], [HistoryScan], [ActivityStore.Call])?
        source.start(mode) { delivery = ($0, $1, $2, $3) }
        let (screen, points, scans, calls) = try #require(delivery)
        let sample = try #require(screen.sample)
        #expect(screen.recordingError == nil)
        #expect(screen.liveMemoryPressure == (mode == .pressure ? .critical : .normal))
        #expect(screen.canRequestMemoryReliefNotification == (mode == .pressure))
        #expect(screen.memoryLeaders.count == 3)
        #expect(screen.agents.count == 2)
        #expect(screen.recentCalls.first == calls.last)
        #expect(points.last == HistoryPoint(snapshot: sample))
        #expect(scans.last?.at == sample.timestamp)
        #expect(scans.last?.rows.compactMap(\.agent) == ["claude", "codex"])
        for span in HistoryWindow.Span.allCases {
            let window = HistoryWindow(points: points, span: span, through: sample.timestamp)
            let activity = HistoryActivity(window: window, scans: scans, calls: calls)
            #expect(window.bins.allSatisfy { $0.count > 0 })
            #expect(activity.bins.allSatisfy { !$0.scans.isEmpty && !$0.calls.isEmpty })
            #expect(window.bins.contains { $0.critical > 0 } == (mode == .pressure))
            #expect(activity.bins.last?.calls.count ?? 0 > HistoryDisplay.callsPerPage)
        }
        source.start(mode) { _, again, rows, events in
            #expect(again == points)
            #expect(rows == scans)
            #expect(events == calls)
        }
        source.stop()
    }

    @Test func switchingToAnExampleCancelsPendingLiveDelivery() async throws {
        let source = StudioSamples()
        var deliveries: [StudioSamples.Mode] = []
        source.start(.live) { _, _, _, _ in deliveries.append(.live) }
        source.start(.pressure) { _, _, _, _ in deliveries.append(.pressure) }
        source.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(deliveries == [.pressure])
    }
}
