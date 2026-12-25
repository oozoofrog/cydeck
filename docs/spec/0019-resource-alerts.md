# SDD 0019 · Resource Alerts

Status: Accepted

## Purpose

Tell the owner once when something is left over or the memory pressure stays high, keep a list while it lasts, and let agents read the same list. [ADR 0015](../adr/0015-resource-alerts.md) holds the decisions.

## Terms

- **Check**: one evaluation, 60 s after the one before. It is quiet, busy or missing. A Device with a debugger, a test runner or an `xcodebuild` that names it is busy, whatever its CPU use is.
- **Quiet**: the group used less than 5% of one core, or a Device less than 20%, since the check before. The CPU time of a member that ended is taken from the parent that reaped it.
- **Missing**: no complete reading. A gap of more than 90 s awake time, sleep, a new writer, an unreadable table and a member with unknown CPU time make a check missing.
- **Left Group**: the processes of one ended agent process (pid and start token) in the orphan report of SDD 0013, before its 15-row limit. Agent services and background tools form their own groups.
- **Device**: one boot of one simulator device, known by the pid and start token of its `launchd_sim`. Only processes that live at the check count.
- **Duration**: the time that a Device was quiet or the memory pressure was high. It counts awake time only (`awakeSeconds`). The end of a session and the start of a device are points in time and use the wall clock.
- **Review**: an item in the list. A **Listed-only Review** has a reason and causes no notification.

## Rules

| Item | Opens | Ends | Notification |
| --- | --- | --- | --- |
| Left Group | 29 of the last 30 checks are quiet, and all of the last 5 | The last process ends | Once per group |
| Left Group, listed only | After 30 checks: `agent_service`, `background_tool`, or `uses_cpu` when more than one check is busy | The last process ends, or the group becomes quiet (`uses_cpu`) | None |
| Device | 114 of the last 120 checks are quiet, and all of the last 15. GestureHub then answers that nobody holds it | The device shuts down, or 3 of the last 5 checks are busy | Once per quiet time |
| Device, listed only | The same, but GestureHub gives no complete answer: `lease_unknown` | The same | None |
| Memory pressure | At least 80% of a full 10-minute window was `warning` or `critical` | At most 10% of a full window, or the window starts again, or 10 minutes without a reading | Once per episode, at most one per hour of awake time |

An open Left Group with 3 busy checks among the last 5 is in use again and becomes `uses_cpu`. A Device in use again leaves the list, and a later quiet time is a new Review.

The pressure window starts again when the app starts, after sleep, and when the clock changes (wall time and awake time differ by 5 s or more between two readings). Readings from before that time do not count, and an open Review ends, because nobody knows what the pressure was in between. The limit of one notification per hour stays. A shorter stall leaves the window incomplete and the Review open.

## Requirements

| ID | Requirement | Check |
| --- | --- | --- |
| ALR-001 | Resource Alerts MUST be off in a fresh profile. The key is `resourceAlerts` in the app's user defaults. | Launch with an empty profile. Require no `alerts.json` and no closed-panel table read. |
| ALR-002 | Only the instance with the writer lock of ADR 0009 MUST check, write and notify. | `oneCopyChecksAndNotifiesAndTheOtherShowsItsList`, `oneCopyWritesAndTheOtherTakesOverWhenItEnds` |
| ALR-003 | A reader MUST report `unavailable` with `app_not_running`, `off`, `old_data` or `unreadable` when it cannot trust the file. It MUST NOT report an empty list then. A check that could not read the process table or the lineage store MUST be `incomplete` with `check_failed`, and a result that could not be written MUST show as not known in the menu. | `checkThatCannotReadEverythingIsNeverAnEmptyList`, `resultThatCannotBeWrittenIsNotAnAllClear`, `readerNeverTurnsAMissingCheckIntoAnEmptyList`, `damagedFileIsUnavailableAndTheWriterReplacesIt` |
| ALR-004 | A new writer in the same boot MUST keep mutes and notification marks. A new boot MUST drop all items. | `newWriterKeepsMarksAndMutesAndCountsTheGapAsMissing`, `anotherBootDropsEverything` |
| ALR-005 | The file MUST hold the notification mark before the notification is sent. | `markIsWrittenBeforeTheNotificationAndNoFileMeansNoNotification` |
| ALR-006 | An agent program's own executable, a known background tool and the processes below them MUST NOT cause a notification. | `servicesOfAgentProgramsAndKnownToolsAreOnlyListed` |
| ALR-007 | A process without a lineage record, or below a live agent, MUST NOT open a Review. | `processesWithoutALineageRecordOrBelowALiveAgentAreSilent` |
| ALR-014 | A Device MUST NOT be reported while GestureHub says that somebody holds it, or while a debugger, a test runner or an `xcodebuild` that names it runs. A Device of Xcode Previews MUST NOT be tracked. | `heldSimulatorIsSilentAndAnUnknownLeaseIsOnlyListed`, `simulatorInATestADebuggerOrPreviewsIsSilent` |
| ALR-016 | The rule MUST report the measured idle Device once and MUST NOT take its background work for a use. | `measuredIdleSimulatorIsReportedOnceAndStaysInTheList` |
| ALR-015 | A Device MUST only be listed, as `lease_unknown`, when GestureHub is installed and gives no complete answer. | `budgetOutputNamesTheHeldDevices` |
| ALR-008 | The pressure share MUST NOT depend on the number of samples. | `pressureShareCountsTimeNotSamplesAndNeedsAFullWindow` |
| ALR-009 | A press on an item MUST look the item up again and MUST do nothing when it is over. This also applies to a copy that only reads. | `reusedPidEndsTheGroup`, `oneCopyChecksAndNotifiesAndTheOtherShowsItsList` |
| ALR-010 | No alert, tool or hook MUST stop, release or signal anything. | Inspect the call sites. |
| ALR-011 | `get_alerts` MUST fit 4096 bytes and MUST count the rest in `omitted`. | `alertToolFitsTheResponseBudgetAndCountsTheRest` |
| ALR-012 | `cydeck alerts --hook` MUST print nothing unless a Review needs attention or a check that should work does not (`check_failed`, `old_data`, `unreadable`). Its text MUST NOT hold a name, a path or a session. | `sessionHookSpeaksOnlyWhenSomethingNeedsAReview` |
| ALR-017 | A shown Duration MUST NOT count sleep. A Review of the memory pressure MUST end when the window starts again. | `openMemoryReviewEndsWithTheReadingsThatOpenedIt`, `idleSimulatorIsReportedOnceAfterTwoHoursAndTheAnswerOfGestureHub` |
| ALR-018 | One question to GestureHub MUST run at a time. Switching off MUST cancel it, and its answer MUST NOT count later. | `gestureHubIsAskedOneAtATimeAndAnOldAnswerIsDropped` |
| ALR-019 | With the switch off the app MUST NOT wake for the alerts. | `withTheSwitchOffTheAppMakesNoWatchAndSendsNoReading` |
| ALR-013 | The minute check MUST keep PERF-004 and ORP-007. | `scripts/measure-cpu.swift`, closed panel, alerts on and off. |

