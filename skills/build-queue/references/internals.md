# Build queue internals

## How jobs fit together

- A slot job gets a parallelism cap of half the cores (`BUILD_QUEUE_JOBS` to change): `build-queue` adds `-jobs N` and `-maximum-parallel-testing-workers 2` to `xcodebuild`, `--max-workers=N` to `gradlew`, `--jobs N` to `swift build` and `swift test`, and sets `CARGO_BUILD_JOBS`. A flag you pass yourself wins. `--solo` jobs run uncapped.
- The caps apply when `build-queue` wraps the tool directly. Inside `bash -c` or a script only `CARGO_BUILD_JOBS` reaches it, which is one more reason to wrap the heavy step itself.
- Before starting beside a running job, `build-queue` checks free memory and waits while it is under 20% (`BUILD_QUEUE_MIN_FREE`), printing `build-queue: waiting for memory`. A job that would run alone always starts.
- A third job beside two needs twice that free memory (40%).
- `--status` (or `status`) marks any job holding a slot for over 30 minutes, names any waiting `--solo` job holding the gate, shows how many slot jobs are queued, and prunes dead-PID `.ran.*` / `wait.*` state files.
- Waiting `--solo` jobs poll `gate` non-blockingly so back-to-back solo runs re-check `older_waiter` and yield to plain jobs after a solo run finishes.
- `BUILD_QUEUE_SOLO=off` (or `0`) disables `--solo` globally and runs every job in a normal slot. Even when `--solo` is enabled, `swift build|test`, `bun`, `npm`, `pnpm`, `yarn`, `go`, `pytest`, and `cargo` without `--release`/`bench` are auto-downgraded to a slot job.
- A `--solo` run prints a reminder when it starts, and notes on stderr when a run of 5s or more peaked under 2048 MB (skipping `xcodebuild`, `gradle`, and `gradlew`, whose out-of-tree daemons are not counted in `peak_mb`).
- `--stats [n]` (or `stats [n]`, default 50) summarizes slot/solo/skip counts, avg/max wait, solo share of total runtime, low-RAM solo runs, and the top 3 solo commands.
- Before queuing, `build-queue` verifies the target command exists and is executable (exit `127` / `126`), and for direct `swift build|test` and `gradle`/`gradlew` runs fails fast (exit `73`) if the build output folder is a broken symlink whose target directory is missing.
- SwiftPM locks a package's build folder, so a second `swift build`/`swift test` on the same package (same `--package-path` and `--scratch-path`) waits without taking a slot, leaving it to other jobs. `--solo swift build|test` runs as a slot job.
- Slot jobs run one `xcodebuild` build or test at a time: a second one waits without taking a slot, because two can fill a 16 GB machine and `XCBBuildService` is not counted in `peak_mb`. Other tools still run beside it. An `xcodebuild` inside a script or `bash -c` is not seen.

## Build caches

- `build-queue` turns on build caches: `COMPILATION_CACHE_ENABLE_CACHING=YES` on `xcodebuild` when a build action is named, and `--build-cache` on `gradlew`. A flag you pass yourself wins, including `--no-build-cache`.
- Gradle's cache is shared by every checkout. Xcode keeps its cache inside DerivedData, so a clean build or a worktree with its own DerivedData starts empty. Set `BUILD_QUEUE_XCODE_CACHE` to an absolute path outside DerivedData to share one cache: a clean build of a small app into a new DerivedData folder then hit the cache for 268 of 390 compile steps and took 19 s against 29 s with no cache. Both `BUILD_QUEUE_XCODE_CACHE` and `BUILD_QUEUE_SWIFT_CACHE` (which sets `SWIFTPM_MODULECACHE_OVERRIDE` for `swift build|test`) skip quietly if their parent directory is absent (for example an unmounted external drive). Neither folder is pruned automatically, so delete them when they get large.
- On macOS APFS, when `swift build` or `swift test` runs in a linked git worktree whose `.build` has no `workspace-state.json` yet, `build-queue` copies `checkouts`, `repositories`, `artifacts`, and `workspace-state.json` from the primary worktree via zero-copy `cp -cR` (when the primary `.build/.lock` is free). Set `BUILD_QUEUE_SEED_SWIFT=0` to disable.
