#!/bin/sh
# Self-check for build-queue: two jobs run side by side, a third only with memory to spare,
# --solo waits for every slot and blocks new jobs, status names holders, log records runs.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
bq=$here/build-queue
# Isolate from any user-configured BUILD_QUEUE_* environment variables.
unset BUILD_QUEUE_SLOTS BUILD_QUEUE_MIN_FREE BUILD_QUEUE_JOBS BUILD_QUEUE_TIMEOUT \
    BUILD_QUEUE_XCODE_CACHE BUILD_QUEUE_SWIFT_CACHE BUILD_QUEUE_SEED_SWIFT SWIFTPM_MODULECACHE_OVERRIDE \
    BUILD_QUEUE_MAX_HOLD BUILD_QUEUE_STALL BUILD_QUEUE_SOLO_MAX_HOLD BUILD_QUEUE_SOLO BUILD_QUEUE_HELD BUILD_QUEUE_COLD_MIN
BUILD_QUEUE_STATE_DIR=$(mktemp -d); export BUILD_QUEUE_STATE_DIR
BUILD_QUEUE_FAKE_FREE=30; export BUILD_QUEUE_FAKE_FREE  # real memory must not decide the timing tests; 30% allows two jobs, not three
trap 'rm -rf "$BUILD_QUEUE_STATE_DIR"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
try() { set +e; BUILD_QUEUE_TIMEOUT=0 "$bq" "$@" 2>/dev/null; code=$?; set -e; }
# Wait up to 10 s for N holders of a 'sleep 3' job: a loaded machine can take over a second to start one.
holders() { n=0; while [ "$n" -lt 20 ]; do [ "$("$bq" --status | grep -c 'by pid .*sleep [0-9]')" -ge "$1" ] && return 0; sleep 0.5; n=$((n + 1)); done; return 1; }

[ "$("$bq" --status)" = free ] || fail "fresh state not free"
"$bq" sh -c 'exit 3' && fail "exit status not passed through" || [ $? -eq 3 ] || fail "wrong exit"

# Two slots: two jobs run at once, a third is skipped.
"$bq" sleep 5 & a=$!
"$bq" sleep 5 & b=$!
holders 2 || fail "status does not name both holders"
try true; [ "$code" -eq 75 ] || fail "third job exited $code, want 75"
BUILD_QUEUE_FAKE_FREE=100 "$bq" true || fail "third slot did not open with memory to spare"
try --solo true; [ "$code" -eq 75 ] || fail "solo ran while slots were busy"
printf 'pid=%s\n' $$ >"$BUILD_QUEUE_STATE_DIR/holder.0"  # a holder file mid-write: no start time yet
"$bq" --status | grep -q 'just finishing' || fail "status broke on a half-written holder"
BUILD_QUEUE_TIMEOUT=10 "$bq" true 2>/dev/null || fail "waiter never got a slot"
wait "$a" "$b"

# Solo: holds every slot, and nothing else starts while it runs.
"$bq" --solo sleep 3 & s=$!
holders 2 || fail "solo job does not hold every slot"
try true; [ "$code" -eq 75 ] || fail "a job started during a solo run"
wait "$s"

# Solo queued behind a running job takes over once it ends, and blocks new jobs meanwhile.
"$bq" sleep 3 & a=$!
sleep 1
BUILD_QUEUE_TIMEOUT=10 "$bq" --solo true 2>/dev/null & s=$!
sleep 1
try true; [ "$code" -eq 75 ] || fail "a job jumped ahead of a waiting solo job"
wait "$a"; wait "$s" || fail "queued solo job never ran"

# Fairness: a plain job that queued during a solo run goes before a solo job that queued after it.
order=$BUILD_QUEUE_STATE_DIR/order
"$bq" --solo sleep 3 & s=$!
sleep 1
BUILD_QUEUE_TIMEOUT=20 "$bq" sh -c "echo plain >> '$order'" 2>/dev/null & p=$!
sleep 1
BUILD_QUEUE_TIMEOUT=20 "$bq" --solo sh -c "echo solo >> '$order'" 2>/dev/null
wait "$s" "$p"
[ "$(tr '\n' ' ' <"$order")" = "plain solo " ] || fail "solo jumped an earlier plain job: $(tr '\n' ' ' <"$order")"

[ "$("$bq" --status)" = free ] || fail "slots not free at the end"

