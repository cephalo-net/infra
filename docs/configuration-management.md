# Cuttlefish configuration management

Status: superseded on 2026-12-21 by [deployment.md](deployment.md) (pull-based deploys). Kept as the record of v1: deploy-rs over Tailscale SSH, the `deploy` user and `OFFLINE_HOSTS` no longer exist.

Cuttlefish gets its full configuration from a public GitHub repository, owned by a free GitHub organization. Each change is a pull request. A merge queue takes the pull requests one at a time. For each one, a GitHub Actions job joins the tailnet, deploys `main` plus the change to cuttlefish with deploy-rs, and checks that the machine is healthy. Only a healthy change merges.

Thus `main` is always the live configuration. Each failure shows as a red check on the pull request that caused it. No deploy software runs on cuttlefish between deploys.

## Components

```mermaid
flowchart TB
  subgraph GH[GitHub, public]
    repo[Repository<br/>main = live configuration<br/>pull requests, issues]
    runner[Hosted runner<br/>check, trial, deploy jobs<br/>OIDC token per job]
  end
  subgraph TS[Tailscale]
    cp[Control plane<br/>identity federation<br/>ephemeral tag:ci node]
  end
  subgraph CF[cuttlefish, tailnet only]
    claude[Claude<br/>edits the repo]
    ssh[Tailscale SSH<br/>user deploy, tag:ci only]
    drs[deploy-rs<br/>remote build<br/>auto/magic rollback]
    gen[NixOS generations<br/>live = tip of main]
  end
  claude -- pull requests --> repo
  repo --> runner
  runner --> cp
  runner -- deploy-rs over SSH --> ssh --> drs --> gen
```

CI pushes each deploy to cuttlefish over the tailnet. GitHub stores no deploy secret: for each job, GitHub proves its identity to Tailscale, and Tailscale SSH lets the job in.

### Features in use

| Component | Feature | Used for |
| --- | --- | --- |
| GitHub repository | Ruleset on `main`, required checks `check` and `trial` | Only a change that passed a trial on the current `main` can merge |
| | Merge queue (`merge_group` event), build concurrency 1 | Runs trials one at a time, in order, on `main` plus the pull request. `main` moves only to a tested commit |
| | Pull request and issue creation: collaborators only | Anyone can read. Only you and Claude can make changes |
| | Auto-merge | On for every pull request: the `open-pr` skill turns it on with the author's token. It joins the queue when `check` passes |
| | Environment `cuttlefish` | Limits the Tailscale identity to deploy jobs, and records each live deploy |
| GitHub Actions (hosted runners) | OIDC token (`permissions: id-token: write`) | Proves the identity of the job to Tailscale. No stored secret |
| Tailscale | Workload identity federation | Exchanges the GitHub OIDC token for a Tailscale auth key. Only jobs from this repository and environment qualify |
| | `tailscale/github-action@v4`, ephemeral nodes | The job joins the tailnet as `tag:ci`. The node is removed when the job ends |
| | Access policy (grants) | `tag:ci` can reach only port 22 on `tag:server` |
| | Tailscale SSH | Lets `tag:ci` log in as user `deploy`. GitHub holds no SSH key |
| deploy-rs | `activate.nixos` | Activates the new system profile with `switch-to-configuration` |
| | `remoteBuild = true` | cuttlefish builds the configuration. GitHub needs no CUDA build and no binary cache |
| | `autoRollback` (on by default) | If activation fails, deploy-rs activates the previous profile again |
| | `magicRollback` (on by default), `confirmTimeout` | After activation, deploy-rs must connect again to confirm. If it cannot (lost network or SSH), cuttlefish rolls back by itself |
| NixOS | System generations | Each deploy is a numbered generation, available for rollback |
| | `system.configurationRevision` | Records the deployed commit in the running system |
| | `switch-to-configuration boot` (through `deploy --boot`) | Adds the boot entry without activation, for changes that need a reboot |
| | systemd-boot: `bootctl set-oneshot`, `set-default` | Boots a new kernel one time only. It becomes the boot default only after the health check passes |
| | Kernel parameter `panic=10`, hardware watchdog | A panic or hang reboots cuttlefish, which then starts the previous generation |
| | Boot menu | Last fallback, for firmware or hardware failures |

## Change flow

