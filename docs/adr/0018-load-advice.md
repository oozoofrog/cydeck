# ADR 0018 · Advice before a heavy job, without a queue

Status: Accepted on 1 January 2027

## Context

Several agent sessions work on one Mac and do not know of each other. An agent that starts a heavy job, such as a build or a test suite, does not know how much load the Mac can take. Two ideas were on the table: advice about the load, and one queue in which heavy jobs of different sessions take turns while the Mac is overloaded.

Both were built and measured. The queue never left the Mac on which it was built.

## Decision

1. **Cydeck gives advice and no turns.** The agent decides. Nothing waits for a job, holds it, stops it or slows it down.
2. **`diagnose_system` with the purpose `heavy_work` gives the advice.** It already said whether the Mac is ready for a heavy job. A second tool would answer the same question in other words. `cydeck diagnose --purpose heavy_work` gives the same result.
3. **The answer holds three things:** the load of the last minute, the number of parallel jobs that fit now, and who makes the load. Who makes it is one of apps, builds, simulators and jobs of agents, with cores and memory. The requirements are in [SDD 0007](../spec/0007-preflight-hook.md).
4. **An overload is a one-minute average of CPU or used memory of 90% or more.** The average comes from the history that the menu app records. It is a caution with one parallel job. Without a recorded minute there is no average, and the number comes from the second that was just measured. The text says which one it is.
5. **`cydeck preflight` gives the same number from the recorded minute.** It has no time to measure a second. Without a recorded minute it names `diagnose_system` for the number.
6. **The instructions at connect name the moment.** An agent must learn to look before a heavy job, and only the instructions reach it before that moment ([SDD 0011](../spec/0011-instructions-priority.md)).

## Why there is no queue

One evening on a Mac with 12 cores, two hours, one sample each 15 s, builds not counted:

- Two or more sessions had a heavy job at the same time in 8.1% of the samples, about 9 minutes. 15 of the 21 overlaps were one sample long.
- A queue would have held back 0.20 cores on average, 1.7% of the Mac. The CPU was at 75% or more in 74% of the samples. All jobs of agents together had 2.5 cores on average. The rest was builds, apps, the agent programs and the system, which no queue holds back.
- A replay of the commands of nine sessions over 117 minutes gave 1.4 hours of waiting to remove 0.3 hours of overlap.

This is one evening. A day with long jobs that hold much memory, such as training, was not measured. It would be the reason to look again.

## Rejected

- **A hook that stops or delays the command of an agent.** It is a forced wait, with the same small gain as the queue.
- **An overload that ends only below 80%.** The queue needed it, so that jobs do not start and stop at the limit. That evening the one-minute average of the used memory was at 80% or more for 37% of the time and never at 90%. After one minute at 90%, such a limit would keep the advice at one job for a long time.
- **A guess from the name of a command.** On one day, 3,400 of 8,927 commands were heavy by their name, and 63% of those ended within 5 s. The agent knows its job better.

## Consequences

- In a trial each session of an agent got the same task, a parameter sweep with a free number of jobs, under the load that the Mac really had. A session followed when it started with at most the number that it got:

  | Agent | Text before this decision | This text |
  | --- | --- | --- |
  | Claude Code | 0 of 5 looked, 4 to 8 jobs | 8 of 8 looked and followed (3 with the final text, 5 with the advice in a later line) |
  | Codex 0.180.0 | 0 of 5 looked, 2 to 6 jobs | 5 of 5 looked and followed |
  | Antigravity CLI 1.6.7 | 1 of 5 looked, 3 to 6 jobs | 3 of 5 looked and followed, the other two used 8 jobs |

  Codex shows its model only the first line of the instructions. With the advice in a later line none of five looked. Antigravity puts the instructions in a file that the model opens only when it wants to. The three sessions that opened it looked, and the other two never opened it. The server can do nothing about that.
- The number is a proposal: the free cores of the last minute, half of them with memory pressure `warning`, and one job on an overload or with memory pressure `critical`.
- Two agents that ask at the same moment get the same number and can both start.
- Processes of other users, such as system services, are in no group. The sum of the four groups is therefore smaller than the CPU share.
- The jobs of an agent program without a connected Cydeck server count as apps.
- A build that runs in a general tool, such as `npm run build` in `node`, counts as a job of an agent and not as a build.
