import CryptoKit
import Darwin
import Foundation

/// Opt-in Claude Code hook registration (`~/.claude/settings.json`) extending guarantees G1–G4 (ADR 0019, SDD 0007 PRE-034..PRE-039).
///
/// Guarantees:
/// - G1: Edits `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`) textually, touching only Cydeck-owned
///   standalone matcher groups in `hooks.PreToolUse` and `hooks.SessionStart`. Every other byte remains identical.
/// - G2: Ownership requires exactly the group that Cydeck writes: its keys, timeout and `if` patterns, and a POSIX
///   single-quoted command running this binary or a `com.oozoofrog.cydeck` bundle binary (or one that is gone) with exact
///   arguments (`preflight --agent claude-code` / `alerts --hook claude-code`).
///   Mixed groups or customized handlers are classified as `nameConflict` with full SHA-256 fingerprint and left untouched
///   unless explicitly confirmed via `--replace <fingerprint>` (only for standalone customized groups; mixed groups with
///   foreign sibling handlers are never modified).
/// - G3: Serialized via `$CYDECK_HOME/locks/claude-code-hooks.lock` with byte-exact backups in
///   `$CYDECK_HOME/backups/claude-code-hooks/`.
/// - G4: Written atomically via same-folder temp file + `fsync` + `rename`, verified before and after commit.
public enum HookRegistrationState: Equatable, Sendable {
    case notInstalled
    case installed
    case pathUpdateNeeded(registered: String)
    case nameConflict(registered: String)
    case checkFailed(String)
    case unsupportedTarget

    public var code: String {
        switch self {
        case .notInstalled: return "not_installed"
        case .installed: return "installed"
        case .pathUpdateNeeded: return "path_update_needed"
        case .nameConflict: return "name_conflict"
        case .checkFailed: return "check_failed"
        case .unsupportedTarget: return "unsupported_target"
        }
    }

    public var detail: String? {
        switch self {
        case .pathUpdateNeeded(let p), .nameConflict(let p): return p
        case .checkFailed(let r): return r
        default: return nil
        }
    }
}

public struct HookRegistrationStatus: Sendable, Equatable {
    public var target: AgentTarget
    public var state: HookRegistrationState
    public var location: String?
    public var entryFingerprint: String?
}

public struct HookRegistrationOutcome: Sendable {
    public var target: AgentTarget
    public var ok: Bool
    /// "registered", "already_registered", "updated", "replaced", "removed", "not_registered", or "failed".
    public var action: String
    public var message: String
    public var status: HookRegistrationStatus
    public var backup: String?
}

extension RegistrationEnvironment {
    /// Claude Code settings file for hooks: `$CLAUDE_CONFIG_DIR/settings.json` when overridden, else `$HOME/.claude/settings.json`.
    public func claudeSettingsURL() -> URL {
        if let dir = value("CLAUDE_CONFIG_DIR") {
            return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("settings.json")
        }
        return home.appendingPathComponent(".claude/settings.json")
    }
}

public final class ClaudeHookRegistrar: Sendable {
    public let binaryPath: String
    public let environment: RegistrationEnvironment
    /// Test hook called right before the atomic rename of `settings.json`.
    let beforeCommit: (@Sendable (URL) -> Void)?

    /// A group with another list is the user's (G2). When this list changes, accept the old one too, so that its groups
    /// are updated.
    public static let defaultPreflightPatterns: [String] = [
        "Bash(xcodebuild *)",
        "Bash(swift build*)",
        "Bash(swift test*)",
        "Bash(cargo build*)",
        "Bash(cargo test*)",
        "Bash(npm run build*)",
        "Bash(pnpm build*)",
        "Bash(gradle*)",
        "Bash(./gradlew*)",
        "Bash(make*)",
    ]
    /// Seconds until Claude Code goes on without the answer of a hook.
    static let hookTimeout = 10

    public init(binaryPath: String, environment: RegistrationEnvironment = .current(),
                beforeCommit: (@Sendable (URL) -> Void)? = nil) {
        self.binaryPath = binaryPath
        self.environment = environment
        self.beforeCommit = beforeCommit
    }

    public static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public func status(for target: AgentTarget = .claudeCode) -> HookRegistrationStatus {
        guard target == .claudeCode else {
            return HookRegistrationStatus(target: target, state: .unsupportedTarget, location: nil, entryFingerprint: nil)
        }
        let url = environment.claudeSettingsURL()
        do {
            let data = try Self.readConfigData(url)
            let doc = try HookConfigDocument.parse(data, name: url.lastPathComponent)
            let analysis = analyze(doc)
            return HookRegistrationStatus(target: .claudeCode, state: analysis.state, location: url.path,
                                          entryFingerprint: analysis.fingerprint)
        } catch {
            return HookRegistrationStatus(target: .claudeCode, state: .checkFailed("\(error)"), location: url.path,
                                          entryFingerprint: nil)
        }
    }

    public func install(for target: AgentTarget = .claudeCode, replacing: String? = nil) async -> HookRegistrationOutcome {
        guard target == .claudeCode else {
            let st = status(for: target)
            return HookRegistrationOutcome(
                target: target, ok: false, action: "failed",
                message: "--hooks is only supported for claude-code; run 'cydeck setup \(target.rawValue)' for manual snippets",
                status: st, backup: nil
            )
        }
        return await mutate(install: true, replacing: replacing)
    }