# Peak memory covers the job's whole process tree: an 80 MB child of a shell shows up.
# The job keeps reading its buffer: under memory pressure macOS swaps an idle one out within seconds.
"$bq" sh -c '/usr/bin/python3 -c "import os, time; b = os.urandom(80_000_000); end = time.time() + 5; [sum(b[::4096]) for _ in iter(lambda: time.time() < end, False)]"'
peak=$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f5)
[ ! -e .peak ] && [ -z "$(find "$BUILD_QUEUE_STATE_DIR" -name '*.peak')" ] || fail "a .peak file was left behind"
[ "$peak" -ge 60 ] || fail "peak memory $peak MB, want at least 60"

# Tool caps: slot jobs get a parallelism cap unless they set one; solo jobs run uncapped.
bin=$BUILD_QUEUE_STATE_DIR/bin; mkdir -p "$bin"
for tool in xcodebuild gradlew swift; do printf '#!/bin/sh\necho "$*"\n' >"$bin/$tool"; chmod +x "$bin/$tool"; done
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" test)" = "test COMPILATION_CACHE_ENABLE_CACHING=YES -jobs 3 -maximum-parallel-testing-workers 2" ] || fail "xcodebuild not capped or cached"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" -jobs 8 test)" = "-jobs 8 test COMPILATION_CACHE_ENABLE_CACHING=YES -maximum-parallel-testing-workers 2" ] || fail "an explicit -jobs was overridden"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" --solo "$bin/xcodebuild" test)" = "test COMPILATION_CACHE_ENABLE_CACHING=YES" ] || fail "solo job was capped or not cached"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/gradlew" test)" = "test --build-cache --max-workers=3" ] || fail "gradle not capped or cached"
[ "$("$bq" --solo "$bin/gradlew" test --no-build-cache)" = "test --no-build-cache" ] || fail "an explicit --no-build-cache was overridden"
[ "$("$bq" --solo "$bin/xcodebuild" -exportArchive)" = "-exportArchive" ] || fail "xcodebuild without a build action got a build setting"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" -exportArchive)" = "-exportArchive" ] || fail "slot xcodebuild without build action got flags"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" -exportArchive -exportPath build)" = "-exportArchive -exportPath build" ] || fail "a flag value named like an action got build flags"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" -scheme test -quiet build)" = "-scheme test -quiet build COMPILATION_CACHE_ENABLE_CACHING=YES -jobs 3" ] || fail "a scheme named test was read as the test action"
[ "$(BUILD_QUEUE_XCODE_CACHE=/c "$bq" --solo "$bin/xcodebuild" build)" = "build COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH=/c" ] || fail "shared Xcode cache folder not passed"
[ "$(BUILD_QUEUE_XCODE_CACHE=/nonexistent-mount-xyz/cache "$bq" --solo "$bin/xcodebuild" build)" = "build COMPILATION_CACHE_ENABLE_CACHING=YES" ] || fail "unmounted Xcode cache parent was passed"
if BUILD_QUEUE_XCODE_CACHE=rel/c "$bq" --solo "$bin/xcodebuild" build >/dev/null 2>&1; then fail "a relative Xcode cache folder was accepted"; fi
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" build)" = "build COMPILATION_CACHE_ENABLE_CACHING=YES -jobs 3" ] || fail "xcodebuild build got test worker flag"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/xcodebuild" test-without-building)" = "test-without-building -jobs 3 -maximum-parallel-testing-workers 2" ] || fail "xcodebuild test-without-building not capped"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/gradlew" test -- --foo)" = "test --build-cache --max-workers=3 -- --foo" ] || fail "gradle flags placed after --"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/swift" test --filter A)" = "test --filter A --jobs 3" ] || fail "swift test not capped"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/swift" test -- --filter A)" = "test --jobs 3 -- --filter A" ] || fail "swift --jobs placed after --"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" "$bin/swift" package resolve)" = "package resolve" ] || fail "swift package was changed"
# shellcheck disable=SC2016 # expanded by the job's shell
[ "$(BUILD_QUEUE_JOBS=3 "$bq" sh -c 'echo $CARGO_BUILD_JOBS')" = 3 ] || fail "cargo not capped"
[ "$(BUILD_QUEUE_JOBS=3 "$bq" --solo "$bin/swift" test 2>/dev/null)" = "test --jobs 3" ] || fail "--solo swift test was not run as a slot job"

