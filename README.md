# Codex Computer Use Recovery

When Computer Use holds on to screen captures, WindowServer can grow until
the Mac runs out of memory. This independent macOS utility checks how much
capture memory belongs to OpenAI’s Computer Use helper. If the helper appears
idle and crosses a limit, the utility asks it to quit. Codex can start a fresh
helper on demand. See [Codex issue #48739](https://github.com/openai/codex/issues/48739).

> **This can interrupt Computer Use in any open chat.** macOS activity records
> can arrive late or go missing, and an operation can start during the final
> check. Try the read-only preview before enabling automatic recovery.

## Compatibility

- The recovery program targets macOS 13 or later on Apple silicon and Intel.
  Build with Xcode or Command Line Tools containing Apple Swift 5.7 or later
  and a matching macOS SDK. No third-party packages or administrator access
  are needed. Run as the signed-in user without `sudo`.
- Recovery requires a compatible, OpenAI-signed `SkyComputerUseService`.
  The helper builds inspected on Apple silicon require macOS 14.4 or later.
  Check your app’s own system requirements before installing.
- macOS must provide `IOSDebug` and compatible unified logs. The installer
  checks tool availability and probes log support before replacing a job.
  System output and helper layouts may change with OS or app updates.

The tests ran on Apple silicon with macOS 27.3.1 and Apple Swift 6.4.4. The
Intel executable was tested under Rosetta. Native Intel hardware, older macOS
versions and the oldest accepted Swift compiler remain unverified.

## Preview without installing

```sh
git clone https://github.com/mep-um/codex-computer-use-recovery.git
cd codex-computer-use-recovery
./manage.sh preflight
.build/recovery check
```

Preflight builds a native executable and checks macOS tools. The preview
reads current state and available activity history. It never signals an app,
posts a notification or loads a background job.

| Preview result | Meaning |
| --- | --- |
| `helperAbsent` | No helper is running. Try again after using Computer Use. |
| `blocked=belowThreshold` | Capture memory is below the applicable limit. |
| `blocked=operationActive` or `blocked=recentAction` | Wait until Computer Use is idle. |
| `blocked=activityUnavailable` | There is insufficient evidence of a completed operation. |
| `unavailable=helperUnavailable` | The helper is ambiguous or its identity could not be verified. |
| `wouldTerminate` | The helper passed the preview checks. No signal was sent. |

By default the program recognizes the helper under `~/.codex/computer-use`
and the bundled helper in ChatGPT.app or Codex.app under `/Applications` or
`~/Applications`. If you use a custom Codex directory, export an absolute
`CODEX_HOME` before previewing and installing. The installer saves this path
in the per-user LaunchAgent configuration. To ensure startup at login, the
installer requires `HOME` to match the signed-in account’s home directory.

## Enable automatic recovery

```sh
./manage.sh install
./manage.sh status
```

Installation starts **Codex Computer Use Recovery** immediately and at each
GUI login. Status shows the job state, a fresh preview and recent log entries.

| Limit | Default share of physical RAM | Effect |
| --- | ---: | --- |
| Routine | 15% | Attempt recovery once the helper is idle. |
| Priority | 30% | Also warn if recovery is blocked. |
| Pressure floor | 5% | Use priority handling during a macOS memory warning or critical pressure. |

To customize, run `./manage.sh install 20 35 8` for 20%, 35% and 8% respectively.
Use whole percentages with `1 ≤ floor ≤ routine < priority ≤ 100`. To update,
review the new source and rerun install with your preferred limits and
`CODEX_HOME`. Omitting the numbers restores the defaults.

Run `./manage.sh uninstall` to stop the job and remove its executable,
LaunchAgent configuration and recovery log.

## How it works

The agent responds to startup, memory pressure changes, wake, session
activation, screen unlock and Computer Use activity. If Agent Awake is
installed, changes to its turn directory can also trigger checks. There is
no periodic polling. The agent never reads or modifies turn files.

It counts unique `CaptureSurface` allocations attributed to the helper by
`IOSDebug`. These bytes can differ from resident memory or the amount that
will be freed. Before sending a single `SIGTERM`, it checks the helper’s path,
OpenAI signature, owner, PID and start time. It requires an unlocked console,
no conflicting capture assertion, a completed operation, no known open
operation and at least 12 seconds of quiet. It rechecks eligibility before
acting. It never targets WindowServer, ChatGPT, Codex or Agent Awake.

Three seconds later, `exitedAttributionDropped` means the helper exited and
the next measurement found fewer bytes attributed to Computer Use. Total
system memory can still be high. Recovery cannot prevent every crash.

## Privacy and testing

Processing stays local. The private log at
`~/Library/Application Support/CodexComputerUseRecovery/recovery.log` holds
up to 128 KiB of timestamps, counts, limits and outcomes. It contains no
screenshots, action text or raw system logs. When reporting a problem, share
only the relevant result and remove personal details.

Run `./build.sh test` for parser, threshold and safety tests. Signal tests
use disposable test processes. Use `./manage.sh package` to inspect the
LaunchAgent plist under `.build` without installing. To build both processor
architectures in one file, run `./build.sh universal` and look for
`.build/recovery-universal`.

[MIT License](LICENSE) © 2026 Mike Mepham
