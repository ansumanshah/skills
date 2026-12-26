# Delegate batches and sandboxes

## Manifest root

Keep `root` where lanes cannot write. The tool refuses a root inside a lane's `dir`, and for Codex lanes also inside `/tmp`, `$TMPDIR` or an added folder, because a lane must not be able to edit its own state. Leave `root` out to use a folder in your cache.

## Lean lanes

Lanes start lean, without your user config, plugins or MCP servers. Lean Claude lanes keep your deny rules, PreToolUse hooks and sandbox settings, but lose other user settings such as `env`. Read-only ones keep only hooks limited to Read, Glob and Grep. Use `"lean": false` only if a lane needs them.

## Sandbox and approval flags by backend

- Codex: workspace-write with no network unless `network` is set. `.git` is read-only, so the lead commits.
- Claude: the tool allowlist reduces accidents but is not a security boundary, because it includes builds and `bun`, and either can run any command. `"sandbox": "read-only"` removes edits and builds, and ignores the repo's Claude settings. It can't be combined with `"lean": false`. On other Claude lanes the repo's `.claude/settings.json` still applies, including its hooks and allow rules. Override with `allowed_tools`.
- Gemini: `"sandbox": "read-only"` runs with `--approval-mode plan` (read-only mode) and `"workspace-write"` runs with `--approval-mode yolo`.
- Antigravity: `"sandbox": "read-only"` runs with `--mode plan`, and `"workspace-write"` runs with `--mode auto` (and adds `--sandbox` unless `network` is requested).

Only use Claude, Gemini or Antigravity lanes on repos you trust, and never give a lane credentials it could push with unless you mean to.

## Worktree env and port isolation

Git worktrees isolate tracked files, not ignored configs or network ports. Before launching parallel write lanes that run apps or dev servers:

- List ignored runtime files (such as `.env` or local config files) in `.worktreeinclude` (`.gitignore` syntax) or copy them explicitly during worktree setup so fresh lanes do not fail at startup.
- Assign each lane a distinct `PORT` (use `kite free --json` when Kite is installed) so concurrent dev servers never collide on `:3000`.
- Keep one database or isolated schema/file per lane when tests mutate local state.

## Limits and recovery

- Capacity or overload retries wait 60, 120, 240 and 480 seconds, then the lane ends `failed`.
- A usage or rate limit ends the lane `limited` with no retry. `detail` names the provider and the reset time when it is known. Resume with `continue` after the reset.
- A lane with no output for an hour is killed and ends `failed`. Change it with `idle_timeout` in seconds; `0` disables it. A lane whose driver dies also ends `failed` the next time `status` or `wait` runs. `continue` resumes either one.
- A lane that ends `failed` usually has no report, and any report it left may be stale. Read `stderr.log` and `events.jsonl` in its state folder.