# SwiftPM: a second job on the same package waits without a slot; another package runs beside it.
# shellcheck disable=SC2016 # expanded by the fake swift
printf '#!/bin/sh\n[ -z "${NAP:-}" ] || sleep "$NAP"\necho "$*"\n' >"$bin/swift"
pkg=$BUILD_QUEUE_STATE_DIR/pkg; mkdir -p "$pkg"
(cd "$pkg" && NAP=3 "$bq" "$bin/swift" build >/dev/null) & a=$!
n=0; until "$bq" --status | grep -q 'swift build'; do sleep 0.5; n=$((n + 1)); [ "$n" -lt 20 ] || fail "swift job never started"; done
set +e; out=$(BUILD_QUEUE_TIMEOUT=0 "$bq" "$bin/swift" test --package-path "$pkg" 2>&1); code=$?; set -e
[ "$code" -eq 75 ] || fail "second job on one SwiftPM package took a slot"
echo "$out" | grep -q 'without a slot' || fail "no same-package wait message"
try "$bin/swift" test >/dev/null; [ "$code" -eq 0 ] || fail "a job on another package was held back"
try "$bin/swift" test --package-path "$pkg" --scratch-path "$pkg/other-build" >/dev/null; [ "$code" -eq 0 ] || fail "a separate --scratch-path was held back"
wait "$a"

# Help, CLI flags (--wait, --timeout), and nested build-queue (re-entrancy).
"$bq" --help | grep -q 'BUILD_QUEUE_MIN_FREE' || fail "--help truncated or non-zero"
"$bq" --help | grep -q -- '--wait' || fail "--help missing --wait"
"$bq" --wait --solo true || fail "--wait --solo failed"
"$bq" --timeout 0 true || fail "--timeout 0 failed"
"$bq" --solo "$bq" --solo true || fail "nested solo inside solo deadlocked"
"$bq" "$bq" true || fail "nested slot inside slot failed"
set +e; "$bq" "$bq" --solo true 2>/dev/null; nested_code=$?; set -e
[ "$nested_code" -eq 64 ] || fail "nested solo inside slot exited $nested_code, want 64"

# Multiline / tab command args must not corrupt log.tsv.
"$bq" sh -c 'printf "ok\n"' "arg	with	tab" >/dev/null
last_cols=$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | awk -F'\t' '{ print NF }')
[ "$last_cols" -eq 10 ] || fail "multiline/tab command broke log.tsv columns ($last_cols)"

# Corrupt/empty wait file must not stall or error a solo job.
: >"$BUILD_QUEUE_STATE_DIR/wait.$$"
"$bq" --solo --timeout 1 true || fail "empty wait file broke solo"
rm -f "$BUILD_QUEUE_STATE_DIR/wait.$$"

# Memory: low free memory holds a job back only while another heavy job runs.
"$bq" sleep 3 & a=$!
sleep 1
set +e; out=$(BUILD_QUEUE_FAKE_FREE=10 BUILD_QUEUE_TIMEOUT=0 "$bq" true 2>&1); code=$?; set -e
[ "$code" -eq 75 ] || fail "started beside a running job at 10% free"
echo "$out" | grep -q 'waiting for memory' || fail "no memory wait message"
wait "$a"
BUILD_QUEUE_FAKE_FREE=10 BUILD_QUEUE_TIMEOUT=0 "$bq" true || fail "a lone job was held back by low memory"
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f6)" = 10 ] || fail "free memory not logged"

# Cold builds: a run far slower than the same command usually takes is flagged and logged,
# scoped to the current repo/checkout so other repos do not cause false positives.
nap=$BUILD_QUEUE_STATE_DIR/nap; echo 0 >"$nap"
for _ in 1 2 3; do "$bq" sh -c "sleep \$(cat '$nap')"; done
echo 2 >"$nap"
BUILD_QUEUE_COLD_MIN=1 "$bq" sh -c "sleep \$(cat '$nap')" 2>&1 | grep -q 'cold build' || fail "slow run not flagged cold"
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f8)" = cold ] || fail "cold run not marked in the log"
other=$BUILD_QUEUE_STATE_DIR/other-dir; mkdir -p "$other"
(cd "$other" && BUILD_QUEUE_COLD_MIN=1 "$bq" sh -c "sleep \$(cat '$nap')" 2>&1) | grep -q 'cold build' && fail "unrelated directory falsely flagged cold" || true
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f8)" = - ] || fail "unrelated directory marked cold in log"