    public func uninstall(for target: AgentTarget = .claudeCode) async -> HookRegistrationOutcome {
        guard target == .claudeCode else {
            let st = status(for: target)
            return HookRegistrationOutcome(
                target: target, ok: false, action: "failed",
                message: "--hooks is only supported for claude-code; no configuration was changed",
                status: st, backup: nil
            )
        }
        return await mutate(install: false, replacing: nil)
    }

    // MARK: - Mutation under lock (G1–G4)

    private func mutate(install: Bool, replacing: String?) async -> HookRegistrationOutcome {
        let url = environment.claudeSettingsURL()
        let backups = BackupStore(directory: environment.backupDirectory.appendingPathComponent("claude-code-hooks", isDirectory: true), keep: 5)
        let lockURL = environment.lockDirectory.appendingPathComponent("claude-code-hooks.lock")
        let lock: FileLock
        do {
            lock = try await FileLock(lockURL, timeout: environment.timeout)
        } catch {
            return HookRegistrationOutcome(target: .claudeCode, ok: false, action: "failed",
                                           message: "\(error)", status: status(for: .claudeCode), backup: nil)
        }
        defer { lock.release() }

        do {
            let target = try JSONConfigEditor.resolve(url)
            let name = target.lastPathComponent
            let fm = FileManager.default
            let original: Data?
            let beforeFingerprint: JSONConfigEditor.Fingerprint?
            if fm.fileExists(atPath: target.path) {
                let raw = try Data(contentsOf: target)
                beforeFingerprint = JSONConfigEditor.fingerprint(target, data: raw)
                original = raw
            } else {
                beforeFingerprint = nil
                original = nil
            }
            let doc = try HookConfigDocument.parse(original, name: name)
            let analysis = analyze(doc)
            let currentStatus = HookRegistrationStatus(target: .claudeCode, state: analysis.state, location: url.path,
                                                       entryFingerprint: analysis.fingerprint)

            if install {
                switch analysis.state {
                case .installed:
                    return HookRegistrationOutcome(target: .claudeCode, ok: true, action: "already_registered",
                                                   message: "already registered", status: currentStatus, backup: nil)
                case .nameConflict(let detail):
                    let fp = analysis.fingerprint ?? "?"
                    guard let replacing else {
                        return HookRegistrationOutcome(
                            target: .claudeCode, ok: false, action: "failed",
                            message: "custom Cydeck hook found in \(name) (\(detail); entry \(fp)); left unchanged. To overwrite this standalone group (a backup is kept): cydeck install claude-code --hooks --replace \(fp)",
                            status: currentStatus, backup: nil
                        )
                    }
                    guard !analysis.hasMixedConflict else {
                        return HookRegistrationOutcome(
                            target: .claudeCode, ok: false, action: "failed",
                            message: "Cydeck hook shares a matcher group with other hooks in \(name) (entry \(fp)); edit \(name) manually so sibling hooks stay untouched",
                            status: currentStatus, backup: nil
                        )
                    }
                    guard let fullFP = analysis.fullFingerprint, Self.matchesConsent(fullFP, consent: replacing) else {
                        return HookRegistrationOutcome(
                            target: .claudeCode, ok: false, action: "failed",
                            message: "the Cydeck hook entry is not the one confirmed (now: \(detail); entry \(fp)); left unchanged",
                            status: currentStatus, backup: nil
                        )
                    }
                case .checkFailed(let why):
                    return HookRegistrationOutcome(target: .claudeCode, ok: false, action: "failed",
                                                   message: why, status: currentStatus, backup: nil)
                case .notInstalled, .pathUpdateNeeded, .unsupportedTarget:
                    break
                }
            } else {
                switch analysis.state {
                case .notInstalled:
                    return HookRegistrationOutcome(target: .claudeCode, ok: true, action: "not_registered",
                                                   message: "not registered", status: currentStatus, backup: nil)
                case .nameConflict(let detail):
                    let fp = analysis.fingerprint ?? "?"
                    return HookRegistrationOutcome(
                        target: .claudeCode, ok: false, action: "failed",
                        message: "the Cydeck hook in \(name) (\(detail); entry \(fp)) is not the one that Cydeck wrote; left unchanged. Remove it by hand if you no longer need it",
                        status: currentStatus, backup: nil
                    )
                case .checkFailed(let why):
                    return HookRegistrationOutcome(target: .claudeCode, ok: false, action: "failed",
                                                   message: why, status: currentStatus, backup: nil)
                case .installed, .pathUpdateNeeded, .unsupportedTarget:
                    break
                }
            }

            let preGroupObj = preflightGroup, sessGroupObj = sessionStartGroup
            let preGroup = try Self.encode(preGroupObj), sessGroup = try Self.encode(sessGroupObj)

            let edited: Data
            if install {
                if let original, !ConfigDocument.isBlank(original), let layout = doc.layout {
                    edited = HookJSONSplice.install(
                        in: original, layout: layout,
                        replacePreToolUse: analysis.preToolUseOwnedIndices + (replacing != nil ? analysis.preToolUseCustomIndices : []),
                        replaceSessionStart: analysis.sessionStartOwnedIndices + (replacing != nil ? analysis.sessionStartCustomIndices : []),
                        preToolUseGroup: preGroup,
                        sessionStartGroup: sessGroup
                    )
                } else {
                    edited = HookJSONSplice.newFile(preToolUseGroup: preGroup, sessionStartGroup: sessGroup)
                }
            } else {
                guard let original, let layout = doc.layout else {
                    return HookRegistrationOutcome(target: .claudeCode, ok: true, action: "not_registered",
                                                   message: "not registered", status: currentStatus, backup: nil)
                }
                edited = HookJSONSplice.remove(
                    in: original, layout: layout,
                    removePreToolUse: analysis.preToolUseOwnedIndices,
                    removeSessionStart: analysis.sessionStartOwnedIndices
                )
            }

            try verify(edited, from: doc, analysis: analysis, install: install, replacing: replacing != nil,
                       intendedPre: preGroupObj, intendedSession: sessGroupObj, name: name)

            let dir = target.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let mode = beforeFingerprint.map { mode_t($0.mode) & 0o7777 } ?? 0o600
            let backup = try original.map { try backups.create(contents: $0, name: name) }
            let temp = dir.appendingPathComponent(".\(name).cydeck-\(UUID().uuidString.prefix(8))")
            func abort(_ message: String) -> ConfigError {
                unlink(temp.path)
                if let backup { unlink(backup.path) }
                return ConfigError(message)
            }
            let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else {
                if let backup { unlink(backup.path) }
                throw ConfigError("could not write in \(dir.path): \(String(cString: strerror(errno))) (left unchanged)")
            }
            // Before the content: the folder can give new files an access list that lets others read.
            guard original == nil || Self.copyAccess(from: target.path, to: temp.path) else {
                let why = String(cString: strerror(errno))
                close(fd)
                throw abort("could not copy the group, access list and attributes of \(name): \(why) (left unchanged)")
            }
            let written = edited.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            let ok = written == edited.count && fchmod(fd, mode) == 0 && fsync(fd) == 0
            close(fd)
            guard ok else { throw abort("could not write in \(dir.path) (left unchanged)") }

            beforeCommit?(target)
            let changedMsg = "\(name) changed while it was being edited; try again (left unchanged)"
            guard (try? JSONConfigEditor.resolve(url)) == target else {
                throw abort("\(url.lastPathComponent) now points somewhere else; try again (left unchanged)")
            }
            if original == nil {
                guard renamex_np(temp.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw abort(errno == EEXIST ? changedMsg : "could not create \(name): \(String(cString: strerror(errno))) (left unchanged)")
                }
            } else {
                guard let beforeFingerprint, JSONConfigEditor.fingerprint(target, data: nil) == beforeFingerprint else { throw abort(changedMsg) }
                guard rename(temp.path, target.path) == 0 else {
                    throw abort("could not replace \(name): \(String(cString: strerror(errno))) (left unchanged)")
                }
            }
            backups.prune(except: backup)

            let after = status(for: .claudeCode)
            let expectedOK = install ? (after.state == .installed) : (after.state == .notInstalled)
            let backupNote = backup.map { "; backup: \($0.path)" } ?? ""
            guard expectedOK else {
                return HookRegistrationOutcome(target: .claudeCode, ok: false, action: "failed",
                                               message: "hook change did not take effect (now: \(after.state.code))\(backupNote)",
                                               status: after, backup: backup?.path)
            }
            let action: String
            let message: String
            if install {
                if replacing != nil {
                    action = "replaced"; message = "replaced custom Cydeck hook group\(backupNote)"
                } else if case .pathUpdateNeeded = analysis.state {
                    action = "updated"; message = "updated Cydeck hooks to the current binary\(backupNote)"
                } else {
                    action = "registered"; message = "registered PreToolUse + SessionStart hooks in \(url.path)\(backupNote)"
                }
            } else {
                action = "removed"; message = "removed Cydeck hooks from \(url.path)\(backupNote)"
            }
            return HookRegistrationOutcome(target: .claudeCode, ok: true, action: action, message: message,
                                           status: after, backup: backup?.path)
        } catch {
            return HookRegistrationOutcome(target: .claudeCode, ok: false, action: "failed",
                                           message: "\(error)", status: status(for: .claudeCode), backup: nil)
        }
    }

