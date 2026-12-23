import CydeckCore
import Foundation
import Testing
@testable import CydeckMenu
@testable import CydeckPreview

@MainActor @Suite(.serialized) struct StudioSamplesTests {
    @Test(arguments: [StudioSamples.Mode.recorded, .pressure])
    func selectableExamplesShareAClock(_ mode: StudioSamples.Mode) throws {
        let source = StudioSamples()
        var delivery: (ScreenSnapshot, [HistoryPoint])?
        source.start(mode) { delivery = ($0, $1) }
        let (screen, points) = try #require(delivery)
        let sample = try #require(screen.sample)
        #expect(screen.recordingError == nil)
        #expect(sample.memory.pressure == (mode == .pressure ? "critical" : "normal"))
        #expect(screen.agents.count == 2)
        #expect(screen.recentCalls.first?.date == sample.timestamp)
        #expect(points.last == HistoryPoint(snapshot: sample))
        #expect(points.contains { $0.memoryPressure == "critical" } == (mode == .pressure))
        source.start(mode) { _, again in #expect(again == points) }
        source.stop()
    }

    @Test func switchingToAnExampleCancelsPendingLiveDelivery() async throws {
        let source = StudioSamples()
        var deliveries: [StudioSamples.Mode] = []
        source.start(.live) { _, _ in deliveries.append(.live) }
        source.start(.pressure) { _, _ in deliveries.append(.pressure) }
        source.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(deliveries == [.pressure])
    }
}
