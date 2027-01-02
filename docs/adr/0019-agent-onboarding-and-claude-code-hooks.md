# ADR 0019 · Agent onboarding and opt-in Claude Code hook registration

Status: Accepted on 2 January 2027
Related: [SDD 0007](../spec/0007-preflight-hook.md), [SDD 0019](../spec/0019-resource-alerts.md), [ADR 0009](0009-orphan-lineage.md), [ADR 0015](0015-resource-alerts.md), [ADR 0016](0016-settings-window.md), [ADR 0018](0018-load-advice.md)

## Context

Cydeck connects to AI coding agents through a stdio MCP server registered by `cydeck install` or the **AGT** screen (`CydeckCore/AgentRegistration.swift`). Registration guarantees **G1–G4** protect user configurations by editing only the `mcpServers.cydeck` entry (or invoking the agent's own CLI for Claude Code and Codex) after taking a byte-exact backup.

Empirical testing in [ADR 0018](0018-load-advice.md) showed that MCP `instructions` alone achieves high compliance for `diagnose_system(purpose: "heavy_work")` without hooks (8/8 Claude Code, 5/5 Codex 0.180.0, 3/5 Antigravity CLI). However, end-to-end onboarding still leaves four concrete gaps:

1. **Silent CLI completion and limited status visibility.** `cydeck install` prints only `registered; backup: ...` without reminding the user to start a new session, launch `Cydeck.app`, or consider optional hooks and **Resource Alerts**. `cydeck status` reports only MCP entries, omitting app running state, Resource Alerts state, and active 6-axis load rules.
2. **Incomplete manual hook snippets and a `SessionStart` mismatch.** `cydeck setup` prints hooks only for Claude Code (without naming `~/.claude/settings.json` or covering `codex` and `antigravity` `SessionStart` hooks). Meanwhile, `CydeckCLI/AlertsCommand.swift` loads 6-axis `loadAlerts` into `AlertReport`, yet `AlertReport.hookOutput(for:)` (`CydeckCore/Alerts.swift`) ignores them.
3. **Unactionable agent recovery hints and `configure_load_alerts` push ambiguity.** `get_alerts` reports `state: "unavailable", reason: "off"` without naming where the user can enable **Resource Alerts** (`Settings › Alerts`). Calling `configure_load_alerts(action: "set")` without `subscribe: true` gives no `note` that `notifications/message` pushes remain inactive, and `README.md` overstates automatic delivery.
4. **No opt-in automated hook registration for Claude Code.** [SDD 0007](../spec/0007-preflight-hook.md) anticipates `cydeck install claude-code --hooks` and `cydeck uninstall claude-code --hooks` (`PRE-034`–`PRE-039`), but requires an ADR extending registration guarantees **G1–G4** to Claude Code's settings file before implementation.

## Decision drivers

- Preserve **G1–G4** (byte-exact preservation outside Cydeck's own entries, unambiguous ownership, mandatory byte-exact backups, atomic rollback/reporting).
- Preserve **ALR-001 / ALR-019 / PERF-010** (`Resource Alerts` stays opt-in and off in fresh profiles; zero closed-panel scans when off).
- Preserve **ADR 0014 / ADR 0016 / ADR 0017** (no SwiftUI modals in the panel, no controls on the DEM board, no truncation in DEM's `219 × 18 pt` notice bar or CYDECK's 320/380 pt layouts across 11 locales).
- Preserve **SDD 0011** (512-char routing prefix and 768-byte ceiling on `MCPServer.instructions`) and `get_health`'s read-only, advice-free schema.
- Avoid `N×` background process-table scans across `N` connected MCP sessions.
- Keep hook automation strictly opt-in and restricted to formats verified on disk (`PRE-039`).

## Considered options

| Option | Trade-off |
| --- | --- |
| **A. Auto-enable `Resource Alerts` and inject hooks during plain `cydeck install`** | Violates `ALR-001`, `ALR-019`, `PERF-010`, `G1`, and `PRE-034`/`PRE-039`. Triggers unsolicited closed-panel scanning, notification prompts, and edits to `~/.claude/settings.json` without explicit consent. **Rejected.** |
| **B. Keep hooks purely manual (`cydeck setup` only) and improve CLI/agent/Settings guidance (Phase 1–2 only)** | Zero risk to `~/.claude/settings.json`. Leaves Claude Code users with manual JSON editing into a 10+ event `settings.json` file. |
| **C. Phased onboarding: CLI/agent/hook-bug fixes (Phase 1) + Settings Alerts clarity/add-rule (Phase 2) + opt-in `cydeck install claude-code --hooks` with extended G1–G4 (Phase 3A)** | Fixes immediate friction and bugs with zero ADR conflicts first, keeps `Resource Alerts` opt-in, and delivers byte-exact, backed-up Claude Code hook management under explicit `--hooks` consent without touching unverified Codex/Antigravity schemas. **Chosen.** |

## Decision

### 1. Keep `Resource Alerts` opt-in and improve discovery at existing seams (Phase 1 & 2)

1. **`cydeck install` and `cydeck status` (text mode).** After a successful `cydeck install`, print concise next-step lines: start a new agent session (or restart Claude Desktop), launch `Cydeck.app` if not running (needed for history and `heavy_work` 1-minute averages), and point to `cydeck setup` and **Settings › Alerts**. Append a read-only readiness summary (`app`, `resource-alerts`, `load-rules`) to `cydeck status` text output while keeping `--json` backwards-compatible.
2. **`cydeck setup [AGENT]`.** Accept an optional agent filter. Print the target file path (`~/.claude/settings.json`) for Claude Code hooks, include verified `SessionStart` snippets for `codex` and `antigravity`, broaden the Claude Code `PreToolUse` snippet to the agreed heavy-command patterns, and note that `SessionStart` resource reviews require **Resource Alerts**.
3. **Actionable agent hints without breaking `instructions` or `get_health`.**
   - In `AlertReport.summaryLine` (`CydeckCore/Alerts.swift`), when `reason == .off`, append one sentence naming `Cydeck Settings › Alerts › Resource Alerts` (keeping `state: "unavailable"`, `reason: "off"` unchanged per `ALR-003`).
   - In `configure_load_alerts(action: "set")`, when `!loadAlertSubscribed`, set `note` explaining that the rule is saved and who evaluates it. Since [ADR 0020](0020-load-alerts-single-writer-and-event-tailing.md) every session gets the events of other evaluators without a subscription; `action: "subscribe"` (or `subscribe: true`) makes this session an evaluator.
   - Align `README.md` with actual `subscribe`/`unsubscribe` behavior and closed-panel evaluation limits.
   - Do **not** expand `MCPServer.instructions` past its 512/768-byte budgets or add advice to `get_health`.
4. **`cydeck alerts --hook` 6-axis load alert parity.** Extend `AlertReport.hookOutput(for:)` to include a count-only summary when `loadAlerts` events of the last hour exist (e.g. `"Cydeck: N load alert event(s) recorded in the last hour on this Mac. Use get_alerts for details."`), omitting process names, paths, and sessions (`ALR-012`) and preserving Antigravity's strict `injectSteps` schema.
5. **Settings › Alerts clarity (Phase 2).** In `SettingsWindow.swift` (ADR 0016), clarify the three alert sections (background Resource Alerts, open-panel Threshold, shared 6-axis Load Rules) and add an inline `+ Add Rule` control for 6-axis rules across all 11 locales. Keep the **AGT** panel and **DEM** board free of onboarding modals or longer notice strings.

### 2. Extend Guarantees G1–G4 to Claude Code `settings.json` for opt-in `--hooks` (Phase 3A)

Provide `cydeck install claude-code --hooks` and `cydeck uninstall claude-code --hooks` (`PRE-034`–`PRE-039`). Plain `cydeck install claude-code` (without `--hooks`) and GUI **AGT → Connect** continue to manage only the MCP server entry.

#### Target file resolution
- When `CLAUDE_CONFIG_DIR` is unset or empty: `$HOME/.claude/settings.json`.
- When `CLAUDE_CONFIG_DIR` is set (resolved once against the initial working directory, per `RegistrationEnvironment.pathVariables`): `$CLAUDE_CONFIG_DIR/settings.json`.
- Contrast with MCP registration (`$HOME/.claude.json` vs `$CLAUDE_CONFIG_DIR/.claude.json`); both paths MUST be verified against live Claude Code behavior before accepting this ADR.

#### G1 (Byte-exact textual scope on `settings.json`)
- Cydeck edits `settings.json` textually through a dedicated `HookJSONEditor` (sharing `OwnedDirectory`, `FileLock`, `BackupStore`, and strict JSON/comment/duplicate-key rejection from `CydeckCore/RegistrationFiles.swift`).
- Cydeck MUST NOT modify or reformat any top-level key other than `hooks`, any event array other than `hooks.PreToolUse` and `hooks.SessionStart`, or any user-owned matcher-group object inside those arrays.
- Cydeck inserts and manages **standalone Cydeck-only matcher-group objects** appended to `hooks.PreToolUse` and `hooks.SessionStart`:
  - `PreToolUse` group: `{"matcher":"Bash","hooks":[ ... ]}` containing one command handler per default heavy-command `if` pattern (`PRE-037`).
  - `SessionStart` group: `{"hooks":[{"type":"command","command":"'<abs-cydeck>' alerts --hook claude-code","timeout":10}]}`.
  - Every handler carries `"timeout": 10`, so a hook that hangs cannot hold a session.
- Cydeck MUST NEVER merge handlers into a user-owned matcher group. Every byte of existing sibling matcher groups remains identical (`PRE-035`).
- On `uninstall --hooks`, Cydeck removes its standalone matcher-group element(s) cleanly (including only the separating comma/whitespace). If a `PreToolUse` or `SessionStart` array becomes empty, Cydeck MAY leave `[]` rather than deleting surrounding `hooks` keys to minimize byte diff.

#### G2 (Unambiguous ownership and conflict handling)
- A hook handler object is **Cydeck-owned** iff:
  1. `type == "command"`, its keys are exactly the ones Cydeck writes (`type`, `command`, `timeout`, and `if` in `PreToolUse`), and `timeout` has Cydeck's value;
  2. `command` parses cleanly via POSIX single-quote unquoting into `[binaryPath, "preflight", "--agent", "claude-code"]` (in `PreToolUse`) or `[binaryPath, "alerts", "--hook", "claude-code"]` (in `SessionStart`);
  3. `binaryPath` contains no NUL and resolves via `realpath` to either the running `cydeck` binary or a `cydeck` binary inside a `com.oozoofrog.cydeck` bundle (`AgentRegistrar.isOurBundleBinary`), or it is an absolute `…/Cydeck.app/Contents/MacOS/cydeck` path where nothing exists any more (the app was moved or deleted, and the hook fails at every call).
- A matcher-group object is **Cydeck-owned** iff **every** handler in it is Cydeck-owned and the group as a whole is the one Cydeck writes: the `Bash` matcher with exactly the default pattern list in its order for `PreToolUse`, one handler without a matcher for `SessionStart`. A pattern that the user added, removed or changed makes the group the user's.
- **Mixed or customized groups**:
  - If a Cydeck command appears inside a user matcher group alongside non-Cydeck sibling handlers, or its group carries user-edited fields, patterns or arguments, Cydeck classifies it as a **custom hook conflict** (`nameConflict` with full SHA-256 fingerprint of the matching handler bytes) and refuses to overwrite or delete it without explicit `--replace <fingerprint>`.
  - Ambiguous JSON (comments, trailing commas, duplicate keys in root / `hooks` / `PreToolUse` / `SessionStart`, non-object `hooks`, non-array event entries) returns `check_failed` and leaves the file untouched.
- **Path drift**: When a Cydeck-owned matcher group points to an older/moved `Cydeck.app` bundle binary, `cydeck install claude-code --hooks` updates only the Cydeck-owned group's bytes to the current binary path (reported as `updated`).

#### G3 (Mandatory byte-exact backup and locking)
- Serialize edits with a dedicated lock `$CYDECK_HOME/locks/claude-code-hooks.lock` (`O_NOFOLLOW`, user-owned directory, mode `0700`).
- Before writing any change, save a byte-exact backup of `settings.json` to `$CYDECK_HOME/backups/claude-code-hooks/` using `BackupStore` (`manifest.jsonl`, SHA-256 verified pruning, mode `0600`, max 5 backups, `PRE-036`).

#### G4 (Atomic write, verification, and failure reporting)
- Write via same-directory temp file (`O_CREAT | O_EXCL | O_NOFOLLOW`, preserving the mode, group, access list and extended attributes of an existing file, or `0600` for a newly created `settings.json`), `fsync`, and atomic `rename`.
- Re-inspect after commit; if inspection fails, restore the backup or report the exact resulting state and backup path.

#### Default `PreToolUse` heavy-command `if` pattern list (`PRE-037`)
The proposed default `if` filters inside Cydeck's standalone `Bash` matcher group are:
- `Bash(xcodebuild *)`
- `Bash(swift build*)`, `Bash(swift test*)`
- `Bash(cargo build*)`, `Bash(cargo test*)`
- `Bash(npm run build*)`, `Bash(pnpm build*)`
- `Bash(gradle*)`, `Bash(./gradlew*)`
- `Bash(make*)`

Verified empirically on Claude Code `2.1.358` (2 January 2027):
1. A single `{"matcher":"Bash","hooks":[...]}` group with three handlers carrying distinct `if` filters (`Bash(echo alpha*)`, `Bash(echo beta*)`, `Bash(xcodebuild *)`) executed only the matching `Bash(echo alpha*)` handler when running `echo alpha_test_123` (zero false matches or duplicates).
2. Setting `CLAUDE_CONFIG_DIR=<tmp>` caused Claude Code to load `<tmp>/settings.json` and execute its `SessionStart` hook.

#### Non-Claude targets (`PRE-039`)
- `cydeck install <target> --hooks` and `cydeck uninstall <target> --hooks` for `codex`, `antigravity`, `claude-desktop`, `cursor`, and `all` MUST exit with status `1`, leave all configs untouched, and explain that automated hook registration is supported only for `claude-code` (pointing `codex`/`antigravity` users to `cydeck setup`).

### 3. Explicit deferral: 6-axis load alert auto-push (Phase 3B)

Auto-starting `MCPServer.startLoadAlertWatcher()` on `notifications/initialized` is **rejected** under its current design because it runs a 1.5 s `SystemSampler` + process-table + GPU/network scan inside every connected MCP server process. Any future automatic 6-axis load alert push requires a separate ADR splitting evaluation (single writer) from notification delivery (read-only tail of `load-alert-events.jsonl`).

## Consequences

- **Phase 1** immediately closes the biggest onboarding dead-ends and fixes the `alerts --hook` and `configure_load_alerts` guidance gaps with zero ADR conflicts and zero localization churn.
- **Phase 2** keeps all alert settings unified in `SettingsWindow` (ADR 0016) while leaving CYDECK and DEM panels untouched.
- **Phase 3A** requires a new array-aware textual JSON splicer (`HookJSONEditor`) in `CydeckCore` rather than overloading `JSONConfigEditor` (which stays focused on `mcpServers.cydeck`).
- **Residual risk** matches `AgentRegistration.swift`: concurrent writes to `~/.claude/settings.json` by Claude Code or third-party plugins during the millisecond window between final verification and atomic rename cannot be prevented by Cydeck's private lock file; the pre-edit backup in `$CYDECK_HOME/backups/claude-code-hooks/` mitigates recovery. The temporary file is created empty and gets the access list of the original before its content. In a folder whose own access list gives other users inherited access, another user could open the empty file in that moment.