    /// The new file takes the place of the old one, so it takes its group, access list and attributes. `copyfile` would mix
    /// the access list with the one that the folder gives to new files.
    private static func copyAccess(from old: String, to new: String) -> Bool {
        var before = stat(), after = stat()
        guard lstat(old, &before) == 0, lstat(new, &after) == 0,
              before.st_gid == after.st_gid || chown(new, before.st_uid, before.st_gid) == 0,
              copyfile(old, new, nil, copyfile_flags_t(COPYFILE_XATTR)) == 0 else { return false }
        // Without a list the answer is nil and ENOENT. Another error must not count as "no list".
        errno = 0
        let list = acl_get_file(old, ACL_TYPE_EXTENDED)
        defer { if let list { acl_free(UnsafeMutableRawPointer(list)) } }
        guard list != nil || errno == ENOENT else { return false }
        guard let wanted = list ?? acl_init(0) else { return false }
        defer { if list == nil { acl_free(UnsafeMutableRawPointer(wanted)) } }
        return acl_set_file(new, ACL_TYPE_EXTENDED, wanted) == 0
    }

    // MARK: - Group generation

    /// Also printed by `cydeck setup`, so a group pasted by hand is Cydeck's own too.
    public var preflightGroup: [String: Any] {
        ["matcher": "Bash", "hooks": Self.defaultPreflightPatterns.map { pattern -> [String: Any] in
            ["type": "command", "if": pattern, "command": Self.shellQuote(binaryPath) + " preflight --agent claude-code", "timeout": Self.hookTimeout]
        }]
    }

