import Darwin
import Foundation
import Swiftal
import Testing

/// Checks `condition` until it holds, for at least `seconds` and ten times: other suites can hold the main actor for
/// longer than the time limit, and the result that the test waits for needs a turn there too.
@MainActor
func waitUntil(seconds: Double = 3, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    var checks = 0
    while await !condition(), checks < 10 || ContinuousClock.now < deadline {
        checks += 1
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(await condition(), sourceLocation: sourceLocation)
}

/// Synchronous tests occupy every Swift Concurrency thread when a run starts. Call this before a time measurement: it
/// returns when a sleeping task woke on time ten times in a row.
func waitForFreeThreads() async throws {
    var onTime = 0
    while onTime < 10 {
        let start = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(10), tolerance: .zero)
        onTime = ContinuousClock.now - start < .milliseconds(30) ? onTime + 1 : 0
    }
}

/// One value that several tasks share.
actor Box<Value: Sendable> {
    private(set) var value: Value
    init(_ value: Value) { self.value = value }

    func set(_ value: Value) { self.value = value }
    func change(_ body: (inout Value) -> Void) { body(&value) }
}

/// Values that a synchronous callback reports from any task.
final class Inbox<Value: Sendable>: Sendable {
    private let values: AsyncStream<Value>
    private let input: AsyncStream<Value>.Continuation

    init() { (values, input) = AsyncStream<Value>.makeStream() }

    func add(_ value: Value) { input.yield(value) }

    /// Every value added before this call, in order. Call it once.
    func all() async -> [Value] {
        input.finish()
        var all: [Value] = []
        for await value in values { all.append(value) }
        return all
    }
}

/// Work passes one by one, once for each `admit()`.
actor Turnstile {
    private var free = 0

    func admit(_ count: Int = 1) { free += count }

    /// False when nothing was admitted within `seconds`.
    @discardableResult
    func pass(within seconds: Double = 3) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while free == 0 {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        free -= 1
        return true
    }
}

/// A read that blocks its thread in the kernel until the test opens the gate, as a read of a dead mount does.
final class Gate: Sendable {
    private let door = Pipe()

    func pass() { _ = try? door.fileHandleForReading.read(upToCount: 1) }
    func open() { try? door.fileHandleForWriting.write(contentsOf: Data([1])) }
}

extension TextRun {
    /// Nothing of the text is cut, and its lines have room in the frame.
    var isWhole: Bool {
        // No line break helps a character that is wider than the frame.
        if frame.width < 2 * font.size, text.contains(where: { font.width(of: String($0)) > frame.width + 0.8 }) { return false }
        // A line has air above and below its characters.
        if lineLimit == 1 { return font.width(of: text) <= frame.width + 0.8 && font.size <= frame.height + 0.8 }
        let whole = CoreTextMeasurer.shared.measure(text, font: font, maxWidth: frame.width)
        let shown = CoreTextMeasurer.shared.measure(text, font: font, maxWidth: frame.width, lineLimit: lineLimit)
        return whole.height <= shown.height && whole.height <= frame.height + 0.8
    }
}
