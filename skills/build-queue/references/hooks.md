# Mechanical hooks for `build-queue`

Long agent sessions suffer from context rot and eventually forget prose rules in `AGENTS.md`. Wire `scripts/pretool-hook` into Claude Code's `PreToolUse` hook so unwrapped heavy commands are blocked with feedback before they start.

## Claude Code `PreToolUse`

Add this to `~/.claude/settings.json` (adjust the path to where this skill is installed):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "$HOME/.agents/skills/build-queue/scripts/pretool-hook"
          }
        ]
      }
    ]
  }
}
```

The hook reads the JSON payload from stdin, ignores non-Bash tools, `--help`/`--version`, `swift package`, and commands that already call `build-queue` or `delegate build`. If a command starts an unwrapped `xcodebuild`, `gradlew`, `gradle`, `swift build`, `swift test`, `cargo build`, `cargo test`, or `expo run`, it exits `2` and tells the agent on stderr to wrap it in `build-queue <cmd>`.

## `WorktreeCreate` hooks

When spawning parallel agent worktrees, a `WorktreeCreate` hook can also copy ignored local files listed in `.worktreeinclude` (such as `.env` or local configs) and link shared build caches before the agent runs its first command.