    public var sessionStartGroup: [String: Any] {
        ["hooks": [["type": "command", "command": Self.shellQuote(binaryPath) + " alerts --hook claude-code", "timeout": Self.hookTimeout] as [String: Any]]]
    }

    private static func encode(_ group: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: group, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: - Ownership & classification (G2)

    struct Analysis {
        var state: HookRegistrationState
        var preToolUseOwnedIndices: [Int] = []
        var sessionStartOwnedIndices: [Int] = []
        var preToolUseCustomIndices: [Int] = []
        var sessionStartCustomIndices: [Int] = []
        var hasMixedConflict = false
        var fullFingerprint: String?
        var fingerprint: String? { fullFingerprint.map { String($0.prefix(12)) } }
    }

    private enum HandlerKind {
        case exactCurrent
        case ownedDrift(String)
        case customCydeck(String)
        case foreign
    }

    private func classifyHandler(_ handler: [String: Any], event: HookEvent) -> HandlerKind {
        guard let command = handler["command"] as? String else { return .foreign }
        let tokens = Self.parsePOSIXCommand(command)
        let expectedArgs: [String] = switch event {
        case .preToolUse: ["preflight", "--agent", "claude-code"]
        case .sessionStart: ["alerts", "--hook", "claude-code"]
        }
        // Claude Code also takes the arguments apart from the command.
        let text = ([command] + (handler["args"] as? [String] ?? [])).joined(separator: " ")
        let looksLikeCydeck: Bool = {
            if let tokens, let bin = tokens.first {
                let base = URL(fileURLWithPath: bin).lastPathComponent
                if base == "cydeck" || AgentRegistrar.samePath(bin, binaryPath) || AgentRegistrar.isOurBundleBinary(bin) {
                    if tokens.dropFirst().first == expectedArgs.first { return true }
                }
            }
            return text.contains("cydeck") && text.contains(expectedArgs[0])
        }()
        guard looksLikeCydeck else { return .foreign }

        // Strict ownership check (G2).
        guard (handler["type"] as? String) == "command", handler["args"] == nil,
              let tokens, tokens.count == 1 + expectedArgs.count,
              Array(tokens.dropFirst()) == expectedArgs else {
            return .customCydeck(command)
        }
        let bin = tokens[0]
        guard !bin.contains("\0") else { return .customCydeck(command) }
        let keys: Set<String> = switch event {
        case .preToolUse: ["type", "command", "timeout", "if"]
        case .sessionStart: ["type", "command", "timeout"]
        }
        guard Set(handler.keys) == keys, handler["timeout"] as? Int == Self.hookTimeout else { return .customCydeck(command) }
        if AgentRegistrar.samePath(bin, binaryPath) { return .exactCurrent }
        if AgentRegistrar.isOurBundleBinary(bin) || Self.isGoneBundleBinary(bin) { return .ownedDrift(bin) }
        return .customCydeck(command)
    }

    /// The binary of a Cydeck.app that was moved or deleted: nothing is at its path now, so its bundle cannot be asked.
    private static func isGoneBundleBinary(_ path: String) -> Bool {
        var st = stat()
        return path.hasPrefix("/") && path.hasSuffix("/Cydeck.app/Contents/MacOS/cydeck") && lstat(path, &st) != 0 && [ENOENT, ENOTDIR].contains(errno)
    }

    private func analyze(_ doc: HookConfigDocument) -> Analysis {
        var result = Analysis(state: .notInstalled)
        var driftPath: String?
        var conflictSummaries: [String] = []
        var conflictData = Data()

        func inspectEvent(_ event: HookEvent, groups: [HookElement]) {
            for (idx, group) in groups.enumerated() {
                guard let handlers = group.object["hooks"] as? [[String: Any]], !handlers.isEmpty else { continue }
                let kinds = handlers.map { classifyHandler($0, event: event) }
                let foreignCount = kinds.count { if case .foreign = $0 { return true }; return false }
                if foreignCount == kinds.count { continue } // purely user-owned group

                // The group as a whole must be the one Cydeck writes. Another matcher, pattern list or number of handlers is the user's change.
                let isOurGroup: Bool = switch event {
                case .preToolUse:
                    Set(group.object.keys) == ["matcher", "hooks"] && (group.object["matcher"] as? String) == "Bash"
                        && handlers.map { $0["if"] as? String } == Self.defaultPreflightPatterns
                case .sessionStart:
                    Set(group.object.keys) == ["hooks"] && handlers.count == 1
                }

                let hasCustom = kinds.contains { if case .customCydeck = $0 { return true }; return false }
                if foreignCount > 0 {
                    result.hasMixedConflict = true
                    conflictSummaries.append("\(event.rawValue)[\(idx)] (shared group)")
                    conflictData.append(group.raw)
                    continue
                }
                if hasCustom || !isOurGroup {
                    switch event {
                    case .preToolUse: result.preToolUseCustomIndices.append(idx)
                    case .sessionStart: result.sessionStartCustomIndices.append(idx)
                    }
                    conflictSummaries.append("\(event.rawValue)[\(idx)]")
                    conflictData.append(group.raw)
                    continue
                }

                // Standalone Cydeck-owned group.
                switch event {
                case .preToolUse: result.preToolUseOwnedIndices.append(idx)
                case .sessionStart: result.sessionStartOwnedIndices.append(idx)
                }
                for kind in kinds {
                    if case .ownedDrift(let oldBin) = kind, driftPath == nil { driftPath = oldBin }
                }
            }
        }

        inspectEvent(.preToolUse, groups: doc.preToolUse)
        inspectEvent(.sessionStart, groups: doc.sessionStart)

        if !conflictSummaries.isEmpty {
            result.fullFingerprint = BackupStore.hex(conflictData)
            result.state = .nameConflict(registered: conflictSummaries.joined(separator: ", "))
            return result
        }
        let hasOwnedPre = !result.preToolUseOwnedIndices.isEmpty
        let hasOwnedSess = !result.sessionStartOwnedIndices.isEmpty
        if !hasOwnedPre && !hasOwnedSess {
            result.state = .notInstalled
        } else if let driftPath {
            result.state = .pathUpdateNeeded(registered: driftPath)
        } else if result.preToolUseOwnedIndices.count == 1 && result.sessionStartOwnedIndices.count == 1 {
            result.state = .installed
        } else {
            result.state = .pathUpdateNeeded(registered: binaryPath)
        }
        return result
    }

    /// Strict POSIX command tokenizer supporting single quotes (`'\''`), double quotes, and plain tokens.
    /// Rejects what the shell would act on or expand (`;`, `|`, `&`, `<`, `>`, `` ` ``, `$`, `*`, `~`, newline) outside quotes so
    /// compound user commands are never mistaken for plain Cydeck hooks.
    static func parsePOSIXCommand(_ command: String) -> [String]? {
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var i = command.startIndex
        let forbidden: Set<Character> = [";", "|", "&", "<", ">", "`", "$", "\n", "\r", "*", "?", "[", "{", "~", "(", ")", "#"]
        while i < command.endIndex {
            let ch = command[i]
            if ch == " " || ch == "\t" {
                if inToken { tokens.append(current); current = ""; inToken = false }
                i = command.index(after: i)
            } else if ch == "'" {
                inToken = true
                i = command.index(after: i)
                var closed = false
                while i < command.endIndex {
                    if command[i] == "'" { closed = true; i = command.index(after: i); break }
                    current.append(command[i])
                    i = command.index(after: i)
                }
                guard closed else { return nil }
            } else if ch == "\"" {
                inToken = true
                i = command.index(after: i)
                var closed = false
                while i < command.endIndex {
                    let c = command[i]
                    if c == "\"" { closed = true; i = command.index(after: i); break }
                    if c == "\\" {
                        let next = command.index(after: i)
                        guard next < command.endIndex else { return nil }
                        current.append(command[next])
                        i = command.index(after: next)
                        continue
                    }
                    if c == "`" || c == "$" { return nil }
                    current.append(c)
                    i = command.index(after: i)
                }
                guard closed else { return nil }
            } else if ch == "\\" {
                inToken = true
                let next = command.index(after: i)
                guard next < command.endIndex else { return nil }
                current.append(command[next])
                i = command.index(after: next)
            } else if forbidden.contains(ch) {
                return nil
            } else {
                inToken = true
                current.append(ch)
                i = command.index(after: i)
            }
        }
        if inToken { tokens.append(current) }
        return tokens.isEmpty ? nil : tokens
    }

    private static func matchesConsent(_ fullFingerprint: String, consent: String) -> Bool {
        let trimmed = consent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 12, trimmed.allSatisfy({ $0.isHexDigit }) else { return false }
        return fullFingerprint.hasPrefix(trimmed)
    }

    private static func readConfigData(_ url: URL) throws -> Data? {
        let target = try JSONConfigEditor.resolve(url)
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        return try Data(contentsOf: target)
    }

    private func verify(_ data: Data, from doc: HookConfigDocument, analysis: Analysis, install: Bool, replacing: Bool,
                        intendedPre: [String: Any], intendedSession: [String: Any], name: String) throws {
        let fail = ConfigError("internal error: the edit of \(name) did not check out (left unchanged)")
        guard let after = try? HookConfigDocument.parse(data, name: name) else { throw fail }
        func same(_ a: Any, _ b: Any) -> Bool { NSArray(object: a).isEqual(NSArray(object: b)) }

        var r0 = doc.root, r1 = after.root
        r0["hooks"] = nil; r1["hooks"] = nil
        guard same(r0, r1) else { throw fail }

        var h0 = doc.hooks, h1 = after.hooks
        h0["PreToolUse"] = nil; h1["PreToolUse"] = nil
        h0["SessionStart"] = nil; h1["SessionStart"] = nil
        guard same(h0, h1) else { throw fail }

        let removedPre = Array(Set(analysis.preToolUseOwnedIndices + (replacing ? analysis.preToolUseCustomIndices : []))).sorted()
        let removedSess = Array(Set(analysis.sessionStartOwnedIndices + (replacing ? analysis.sessionStartCustomIndices : []))).sorted()
        func expectedList(_ existing: [HookElement], replacing indices: [Int], with intended: [String: Any]) -> [[String: Any]] {
            let drop = Set(indices)
            if install {
                if let first = indices.first {
                    var out: [[String: Any]] = []
                    for (idx, elem) in existing.enumerated() {
                        if idx == first { out.append(intended) }
                        else if !drop.contains(idx) { out.append(elem.object) }
                    }
                    return out
                }
                return existing.map(\.object) + [intended]
            } else {
                return existing.enumerated().filter { !drop.contains($0.offset) }.map(\.element.object)
            }
        }
        guard same(after.preToolUse.map(\.object), expectedList(doc.preToolUse, replacing: removedPre, with: intendedPre)),
              same(after.sessionStart.map(\.object), expectedList(doc.sessionStart, replacing: removedSess, with: intendedSession)) else {
            throw fail
        }
    }
}

// MARK: - Strict Hook JSON Scanner & Array-Safe Textual Splicer

enum HookEvent: String {
    case preToolUse = "PreToolUse"
    case sessionStart = "SessionStart"
}

struct HookElement {
    var range: Range<Int>
    var commaBefore: Int?
    var commaAfter: Int?
    var raw: Data
    var object: [String: Any]
}

struct HookEventLayout {
    var openBracket: Int
    var closeBracket: Int
    var elements: [HookElement]
}

struct HookLayout {
    var rootClose: Int
    var rootHasMembers: Bool
    var rootLastMemberEnd: Int?
    var hooksClose: Int?
    var hooksHasMembers: Bool = false
    var hooksLastMemberEnd: Int?
    var preToolUse: HookEventLayout?
    var sessionStart: HookEventLayout?
}

struct HookConfigDocument {
    var root: [String: Any] = [:]
    var hooks: [String: Any] = [:]
    var preToolUse: [HookElement] = []
    var sessionStart: [HookElement] = []
    var layout: HookLayout?

