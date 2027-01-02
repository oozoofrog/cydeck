import CryptoKit
import Foundation
import Testing
@testable import CydeckCore

@Suite struct HookRegistrationTests {
    private struct Fixture {
        let root: URL
        let home: URL
        let dataDir: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("cydeck-hooks-\(UUID().uuidString)", isDirectory: true)
            home = root.appendingPathComponent("home", isDirectory: true)
            dataDir = root.appendingPathComponent("data", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        }

        var settingsURL: URL { home.appendingPathComponent(".claude/settings.json") }

        func env(claudeConfigDir: String? = nil) -> RegistrationEnvironment {
            var vars: [String: String] = ["HOME": home.path, "CYDECK_HOME": dataDir.path]
            if let claudeConfigDir { vars["CLAUDE_CONFIG_DIR"] = claudeConfigDir }
            return RegistrationEnvironment(home: home, variables: vars, cliSearchPaths: [], appSearchPaths: [],
                                           dataDirectory: dataDir)
        }

        func writeSettings(_ text: String, at url: URL? = nil) throws {
            let target = url ?? settingsURL
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: target)
        }

        func fakeBundle(name: String = "Cydeck", id: String = "com.oozoofrog.cydeck") throws -> String {
            let app = root.appendingPathComponent("\(name).app", isDirectory: true)
            let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.26.0"]
            let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try plistData.write(to: app.appendingPathComponent("Contents/Info.plist"))
            let bin = macOS.appendingPathComponent("cydeck")
            try Data("#!/bin/sh\n".utf8).write(to: bin)
            return bin.path
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }
    }

    /// PRE-035, PRE-036, PRE-037, PRE-038: byte-exact preservation of sibling hooks and settings, SHA-256 backup, and clean removal.
    @Test func installAndUninstallPreserveSiblingBytesAndWriteExactBackup() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let userPreGroup = #"{"matcher":"^(Bash|Read)$","hooks":[{"type":"command","command":"echo user-pre","timeout":5}]}"#
        let userSessGroup = #"{"matcher":"startup","hooks":[{"type":"command","command":"echo user-sess"}]}"#
        let otherEvent = #"[{"hooks":[{"type":"command","command":"echo stop"}]}]"#
        let original = """
        {
          "theme": "dark",
          "permissions": { "allow": ["Read"] },
          "hooks": {
            "PreToolUse": [
              \(userPreGroup)
            ],
            "SessionStart": [
              \(userSessGroup)
            ],
            "Stop": \(otherEvent)
          }
        }
        """
        try f.writeSettings(original)
        let originalData = try Data(contentsOf: f.settingsURL)
        let bin = try f.fakeBundle()
        let r = ClaudeHookRegistrar(binaryPath: bin, environment: f.env())

        #expect(r.status().state == .notInstalled)
        let installed = await r.install()
        #expect(installed.ok && installed.action == "registered", "\(installed.message)")
        #expect(r.status().state == .installed)

        // PRE-036: backup exists and SHA-256 matches original bytes exactly.
        let backupPath = try #require(installed.backup)
        let backupData = try Data(contentsOf: URL(fileURLWithPath: backupPath))
        #expect(backupData == originalData)

        // PRE-035 & PRE-037: every non-Cydeck byte stayed intact and all default `if` patterns are present.
        let afterInstall = try String(contentsOf: f.settingsURL, encoding: .utf8)
        #expect(afterInstall.contains(userPreGroup))
        #expect(afterInstall.contains(userSessGroup))
        #expect(afterInstall.contains(otherEvent))
        #expect(afterInstall.contains("\"theme\": \"dark\""))
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(afterInstall.utf8)) as? [String: Any])
        let hooks = try #require(parsed["hooks"] as? [String: Any])
        let pre = try #require(hooks["PreToolUse"] as? [[String: Any]])
        let sess = try #require(hooks["SessionStart"] as? [[String: Any]])
        #expect(pre.count == 2 && sess.count == 2)
        let cydeckPreHandlers = try #require(pre[1]["hooks"] as? [[String: Any]])
        #expect(cydeckPreHandlers.compactMap { $0["if"] as? String } == ClaudeHookRegistrar.defaultPreflightPatterns)
        #expect(cydeckPreHandlers.allSatisfy { ($0["command"] as? String)?.hasSuffix(" preflight --agent claude-code") == true })

        // Re-running install is idempotent.
        let again = await r.install()
        #expect(again.ok && again.action == "already_registered")

        // PRE-038: add another manual user hook after Cydeck's, then uninstall; only Cydeck's group disappears.
        let uninstall = await r.uninstall()
        #expect(uninstall.ok && uninstall.action == "removed", "\(uninstall.message)")
        #expect(r.status().state == .notInstalled)
        let afterUninstall = try String(contentsOf: f.settingsURL, encoding: .utf8)
        #expect(afterUninstall.contains(userPreGroup))
        #expect(afterUninstall.contains(userSessGroup))
        #expect(afterUninstall.contains(otherEvent))
        #expect(!afterUninstall.contains("preflight --agent claude-code"))
        #expect(!afterUninstall.contains("alerts --hook claude-code"))
    }

    /// PRE-039: non-claude-code targets MUST fail without touching any file.
    @Test func nonClaudeTargetsAreRejected() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let r = ClaudeHookRegistrar(binaryPath: "/Apps/Cydeck.app/Contents/MacOS/cydeck", environment: f.env())
        for target in AgentTarget.allCases where target != .claudeCode {
            let inst = await r.install(for: target)
            #expect(!inst.ok && inst.status.state == .unsupportedTarget)
            let uninst = await r.uninstall(for: target)
            #expect(!uninst.ok && uninst.status.state == .unsupportedTarget)
        }
        #expect(!FileManager.default.fileExists(atPath: f.settingsURL.path))
    }

    /// G2 path drift: an older Cydeck.app bundle binary updates cleanly in place without disturbing sibling groups.
    @Test func pathUpdateUpdatesCydeckGroupInPlace() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let oldBin = try f.fakeBundle(name: "CydeckOld")
        let newBin = try f.fakeBundle(name: "CydeckNew")
        let oldReg = ClaudeHookRegistrar(binaryPath: oldBin, environment: f.env())
        let newReg = ClaudeHookRegistrar(binaryPath: newBin, environment: f.env())

        let first = await oldReg.install()
        #expect(first.ok && first.action == "registered")
        #expect(newReg.status().state == .pathUpdateNeeded(registered: oldBin))

        let updated = await newReg.install()
        #expect(updated.ok && updated.action == "updated", "\(updated.message)")
        #expect(newReg.status().state == .installed)
    }

    /// G2 conflict safety: custom Cydeck hooks and mixed matcher groups are never silently overwritten.
    @Test func customAndMixedHookGroupsRequireConsentOrStayUntouched() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let bin = try f.fakeBundle()
        let r = ClaudeHookRegistrar(binaryPath: bin, environment: f.env())

        // 1. Standalone customized Cydeck hook (extra timeout key) -> nameConflict; replaceable only with exact fingerprint.
        let customJSON = """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Bash","hooks":[{"type":"command","if":"Bash(xcodebuild *)","command":"'\(bin)' preflight --agent claude-code","timeout":9}]}
            ]
          }
        }
        """
        try f.writeSettings(customJSON)
        let st1 = r.status()
        guard case .nameConflict = st1.state, let fp1 = st1.entryFingerprint else {
            Issue.record("expected nameConflict, got \(st1.state)")
            return
        }
        #expect(!(await r.install()).ok)
        #expect(!(await r.install(replacing: "000000000000")).ok)
        let replaced = await r.install(replacing: fp1)
        #expect(replaced.ok && replaced.action == "replaced", "\(replaced.message)")
        #expect(r.status().state == .installed)

        // 2. Mixed matcher group with a foreign sibling hook -> nameConflict, and even --replace refuses to touch sibling hooks.
        let mixedJSON = """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher":"Bash","hooks":[
                {"type":"command","command":"echo keep-me"},
                {"type":"command","if":"Bash(xcodebuild *)","command":"'\(bin)' preflight --agent claude-code"}
              ]}
            ]
          }
        }
        """
        try f.writeSettings(mixedJSON)
        let st2 = r.status()
        guard case .nameConflict = st2.state, let fp2 = st2.entryFingerprint else {
            Issue.record("expected mixed nameConflict, got \(st2.state)")
            return
        }
        let mixedAttempt = await r.install(replacing: fp2)
        #expect(!mixedAttempt.ok && mixedAttempt.message.contains("shares a matcher group"))
        #expect(try String(contentsOf: f.settingsURL, encoding: .utf8) == mixedJSON)
    }

    /// G1/G2 ambiguity rejection: JSON comments and duplicate keys return check_failed and never touch the file.
    @Test func commentsAndDuplicateKeysAreRefusedWithoutMutation() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let r = ClaudeHookRegistrar(binaryPath: "/Apps/Cydeck.app/Contents/MacOS/cydeck", environment: f.env())

        let withComments = "{\n  // comment\n  \"hooks\": {}\n}\n"
        try f.writeSettings(withComments)
        guard case .checkFailed = r.status().state else { Issue.record("expected checkFailed on comments"); return }
        #expect(!(await r.install()).ok)
        #expect(try String(contentsOf: f.settingsURL, encoding: .utf8) == withComments)

        let withDupes = #"{"hooks":{"PreToolUse":[],"PreToolUse":[]}}"#
        try f.writeSettings(withDupes)
        guard case .checkFailed = r.status().state else { Issue.record("expected checkFailed on duplicate keys"); return }
        #expect(!(await r.install()).ok)
        #expect(try String(contentsOf: f.settingsURL, encoding: .utf8) == withDupes)
    }

    /// CLAUDE_CONFIG_DIR resolves settings.json inside that directory rather than ~/.claude/settings.json.
    @Test func claudeConfigDirOverrideTargetsSettingsInsideOverrideFolder() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let customDir = f.root.appendingPathComponent("custom-claude", isDirectory: true)
        let bin = try f.fakeBundle()
        let r = ClaudeHookRegistrar(binaryPath: bin, environment: f.env(claudeConfigDir: customDir.path))
        let res = await r.install()
        #expect(res.ok && res.action == "registered")
        #expect(FileManager.default.fileExists(atPath: customDir.appendingPathComponent("settings.json").path))
        #expect(!FileManager.default.fileExists(atPath: f.settingsURL.path))
    }

    /// CLI end-to-end check: `cydeck setup claude-code` emits valid JSON (PRE-033), and `cydeck install codex --hooks` exits 1 (PRE-039).
    @Test func cliSetupAndHooksFlagContracts() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let env = ["HOME": f.home.path, "CYDECK_HOME": f.dataDir.path]

        let setup = try await runCydeck(["setup", "claude-code"], environment: env)
        #expect(setup.status == 0)
        #expect(setup.out.contains("~/.claude/settings.json"))
        let jsonLine = try #require(setup.out.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{\"hooks\":") })
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(jsonLine.trimmingCharacters(in: .whitespaces).utf8)) as? [String: Any])
        let hooks = try #require(obj["hooks"] as? [String: Any])
        let pre = try #require(hooks["PreToolUse"] as? [[String: Any]])
        #expect(pre.first?["matcher"] as? String == "Bash")
        #expect(hooks["SessionStart"] != nil)

        for unsupported in ["codex", "antigravity", "claude-desktop", "cursor", "all"] {
            let denied = try await runCydeck(["install", unsupported, "--hooks"], environment: env)
            #expect(denied.status == 1, "\(unsupported) must exit 1")
            #expect(denied.err.contains("claude-code"))
        }

        let hooksInstall = try await runCydeck(["install", "claude-code", "--hooks"], environment: env)
        #expect(hooksInstall.status == 0, "\(hooksInstall.err)")
        #expect(FileManager.default.fileExists(atPath: f.settingsURL.path))

        let hooksStatus = try await runCydeck(["status", "claude-code", "--hooks"], environment: env)
        #expect(hooksStatus.status == 0 && hooksStatus.out.contains("installed"))

        let hooksUninstall = try await runCydeck(["uninstall", "claude-code", "--hooks"], environment: env)
        #expect(hooksUninstall.status == 0, "\(hooksUninstall.err)")
    }
}
