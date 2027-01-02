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
   - `startLoadAlertEventTailer()` starts automatically on `notifications/initialized` alongside `startMemoryReviewWatcher()`. It checks `load-alert-events.jsonl` via a `stat`-only `FileSignature` (`mtime` + `size`) and reads new JSONL lines only when the file changes — zero `SystemSampler` or process-table calls.
   - Calling `configure_load_alerts(action: "unsubscribe")` stops both the evaluator (if active) and the read-only event tailer for that session.
2. **Gate active MCP rule evaluation with a non-blocking single-writer POSIX `flock` lease.**
   - `LoadAlertStore.tryAcquireEvaluatorLease()` attempts `flock(fd, LOCK_EX | LOCK_NB)` on `$CYDECK_HOME/.load-alerts-evaluator.lock`.
   - When multiple sessions call `configure_load_alerts(action: "subscribe")`, only the single lease holder runs `SystemSampler` and appends crossings to `load-alert-events.jsonl`; all other subscribed sessions stay passive and rely on their read-only event tailer.
   - If the lease holder exits or unsubscribes, the OS kernel releases `flock` immediately and another subscribed session takes over on its next tick.
3. **Evaluate enabled 6-axis rules inside `AlertWatch` when `Resource Alerts` is on.**
   - While `AlertWatch` holds the ADR 0009 / ADR 0015 single-writer lock (`writes == true`) and `load-alerts.json` has enabled rules, its 1-minute tick also evaluates those rules and appends crossings to `load-alert-events.jsonl`. When `Resource Alerts` is off, zero closed-panel scans run (`ALR-019`, `PERF-010`).

## Consequences

- Every connected MCP client receives `cydeck.load_alerts` warnings automatically whenever `CydeckMenu` (open panel, or closed panel with `Resource Alerts` on) or a leased MCP evaluator records a crossing, at near-zero idle cost (`stat` only).
- `N` subscribed MCP sessions run at most `1` active evaluator.
- `CydeckMenu` remains the preferred writer when open; standalone CLI/MCP users without the menu app can still run `action: "subscribe"` for 1.5 s evaluation without duplicating scans across sibling sessions.