    static func parse(_ data: Data?, name: String) throws -> HookConfigDocument {
        guard let data, !ConfigDocument.isBlank(data) else { return HookConfigDocument() }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if let stripped = JSONComments.strip(data), stripped != data,
               (try? JSONSerialization.jsonObject(with: stripped)) != nil {
                throw ConfigError("\(name) contains comments, which this file format doesn't allow; Cydeck won't edit it (left unchanged)")
            }
            throw ConfigError("\(name) is not valid JSON")
        }
        var doc = HookConfigDocument(root: root)
        if let rawHooks = root["hooks"] {
            guard let dict = rawHooks as? [String: Any] else {
                throw ConfigError("hooks in \(name) is not an object")
            }
            doc.hooks = dict
            for ev in [HookEvent.preToolUse, .sessionStart] {
                if let rawArr = dict[ev.rawValue] {
                    guard rawArr is [[String: Any]] else {
                        throw ConfigError("hooks.\(ev.rawValue) in \(name) is not an array of objects")
                    }
                }
            }
        }
        let layout = try HookJSONScanner.scan(data, name: name)
        doc.layout = layout
        doc.preToolUse = layout.preToolUse?.elements ?? []
        doc.sessionStart = layout.sessionStart?.elements ?? []
        return doc
    }
}

