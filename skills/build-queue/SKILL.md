---
name: build-queue
description: Queue heavy builds and tests so parallel agents share one machine; whole-machine jobs run alone with --solo. Use before xcodebuild, swift build, gradle, cargo, expo run, a full test suite, a simulator run or a benchmark, when several agents share one Mac, or when builds are slow or fight over simulators.
---

# Build queue

Two heavy jobs run at once across every repo, worktree and agent, and a third joins when memory is free (`BUILD_QUEUE_SLOTS` changes the number). Default to plain `build-queue <cmd>`. Treat `--solo` as a last resort, because it drains and locks every slot on the machine. Everything else runs unwrapped.

Works on macOS (`/usr/bin/lockf`) and Linux (`flock`). If `build-queue` is not on PATH, the copy that ships with this skill is `scripts/build-queue` next to this file. Offer the user `mkdir -p ~/.local/bin && install -m 755 <this skill's folder>/scripts/build-queue ~/.local/bin/build-queue` and install only on their yes. Until it is installed, run commands unwrapped and say that nothing is limiting parallel builds.

## Use

Wrap the heavy command itself, and nothing around it. The slot is held for as long as the wrapped command runs, so a wrapped session or chain holds it through every idle minute.

```bash
build-queue --solo xcodebuild -scheme App test
build-queue xcodebuild -scheme App build
build-queue --solo ./gradlew assembleRelease
build-queue swift test
build-queue bun run test
```

| Wrap with | Jobs |
|---|---|
| `build-queue --solo` | last resort: timing-sensitive benchmarks, simulator/emulator/device or VM runs (`xcodebuild test`, `expo run`, E2E suites), container VMs, local AI model runs, Gradle, and clean/release archives that OOM beside another build |
| `build-queue` | default: incremental `xcodebuild build` or `build-for-testing` (one Xcode build runs at a time), SwiftPM builds and tests, JS/TS/Go/Python test suites, Cargo builds/tests, Tauri dev builds, packaging |
| nothing | edits, `git`, linters, typechecks, a single fast (<2s) check, read-only commands, QA sessions, orchestration scripts, agent loops |

Slot-safe tools (`swift build|test`, `bun`, `npm`, `pnpm`, `yarn`, `go`, `pytest`, and dev `cargo`) are auto-downgraded from `--solo` to a plain slot. Set `BUILD_QUEUE_SOLO=off` to disallow `--solo` everywhere and run every job in a normal slot.

In a long script or a chain (`a && b && c`), wrap only the heavy step inside it: `prep && build-queue --solo ./gradlew test && report`. Put environment variables before `build-queue` (`FOO=1 build-queue swift test`) and avoid wrapping commands in `bash -c`, which hides the tool from parallelism caps and caches and encourages bundling multiple heavy steps into one hold. If a wrapped script calls `build-queue` again internally, it passes straight through without taking a second slot (except nesting `--solo` inside a slot job, which waits for a slot and then exits `64` instead of deadlocking: pass `--solo` on the outer call or let the script call `build-queue` itself).

## Caps and caches

- Parallelism caps and build-cache flags are added automatically only when `build-queue` wraps the tool directly, not inside `bash -c` or a script (only `CARGO_BUILD_JOBS` reaches those). A flag you pass yourself wins.
- `BUILD_QUEUE_XCODE_CACHE` set to an absolute path outside DerivedData shares one Xcode cache across checkouts. `BUILD_QUEUE_SWIFT_CACHE` shares one SwiftPM Clang/manifest module cache (`SWIFTPM_MODULECACHE_OVERRIDE`) across checkouts. Nothing prunes either folder, so delete them when they get large; both skip cleanly if their parent folder is unmounted.
- On macOS APFS, running `swift build` or `swift test` in a linked git worktree with an empty `.build` automatically clones (`cp -cR`) `checkouts`, `repositories`, `artifacts`, and `workspace-state.json` from the primary worktree (`BUILD_QUEUE_SEED_SWIFT=0` to disable).
- When a run takes over three times what the same command usually takes, it prints `build-queue: cold build (412s, usually 50s)`. That checkout built from scratch: point it at the main checkout's build output, or fix what invalidated the cache, before the next run. `--log` marks those runs in the `cold` column.
- Read [internals](references/internals.md) when tuning slots, caps or caches, or when a job behaves unexpectedly.

