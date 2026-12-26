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
- On macOS APFS, `swift build`/`swift test` in a linked worktree with an empty `.build` clones resolved dependencies (`cp -cR`) from the primary worktree (`BUILD_QUEUE_SEED_SWIFT=0` to disable).
- If a run takes over 3× its usual median (and 60s slower), it prints `build-queue: cold build`. Check that the checkout is using warm caches.
- Read [internals](references/internals.md) for caps, caches, and tuning, or [hooks](references/hooks.md) to block unwrapped heavy commands mechanically with a `PreToolUse` hook.

## Keep jobs short

- Iterate with the narrowest test (`swift test --filter LoginTests`, `bun test login`). Run the full suite once before reporting done.
- Jobs stop after 30m (`BUILD_QUEUE_MAX_HOLD`; 15m for `--solo`) or 10m with zero CPU (`BUILD_QUEUE_STALL`). Keep downloads and network-only steps outside `build-queue`.
- Split long sweeps or multi-device runs into 5 to 20 minute chunks, each its own `build-queue` run. After Android work, run `./gradlew --stop`.
- `build-queue --log` reports `peak_mb` (note: out-of-tree daemons like Gradle, Kotlin, `XCBBuildService`, and Simulator are excluded).

## When the slots are busy

With no TTY on stdin and no explicit timeout, `build-queue` waits until the job runs (`--wait` does the same anywhere). Agents should set no timeout. Retries of the same command in the same folder keep their queue place for 6 hours.

Avoid `sleep` polling. Use your tool's background option and wait for completion. Where completion notices don't arrive:

```bash
build-queue swift test >job.log 2>&1; echo $? >job.status   # in the background
until [ -s job.status ]; do sleep 5; done; cat job.status
```

At a terminal, or with `--timeout <sec>` / `BUILD_QUEUE_TIMEOUT`, it skips after the wait, exits `75`, and prints `build-queue: skipped after <N>s` with slot holders on stdout and stderr. Exit `75` with that line means the command never ran (not a test failure). Always keep `set -o pipefail`, never run the next step after `;`, never retry in a loop, and never kill a holder.

Fairness: after a `--solo` run, queued `--solo` jobs yield to all waiting plain jobs so a build waits behind at most one solo run.

## Inspect

```bash
build-queue --status   # "free" (exit 0), or holders, waiting solo, and queued count with oldest age (exit 1); `status` works too
build-queue --log 10   # last 10 runs (duration, peak_mb, free_pct, mode, cold, checkout, command); `log` works too
build-queue --stats 50 # summary of last 50 runs: waits, solo share, top solo commands; `stats` works too
```

Locks are kernel-held, so a crash never leaves a slot stuck. Missing or non-executable commands fail fast (`127`/`126`). Set `BUILD_QUEUE_SLOTS=2` on smaller machines.
