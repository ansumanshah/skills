# Scripts

`check.ts` is the repo gate: valid skill frontmatter, relative links and heading anchors, matching plugin versions, no personal paths, and no obvious secrets.

```bash
bun scripts/check.ts
```

`install-local.sh` atomically installs `build-queue` (and `delegate`, if built) into `~/.local/bin` and symlinks all skills into `~/.agents/skills`. Replacing binaries via a new inode + `mv` keeps already-running `build-queue` shells from breaking on updates.

```bash
sh scripts/install-local.sh
```