## Keep jobs short

A slot is held for the job's whole run, so a shorter job frees it sooner.

- While iterating, run the narrowest test that covers the change (`swift test --filter LoginTests`, `bun test login`). Run the full suite once, before you report done.
- A job is stopped after 30 minutes in its slot (`BUILD_QUEUE_MAX_HOLD`; 15 minutes for `--solo`) or after 10 minutes with no CPU anywhere in its process tree (`BUILD_QUEUE_STALL`, a hung download or prompt), with the reason on stderr. Keep network-only steps (downloads, `pod install` fetching artifacts) outside `build-queue`.
- Split long verify loops, sweeps, benchmarks, and multi-device runs into chunks of about 5 to 20 minutes (by filter, shard, or single target), each its own `build-queue` run, and record progress between chunks. Never chain two heavy scripts in one wrapped call.
- After Android work, `./gradlew --stop` returns the daemons' memory to other jobs.
- `build-queue --log` shows each job's duration, peak memory and free memory at start. A job that runs long but stays small can drop `--solo`; one that peaks near the machine's memory needs it. Out-of-tree daemons (Gradle, Kotlin, `XCBBuildService`, Simulator) are not counted in `peak_mb`, so a small number there does not clear a Gradle, simulator or clean Xcode run for a slot.

## When the slots are busy

With no terminal on stdin (agents, scripts, CI) and no explicit timeout, `build-queue` waits until the job runs. `--wait` does the same anywhere. Agents should set no timeout, since a timeout is what makes a job skip. A retry of the same command in the same folder keeps its queue place for 6 hours.

Do not poll with `sleep`. Start the job with your tool's background option and carry on until its completion notice arrives. When there is no notice, or background jobs end with your final reply (Claude Code subagents), save the exit status to a new file and wait for it in one call, repeated only if your tool's time limit cuts it off:

```bash
build-queue swift test >job.log 2>&1; echo $? >job.status   # in the background
until [ -s job.status ]; do sleep 5; done; cat job.status
```

At a terminal, or with an explicit `--timeout <sec>` / `BUILD_QUEUE_TIMEOUT`, it waits that long, then skips the command, exits `75` and prints (on stdout and stderr) who holds each slot:

```
build-queue: skipped after 10s
slot 0: held 2m10s by pid 123 in ~/code/app: xcodebuild test
```

Exit `75` together with the `build-queue: skipped` line means the job never ran. It is not a test failure. Exit `75` without the line came from your command itself.

A skip passes for success when the exit status is lost. Do not run the next step after `;`, pipe only after `set -o pipefail`, and never filter away the `build-queue: skipped` line. Never retry in a loop, and never kill a holder.

Fairness: after a `--solo` job runs, queued `--solo` jobs let every waiting plain job go first, even ones that arrive while the first solo is running, so a build waits behind at most one solo run. `--solo` jobs are stopped after 15 minutes (`BUILD_QUEUE_SOLO_MAX_HOLD`, `0` = no cap).

## Inspect

```bash
build-queue --status   # "free" (exit 0), or holders, waiting solo job, and queued count with oldest age (exit 1); `build-queue status` also works
build-queue --log 10   # last 10 runs: started, waited, duration, exit, peak_mb, free_pct, mode, cold, checkout, command; `build-queue log 10` also works
build-queue --stats 50 # summary of the last 50 runs: slot/solo/skip counts, wait times, solo share, top solo commands; `build-queue stats 50` also works
```

The kernel drops a slot when its job exits, so a crashed agent never leaves it stuck. Missing or non-executable commands fail fast (exit `127` / `126`) before queuing. A waiting `--solo` job stops new jobs from starting, so it is not starved. `BUILD_QUEUE_SLOTS=2` drops the third slot on a small machine.
