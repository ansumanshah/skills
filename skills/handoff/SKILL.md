---
name: handoff
description: Pack up a coding session before /clear, context compaction, or switching models so the next agent resumes without re-reading the repo. Use for "write a handoff", "checkpoint this session", "prep for /clear", or "hand this off to another agent".
---

# Handoff

Create a compact, verified checkpoint so a fresh session can continue immediately without re-exploring the codebase or repeating failed attempts.

## 1. Capture live state

Never summarize git state from memory. Run:

```sh
git branch --show-current
git rev-parse --short HEAD
git status --short
git diff --stat
```

If a background job, dev server, or `delegate` lane is running, capture its ID and status (`build-queue --status`, `delegate status`).

Finish when every branch, SHA, and dirty file listed below comes directly from command output.

## 2. Write the handoff block

Keep it concise and factual. Use these six headings:

- **Goal:** the user's requested outcome in one or two sentences.
- **Current state:** branch, HEAD SHA, uncommitted files, active background jobs/lanes, and any worktree path.
- **Verified facts:** exact commands run and their real results (exit codes, passing/failing counts, key log paths). Separate verified checks from assumptions.
- **Dead ends tried:** approaches that failed and why, so the next agent does not repeat them.
- **Next steps:** numbered actions in order, each with a checkable finish line and the exact file paths to touch.
- **Open decisions:** unresolved choices waiting on the user.

Finish when a fresh session could execute step 1 of Next steps without asking where anything lives.

## 3. Output and safety

- Default: print the handoff block directly in chat so the user can copy it or run `/clear` and paste it.
- Only write a handoff file when the user asks; prefer a repo-ignored scratch path and never commit temporary handoff notes unless requested.
- Never include secrets, tokens, cookies, or private credentials.
- For the receiving agent, use [take-over](../take-over/SKILL.md) to verify the handoff as a lead before changing code. For a headless cross-model handoff, launch a worker with [delegate](../delegate/SKILL.md).