## Measurement

One iPhone 18 Pro with iOS 27.3 was booted without the Simulator app on 24 December 2026, on macOS 27.3. Nobody used it. The counters of all its processes were read once a minute for 117 minutes. The first six minutes after the start used 11% to 127% of one core and are not in the table.

| Limit | Minutes at or above the limit |
| --- | --- |
| 5% | 27 of 111 |
| 7.5% | 15 of 111 |
| 10% | 9 of 111 |
| 15% | 5 of 111 |
| 20% | 1 of 111 |

The median was 3.04% and the highest value 25.63%. Processes that ended used about 5% more in each minute, because some daemons end and start again without end. The rule therefore counts living processes only.

The rule allows 6 busy checks in 120, and it ends a Review when 3 of the last 5 checks are busy. With 10%, this device had 9 busy checks and no Review. With 15%, background work from 22:22 to 22:25 would have ended a Review and caused a second notification. 20% is the lowest of these limits that keeps both rules.

A device in use was not measured. A use below 20% of one core for two hours looks the same as no use, and the review says "low CPU" for that reason. The trial shows whether the limit is right.

## Trial

`defaults write com.oozoofrog.cydeck resourceAlertsTrial -bool YES` before the start of the app keeps all notifications back. The value stays after a restart of the app or the Mac. `defaults delete com.oozoofrog.cydeck resourceAlertsTrial` ends the trial at the next start. The list works during the trial. `alerts-trial.jsonl` in the data directory records each review that opened or closed, each notification that would have been sent, the numbers of quiet and valid checks and the longest quiet run. Each hour it adds a line for every tracked item. `reasons` counts the checks of the last hour that were busy by `cpu`, `debugger`, `test runner` or `xcodebuild`, and the quiet checks of a device that GestureHub called `held`. GestureHub is only asked about a device that would be reported, so `held` starts after two quiet hours. The log ends at 1 MiB with the line `log_full`.

## Log beside notifications

`defaults write com.oozoofrog.cydeck resourceAlertsLog -bool YES` before the start of the app writes the same `alerts-trial.jsonl` while notifications go out. It is off by default. The trial setting keeps its meaning: when it is on, no notification goes out, with or without this setting.

These lines follow an `opened` line:

| Line | Meaning |
| --- | --- |
| `notified`, `refused` | macOS accepted the notification, or refused it. After `refused` no hour starts and no answer counts. |
| `shown`, `muted` | The person used this action, in the notification or in the status menu, while the item was still there. A press on the notification itself is `shown`. |
| `too_late` | The person used one of these actions after the last process or the device was gone. |
| `dismissed` | The person closed the notification. The app only asks macOS for this with this setting. |
| `used_again` | Left processes work again after the notification. Later lines of the item hold `usedAgain`, so `gone` after new work does not look like a right alert. |
| `hour_after` | The item is still in the list after 60 checks. |
| `closed` | The item left the list. `end` is `gone`, `used`, `held`, `pressure_low`, `readings_lost` or `off`. |

After a notification, `reasons` counts only the checks since then, with the check that closed the item. `openMinutes` does not count sleep. `notified` is false in the lines of an item that never had a notification, for example when the person uses the menu for an item that is only listed. `answers` holds everything that the person did since the notification, each answer once. An empty list means nothing.

When the switch goes off, the app removes the actions and all notifications of the alerts.

The app cannot see these things:

- Whether macOS showed the banner, for example during a Focus, and whether the person read it.
- A banner that went away by itself or that the person pushed away. macOS reports only an explicit dismissal.
- Who ended a process or shut a device down. `gone` covers the person, an agent and a normal end.
- Work of a left process between its last check and its end.
- A GestureHub session that starts and ends between two questions, which are five minutes apart, and a use below 20% of one core.
- A new boot of the same device. It is a new item.

The log has these limits:

- The answers and the hour live in memory. After a new start of the app the item has no `hour_after` and no `used_again` line, and its later lines have no `answers`.
- With two open copies of the app, only the copy that checks writes the log. An action that macOS gives to the other copy is not in it. The switch of one copy also removes the actions and notifications of the other.
- The log opens its file by path and follows a symbolic link. The data directory is readable and writable only for the user.
