import Foundation
import Testing

/// Locks are banned. Confine mutable state to one actor or one serial queue instead.
/// Runs with `CydeckCoreTests` and covers every Swift source in the repository.
struct LockLintTests {
    /// Locks from before the ban. Lower a count when you remove one. Never raise a count or add a file.
    private static let existing: [String: Int] = [
        "CydeckCore/AgentRegistration.swift": 2,
        "CydeckCore/DeveloperStorage.swift": 2,
        "CydeckCore/Diagnosis.swift": 1,
        "CydeckCore/DurationStore.swift": 3,
        "CydeckCore/MCPServer.swift": 3,
        "CydeckCore/ProcessTracker.swift": 1,
        "CydeckCore/RegistrationFiles.swift": 1,
        "CydeckCore/Subprocess.swift": 1,
        "CydeckCoreTests/DeveloperStorageTests.swift": 1,
        "CydeckCoreTests/DurationBaselineTests.swift": 2,
        "CydeckCoreTests/LineageTests.swift": 1,
        "CydeckCoreTests/MCPAndRegistrationTests.swift": 1,
        "CydeckCoreTests/ReReviewRegressionTests.swift": 2,
        "CydeckCoreTests/SimulatorUsageTests.swift": 1,
        "CydeckMenu/AppModel.swift": 1,
        "CydeckMenu/MotionContinuity.swift": 1,
        "CydeckMenu/PanelMotion.swift": 1,
        "CydeckMenu/PanelSpatial.swift": 1,
        "CydeckMenu/PanelTrace.swift": 1,
        "CydeckMenu/StoragePass.swift": 1,
        "CydeckMenuTests/CyberSoundTests.swift": 1,
        "CydeckMenuTests/HighLoadResponsivenessTests.swift": 5,
        "CydeckMenuTests/LaunchAtLoginTests.swift": 5,
        "CydeckMenuTests/LowLoadVisualLanguageTests.swift": 1,
        "CydeckMenuTests/OrphanPanelTests.swift": 1,
        "CydeckMenuTests/OverlayHUDTests.swift": 1,
        "CydeckMenuTests/PanelLifecycleTests.swift": 2,
        "CydeckMenuTests/PanelTransitionTests.swift": 1,
        "CydeckMenuTests/ThemeConsistencyTests.swift": 1,
        "CydeckPreview/SwiftalPreviewPublisher.swift": 1
    ]

    private func lint(_ source: String) throws -> [Int] {
        // Drop comments but keep their line breaks, so the reported line stays correct.
        let comments = try NSRegularExpression(pattern: #"//[^\n]*|(?s:/\*.*?\*/)"#)
        var code = source as NSString
        for match in comments.matches(in: source, range: NSRange(location: 0, length: code.length)).reversed() {
            let lines = code.substring(with: match.range).filter { $0 == "\n" }
            code = code.replacingCharacters(in: match.range, with: " " + lines) as NSString
        }
        let locks = try NSRegularExpression(pattern: #"\b(?:OSAllocatedUnfairLock|os_unfair_lock\w*|OSSpinLock\w*|NS(?:Recursive|Condition|Distributed)?Lock|NSCondition|pthread_(?:mutex|rwlock|cond)\w*|objc_sync_enter)\b|\bMutex\s*[<(]"#)
        return locks.matches(in: code as String, range: NSRange(location: 0, length: code.length)).map { match in
            code.substring(to: match.range.location).filter { $0 == "\n" }.count + 1
        }
    }

    @Test func sourcesAddNoLock() throws {
        let this = URL(fileURLWithPath: #filePath)
        let root = this.deletingLastPathComponent().deletingLastPathComponent()
        let skipped: Set = ["Packages", "DerivedData", "Build", "dist", "docs", "_context"]
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                                options: .skipsHiddenFiles))
        var remaining = Self.existing
        for case let file as URL in files {
            let relative = String(file.path.dropFirst(root.path.count + 1))
            if skipped.contains(relative) { files.skipDescendants() }
            guard file.pathExtension == "swift", file.lastPathComponent != this.lastPathComponent else { continue }
            let lines = try lint(String(contentsOf: file, encoding: .utf8))
            let allowed = remaining.removeValue(forKey: relative) ?? 0
            if lines.count > allowed {
                Issue.record("\(relative): \(lines.count) locks, \(allowed) allowed, on lines \(lines). Use an actor or a serial queue")
            } else if lines.count < allowed {
                Issue.record("\(relative): lower the existing count from \(allowed) to \(lines.count)")
            }
        }
        #expect(remaining.isEmpty, "Remove these files from the existing counts: \(remaining.keys.sorted())")
    }

    @Test(arguments: ["let a = NSLock()", "let a = OSAllocatedUnfairLock(initialState: 0)", "let a = Mutex(0)",
                      "let a: Mutex<Int>", "var a = os_unfair_lock_s()", "let a = NSRecursiveLock()",
                      "let a = NSCondition()", "pthread_mutex_lock(&a)", "objc_sync_enter(a)"])
    func rejectsLocks(_ source: String) throws {
        #expect(try lint("import os\n" + source) == [2])
    }

    @Test func acceptsOtherCode() throws {
        #expect(try lint("// NSLock\n/* Mutex(0)\n*/ let clock = Clock(), block = unlocked(clock)").isEmpty)
    }
}