# Verify log has header + all expected runs and skips.
rows=$("$bq" --log 100 | wc -l)
[ "$rows" -eq 55 ] || fail "log should hold header + 54 rows, has $rows"
[ "$(grep -c "$(printf '\tskip\t')" "$BUILD_QUEUE_STATE_DIR/log.tsv")" -eq 6 ] || fail "skips are not logged"
grep -q "$(printf '\tsolo\t')" "$BUILD_QUEUE_STATE_DIR/log.tsv" || fail "solo runs are not marked"

# Shorthands without -- (status, log) work and never queue or pollute log.tsv.
[ "$("$bq" status)" = free ] || fail "status shorthand did not report free"
[ "$("$bq" log 100 | wc -l)" -eq 55 ] || fail "log shorthand row count mismatch"

# Missing or non-executable command fails fast before queuing (no wait, no log row).
"$bq" --solo sleep 3 & s=$!
holders 2 || fail "solo holder not ready for fast-fail test"
t0=$(date +%s)
set +e; "$bq" --timeout 10 nonexistent_cmd_xyz_999 2>/dev/null; c127=$?; set -e
t1=$(date +%s)
[ "$c127" -eq 127 ] || fail "missing command exited $c127, want 127"
[ $((t1 - t0)) -lt 3 ] || fail "missing command waited in queue ($((t1 - t0))s)"
nonexec=$BUILD_QUEUE_STATE_DIR/not-exec.sh; : >"$nonexec"
set +e; "$bq" --timeout 10 "$nonexec" 2>/dev/null; c126=$?; set -e
[ "$c126" -eq 126 ] || fail "non-executable command exited $c126, want 126"
wait "$s"

# Waiting solo job is identified by --status while draining slots, and queued waiters are counted.
"$bq" sleep 15 & a=$!
n=0; until "$bq" --status | grep -q 'slot 0: held .*sleep 15'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "slot 0 holder not ready"; done
"$bq" sleep 16 & b=$!
n=0; until "$bq" --status | grep -q 'slot 1: held .*sleep 16'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "slot 1 holder not ready"; done
kill "$a" 2>/dev/null || true; wait "$a" 2>/dev/null || true  # free slot 0 while slot 1 stays held
BUILD_QUEUE_TIMEOUT=10 "$bq" --solo sleep 1 2>/dev/null & s=$!
n=0; until "$bq" --status | grep -q 'slot 0: reserved for waiting solo'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "solo did not reserve slot 0"; done
BUILD_QUEUE_TIMEOUT=10 "$bq" true 2>/dev/null & q=$!
n=0; until "$bq" --status | grep -q 'queued: 1 slot job(s) waiting (oldest '; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "queued waiter not counted with oldest age"; done
drain_out=$("$bq" --status || true)
echo "$drain_out" | grep -q 'solo waiting .*sleep 1' || fail "waiting solo not named in status: $drain_out"
kill "$b" 2>/dev/null || true; wait "$b" 2>/dev/null || true
wait "$s" "$q"

# Stale .ran.* and wait.* files from dead PIDs are pruned on --status.
: >"$BUILD_QUEUE_STATE_DIR/.ran.999999"
: >"$BUILD_QUEUE_STATE_DIR/.ran.999999.peak"
echo 1 >"$BUILD_QUEUE_STATE_DIR/wait.999999"
[ "$("$bq" --status)" = free ] || fail "stale wait file made status busy"
[ -z "$(find "$BUILD_QUEUE_STATE_DIR" -name '.ran.*' -o -name 'wait.*')" ] || fail "stale marker/wait files not pruned"

# Broken build symlink for swift or gradle fails fast (exit 73) before queuing.
badpkg=$BUILD_QUEUE_STATE_DIR/badpkg; mkdir -p "$badpkg"
ln -s "$BUILD_QUEUE_STATE_DIR/missing-target" "$badpkg/.build"
set +e; out=$("$bq" --timeout 10 "$bin/swift" test --package-path "$badpkg" 2>&1); c73=$?; set -e
[ "$c73" -eq 73 ] || fail "broken swift .build symlink exited $c73, want 73"
echo "$out" | grep -q 'broken build symlink' || fail "missing broken symlink message: $out"
ln -s "$BUILD_QUEUE_STATE_DIR/missing-gradle" "$badpkg/build"
set +e; out=$(cd "$badpkg" && "$bq" --timeout 10 "$bin/gradlew" test 2>&1); c73g=$?; set -e
[ "$c73g" -eq 73 ] || fail "broken gradle build symlink exited $c73g, want 73"

