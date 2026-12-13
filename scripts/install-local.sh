#!/bin/sh
# Install skills globally into ~/.agents/skills and atomically install CLI tools into ~/.local/bin.
# Atomic install (new inode + mv) keeps already-running build-queue shells from hitting syntax errors.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
bin_dir=${BIN_DIR:-$HOME/.local/bin}
agents_dir=${AGENTS_SKILLS_DIR:-$HOME/.agents/skills}

mkdir -p "$bin_dir" "$agents_dir"

install -m 755 "$repo/skills/build-queue/scripts/build-queue" "$bin_dir/build-queue.new"
mv -f "$bin_dir/build-queue.new" "$bin_dir/build-queue"
echo "installed $bin_dir/build-queue"

if [ -x "$repo/tools/delegate/bin/delegate" ]; then
    install -m 755 "$repo/tools/delegate/bin/delegate" "$bin_dir/delegate.new"
    mv -f "$bin_dir/delegate.new" "$bin_dir/delegate"
    echo "installed $bin_dir/delegate"
fi

for dir in "$repo"/skills/*; do
    [ -f "$dir/SKILL.md" ] || continue
    name=${dir##*/}
    ln -sfn "$dir" "$agents_dir/$name"
done
echo "linked $(find "$repo/skills" -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ') skills into $agents_dir"
