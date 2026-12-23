import Foundation
import Testing

/// Swift Concurrency only: locks, Dispatch and hand-made threads are banned. Confine mutable state to an actor instead.
/// Runs with `CydeckCoreTests` and covers every Swift source in the repository.
struct LockLintTests {
    private static let banned = [
        #"\b(?:OSAllocatedUnfairLock|os_unfair_lock\w*|OSSpinLock\w*|NS(?:Recursive|Condition|Distributed)?Lock|NSCondition|objc_sync_enter)\b"#,
        #"\bpthread_(?:mutex|rwlock|cond|create)\w*|\bMutex\s*[<(]"#,
        #"\bDispatch(?:Queue|Semaphore|Group|Source\w*|Time|WallTime|WorkItem|QoS|IO|Data|Predicate)\b|\bdispatch(?:_\w+|Main|Precondition)\b|\bimport\s+Dispatch\b"#,
        #"\bThread\s*[({]|\bThread\.(?:sleep|detachNewThread\w*)\b|\b(?:Block)?Operation(?:Queue)?\s*\("#
    ].joined(separator: "|")

    private func lint(_ source: String) throws -> [Int] {
        // Drop comments but keep their line breaks, so the reported line stays correct.
        let comments = try NSRegularExpression(pattern: #"//[^\n]*|(?s:/\*.*?\*/)"#)
        var code = source as NSString
        for match in comments.matches(in: source, range: NSRange(location: 0, length: code.length)).reversed() {
            let lines = code.substring(with: match.range).filter { $0 == "\n" }
            code = code.replacingCharacters(in: match.range, with: " " + lines) as NSString
        }
        let banned = try NSRegularExpression(pattern: Self.banned)
        return banned.matches(in: code as String, range: NSRange(location: 0, length: code.length)).map { match in
            code.substring(to: match.range.location).filter { $0 == "\n" }.count + 1
        }
    }

    @Test func sourcesUseSwiftConcurrencyOnly() throws {
        let this = URL(fileURLWithPath: #filePath)
        let root = this.deletingLastPathComponent().deletingLastPathComponent()
        let skipped: Set = ["Packages", "DerivedData", "Build", "dist", "docs", "_context"]
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                                options: .skipsHiddenFiles))
        var checked = 0
        for case let file as URL in files {
            let relative = String(file.path.dropFirst(root.path.count + 1))
            if skipped.contains(relative) { files.skipDescendants() }
            guard file.pathExtension == "swift", file.lastPathComponent != this.lastPathComponent else { continue }
            let lines = try lint(String(contentsOf: file, encoding: .utf8))
            checked += 1
            #expect(lines.isEmpty, "\(relative): lock, Dispatch or thread on lines \(lines). Use an actor or a Task")
        }
        #expect(checked > 100, "the walk reached the sources")
    }

    @Test(arguments: ["let a = NSLock()", "let a = OSAllocatedUnfairLock(initialState: 0)", "let a = Mutex(0)",
                      "let a: Mutex<Int>", "var a = os_unfair_lock_s()", "let a = NSRecursiveLock()",
                      "let a = NSCondition()", "pthread_mutex_lock(&a)", "objc_sync_enter(a)",
                      "DispatchQueue.main.async {}", "let a = DispatchSemaphore(value: 0)", "let a: DispatchTime",
                      "let a = DispatchSource.makeSignalSource(signal: 2)", "dispatchMain()", "import Dispatch",
                      "Thread.detachNewThread {}", "Thread { a() }.start()", "Thread.sleep(forTimeInterval: 1)",
                      "let a = OperationQueue()"])
    func rejectsLocksDispatchAndThreads(_ source: String) throws {
        #expect(try lint("import os\n" + source) == [2])
    }

    @Test func acceptsOtherCode() throws {
        #expect(try lint("// NSLock\n/* Mutex(0)\n*/ let clock = Clock(), block = unlocked(clock)").isEmpty)
        #expect(try lint("let a = \"DispatchQueue_1: main-thread\"; dispatch(Thread.isMainThread)").isEmpty)
    }
}