# A job that holds its slot too long, or whose process tree stops using CPU, is stopped with a reason.
set +e; out=$(BUILD_QUEUE_STALL=3 "$bq" sleep 60 2>&1); cs=$?; set -e
[ "$cs" -ne 0 ] || fail "stalled job was not stopped"
echo "$out" | grep -q 'used no CPU' || fail "missing stall message: $out"
set +e; out=$(BUILD_QUEUE_STALL=0 BUILD_QUEUE_MAX_HOLD=3 "$bq" sh -c 'while :; do :; done' 2>&1); ch=$?; set -e
[ "$ch" -ne 0 ] || fail "over-long job was not stopped"
echo "$out" | grep -q 'held its slot over 3s' || fail "missing hold message: $out"
[ "$("$bq" --status)" = free ] || fail "stopped job left its slot held"

# Cancelling a wrapped wrapper-shell job signals its grandchildren too.
gpid_file=$BUILD_QUEUE_STATE_DIR/grandchild.pid
# shellcheck disable=SC2016 # expanded by the inner shell
"$bq" sh -c 'sleep 30 & echo $! >"'"$gpid_file"'"; wait' >/dev/null 2>&1 &
parent_bq=$!
n=0; until [ -s "$gpid_file" ] && "$bq" --status | grep -q 'slot 0: held'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "grandchild test job never started"; done
holder_pid=$(sed -n 's/^pid=//p' "$BUILD_QUEUE_STATE_DIR/holder.0")
gpid=$(cat "$gpid_file")
kill -TERM "$holder_pid" 2>/dev/null || true
wait "$parent_bq" 2>/dev/null || true
sleep 0.5
if kill -0 "$gpid" 2>/dev/null; then
    kill -KILL "$gpid" 2>/dev/null || true
    fail "grandchild pid $gpid survived cancel"
fi

# Unattended callers wait instead of skipping; a skip prints on stdout; retries keep their place.
rm -f "$BUILD_QUEUE_STATE_DIR"/ticket.*
"$bq" sleep 16 & a=$!
"$bq" sleep 16 & b=$!
holders2() { n=0; while [ "$n" -lt 20 ]; do [ "$("$bq" --status | grep -c 'by pid .*sleep 16')" -ge 2 ] && return 0; sleep 0.5; n=$((n + 1)); done; return 1; }
holders2 || fail "sleep 16 holders not ready"
"$bq" true </dev/null & w=$!
set +e; out=$(BUILD_QUEUE_TIMEOUT=1 "$bq" true 2>/dev/null); code=$?; set -e
[ "$code" -eq 75 ] || fail "explicit timeout exited $code, want 75"
echo "$out" | grep -q '^build-queue: skipped after 1s' || fail "skip line missing from stdout: $out"
tk=$(find "$BUILD_QUEUE_STATE_DIR" -maxdepth 1 -name 'ticket.*' | head -1); first=$(cat "$tk")
sleep 1
set +e; BUILD_QUEUE_TIMEOUT=1 "$bq" true >/dev/null 2>&1; set -e
[ "$(cat "$tk")" = "$first" ] || fail "retry lost its queue time"
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f2)" -ge 2 ] || fail "retry did not count the time since the first try"
sleep 8  # past the old 10 s default skip
kill -0 "$w" 2>/dev/null || fail "unattended job skipped instead of waiting"
wait "$a" "$b"; wait "$w" || fail "unattended job never ran"
"$bq" true; [ ! -e "$tk" ] || fail "ticket kept after the job ran"

# After a solo run, the next solo yields to every waiting plain job, even ones that queued after it.
order=$BUILD_QUEUE_STATE_DIR/order2
"$bq" --solo sleep 8 & s=$!
n=0; until "$bq" --status | grep -q 'by pid .*sleep 8'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "solo sleep 8 not ready"; done
BUILD_QUEUE_TIMEOUT=30 "$bq" sh -c "echo x >> '$order'" 2>/dev/null & x=$!
sleep 0.5
BUILD_QUEUE_TIMEOUT=30 "$bq" --solo sh -c "echo solo >> '$order'" 2>/dev/null & b=$!
sleep 0.5
BUILD_QUEUE_TIMEOUT=30 "$bq" sh -c "echo w >> '$order'" 2>/dev/null & w=$!
wait "$s" "$x" "$b" "$w"
[ "$(tail -1 "$order")" = solo ] || fail "solo ran before a later plain job after a solo run: $(tr '\n' ' ' <"$order")"

