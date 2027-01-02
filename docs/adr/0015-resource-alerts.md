# ADR 0015 · Resource alerts from one writer, on time, without actions

Status: Accepted on 24 December 2026

## Context

Agent sessions leave processes and simulators behind, and heavy work can keep the memory pressure high for a long time. Cydeck shows these facts only while somebody looks at the panel. The owner wants to be told, also with a closed panel, and wants agents to learn about it at the start of a session. Several copies of the app can run at once, and the MCP server and the CLI are separate processes.

## Decision

1. **One app instance checks once a minute and writes `alerts.json`.** It is the instance that holds the writer lock of the Lineage Recorder (ADR 0009). There is no second lock. The alert loop runs on the timeline of the recorder and takes the lock also when nothing is recorded. All other processes only read the file.
2. **A reader trusts the file only when** the boot matches, the writer lives, the reviews are on and the last check is at most three minutes of awake time old. Everything else is `unavailable` with a reason. It is never an empty list. A check that could not read everything is `incomplete`.
3. **The rules use a share of checks plus a quiet end,** not "every check" and not a mean. An idle group works in short bursts. "Every check" fails at one burst, and a mean hides a short intense use. A missing check is not a quiet check.
4. **Memory pressure is counted by time.** A reading holds until the next one, at most 5 s. The window has 20 bins of 30 s, and a bin with a gap makes the window incomplete. A start of the app, sleep and a changed clock start a new window and end an open review. The number of samples has no effect, because the app samples faster while the HUD is open.
5. **A simulator is judged by the CPU of its living processes, behind one small type** (`SimulatorFacts`). An idle device restarts some daemons without end, so the time of ended processes does not count. A debugger, a test runner, a live `xcodebuild` that names the device, or a device of Xcode Previews keeps it silent. GestureHub is asked who holds the device directly before a report. If it cannot say, the device is only listed. GestureHub's own record of the last use can replace the CPU reading later.
6. **A notification is marked in the file before it is sent.** A crash can lose one notification, but it cannot repeat one.
7. **Cydeck reports and does nothing else.** It says what it saw, with the source, and not what a person or a session intended. No alert stops, releases or signals anything. The Quit button of the orphan list keeps its own dialog and rechecks (SDD 0013).
8. **Agents get a read-only tool and one line at the start of a session.** The hook omits identifiers. Connected MCP sessions also receive a warning when a single process has a large footprint. Clients can hide log messages, so the tool and hook remain available.
9. **A process footprint is independent of system pressure.** The minute check reads `ri_phys_footprint` for the current user. A PID and start token open one review at 50% of physical memory, even on the first observation. It ends below 40% or on exit. The gap keeps small fluctuations from repeating notifications. The live diagnosis uses the same opening threshold.

## Specification amendments

| Requirement | Amendment |
| --- | --- |
| SDD 0001 PERF-010 | Adds the minute check of SDD 0019 as a second exception while Resource Alerts are on. |
| ADR 0009, Active Recording | Resource Alerts turn Closed-Panel Recording on while they are on. The stored setting does not change. The minute check may read the process table without an Exposed Host. |
| SDD 0011 | Four labels of the MCP instructions are shorter, so that the names of all tools stay within the first 512 characters. |

## Consequences

- The reviews need the app. Without it the tool says `app_not_running`.
- A copy of the app from before this decision can hold the writer lock without checking. The menu then says that another copy is checking, and shows no list.
- The minute check adds one process table read, one read of the lineage store and footprint counters for current-user processes. While a quiet device is there, it also runs `gesturectl budget` every five minutes. The recorder runs with a closed panel, with the limit of ORP-007.
- A connected session reads the validated review file every 15 seconds and sends each open process memory episode once. It never scans the process table for these notifications.
