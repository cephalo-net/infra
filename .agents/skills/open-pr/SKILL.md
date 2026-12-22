---
name: open-pr
description: Open a pull request in cephalo-net/nix-config with auto-merge turned on, so it joins the merge queue when `check` passes. Use this for every change to this repository instead of `gh pr create`.
---

# open-pr

Every change to cuttlefish goes through a pull request. A pull request merges only through the merge queue, and it joins the queue only if auto-merge is on. Auto-merge must be turned on with the author's own token: when the github-actions bot turned it on, the pull request never joined the queue.

## Steps

1. Work on a branch, not `main` (`main` accepts no direct pushes).
2. Before you push, run:
   - `nix fmt -- $(git ls-files '*.nix')`
   - `nix flake check --no-build`
   - `nix eval --raw .#nixosConfigurations.cuttlefish.config.system.build.toplevel.drvPath`
3. Commit and push the branch: `git push -u origin <branch>`.
4. Open the pull request with auto-merge:

   ```sh
   .agents/skills/open-pr/open-pr.sh --title "<what changed>" --body "<why, and how it was tested>"
   ```

   Arguments go to `gh pr create`. The script prints the pull request URL, then turns on auto-merge (squash).

5. Watch it: `gh pr checks <number> --watch`. `check` runs on the pull request, then again on the merge queue branch, followed by `build` and `candidates` (the commit is tried on the online canaries, nautilus and bigfin, through candidate pointers) and `trial`.
6. If a check fails, read the job log (`gh run view <run-id> --log-failed`), push a fix to the same branch, and the pull request goes through the queue again.

## Rules

- One concern per pull request. Keep `flake.lock` updates separate from configuration changes.
- The pull request body says what changed and why. End it with the Claude Code attribution line if Claude wrote it.
- Do not merge by hand and do not bypass the queue.
