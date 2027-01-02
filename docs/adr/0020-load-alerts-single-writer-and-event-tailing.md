# ADR 0020 · Single-writer 6-axis load alert evaluation and read-only MCP event tailing

Status: Accepted on 2 January 2027
Related: [ADR 0009](0009-orphan-lineage.md), [ADR 0015](0015-resource-alerts.md), [ADR 0019](0019-agent-onboarding-and-claude-code-hooks.md)

## Context

`configure_load_alerts` and `load-alerts.json` let users and MCP agents monitor per-process threshold crossings across all 6 hardware axes (`cpu`, `memory`, `disk`, `gpu`, `network`, `power`). In `v1.26.0`, `MCPServer.startLoadAlertWatcher()` combined two distinct duties inside one task:

1. Running a 1.5 s `SystemSampler` + process-table + GPU/network scan inside the `cydeck mcp` process to evaluate rules; and
2. Reading `load-alert-events.jsonl` and forwarding new events over `notifications/message`.

Because (1) and (2) were coupled, `MCPServer` could not auto-start push delivery on `notifications/initialized` without risking `N` concurrent 1.5 s samplers across `N` connected agent sessions. Meanwhile, newly connected sessions missed all `cydeck.load_alerts` pushes written by `CydeckMenu` or another session unless they explicitly called `configure_load_alerts(action: "subscribe")`.

## Decision drivers

- Deliver `load-alert-events.jsonl` crossings automatically to every connected MCP session without requiring per-session setup.
- Guarantee at most one active MCP rule evaluator per `$CYDECK_HOME` (`O(1)` process-table scans instead of `O(N)` across `N` sessions).
- Respect `PERF-010` and `ALR-001` (zero closed-panel scans when `Resource Alerts` is off; reuse the single-writer minute check when `Resource Alerts` is on).
- Use Swift Concurrency and POSIX `flock` only (`LockLintTests`).

## Decision

1. **Split read-only event tailing from active rule evaluation in `MCPServer`.**
   - `startLoadAlertEventTailer()` starts automatically on `notifications/initialized` alongside `startMemoryReviewWatcher()`. It checks `load-alert-events.jsonl` via a `stat`-only `FileSignature` (inode, `mtime` and `size`) and reads new JSONL lines only when the file changes — zero `SystemSampler` or process-table calls.
   - Calling `configure_load_alerts(action: "unsubscribe")` stops both the evaluator (if active) and the read-only event tailer for that session.
2. **Gate active MCP rule evaluation with a non-blocking single-writer POSIX `flock` lease.**
   - `LoadAlertStore.tryAcquireEvaluatorLease()` attempts `flock(fd, LOCK_EX | LOCK_NB)` on `$CYDECK_HOME/.load-alerts-evaluator.lock`.
   - When multiple sessions call `configure_load_alerts(action: "subscribe")`, only the single lease holder runs `SystemSampler` and appends crossings to `load-alert-events.jsonl`; all other subscribed sessions stay passive and rely on their read-only event tailer.
   - If the lease holder exits or unsubscribes, the OS kernel releases `flock` immediately and another subscribed session takes over on its next tick.
3. **Evaluate enabled 6-axis rules inside `AlertWatch` when `Resource Alerts` is on.**
   - While `AlertWatch` holds the ADR 0009 / ADR 0015 single-writer lock (`writes == true`) and `load-alerts.json` has enabled rules, its 1-minute tick also evaluates those rules and appends crossings to `load-alert-events.jsonl`. CPU, disk, GPU, network and power are rates, and `SystemSampler` gives no rate for two samples more than 10 s apart. So each tick takes two samples 2 s apart and evaluates the second one. When `Resource Alerts` is off, zero closed-panel scans run (`ALR-019`, `PERF-010`).
4. **Report a process at most once in five minutes.** The open panel, the minute check and the leased session can each see the same crossing at their own next check. `LoadAlertStore.appendEvents` therefore drops an event when the same metric, threshold and process was stored less than 300 s before. This also covers a value that swings around the threshold: one process did so 76 times in 19 minutes, and each event goes to every connected session. A real second crossing within the five minutes is not reported. The ring of 100 events is the only record of this, so after 100 newer events the limit for a process ends early. For this rule to hold, an evaluator may not report late: `LoadAlertMonitor` forgets what it saw below the threshold after a pause of more than 150 s (closed panel, `Resource Alerts` off, sleep).
5. **Readers miss nothing.** After a cursor, `readEvents` returns the oldest events first. A tailer moves its cursor only past events that the output accepted. A response that holds fewer events than asked ends its cursor at the last one in it.
6. **Waits stay private.** `wait_for(condition: "load_alert")` ends on any process at the threshold, also one that was already high. It therefore writes nothing to the shared event file. With a metric of its own it also reads no shared events, because they belong to another threshold.
7. **Never overwrite rules that cannot be read.** When `load-alerts.json` is there and one of its rules cannot be decoded, no rule is evaluated, every change is refused with the path of the file, and Settings says so.
8. **The panel threshold does not take over other rules.** The panel keeps one shared rule in step with its own threshold. It changes only the rule that it wrote, never one of Settings, an agent or the CLI, and a restart does not bring back a rule that the user removed. Changing the alert in the panel writes the panel's rule again, because that is a new choice of the user.

## Consequences

- Every connected MCP client receives `cydeck.load_alerts` warnings automatically whenever `CydeckMenu` (open panel, or closed panel with `Resource Alerts` on) or a leased MCP evaluator records a crossing, at near-zero idle cost (`stat` only).
- A crossing needs one check that saw the process below the threshold, at most 150 s before. A process that is already high at its first check, or at the first check after a pause, is not reported until it falls below and rises again. With the minute check this includes a process that started and rose between two checks.
- `N` subscribed MCP sessions run at most `1` active evaluator.
- `CydeckMenu` remains the preferred writer when open; standalone CLI/MCP users without the menu app can still run `action: "subscribe"` for 1.5 s evaluation without duplicating scans across sibling sessions.