# Back-to-back solo jobs: a second solo that queued before a plain job still yields after the first solo ends.
order3=$BUILD_QUEUE_STATE_DIR/order3
"$bq" --solo sleep 6 & s1=$!
n=0; until "$bq" --status | grep -q 'by pid .*sleep 6'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 25 ] || fail "solo1 sleep 6 not ready"; done
BUILD_QUEUE_TIMEOUT=30 "$bq" --solo sh -c "echo solo2 >> '$order3'" 2>/dev/null & s2=$!
sleep 1
BUILD_QUEUE_TIMEOUT=30 "$bq" sh -c "echo plain >> '$order3'" 2>/dev/null & p1=$!
wait "$s1" "$s2" "$p1"
[ "$(tr '\n' ' ' <"$order3")" = "plain solo2 " ] || fail "second solo starved plain job: $(tr '\n' ' ' <"$order3")"

# Solo jobs are stopped at BUILD_QUEUE_SOLO_MAX_HOLD; 0 turns the cap off.
set +e; out=$(BUILD_QUEUE_STALL=0 BUILD_QUEUE_SOLO_MAX_HOLD=3 "$bq" --solo sh -c 'while :; do :; done' 2>&1); ch=$?; set -e
[ "$ch" -ne 0 ] || fail "over-long solo job was not stopped"
echo "$out" | grep -q 'held its slot over 3s' || fail "missing solo hold message: $out"
BUILD_QUEUE_STALL=0 BUILD_QUEUE_SOLO_MAX_HOLD=0 BUILD_QUEUE_MAX_HOLD=3 "$bq" --solo sleep 6 || fail "SOLO_MAX_HOLD=0 did not disable the cap"

# Shared SwiftPM module cache (BUILD_QUEUE_SWIFT_CACHE) and worktree checkout seeding.
# shellcheck disable=SC2016 # expanded by the fake swift
printf '#!/bin/sh\necho "${SWIFTPM_MODULECACHE_OVERRIDE:-}"\n' >"$bin/swift"
sc=$BUILD_QUEUE_STATE_DIR/swift-modcache
[ "$(BUILD_QUEUE_SWIFT_CACHE=$sc "$bq" "$bin/swift" build)" = "$sc" ] || fail "BUILD_QUEUE_SWIFT_CACHE not exported"
[ -d "$sc" ] || fail "BUILD_QUEUE_SWIFT_CACHE dir not created"
[ "$(BUILD_QUEUE_SWIFT_CACHE=/nonexistent-mount-xyz/sc "$bq" "$bin/swift" build)" = "" ] || fail "unmounted swift cache parent was exported"
if BUILD_QUEUE_SWIFT_CACHE=rel/sc "$bq" "$bin/swift" build >/dev/null 2>&1; then fail "relative BUILD_QUEUE_SWIFT_CACHE was accepted"; fi

if [ "$(uname -s)" = Darwin ]; then
    grepo=$BUILD_QUEUE_STATE_DIR/gitrepo
    gwt=$BUILD_QUEUE_STATE_DIR/gitwt
    mkdir -p "$grepo"
    git -C "$grepo" init -q
    git -C "$grepo" config user.email test@example.com
    git -C "$grepo" config user.name Test
    : >"$grepo/Package.swift"
    git -C "$grepo" add Package.swift && git -C "$grepo" commit -q -m init
    mkdir -p "$grepo/.build/checkouts/dep"
    echo '{}' >"$grepo/.build/workspace-state.json"
    echo ok >"$grepo/.build/checkouts/dep/file"
    git -C "$grepo" worktree add -q -b wt "$gwt"
    (cd "$gwt" && "$bq" "$bin/swift" build >/dev/null 2>&1)
    [ -f "$gwt/.build/workspace-state.json" ] && [ -f "$gwt/.build/checkouts/dep/file" ] || fail "SwiftPM worktree checkouts were not seeded"
fi