/// Structural byte-offset scanner for `settings.json`. Detects duplicate keys in root, `hooks`, and inside
/// `hooks.PreToolUse` / `hooks.SessionStart` matcher groups and records exact element & comma byte offsets.
enum HookJSONScanner {
    static func scan(_ data: Data, name: String) throws -> HookLayout {
        try data.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            var s = Scanner(b: b, data: data, name: name)
            try s.skipWS()
            guard s.i < s.b.count, s.b[s.i] == UInt8(ascii: "{") else { throw s.malformed() }
            let layout = try s.scanRoot()
            try s.skipWS()
            guard s.i == s.b.count else { throw s.malformed() }
            return layout
        }
    }

    private struct Scanner {
        let b: UnsafeBufferPointer<UInt8>
        let data: Data
        let name: String
        var i = 0

        func malformed() -> ConfigError {
            ConfigError("\(name) could not be scanned unambiguously (unexpected input at byte \(i))")
        }

        mutating func skipWS() throws {
            while i < b.count {
                switch b[i] {
                case 0x20, 0x09, 0x0A, 0x0D: i += 1
                default: return
                }
            }
        }

        mutating func scanString() throws -> String {
            guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw malformed() }
            let start = i
            i += 1
            while i < b.count {
                let c = b[i]
                if c == UInt8(ascii: "\\") {
                    i += 2
                    guard i <= b.count else { throw malformed() }
                    continue
                }
                if c == UInt8(ascii: "\"") {
                    i += 1
                    let slice = data.subdata(in: start..<i)
                    guard let s = try? JSONSerialization.jsonObject(with: slice, options: [.fragmentsAllowed]) as? String else {
                        throw malformed()
                    }
                    return s
                }
                i += 1
            }
            throw malformed()
        }

        mutating func skipValue(checkDupes: Bool, path: String, depth: Int) throws {
            guard depth < 128 else { throw malformed() }
            try skipWS()
            guard i < b.count else { throw malformed() }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                try skipWS()
                var seen = Set<String>()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return }
                while true {
                    try skipWS()
                    let key = try scanString()
                    if checkDupes, !seen.insert(key).inserted {
                        throw ConfigError("duplicate key '\(key)' in \(path) of \(name) (left unchanged)")
                    }
                    try skipWS()
                    guard i < b.count, b[i] == UInt8(ascii: ":") else { throw malformed() }
                    i += 1
                    try skipValue(checkDupes: checkDupes, path: "\(path).\(key)", depth: depth + 1)
                    try skipWS()
                    guard i < b.count else { throw malformed() }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "}") { i += 1; return }
                    throw malformed()
                }
            case UInt8(ascii: "["):
                i += 1
                try skipWS()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return }
                while true {
                    try skipValue(checkDupes: checkDupes, path: "\(path)[]", depth: depth + 1)
                    try skipWS()
                    guard i < b.count else { throw malformed() }
                    if b[i] == UInt8(ascii: ",") { i += 1; continue }
                    if b[i] == UInt8(ascii: "]") { i += 1; return }
                    throw malformed()
                }
            case UInt8(ascii: "\""):
                _ = try scanString()
            default:
                let start = i
                while i < b.count {
                    let c = b[i]
                    if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == UInt8(ascii: ",")
                        || c == UInt8(ascii: "}") || c == UInt8(ascii: "]") { break }
                    i += 1
                }
                guard i > start else { throw malformed() }
            }
        }

        mutating func scanRoot() throws -> HookLayout {
            i += 1 // '{'
            try skipWS()
            var seen = Set<String>()
            var layout = HookLayout(rootClose: 0, rootHasMembers: false, rootLastMemberEnd: nil)
            if i < b.count, b[i] == UInt8(ascii: "}") {
                layout.rootClose = i
                i += 1
                return layout
            }
            while true {
                try skipWS()
                let key = try scanString()
                if !seen.insert(key).inserted {
                    throw ConfigError("duplicate key '\(key)' in \(name) (left unchanged)")
                }
                try skipWS()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw malformed() }
                i += 1
                try skipWS()
                if key == "hooks" {
                    try scanHooks(into: &layout)
                } else {
                    try skipValue(checkDupes: false, path: key, depth: 1)
                }
                layout.rootHasMembers = true
                layout.rootLastMemberEnd = i
                try skipWS()
                guard i < b.count else { throw malformed() }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") {
                    layout.rootClose = i
                    i += 1
                    return layout
                }
                throw malformed()
            }
        }

        mutating func scanHooks(into layout: inout HookLayout) throws {
            guard i < b.count, b[i] == UInt8(ascii: "{") else { throw malformed() }
            i += 1
            try skipWS()
            var seen = Set<String>()
            if i < b.count, b[i] == UInt8(ascii: "}") {
                layout.hooksClose = i
                i += 1
                return
            }
            while true {
                try skipWS()
                let key = try scanString()
                if !seen.insert(key).inserted {
                    throw ConfigError("duplicate key '\(key)' in hooks of \(name) (left unchanged)")
                }
                try skipWS()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw malformed() }
                i += 1
                try skipWS()
                if key == HookEvent.preToolUse.rawValue {
                    layout.preToolUse = try scanEventArray(event: .preToolUse)
                } else if key == HookEvent.sessionStart.rawValue {
                    layout.sessionStart = try scanEventArray(event: .sessionStart)
                } else {
                    try skipValue(checkDupes: false, path: "hooks.\(key)", depth: 2)
                }
                layout.hooksHasMembers = true
                layout.hooksLastMemberEnd = i
                try skipWS()
                guard i < b.count else { throw malformed() }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") {
                    layout.hooksClose = i
                    i += 1
                    return
                }
                throw malformed()
            }
        }

        mutating func scanEventArray(event: HookEvent) throws -> HookEventLayout {
            guard i < b.count, b[i] == UInt8(ascii: "[") else { throw malformed() }
            let open = i
            i += 1
            try skipWS()
            var elements: [HookElement] = []
            if i < b.count, b[i] == UInt8(ascii: "]") {
                let close = i
                i += 1
                return HookEventLayout(openBracket: open, closeBracket: close, elements: [])
            }
            var prevComma: Int?
            while true {
                try skipWS()
                let elemStart = i
                try skipValue(checkDupes: true, path: "hooks.\(event.rawValue)[\(elements.count)]", depth: 3)
                let elemEnd = i
                let raw = data.subdata(in: elemStart..<elemEnd)
                guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
                    throw ConfigError("hooks.\(event.rawValue)[\(elements.count)] in \(name) is not an object")
                }
                try skipWS()
                guard i < b.count else { throw malformed() }
                var nextComma: Int?
                if b[i] == UInt8(ascii: ",") {
                    nextComma = i
                    elements.append(HookElement(range: elemStart..<elemEnd, commaBefore: prevComma, commaAfter: nextComma, raw: raw, object: obj))
                    prevComma = nextComma
                    i += 1
                    continue
                }
                if b[i] == UInt8(ascii: "]") {
                    elements.append(HookElement(range: elemStart..<elemEnd, commaBefore: prevComma, commaAfter: nil, raw: raw, object: obj))
                    let close = i
                    i += 1
                    return HookEventLayout(openBracket: open, closeBracket: close, elements: elements)
                }
                throw malformed()
            }
        }
    }
}

