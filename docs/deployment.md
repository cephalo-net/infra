# Deployment v2: pull-based deploys

Status: current (issues #59 and #60). Last updated 2026-12-21. The pull path is the only deploy path: deploy-rs, the `deploy` user, CI SSH and `OFFLINE_HOSTS` are gone. It replaces the push deploys of [configuration-management.md](configuration-management.md) (deploy-rs over Tailscale SSH) step by step; that doc stays current until the cutover (M7).

Goals:

- **One source credential.** No deploy key per service repository.
- **Offline nodes catch up on their own.** A node that was down applies the current release when it is back, with the same health check and rollback as a trial.
- **CI never logs in to a node.** No CI SSH, no `deploy` user.

## Overview

```mermaid
flowchart LR
  subgraph GH[GitHub]
    src[Service repos<br/>cephalo-net/*]
    infra[infra: main]
    ptr[infra: deploy branch<br/>releases/, candidates/]
    ci[CI jobs<br/>App token, env deploy]
  end
  subgraph DO[DigitalOcean Spaces]
    cache[bucket cephalo-nix-cache<br/>signed by CI]
  end
  node[Every node:<br/>cephalo-pull agent<br/>status on :9990]
  src -- bump PRs --> infra
  infra --> ci
  ci -- build, nix copy --> cache
  ci -- write pointer --> ptr
  node -- git fetch --> ptr
  node -- substitute --> cache
  ci -- read status --> node
```

1. A change merges through the merge queue, as today.
2. CI builds every node's system and pushes it to the cache on nautilus.
3. CI writes a pointer for each node on the `deploy` branch.
4. Each node's agent reads its pointer, copies the system from the cache, switches (or reboots), checks its health, and rolls back by itself if the check fails. It publishes what it did on a small status endpoint.

## Sources: one GitHub App

- One GitHub App on the `cephalo-net` organization, installed on `infra` and the service repositories. Permissions: contents (read and write), pull requests (read and write). Its ID and private key are the repository secrets `APP_ID` and `APP_PRIVATE_KEY`.
- Each job mints a 1-hour installation token with `actions/create-github-app-token`, narrowed to what the job needs: `check` and the builds get contents read on the service repositories; the bump workflow gets contents and pull requests write on `infra` only.
- Service repositories live in `cephalo-net`. Flake inputs are `github:cephalo-net/<name>`; Nix reads them with the token through `access-tokens = github.com=<token>`.
- There are no deploy keys, no `SERVICE_KEYS` secret, no SSH aliases, and no keys on the nodes. Nodes never fetch sources: they only copy built systems from the cache.

## Bumps: a scheduled workflow

The `bump` workflow runs on a schedule (every 15 minutes), after every merge to `main` (the deploy workflow dispatches it, because GitHub skips many scheduled runs), and by hand. For each service input it compares the repository's `main` with `flake.lock`. It updates every one that moved, and only those, in one pull request with auto-merge (`bump/services`), so they take one turn in the merge queue. A service with `autoMerge = false` gets its own (`bump/<name>`). All of it uses the App token. Pull requests made with an App token start workflows; the merge queue does the rest. No node takes part, so bumps work while any node is down. The `cephalo-bump` timer on cuttlefish is removed.

A bump that fails, in `check` or in the merge queue, stays open and is not split or tried again with the same commits. When any service has a newer commit, the next run rebuilds the pull request from `main` with the latest of each and queues it again. If the fix was in `infra` instead, queue it again by hand (`gh pr merge --auto --squash bump/services`). Nothing notifies anyone of a failed bump yet ([design-backlog.md](design-backlog.md)).

## Builds and the binary cache

- **The cache is a private Spaces bucket**, `cephalo-nix-cache` in nyc3 (`modules/cache.nix`, Nix store URL `s3://cephalo-nix-cache?endpoint=nyc3.digitaloceanspaces.com&region=us-east-1`). No cache server runs anywhere: each node's Nix daemon substitutes from the bucket, and CI writes to it with `nix copy`. A node that is down blocks neither merges nor the other nodes.
- **Signing:** CI signs every path as it uploads it, with the key `cephalo-nix-cache-1` (secret `NIX_CACHE_SIGNING_KEY`, only in the GitHub environment `deploy`). Every node trusts only its public half (`cephalo.cache.publicKey`). The bucket is not what nodes trust: a path without that signature is refused.
- **Keys:** two Spaces keys limited to the bucket, made by the owner (SETUP.md). Read: on every node, for the Nix daemon (sops: `secrets/servers/nix-cache.yaml`, and `secrets/bigfin/nix-cache.yaml` encrypted to bigfin's own key). Read-write: `NIX_CACHE_ACCESS_KEY_ID` and `NIX_CACHE_SECRET_ACCESS_KEY` in the environment `deploy` only. Pull request workflows can neither push nor sign, so they cannot put a path in the cache that a node would trust.
- **Builds:** in the merge queue, a `build` job (environment `deploy`) asks the bucket for each node's system and builds, on the GitHub runner, only the ones it lacks, cuttlefish included. The runner reads the bucket too, so it builds only what the commit changes (about 13 small derivations per node for the commit stamp alone) and never compiles the NVIDIA driver again until nixpkgs moves; `nix copy` uploads the missing paths of the closure (zstd). A node that does not build blocks the merge, even if it is offline.
- **Size and retention:** `nix copy` stores whole closures, including paths that cache.nixos.org also has (attic would have left those out), a few GB per node at first and the changed paths after. No retention period yet: an offline node must still find its release when it returns. The Spaces subscription includes 250 GiB, shared with the state bucket.

## Release pointers

The `deploy` branch of `infra` holds one small JSON file per node. It has no history worth keeping and no code.

```json
releases/<node>.json    {"node": "nautilus", "rev": "<commit>", "storePath": "/nix/store/...-nixos-system-nautilus-...", "time": "<UTC>"}
candidates/<node>.json  {"node": "nautilus", "rev": "<commit>", "storePath": "/nix/store/...", "expires": <unix time>, "run": "<workflow run URL>"}
```

- After each push to `main`, the `deploy` workflow builds (from the cache: the queue already built it) and writes `releases/<node>.json` for every node, and removes the candidates.
- Only CI writes the branch: a ruleset on `deploy` blocks every update, with one bypass: the GitHub App `cephalo-ci`. The `release` and `candidates` jobs (environment `deploy`) mint a 1-hour App token with contents write on `infra` only. There is no deploy key. Trade-off: the App key is a repository secret (pull request checks need it to read the service repositories), so a workflow on any branch could mint such a token and point a node at a path already in the cache, such as an older release. It cannot add paths: the cache write and signing keys live only in `deploy`. Only collaborators (the owner, Claude) push branches, and they can already open pull requests that merge.
- Writers retry on a non-fast-forward push (the queue and the deploy workflow can write at the same time).

## The pull agent (`cephalo-pull`)

A NixOS module (`modules/pull.nix`) on every node. A root service, started at boot and by a timer every minute.

1. **Read the pointer.** `git fetch --depth 1` of the `deploy` branch over HTTPS (public, no credential, no API rate limit). The target is the candidate if there is one that has not expired and has not failed here; otherwise the release.
2. **Copy.** If the target differs from the running system: `nix-store --realise <storePath>` from the cache. The signature must match the cache key; nothing is built on the node.
3. **Apply.** The rule of the old `scripts/apply.sh` (and of NixOS `system.autoUpgrade`): compare `initrd`, `kernel` and `kernel-modules` with `/run/booted-system`.
   - Same: set the system profile and run `switch-to-configuration switch`. The agent's own unit has `restartIfChanged = false`, so the switch does not stop it.
   - Different: set the profile, `switch-to-configuration boot`, then on systemd-boot keep the old entry as the default and `bootctl set-oneshot` the new one (on GRUB, the new one becomes the default), and reboot. The agent writes its state first, and finishes the job at the next boot.
4. **Health** (`cephalo-node-health`), for up to 3 minutes: no failed system unit, Tailscale running, the `deploy` branch still reachable, `cephalo-health` (every hosted service), and `nvidia-smi` where there is a GPU.
5. **Roll back** if the health check fails: the previous system is set again and switched to (or booted, after a reboot). The failed store path is remembered and not tried again; the node waits for the next pointer.
6. **Status.** `/run/cephalo-pull/status.json`, served read-only on `127.0.0.1:9990` and on the tailnet with `tailscale serve --tcp=9990`: `http://<node>:9990/status.json`. Fields: `node`, `mode`, `state` (`idle`, `applying`, `rebooting`, `applied`, `failed`, `dry-run`), `current` (rev, store path), `target` (`release` or `candidate`, rev, store path), `message`, `time`.

If the agent stops halfway (power cut, panic), its state file names the step, and the next run finishes or undoes it. A hang or panic after a reboot change is handled as today: `panic=10` and the watchdog reboot into the previous default.

`mode = "dry-run"` (M6) reads, copies and reports what it would do, and changes nothing. Owner and agents can pause and resume the agent on a node: `peter` may start and stop `cephalo-pull.timer` and `cephalo-pull.service` (a polkit rule), and nothing else.

## Trials: candidate pointers on online canaries

In the merge queue, after `check` and `build`:

1. For each canary whose system changes (commit stamp ignored, `scripts/changed-hosts.sh`): **nautilus** for the servers, **bigfin** for the edge. A change that touches only cuttlefish has no canary; it is built, and cuttlefish's own agent applies it with health check and rollback.
2. CI reads the canary's status endpoint. If it does not answer, or its status is more than 5 minutes old (the agent is paused), the canary is **skipped** with a warning: an offline or paused node is never trialled and never blocks the queue.
3. CI writes `candidates/<canary>.json` (expires in 60 minutes) and polls the status endpoint until the node reports `applied` or `failed` for that store path (up to 30 minutes, for reboots).
4. `applied` on every trialled canary: `trial` passes and the pull request merges. The canary stays on the candidate, which is the commit that becomes `main` (the queue commit is fast-forwarded), so the release changes nothing there.
5. `failed`, a timeout, or a cancelled job: the candidate is removed (also in an `always()` step), `trial` fails and nothing merges. The node already rolled back by itself; with the candidate gone, its target is the release again.

Non-canary nodes (cuttlefish) and canaries that were offline get the change only through the release pointer, and catch up when they are back.

## Tailnet and identities

- One CI tag, `tag:ci`, from one federated identity bound to the GitHub environment `deploy` (`main` and `gh-readonly-queue/main/*`). It reaches only the status port (9990) on every node. No SSH. The cache is a Spaces bucket, reached over the internet.
- bigfin (`tag:edge`) reaches nothing on the tailnet; it reads the cache bucket over the internet with its read key.
- Removed at the cutover (done): `tag:ci-edge`, the CI SSH rules and the `tcp:22` grants, the per-node identities and GitHub environments, the `deploy` user and its sudo rule, deploy-rs, `scripts/apply.sh` (its rule moves into the agent), `OFFLINE_HOSTS`.
- The owner's access does not change, and the policy's `sshTests` protect it.

## Threat model

| Actor or failure | What it can do | What limits it |
| --- | --- | --- |
| A pull request (any branch, its own workflows) | Read the service repositories, push `bump/` branches, open pull requests (App token) | No tailnet identity and no cache push token: these live in the environment `deploy` (main and queue branches only). With the App key it could move a node to a path already in the cache (see "Release pointers"); new code reaches a node only by merging |
| A pull request in the merge queue | Its workflows run with the `deploy` environment: build, push to the cache, write candidate pointers | Same as today: being in the queue means being trialled as root on the canaries. Only collaborators (owner, Claude) open pull requests |
| Leaked App token | Contents and pull requests on the installed repositories, for at most one hour | `main` accepts only the merge queue; a leaked token could also point nodes at paths already in the cache (an older release), not add new ones |
| Leaked cache write key | Upload or delete objects in the bucket | Without the signing key an upload is refused by every node; deleting objects only makes nodes build or wait. Kept in `deploy`; rotate in the Spaces console |
| Leaked cache signing key | Sign paths that every node trusts | It must also get them into the bucket (write key) and named by a pointer (an App token); the write and signing keys live only in `deploy`. Rotate: a new key and one pull request changing `cephalo.cache.publicKey` |
| Compromised bigfin | Read the cache with its read key (public sites and service code, no secrets: secrets are sops files decrypted on the node) | The key is read-only and limited to the bucket; bigfin reaches no server on the tailnet |
| GitHub down | No new releases | Nodes keep running their current system |
| Spaces down | No builds can be pushed, so nothing merges; nodes cannot fetch new releases | Nodes fall back to building, after a 5-second timeout. Node systems are unaffected |
| Bad release | The node's health check fails, it rolls back, and reports `failed` | The trial catches most of these first; the release pointer is fixed by a new commit |

## Rollback

| Failure | Result |
| --- | --- |
| Switch fails or health fails after a switch | The agent switches back to the previous system and reports `failed` |
| Health fails after a reboot | The agent boots the previous system (one more reboot) and reports `failed` |
| New kernel does not boot (systemd-boot) | The one-time boot falls back; the agent sees the old system booted and reports `failed` |
| New kernel does not boot (GRUB, bigfin) | The DigitalOcean console, as today |
| Candidate fails | The node rolls back; CI removes the candidate; the pull request leaves the queue with a red `trial` |
| A release fails on an offline node when it returns | The node rolls back and reports `failed`; a fix merges as a new release |
| By hand | Revert the commit (a new release), or stop the agent on the node and use the boot menu |

## Migration (issue #59)

M0 safety, M1 this doc, M2 the App and repo transfer, M3 bumps in CI, M4 the cache, M5 the pointers, M6 the agent in dry-run on every node, M7 cutover (nautilus, then bigfin; trials through candidates; then the old path and the per-node identities are removed), M8 docs. The old deploy path keeps working until the new one is proven on nautilus and bigfin.

### Cutover, node by node (done 2026-12-21)

During the move, the repository variable `PULL_NODES` named the nodes that the pull agent deployed; the old path (`trial-host`, `revert`, the deploy-rs `deploy` job) left them out, and the merge queue tried them through candidates. A node joined in two steps: its configuration set `cephalo.pull.mode = "apply"` through a pull request that the old path still tried (the agent reported `ahead` meanwhile: it never takes a node back to an older commit that it did not put there itself), then it was added to `PULL_NODES`. nautilus went first, then bigfin; then the old path, `PULL_NODES` and `OFFLINE_HOSTS` were removed. The canaries are now fixed in `ci.yml` (nautilus, bigfin). `apply` is now the default of `cephalo.pull.mode` on every node.

**cuttlefish** has been down since 2026-12-18, so its system predates the agent: it cannot pull on its own the first time. When it is back, the owner applies its release once by hand, as root through Tailscale SSH (check mode): `nixos-rebuild switch --flake github:cephalo-net/infra#cuttlefish` with a GitHub token for the private inputs (`--option access-tokens github.com=<token>`), or a reboot if the kernel changed. From then on its agent keeps it current, with the same health check and rollback as the canaries. This is the one deviation from "offline nodes catch up on their own", and it applies to this one return only.
