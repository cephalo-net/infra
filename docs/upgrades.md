# Cuttlefish worthwhile upgrades

Status: backlog. Last updated 2026-12-08.

These additions improve [configuration-management.md](configuration-management.md), but the system works without them. Each one is independent. Add them when the need appears.

## Upgrade list

| Upgrade | Benefit | Cost | Custom or built in |
| --- | --- | --- | --- |
| Restart list on each pull request | You see which services a change restarts, before it deploys | One step in the `trial` job | Custom step. Uses NixOS `dry-activate` |
| Maintenance window for reboot trials | Reboots happen only at times you choose, not during your work | A GitHub environment with a wait timer or your approval | Built in (GitHub environments) |
| Drift detection | An issue opens if cuttlefish runs a commit that is not `main` | A scheduled workflow | Custom |
| Control-plane drift detection | An issue opens when the tailnet policy or DigitalOcean differs from `main` (edits in a console) | A scheduled policy test and `tofu plan -detailed-exitcode` | Custom |
| Deploy pause | A long job can stop deploys from the machine itself | A check in each deploy job, a group and a directory | Custom |
| Weekly version updates | `flake.lock` stays current without a request | A scheduled workflow | Custom, or a ready-made action |
| Author check for agent pull requests | Agents other than Claude cannot deploy without your approval | A condition in the `trial` job, a GitHub environment with a reviewer | Built in (GitHub environments) |
| Phone notifications | Push messages for failures and rollbacks | An ntfy topic and one step | Custom |
| Binary cache | Builds run on GitHub, not on cuttlefish | A Cachix or attic cache, CI write access | Built in (Nix substituters). **Done 2026-12-21:** the Spaces bucket `cephalo-nix-cache` ([deployment.md](deployment.md)) |

## Details

### Restart list on each pull request

Before the deploy, the `trial` job runs `switch-to-configuration dry-activate` on the new build. The output lists the units that the change will restart, reload, start and stop. The job posts the list as a pull request tag, for example "Restarts: openrouter-proxy, app-blog".

### Maintenance window for reboot trials

In v1, a reboot trial runs as soon as its pull request is next in the queue. With this upgrade, the reboot step uses a GitHub environment `reboot` instead of `cuttlefish`. The environment has a wait timer (for example, until 02:00) or needs your approval. The pull request waits in the queue until then. Other pull requests behind it also wait, so keep the window short. The Tailscale federated identity accepts only the `cuttlefish` environment, so add a second identity for `reboot`.

### Drift detection

A scheduled workflow runs every hour on a GitHub-hosted runner. It joins the tailnet and reads `nixos-version --configuration-revision`.

- If the running commit is not the tip of `main`, and no trial runs, it opens an issue.
- If the running commit is from a trial that stopped more than 2 hours ago, it deploys `main` and comments on the pull request.
- When the running commit is `main` again, it closes the issue.

### Deploy pause

To protect a long job, create the file `/var/lib/deploy/pause` on cuttlefish. The `trial` and `deploy` jobs look for it over SSH. If it is there, they wait for up to 30 minutes, then fail with "paused". Remove the file to allow deploys again. Members of the group `deploy-pause` (`peter` and the agent users) can write the directory.

This is the only pause that local agents can use without GitHub access. Without it, use `gh workflow disable`.

### Weekly version updates

A scheduled workflow runs `nix flake update` each week and opens a pull request with the `nvd diff` output. The pull request goes through the normal flow. If the kernel or driver changes, the trial includes a reboot.

### Author check for agent pull requests

Give each agent other than Claude its own GitHub identity (a GitHub App). The `trial` job reads the author of each pull request in the merge group. For you and Claude it uses the environment `cuttlefish`. For other authors it uses an environment with you as the required reviewer, so the trial waits for your approval. A GitHub App token would also let these agents turn on auto-merge themselves.

### Phone notifications

A step at the end of each deploy job sends a message to an ntfy topic when a trial fails, a rollback happens or a reboot is needed. GitHub notifications already cover failed checks.

### Binary cache

**Done 2026-12-21** as part of deployment v2 ([deployment.md](deployment.md)): CI builds every node and pushes it to a Spaces bucket. The original idea: with a Cachix or attic cache, GitHub-hosted runners can build the full system and push the result. cuttlefish then downloads it and does not build. This moves build load off cuttlefish. CUDA builds can exceed the disk and time of hosted runners, so test this first.
