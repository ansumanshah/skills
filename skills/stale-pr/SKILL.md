---
name: stale-pr
description: Judge whether an old pull request that fell behind its base should still exist, and refresh it if so. Triggers on "refresh this PR", "rebase this old PR", "is this PR still relevant", "update the stale PR", "should we close this PR", "revive PR 123". A question about relevance stays read-only.
---

# stale-pr

Update an old PR, and decide if it should live. Post comments only when asked, through [reply-pr](../reply-pr/SKILL.md).

## Rules

- `<base-remote>` is the remote for the repository the PR targets: often `upstream` in a fork clone, otherwise `origin`. Fetch the base (`git fetch <base-remote> <base>`) and the PR head (`git fetch <base-remote> pull/<n>/head`, which also covers fork PRs).
- Treat existing worktree changes as the user's. When you need a checkout, use a disposable worktree inside the repo.
- Refreshing permits merging the base into, and pushing, the PR's own branch only, unless a caller such as [take-over](../take-over/SKILL.md) says otherwise. It does not permit merging the PR, close, base change, or scope growth.
- Merge the base in instead of rebasing, and push normally. Never force-push: other people's commits and review comments stay attached to the existing history.

## Steps

1. Record the PR: URL, state, base, head SHA, author, checks, reviews.
   ```
   gh pr view <pr> --json url,state,baseRefName,headRefName,headRefOid,headRepository,headRepositoryOwner,isCrossRepository,author,statusCheckRollup,reviews
   ```
2. Read everything: diff, description, threads, linked issues.
3. State its smallest goal in one or two sentences.
4. See what landed on the base since the branch diverged. Use the recorded `headRefOid` as `<head>`; a fork PR's branch is not local.
   ```
   git log --oneline $(git merge-base <base-remote>/<base> <headRefOid>)..<base-remote>/<base> -- <touched paths>
   ```
5. Search for PRs that replaced or compete with it.
6. Answer each, with evidence, before the verdict:
   - Is the problem already solved?
   - Did interfaces move?
   - Does ownership now overlap with other code?
   - Was the code this PR changes removed?
   - Would it bring back old behavior?
   - Does the benefit still pay for upkeep?

A clean merge is not evidence the PR is still right. Judge by intent.

## Verdict

Pick one:

- REFRESH: merge the base in, resolve, test, push. If the user only asked whether the PR still belongs, report the verdict and stop before merging the base in.
- REWORK: explain the smallest credible rewrite. Stop unless asked to do it.
- CLOSE: cite the evidence. Stop. Never close without permission.

## For REFRESH

1. In the disposable worktree, check out the recorded head and run `git merge <base-remote>/<base>`.
2. Resolve conflicts by current intent and the base's newer rules. On a real design conflict, stop and reconsider the verdict.
3. Check what the update did: `git show --remerge-diff <merge-commit>` (Git 2.35+) shows how conflicts were resolved, and `git diff <base-remote>/<base>...HEAD` should still hold only the PR's own change.
4. Run focused checks. Use `build-queue <command>` when installed.
5. Push to the PR's head repository, not always `origin`. For a fork PR (`isCrossRepository`), use a remote for `<headRepositoryOwner>/<headRepository>`. That works when you can write to the fork or the author allowed edits from maintainers. Right before the push, fetch the head again and compare it with the recorded head:
   ```
   git fetch <head-remote> <headRefName>
   git rev-parse FETCH_HEAD
   git merge-base --is-ancestor <recorded-head> FETCH_HEAD
   ```
   - Same SHA: `git push <head-remote> HEAD:<headRefName>`.
   - Different SHA, ancestor check passes: the PR gained commits. Read them, run `git merge FETCH_HEAD`, record the new head, and redo from step 3.
   - Ancestor check fails: someone rewrote the branch. Do not push or merge the old history, because that restores commits they removed. Record the new head and redo from step 1 on it.
6. If the push is rejected as non-fast-forward or `fetch first`, repeat step 5. If it is refused for any other reason (permission, branch rule, hook), stop and report.

## Report

Lead with the verdict. Then give: base changes, conflicts, push result, checks, and the remaining decision. Keep facts and judgment in separate lines, and label each.