enum HookJSONSplice {
    private struct Edit {
        var range: Range<Int>
        var replacement: Data
    }

    static func newFile(preToolUseGroup: Data, sessionStartGroup: Data) -> Data {
        let pre = String(decoding: preToolUseGroup, as: UTF8.self)
        let sess = String(decoding: sessionStartGroup, as: UTF8.self)
        return Data("{\n  \"hooks\": {\n    \"PreToolUse\": [\n      \(pre)\n    ],\n    \"SessionStart\": [\n      \(sess)\n    ]\n  }\n}\n".utf8)
    }

    static func install(in original: Data, layout: HookLayout,
                        replacePreToolUse: [Int], replaceSessionStart: [Int],
                        preToolUseGroup: Data, sessionStartGroup: Data) -> Data {
        var edits: [Edit] = []
        let pre = String(decoding: preToolUseGroup, as: UTF8.self)
        let sess = String(decoding: sessionStartGroup, as: UTF8.self)

        if let hooksClose = layout.hooksClose {
            var missingEvents: [String] = []
            if let preLayout = layout.preToolUse {
                edits += upsertInArray(preLayout, replacing: replacePreToolUse, with: preToolUseGroup)
            } else {
                missingEvents.append("\"PreToolUse\": [\(pre)]")
            }
            if let sessLayout = layout.sessionStart {
                edits += upsertInArray(sessLayout, replacing: replaceSessionStart, with: sessionStartGroup)
            } else {
                missingEvents.append("\"SessionStart\": [\(sess)]")
            }
            if !missingEvents.isEmpty {
                let prefix = layout.hooksHasMembers ? ",\n    " : "\n    "
                let insertAt = layout.hooksLastMemberEnd ?? hooksClose
                edits.append(Edit(range: insertAt..<insertAt, replacement: Data((prefix + missingEvents.joined(separator: ",\n    ")).utf8)))
            }
        } else {
            let prefix = layout.rootHasMembers ? ",\n  " : "\n  "
            let insertAt = layout.rootLastMemberEnd ?? layout.rootClose
            let block = "\(prefix)\"hooks\": {\n    \"PreToolUse\": [\n      \(pre)\n    ],\n    \"SessionStart\": [\n      \(sess)\n    ]\n  }"
            edits.append(Edit(range: insertAt..<insertAt, replacement: Data(block.utf8)))
        }
        return apply(original, edits)
    }

