import Darwin
import Foundation
@testable import CydeckCore

/// Where this test process keeps its temporary folders: `$TMPDIR` when it is on an external volume,
/// else /Volumes/InternalFast/tmp when that exists (test files stay off the small internal disk), else the
/// system temporary directory. The whole folder is removed when the test process exits.
enum TestTemp {
    nonisolated(unsafe) private static var rootPath: UnsafeMutablePointer<CChar>?

    static let root: URL = {
        let fm = FileManager.default
        var base = fm.temporaryDirectory
        if let t = ProcessInfo.processInfo.environment["TMPDIR"], t.hasPrefix("/Volumes/") {
            base = URL(fileURLWithPath: t, isDirectory: true)
        } else if fm.fileExists(atPath: "/Volumes/InternalFast/tmp") {
            base = URL(fileURLWithPath: "/Volumes/InternalFast/tmp", isDirectory: true)
        }
        let url = base.appendingPathComponent("cydeck-tests-\(getpid())", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        rootPath = strdup(url.path)
        atexit {
            guard let p = TestTemp.rootPath else { return }
            try? FileManager.default.removeItem(atPath: String(cString: p))
        }
        return url
    }()

    /// A new folder (created unless `create` is false) under `root`.
    static func dir(create: Bool = true) -> URL {
        let url = root.appendingPathComponent("t-\(UUID().uuidString.prefix(12))", isDirectory: true)
        if create { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        return url
    }
}

extension Actor {
    /// Reads or changes this actor's state from a test.
    func with<T>(_ body: (isolated Self) throws -> T) rethrows -> T { try body(self) }
}

/// Values that a callback reports from any task. Read an inbox once, with `first(within:)` or `all()`.
final class Inbox<Value: Sendable>: Sendable {
    private let values: AsyncStream<Value>
    private let input: AsyncStream<Value>.Continuation

    init() { (values, input) = AsyncStream<Value>.makeStream() }

    func add(_ value: Value) { input.yield(value) }

    /// The first value, or nil when none arrives within `seconds`.
    func first(within seconds: TimeInterval) async -> Value? {
        let reader = Task { () -> Value? in
            for await value in values { return value }
            return nil
        }
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            reader.cancel()
        }
        defer { limit.cancel() }
        return await reader.value
    }

    /// Every value added before this call, in order. Later values are dropped.
    func all() async -> [Value] {
        input.finish()
        var all: [Value] = []
        for await value in values { all.append(value) }
        return all
    }
}

/// One value that several tasks share.
actor Box<Value: Sendable> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// A read that blocks its thread in the kernel until the test opens the gate, as a read of a dead mount does.
final class Gate: Sendable {
    private let bell = Pipe(), door = Pipe()

    /// Reports the arrival, then blocks until one more `open()`.
    func pass() {
        bell.fileHandleForWriting.write(Data([1]))
        _ = try? door.fileHandleForReading.read(upToCount: 1)
    }

    /// Lets one blocked or later `pass()` return.
    func open() { door.fileHandleForWriting.write(Data([1])) }

    /// How often `pass()` was called.
    var arrivals: Int {
        var count: Int32 = 0
        return ioctl(bell.fileHandleForReading.fileDescriptor, FIONREAD_REQUEST, &count) == 0 ? Int(count) : -1
    }
}

/// `FIONREAD` is a C macro that Swift does not import: _IOR('f', 127, int).
private let FIONREAD_REQUEST: UInt = 0x4004_667F

extension Process {
    /// `waitUntilExit` can keep waiting for a process that has ended when it runs on another thread than the launch, as in
    /// an async test. `isRunning` is right in that case too.
    func waitForExit() { while isRunning { usleep(2_000) } }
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

/// Runs the built CLI to its end without holding a thread.
func runCydeck(_ arguments: [String], environment changes: [String: String], stdin: String = "") async throws -> (status: Int32, out: String, err: String) {
    let input = TestTemp.dir().appendingPathComponent("stdin")
    try Data(stdin.utf8).write(to: input)
    let environment = ProcessInfo.processInfo.environment.merging(changes) { $1 }.merging(["CYDECK_TEST_STDIN": input.path]) { $1 }
    let r = try await Subprocess.run("/bin/sh", ["-c", #"exec "$0" "$@" < "$CYDECK_TEST_STDIN""#, try locateCydeckBinary().path] + arguments,
                                     environment: environment, timeout: 60)
    return (r.status, r.stdout, r.stderr)
}