```mermaid
flowchart TB
  pr[Claude opens a pull request] --> check[check on the pull request<br/>evaluation, VM lockout test]
  check -- fails --> red1[Red check, nothing deployed]
  check --> queue[Auto-merge: joins the merge queue]
  subgraph MQ[merge queue, one at a time]
    qb[Queue branch: main + PR<br/>check runs again] --> trial[trial: join the tailnet]
    trial --> apply[Apply: switch or reboot]
    apply --> health[Health check from CI<br/>over the tailnet, up to 3 min]
    health --> merged[main moves to the tested commit]
  end
  queue --> qb
  qb -- fails --> red1
  apply -- fails --> rb[Automatic rollback, leaves the queue]
  health -- fails --> rm[CI applies main, leaves the queue]
  merged --> live[Apply main: no restarts, recorded as live]
  red1 -. Claude fixes and pushes again .-> pr
  rb -.-> pr
  rm -.-> pr
```

1. Claude makes a branch in the repo, commits the change, and opens a pull request.
2. `check` runs on the pull request: evaluation and the VM tests. This gives early feedback and does not touch cuttlefish. If it fails, the pull request gets a red check.
3. Claude opens the pull request with the `open-pr` skill, which turns on auto-merge with Claude's own token. When `check` passes, the pull request joins the merge queue.
4. The queue makes a temporary branch: `main` plus the pull request, plus any pull requests ahead of it. Only one temporary branch is tested at a time.
5. On the temporary branch, `check` runs again. Then `trial` runs (`needs: check`). It joins the tailnet and applies the temporary branch: cuttlefish builds it, then switches to it or reboots into it.
6. If activation fails, or deploy-rs cannot connect again to confirm, cuttlefish rolls back by itself. If the health check fails, the job deploys `main` again. In each case the pull request leaves the queue with a red check, and the next pull request starts.
7. If all checks pass, the queue moves `main` to the tested commit. Thus the tested configuration is always the merged configuration.
8. On the push to `main`, the `deploy` job deploys `main` with deploy-rs. This build is already active, so nothing changes and no service restarts. The node's environment records the commit as live.

In step 5, the apply step decides between a switch and a reboot. See "Apply step".

Bootstrap: until cuttlefish runs NixOS, the repository variable `DEPLOY_ENABLED` is not `true`, so `trial` and `deploy` are skipped (a skipped job counts as passing).

A node that is known to be down goes in the repository variable `OFFLINE_HOSTS` (names separated by spaces or commas). `scripts/changed-hosts.sh` then leaves it out of the trial and of the deploy, so changes can still merge, untested on that node. The node must still evaluate. When it is back, take it off the list and run the deploy workflow by hand (`gh workflow run deploy`): it applies `main` to every node and runs the health check. A node on the list runs an older generation until then. The `health` workflow skips it too.

## Repository and access

The repository is public, so anyone can read it: the code, its issues, and the pull requests that failed. Only you and Claude can change it.

### Repository settings

