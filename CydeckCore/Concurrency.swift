import Darwin
import Foundation

/// Suspends until `Proc.nowNs()` reaches `deadline`. Like `nowNs()`, the clock stops while the Mac sleeps.
public func sleep(untilNs deadline: UInt64, tolerance: Duration = .milliseconds(10)) async throws {
    while true {
        let now = Proc.nowNs()
        guard now < deadline else { return try Task.checkCancellation() }
        try await Task.sleep(for: .nanoseconds(Int64(clamping: deadline - now)), tolerance: tolerance, clock: .suspending)
    }
}

/// Waits for `tasks`, but not longer than `limit`. A task that is still running then keeps running.
func wait(for tasks: [Task<Void, Never>], atMost limit: TimeInterval) async {
    guard !tasks.isEmpty else { return }
    let (ended, end) = AsyncStream<Void>.makeStream()
    Task {
        for task in tasks { await task.value }
        end.finish()
    }
    let timer = Task {
        try? await Task.sleep(for: .seconds(limit))
        end.finish()
    }
    for await _ in ended {}
    timer.cancel()
}

/// Runs jobs one at a time in the order they were added, also when a job suspends. An actor alone does not do that:
/// while one call is suspended, the next one starts. Jobs added before the last reference goes away still run.
public final class TaskLane: Sendable {
    public typealias Job = @Sendable () async -> Void
    private let jobs: AsyncStream<Job>.Continuation
    private let loop: Task<Void, Never>

    public init(priority: TaskPriority? = nil) {
        let (stream, jobs) = AsyncStream<Job>.makeStream()
        self.jobs = jobs
        loop = Task.detached(priority: priority) { for await job in stream { await job() } }
    }

    deinit { jobs.finish() }

    public func add(_ job: @escaping Job) { jobs.yield(job) }

    /// Runs `body` after every job added before it and returns its value.
    public func run<T: Sendable>(_ body: @escaping @Sendable () async -> T) async -> T {
        await withCheckedContinuation { done in
            if case .terminated = jobs.yield({ done.resume(returning: await body()) }) {
                // The closed stream did not take this job. Drain accepted work first.
                Task {
                    await loop.value
                    done.resume(returning: await body())
                }
            }
        }
    }

    /// Stops accepting jobs and drains the lane. Later `add` calls are ignored. A later
    /// `run` still gets an answer, outside the closed lane and after the drain.
    public func finish() async {
        jobs.finish()
        await loop.value
    }
}

/// Kernel events (kqueue) without a thread that waits for them: `FileHandle` reports when the queue has events.
/// `receive` gets each batch in order, one call at a time. The kqueue closes with the last reference.
public final class KernelEvents: @unchecked Sendable {
    private let handle: FileHandle

    public init?(_ receive: @escaping @Sendable ([Darwin.kevent]) -> Void) {
        let queue = kqueue()
        guard queue >= 0 else { return nil }
        handle = FileHandle(fileDescriptor: queue, closeOnDealloc: true)
        handle.readabilityHandler = { handle in
            var events = [Darwin.kevent](repeating: Darwin.kevent(), count: 128)
            var none = timespec()
            let count = kevent(handle.fileDescriptor, nil, 0, &events, Int32(events.count), &none)
            if count > 0 { receive(Array(events.prefix(Int(count)))) }
        }
    }

    deinit { handle.readabilityHandler = nil }

    /// False when the kernel refuses the registration (for example, the process is gone).
    @discardableResult
    public func add(_ filter: Int32, _ ident: UInt, flags: UInt32 = 0, tag: UInt = 0) -> Bool {
        change(filter, ident, UInt16(EV_ADD | EV_CLEAR), flags, tag)
    }

    @discardableResult
    func remove(_ filter: Int32, _ ident: UInt) -> Bool { change(filter, ident, UInt16(EV_DELETE), 0, 0) }

    private func change(_ filter: Int32, _ ident: UInt, _ action: UInt16, _ flags: UInt32, _ tag: UInt) -> Bool {
        var event = Darwin.kevent(ident: ident, filter: Int16(filter), flags: action, fflags: flags, data: 0,
                                  udata: UnsafeMutableRawPointer(bitPattern: tag))
        return kevent(handle.fileDescriptor, &event, 1, nil, 0, nil) == 0
    }

    /// The object that waits for the kernel; it goes away with the watch (tests).
    var source: AnyObject { handle }

    /// Calls `receive` for each of `signals` instead of their default action. A signal that the kernel refuses to report
    /// keeps its default action, so the process can still be ended.
    public static func signals(_ signals: [Int32], _ receive: @escaping @Sendable (Int32) -> Void) -> KernelEvents? {
        let events = KernelEvents { batch in batch.forEach { receive(Int32($0.ident)) } }
        for number in signals where events?.add(EVFILT_SIGNAL, UInt(number)) == true { signal(number, SIG_IGN) }
        return events
    }
}

/// Descriptor reads and writes that suspend instead of blocking a thread.
public enum Descriptor {
    /// Suspends until a read of `fd` returns at once (data, end of file or an error). False when the task is cancelled.
    public static func readable(_ fd: Int32) async -> Bool { await ready(fd, POLLIN) }

    /// Writes all of `data` in pieces that a writable pipe always takes. False when the other end is gone.
    @discardableResult
    public static func write(_ data: Data, to fd: Int32) async -> Bool {
        var rest = data[...]
        while !rest.isEmpty {
            guard await ready(fd, POLLOUT) else { return false }
            let count = rest.prefix(Int(PIPE_BUF)).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count > 0 { rest = rest.dropFirst(count) }
            else if errno != EINTR && errno != EAGAIN { return false }
        }
        return true
    }

    private static func ready(_ fd: Int32, _ event: Int32) async -> Bool {
        var state = pollfd(fd: fd, events: Int16(event), revents: 0)
        guard poll(&state, 1, 0) == 0 else { return true }
        let (ready, report) = AsyncStream<Void>.makeStream()
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let handler: @Sendable (FileHandle) -> Void = { _ in report.finish() }
        if event == POLLIN { handle.readabilityHandler = handler } else { handle.writeabilityHandler = handler }
        for await _ in ready {}
        handle.readabilityHandler = nil
        handle.writeabilityHandler = nil
        return !Task.isCancelled
    }
}
