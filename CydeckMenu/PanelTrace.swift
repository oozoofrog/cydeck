import Foundation
import os
import CydeckCore

enum PanelTrace {
    static var now: Double { Double(Proc.nowNs()) / 1e9 }
    private static let signposter = OSSignposter(logHandle: OSLog(subsystem: CydeckPaths.appBundleIdentifier, category: .pointsOfInterest))
    private static let writesMarkers = ProcessInfo.processInfo.environment["CYDECK_CPU_MARKERS"] == "1"
    private static let tracesPanel = ProcessInfo.processInfo.environment["CYDECK_PANEL_TRACE"] == "1"

    static var isEnabled: Bool { tracesPanel && signposter.isEnabled }

    static func event(_ name: StaticString, _ host: String = "", _ effect: String = "") {
        if isEnabled {
            signposter.emitEvent(name, "\(host, privacy: .public) \(effect, privacy: .public)")
        }
    }

    static func marker(_ name: String, host: String = "") {
        guard writesMarkers else { return }
        let line = "\(Proc.nowNs()) \(ProcessInfo.processInfo.processIdentifier) \(name) \(host)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

/// The last Host to close invalidates both queued reads and results already in flight.
@MainActor
final class ProcessGeneration {
    enum Change: Equatable { case first, last, unchanged }

    private var exposed: Set<String> = []
    private var generation: UInt64 = 0

    nonisolated init() {}

    func setExposed(_ id: String, _ visible: Bool) -> Change {
        let wasEmpty = exposed.isEmpty
        if visible { exposed.insert(id) } else { exposed.remove(id) }
        if !wasEmpty && exposed.isEmpty {
            generation += 1
            return .last
        }
        return wasEmpty && !exposed.isEmpty ? .first : .unchanged
    }

    func ticket() -> UInt64? { exposed.isEmpty ? nil : generation }

    func allows(_ ticket: UInt64?) -> Bool { !exposed.isEmpty && ticket == generation }

    /// Check exposure on main, but keep the synchronous sysctl and table conversion off it.
    @concurrent func enumerate<T: Sendable>(_ ticket: UInt64?, _ read: @Sendable () -> T) async -> T? {
        guard await allows(ticket) else { return nil }
        let result = read()
        return await allows(ticket) ? result : nil
    }
}