# Xcode: slot builds started together run one at a time, and another tool runs beside them.
spans=$BUILD_QUEUE_STATE_DIR/xcode-spans
# shellcheck disable=SC2016 # expanded by the fake xcodebuild
printf '#!/bin/sh\necho start >>"$SPANS"; sleep 2; echo end >>"$SPANS"\n' >"$bin/xcodebuild"
SPANS=$spans; export SPANS
BUILD_QUEUE_FAKE_FREE=100 BUILD_QUEUE_TIMEOUT=40 "$bq" "$bin/xcodebuild" -scheme A build 2>/dev/null & a=$!
BUILD_QUEUE_FAKE_FREE=100 BUILD_QUEUE_TIMEOUT=40 "$bq" "$bin/xcodebuild" -scheme B build-for-testing 2>/dev/null & b=$!
BUILD_QUEUE_FAKE_FREE=100 BUILD_QUEUE_TIMEOUT=40 "$bq" "$bin/xcodebuild" -scheme C test 2>/dev/null & c=$!
n=0; until "$bq" --status | grep -q 'xcodebuild'; do sleep 0.2; n=$((n + 1)); [ "$n" -lt 50 ] || fail "xcodebuild slot job never started"; done
BUILD_QUEUE_FAKE_FREE=100 try true; [ "$code" -eq 0 ] || fail "another tool was held back by an xcodebuild"
set +e; out=$(BUILD_QUEUE_FAKE_FREE=100 BUILD_QUEUE_TIMEOUT=0 "$bq" "$bin/xcodebuild" build 2>&1); code=$?; set -e
[ "$code" -eq 75 ] || fail "a second slot xcodebuild started beside a running one"
echo "$out" | grep -q 'without a slot' || fail "no wait message for the running xcodebuild"
for j in "$a" "$b" "$c"; do wait "$j" || fail "a queued xcodebuild never ran"; done
[ "$(tr '\n' ' ' <"$spans")" = "start end start end start end " ] || fail "slot xcodebuilds overlapped: $(tr '\n' ' ' <"$spans")"
[ "$("$bq" --status)" = free ] || fail "xcodebuild jobs left a slot held"

# BUILD_QUEUE_SOLO=off disables --solo and runs in a normal slot.
out=$(BUILD_QUEUE_SOLO=off "$bq" --solo true 2>&1)
echo "$out" | grep -q 'BUILD_QUEUE_SOLO=off' || fail "BUILD_QUEUE_SOLO=off did not print disabled message: $out"
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f7)" = slot ] || fail "BUILD_QUEUE_SOLO=off did not run as slot"

# Auto-downgrade slot-safe tools from --solo, while cargo --release stays solo.
for tool in bun cargo; do printf '#!/bin/sh\necho "$*"\n' >"$bin/$tool"; chmod +x "$bin/$tool"; done
"$bq" --solo "$bin/bun" test >/dev/null 2>&1
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f7)" = slot ] || fail "--solo bun test was not downgraded to slot"
"$bq" --solo "$bin/cargo" test >/dev/null 2>&1
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f7)" = slot ] || fail "--solo cargo test was not downgraded to slot"
"$bq" --solo "$bin/cargo" build --release >/dev/null 2>&1
[ "$(tail -1 "$BUILD_QUEUE_STATE_DIR/log.tsv" | cut -f7)" = solo ] || fail "--solo cargo build --release did not stay solo"

# --stats and stats shorthand print runs and solo share.
stats_out=$("$bq" --stats 20)
echo "$stats_out" | grep -q '^runs: ' || fail "--stats missing runs line: $stats_out"
echo "$stats_out" | grep -q '^solo: ' || fail "--stats missing solo line: $stats_out"
"$bq" stats 20 | grep -q '^runs: ' || fail "stats shorthand failed"

# Optional PreToolUse hook blocks unwrapped heavy commands and allows wrapped or unrelated ones.
hook=$here/pretool-hook
set +e
printf '{"tool_name":"Bash","tool_input":{"command":"swift test"}}' | "$hook" >/dev/null 2>&1; h_block=$?
printf '{"tool_name":"Bash","tool_input":{"command":"build-queue swift test"}}' | "$hook" >/dev/null 2>&1; h_wrap=$?
printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}' | "$hook" >/dev/null 2>&1; h_git=$?
set -e
[ "$h_block" -eq 2 ] || fail "pretool-hook exited $h_block for unwrapped swift test, want 2"
[ "$h_wrap" -eq 0 ] || fail "pretool-hook exited $h_wrap for wrapped swift test, want 0"
[ "$h_git" -eq 0 ] || fail "pretool-hook exited $h_git for git status, want 0"

echo "ok: build-queue"