| Setting | Value | Purpose |
| --- | --- | --- |
| Visibility | Public | The full system, including failures, is visible |
| Pull request creation | Collaborators only | Outsiders can read and fork, but cannot open a pull request ([changelog](https://github.blog/changelog/2026-02-04-new-repository-settings-for-configuring-pull-request-access/)) |
| Issue creation (Settings → General → Features → Issues → Creation allowed by) | Collaborators only | Outsiders can read issues, but cannot open one ([changelog](https://github.blog/changelog/2026-06-29-restrict-issue-creation-to-collaborators-only/)) |
| Collaborators | You (admin). Claude's GitHub token has write access but no administration rights | Claude cannot change these settings |
| Actions: fork pull request workflows | Require approval for all outside collaborators | A second barrier, if the pull request setting is ever loosened ([docs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks)) |
| Ruleset on `main` | Required checks `check`, `trial`. Changes merge only through the merge queue. No direct pushes. No bypass, admins included | Only a change that passed a trial on the current `main` can merge |
| Merge queue | Build concurrency 1, squash. Required checks: `check`, `trial` | Trials run one at a time, in order. Each trial tests the commit that becomes `main` |
| Owner | A free GitHub organization (`cephalo-net`) | Merge queues need an organization-owned repository |
| Auto-merge | Enabled | On for every pull request through the `open-pr` skill. Auto-merge turned on by the github-actions bot does not join the queue |
| Secrets | None in the repository. How services get secrets is the secret layer, designed separately | The repository is public |

`scripts/github-setup.sh` applies these settings, except issue creation, which has no API.

### Workflow rules

- `check` runs on the `pull_request` and `merge_group` events. `trial` runs only on `merge_group`, with `needs: check`. Thus nothing deploys before the VM tests pass, and nothing deploys before a pull request is next in the queue.
- Workflows never use the `pull_request_target` trigger. That trigger runs whatever the approval settings say.
- The `trial`, `deploy` and `health` jobs use the environment of their node (`cuttlefish`, `nautilus`, `bigfin`). Each accepts only `main` and the merge queue branches (`gh-readonly-queue/main/*`), and each node's Tailscale identity accepts only tokens from its environment.

### Access to cuttlefish

- CI logs in as user `deploy` through Tailscale SSH. There is no sshd.
- `deploy` has passwordless sudo, because deploy-rs activates the system profile as root. Thus `deploy` is equal to root. The controls are the tag, the Tailscale identity and branch protection.
- `deploy` is in `nix.settings.trusted-users`, so it can build and register system closures.
- Nothing on cuttlefish runs between deploys. The deploy-rs activation code comes inside each deployed closure.
- **Local users cannot change the system.** `peter` and the agent users are not in `wheel`, have no sudo, and are not in `nix.settings.trusted-users`. `nixos-rebuild switch` and `switch-to-configuration` need root, so only `deploy` can activate a system. `users.mutableUsers = false` keeps these settings in the configuration.

### Emergency access

Tailscale SSH as `root`, only from your own devices, with action `check`: Tailscale asks you to sign in again before each session. Use it only if the normal flow cannot work, for example if GitHub or Tailscale is down.

1. Disable the deploy workflows (`gh workflow disable`), so that no deploy replaces the fix.
2. Log in as `root` and run `nixos-rebuild switch --flake <checkout>#cuttlefish` with the fix.
3. Open a pull request with the same fix.
4. Enable the workflows again. The pull request then goes through the normal flow.

### What the public can see

Everything in the repository is visible: the list of services, ports, usernames and hardware. Nothing listens outside the tailnet, so this is information, not a way in.

## Tailscale access for CI

Each deploy job joins the tailnet as a temporary node. It uses a short-lived GitHub OIDC token, so GitHub stores no Tailscale key and no SSH key ([Tailscale GitHub Action](https://tailscale.com/docs/integrations/github/github-action), [workload identity federation](https://tailscale.com/docs/features/workload-identity-federation)).

### One-time setup

1. **Tags.** In the tailnet policy file, add `tag:ci` and `tag:server` to `tagOwners`, owned by `autogroup:admin`. Tag cuttlefish as `tag:server`. Tagged nodes do not expire.
2. **Network access.** Add a grant: `tag:ci` can reach `tag:server` on port 22 only. `tag:ci` gets no other access in the tailnet.
3. **First boot.** cuttlefish joins with a one-time, pre-approved auth key tagged `tag:server`, written to `/var/lib/secrets/tailscale-authkey` at install (`services.tailscale.authKeyFile`). It is not in git.
4. **SSH access.** Add a Tailscale SSH rule: action `accept` (not `check`), source `tag:ci`, destination `tag:server`, user `deploy`. Add a second rule for emergency access: action `check`, source your own user, destination `tag:server`, user `root`. On cuttlefish, set `services.tailscale.extraSetFlags = [ "--ssh" ]`.
5. **Federated identity.** In the admin console, create a federated identity for GitHub Actions. Scope: `auth_keys`, tag `tag:ci`. Subject: `repo:cephalo-net@366714953/nix-config@1489063321:environment:cuttlefish` (GitHub's immutable subject format, used by repositories created after July 2026). Thus only jobs in this repository that use the environment `cuttlefish` get a key.
6. **Workflow.** In each deploy job, set `permissions: id-token: write` and `environment: cuttlefish`, and add the `tailscale/github-action@v4` step with the client ID and audience (environment variables `TS_CLIENT_ID`, `TS_AUDIENCE`).

The exact policy snippet is in [SETUP.md](../SETUP.md).

### Each job

1. GitHub gives the job an OIDC token that names the repository and the environment.
2. The action exchanges the token for an auth key and joins the tailnet as an ephemeral `tag:ci` node.
3. deploy-rs connects to `deploy@cuttlefish` through Tailscale SSH.
4. When the job ends, the node logs out and Tailscale removes it.

The client ID and the audience are not secret. They can be in the public workflow file.

## Checks before deploy

The `check` job runs on a GitHub-hosted runner. It must pass before the trial starts. It finds most problems without touching cuttlefish.

| Check | Command | Finds |
| --- | --- | --- |
| Evaluation | `nix flake check` | Syntax errors, wrong option names and types, failed assertions |
| Lockout test | A NixOS VM test boots the new configuration | Tailscale does not start, sshd listens, the firewall does not trust `tailscale0`, a user other than `deploy` can become root |
| Service tests | The same VM test calls the main services | Services that do not start or do not answer. The VM test leaves out GPU packages, so it does not need a CUDA build |

deploy-rs `deployChecks` is not used: both of its checks embed the system path, so they would build the whole system, CUDA included, on the GitHub runner. deploy-rs validates the deploy definition when it deploys.

The full system build runs on cuttlefish, in the trial (`remoteBuild = true`). The Nix store on cuttlefish is the cache: a second deploy of the same commit does not build again. A build failure shows in the `trial` log, and nothing is activated.

These rules also prevent bad changes:

- The base is the stable NixOS release. Only specific packages come from nixpkgs-unstable.
- The kernel and the NVIDIA driver have explicit pins. They do not change with a normal version update.
- Version updates (`flake.lock`) and configuration changes are in separate pull requests. Thus a failure always has one cause.

## Trial deploy and rollback

```mermaid
flowchart LR
  j[1. Join the tailnet<br/>OIDC token, tag:ci] --> a[2. Apply<br/>switch, or reboot] --> h[3. Health check<br/>SSH, units, services, GPU]
  a --> ar[autoRollback<br/>activation fails]
  a --> mr[Lost contact<br/>switch: magicRollback<br/>reboot: one-time boot falls back]
  h --> rd[Redeploy main<br/>health check fails]
  h --> ok[Pass<br/>check turns green]
```

A trial changes the live system. All changes go through the same steps, whether they need a reboot or not. If a trial fails, cuttlefish returns to the `main` configuration.

### Apply step

The trial, the return to `main` and the deploy after the merge all use one apply step (`scripts/apply.sh`). It decides between a switch and a reboot by itself. It uses the same rule as the NixOS `system.autoUpgrade` module with `allowReboot`.

1. Build the configuration on cuttlefish.
2. Compare the `initrd`, `kernel` and `kernel-modules` links of the new build with `/run/booted-system`.
3. **If they are the same:** deploy-rs activates the build. Changed services restart. Unchanged services continue without interruption. `autoRollback` and `magicRollback` (5-minute `confirmTimeout`) protect the switch.
4. **If they are different:** boot the new build one time only. The current generation stays the boot default until the new one passes.
   1. Run `deploy --boot` to add the boot entry of the new build.
   2. Find the boot entries of the current generation and of the new build. NixOS names entries by hash (`nixos-<hash>.conf`), so the step finds each entry by the system path in its `init=` line.
   3. Run `bootctl set-default <current entry>`, so the boot default stays the current generation, and `bootctl set-oneshot <new entry>`, so only the next boot uses the new build.
   4. Run `systemctl reboot`. Wait for cuttlefish on the tailnet for up to 10 minutes.
   5. Check that `/run/booted-system` is the new build. If it is not, the boot fell back: the step fails.
   6. After the health check passes, run `bootctl set-default <new entry>`. Only then is the new build permanent.

A failed or hung boot cannot make the new build permanent. The next boot, from any cause, uses the previous generation. Two settings make that next boot happen without you:

- `boot.kernelParams = [ "panic=10" ]`: after a kernel panic, the kernel reboots after 10 seconds.
- The hardware watchdog (`systemd.settings.Manager.RuntimeWatchdogSec`): if the system hangs, the watchdog reboots it.

The NVIDIA driver is a kernel module, so a driver change always takes the reboot branch. A kernel parameter or firmware change does not change these links. It applies at the next reboot.

### Trial steps

1. **Join the tailnet.** The job joins as an ephemeral `tag:ci` node.
2. **Apply** the queue branch.
3. **Check the health from outside** (`scripts/health.sh`), for up to 3 minutes:
   - SSH answers, and no system unit is in the failed state.
   - Tailscale runs, and each service answers on its health endpoint.
   - `nvidia-smi` works (where there is a GPU), which also tests that the driver and the kernel module match.
4. **Finish.** If the health check passes, the check turns green. If not, the job returns cuttlefish to `main` and the check turns red with the output. After a switch, it applies `main`. After a reboot, it reboots once more: the one-time boot is used, so cuttlefish starts the previous generation.

### Failure cases

| Failure | Result |
| --- | --- |
| Activation fails | `autoRollback` activates the previous profile. Red check |
| Connection lost after a switch | `magicRollback`: cuttlefish activates the previous profile by itself. Red check |
| Health check fails after a switch | The job applies `main`. Red check with the output |
| Health check fails after a reboot | The job reboots cuttlefish. The one-time boot is used, so it starts the previous generation. Red check with the output |
| New kernel panics or hangs | `panic=10` or the watchdog reboots cuttlefish into the previous generation. The booted-system check fails. Red check |
| cuttlefish not back 10 minutes after a reboot | Red check. If neither `panic=10` nor the watchdog reboots it, a power cycle brings back the previous generation |
| cuttlefish reboots during a switch trial | deploy-rs made the trial the boot default, so cuttlefish starts it. Run the `deploy` workflow by hand to apply `main` |

### Failure after the merge

The `deploy` job applies the commit that passed the trial. It is already running, so nothing changes. If the job fails, `autoRollback` or `magicRollback` restores the previous profile and the job turns red.

### Risks

- A reboot restarts all services. The service requirements (durable state, automatic restart) cover this. See [service-layer.md](service-layer.md).
- Broken firmware or hardware is the only failure that needs the console. Kernel and driver failures return to the previous generation by themselves.
- The one-time boot needs systemd-boot (not GRUB), and firmware that handles the `bootctl` EFI variables correctly. Test it on cuttlefish before the first kernel change. cuttlefish booted in legacy BIOS mode with GRUB under Arch, so NixOS is installed in UEFI mode. If the EFI variables of the board are not reliable, use GRUB with `grub-reboot`, which gives the same one-time boot.

## Special cases

| Case | Procedure |
| --- | --- |
| Kernel or NVIDIA driver change | The apply step reboots cuttlefish. See "Apply step" |
| Two pull requests at the same time | The merge queue tests them one at a time, in order. Each one is tested on top of the pull requests ahead of it. If one fails, it leaves the queue and the next one starts |
| Trial job stops before it finishes (cancelled, or GitHub fails) | The trial configuration can stay live and stay the boot default. Run the `deploy` workflow by hand to return to `main` |
| cuttlefish offline | The trial cannot connect. The check turns red with "unreachable". Nothing changes on cuttlefish |
| Version update (`flake.lock`) | Claude runs `nix flake update` and opens a pull request. It goes through the normal flow. If the update changes the kernel or driver, the trial includes a reboot |
| Configuration that needs the GPU | The VM tests leave out GPU packages. The trial health check uses the real GPU |

## Observability

GitHub is the main view. You do not need to log in to cuttlefish to know what it runs.

| State | Where it shows |
| --- | --- |
| Live configuration | The tip of `main`. Each node's GitHub environment records each deploy with its commit |
| Change under trial | The `trial` check on the pull request, in progress, with the live job log. The merge queue page shows the waiting pull requests in order |
| Failed check or trial | A red check on the pull request. The job log has the build, activation or health check output. GitHub sends a notification |
| Rollback by cuttlefish | A red `trial` check. The deploy-rs output in the log shows `autoRollback` or `magicRollback` |
| Reboot | The `trial` log shows the reboot, the wait and the health check |
| Running commit on the machine | `nixos-version --configuration-revision`. The configuration sets `system.configurationRevision` to the commit |

All pull requests, failed or merged, stay in the repository history. Both are public. Notifications come from GitHub only: failed checks, new issues and comments.

## Open decisions

- **Timeouts:** a 5-minute `confirmTimeout` (60 seconds until 2026-12-21, when nautilus's slow disk took longer than that to activate) and a 3-minute health check.