    static func remove(in original: Data, layout: HookLayout,
                       removePreToolUse: [Int], removeSessionStart: [Int]) -> Data {
        var edits: [Edit] = []
        if let preLayout = layout.preToolUse {
            edits += removeFromArray(preLayout, indices: removePreToolUse)
        }
        if let sessLayout = layout.sessionStart {
            edits += removeFromArray(sessLayout, indices: removeSessionStart)
        }
        return apply(original, edits)
    }

    private static func upsertInArray(_ array: HookEventLayout, replacing indices: [Int], with group: Data) -> [Edit] {
        let sorted = Array(Set(indices)).sorted()
        if let first = sorted.first {
            // Replace the first owned element in place and remove any extra duplicate owned elements.
            var edits = [Edit(range: array.elements[first].range, replacement: group)]
            if sorted.count > 1 {
                edits += removeFromArray(array, indices: Array(sorted.dropFirst()))
            }
            return edits
        }
        if let last = array.elements.last {
            let insertAt = last.range.upperBound
            var rep = Data(",\n      ".utf8)
            rep.append(group)
            return [Edit(range: insertAt..<insertAt, replacement: rep)]
        } else {
            let insertAt = array.closeBracket
            return [Edit(range: insertAt..<insertAt, replacement: group)]
        }
    }

    private static func removeFromArray(_ array: HookEventLayout, indices: [Int]) -> [Edit] {
        let toRemove = Set(indices)
        guard !toRemove.isEmpty else { return [] }
        let keptCount = array.elements.count - toRemove.count
        if keptCount == 0 {
            // Clear everything between `[` and `]` so we leave clean `[]` without touching outer bytes.
            return [Edit(range: (array.openBracket + 1)..<array.closeBracket, replacement: Data())]
        }
        var edits: [Edit] = []
        // For each removed element, drop its trailing comma if followed by a kept/later element, else its preceding comma.
        // Walk from left to right tracking whether a kept element has appeared before this index.
        var keptBefore = false
        for (idx, elem) in array.elements.enumerated() {
            if !toRemove.contains(idx) {
                keptBefore = true
                continue
            }
            if keptBefore, let commaBefore = elem.commaBefore {
                edits.append(Edit(range: commaBefore..<elem.range.upperBound, replacement: Data()))
            } else if let commaAfter = elem.commaAfter {
                // Consume through commaAfter (and following horizontal spaces/newline up to next element? Keep minimal: through commaAfter).
                edits.append(Edit(range: elem.range.lowerBound..<(commaAfter + 1), replacement: Data()))
            } else {
                edits.append(Edit(range: elem.range, replacement: Data()))
            }
        }
        return edits
    }

    private static func apply(_ original: Data, _ edits: [Edit]) -> Data {
        var out = original
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            out.replaceSubrange(edit.range, with: edit.replacement)
        }
        return out
    }
}
