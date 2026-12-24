# SDD 0019 · Resource Alerts

Status: Accepted. The simulator review is added with its measured values.

## Purpose

Tell the owner once when something is left over or the memory pressure stays high, keep a list while it lasts, and let agents read the same list. [ADR 0015](../adr/0015-resource-alerts.md) holds the decisions.

## Terms

- **Check**: one evaluation, 60 s after the one before. It is quiet, busy or missing.
- **Quiet**: the group used less than 5% of one core since the check before. The CPU time of a member that ended is taken from the parent that reaped it.
- **Missing**: no complete reading. A gap of more than 90 s awake time, sleep, a new writer, an unreadable table and a member with unknown CPU time make a check missing.
- **Left Group**: the processes of one ended agent process (pid and start token) in the orphan report of SDD 0013, before its 15-row limit. Agent services and background tools form their own groups.
- **Device**: one boot of one simulator device, known by the pid and start token of its `launchd_sim`. Only processes that live at the check count.
- **Review**: an item in the list. A **Listed-only Review** has a reason and causes no notification.

## Rules

| Item | Opens | Ends | Notification |
| --- | --- | --- | --- |
| Left Group | 29 of the last 30 checks are quiet, and all of the last 5 | The last process ends | Once per group |
| Left Group, listed only | After 30 checks: `agent_service`, `background_tool`, or `uses_cpu` when more than one check is busy | The last process ends, or the group becomes quiet (`uses_cpu`) | None |
| Memory pressure | At least 80% of a full 10-minute window was `warning` or `critical` | At most 10% of a full window | Once per episode, at most one per hour of awake time |

An open Left Group with 3 busy checks among the last 5 is in use again and becomes `uses_cpu`. A Device in use again leaves the list, and a later quiet time is a new Review.

## Requirements

| ID | Requirement | Check |
| --- | --- | --- |
| ALR-001 | Resource Alerts MUST be off in a fresh profile. The key is `resourceAlerts` in the app's user defaults. | Launch with an empty profile. Require no `alerts.json` and no closed-panel table read. |
| ALR-002 | Only the instance with the writer lock of ADR 0009 MUST check, write and notify. | `oneCopyChecksAndNotifiesAndTheOtherShowsItsList`, `oneCopyWritesAndTheOtherTakesOverWhenItEnds` |
| ALR-003 | A reader MUST report `unavailable` with `app_not_running`, `off`, `old_data` or `unreadable` when it cannot trust the file. It MUST NOT report an empty list then. | `readerNeverTurnsAMissingCheckIntoAnEmptyList`, `damagedFileIsUnavailableAndTheWriterReplacesIt` |
| ALR-004 | A new writer in the same boot MUST keep mutes and notification marks. A new boot MUST drop all items. | `newWriterKeepsMarksAndMutesAndCountsTheGapAsMissing`, `anotherBootDropsEverything` |
| ALR-005 | The file MUST hold the notification mark before the notification is sent. | `markIsWrittenBeforeTheNotificationAndNoFileMeansNoNotification` |
| ALR-006 | An agent program's own executable, a known background tool and the processes below them MUST NOT cause a notification. | `servicesOfAgentProgramsAndKnownToolsAreOnlyListed` |
| ALR-007 | A process without a lineage record, or below a live agent, MUST NOT open a Review. | `processesWithoutALineageRecordOrBelowALiveAgentAreSilent` |
| ALR-014 | A Device MUST NOT be reported while GestureHub says that somebody holds it, or while a debugger, a test runner or an `xcodebuild` that names it runs. A Device of Xcode Previews MUST NOT be tracked. | `heldSimulatorIsSilentAndAnUnknownLeaseIsOnlyListed`, `simulatorInATestADebuggerOrPreviewsIsSilent` |
| ALR-015 | A Device MUST only be listed, as `lease_unknown`, when GestureHub is installed and gives no complete answer. | `budgetOutputNamesTheHeldDevices` |
| ALR-008 | The pressure share MUST NOT depend on the number of samples. | `pressureShareCountsTimeNotSamplesAndNeedsAFullWindow` |
| ALR-009 | A press on an item MUST look the item up again and MUST do nothing when it is over. | `reusedPidEndsTheGroup` |
| ALR-010 | No alert, tool or hook MUST stop, release or signal anything. | Inspect the call sites. |
| ALR-011 | `get_alerts` MUST fit 4096 bytes and MUST count the rest in `omitted`. | `alertToolFitsTheResponseBudgetAndCountsTheRest` |
| ALR-012 | `cydeck alerts --hook` MUST print nothing unless a Review needs attention. Its text MUST NOT hold a name, a path or a session. | `sessionHookSpeaksOnlyWhenSomethingNeedsAReview` |
| ALR-013 | The minute check MUST keep PERF-004 and ORP-007. | `scripts/measure-cpu.swift`, closed panel, alerts on and off. |

## Trial

`open -a Cydeck --args -resourceAlertsTrial YES` starts the app without notifications. The list works. `alerts-trial.jsonl` in the data directory records each review that opened or closed, each notification that would have been sent, the numbers of quiet and valid checks and the longest quiet run.
