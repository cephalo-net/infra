# Design docs

| Doc | Status |
| --- | --- |
| [configuration-management.md](configuration-management.md) | Current (v1). How the configuration is changed, tested and deployed |
| [secret-layer.md](secret-layer.md) | Accepted, not built. Keys and secrets: sops with post-quantum age keys, one key per host, the owner holds the admin key |
| [service-layer.md](service-layer.md) | Current (v1). Hosted services: each service is a flake in its own repository that exports a package and a service definition; this repository places it on a node |
| [operator-layer.md](operator-layer.md) | Current (v1). Tailnet policy and DigitalOcean as code, applied by CI; agents hold read-only credentials |
| [storage.md](storage.md) | Proposed. nautilus as the storage host: backups (pulled from karin, copied off site), Nix binary cache, bulk data |
| [authorization.md](authorization.md) | Proposed. Grants for services, credentials for each pipeline step, the identities and what the owner provides |
| [upgrades.md](upgrades.md) | Backlog. Additions that are worth it, but not needed for v1 |
| [design-backlog.md](design-backlog.md) | Open. Machine roles, and the design problems still to solve, in order |
| [history/2026-12-07-system-architecture.md](history/2026-12-07-system-architecture.md) | Superseded. The first full architecture |

These docs were first written as Claude Docs, then copied here so the design history stays with the code. From now on, change them in pull requests like any other file.

## Decision log

Newest last. Each entry: what was decided, and why.

| Date | Decision | Why |
| --- | --- | --- |
| 2026-12-07 | Move cuttlefish from Arch + Nix/system-manager to full NixOS | One flake for the whole machine: kernel, NVIDIA driver and CUDA pinned together, atomic upgrades with boot-menu rollback, service isolation without containers |
| 2026-12-07 | No containers | Owner preference. Isolation comes from systemd sandboxing and dedicated users |
| 2026-12-07 | Clean install, no migration plan | Simpler than migrating Arch in place |
| 2026-12-08 | Write docs as a stateless description of the goal, in simplified technical English | Owner preference |
| 2026-12-08 | GitOps: all changes to the machine through git | Reproducible, reviewable, visible history |
| 2026-12-08 | Drop the "app" layer; every change goes through the same commit path and auto-merges after CI | Claude can change anything through commits anyway (option B); separate approval paths added complexity for little gain. Trust layers for other agents are a later concern |
| 2026-12-08 | Dirty state (local edits, runtime changes) is out of scope for v1 | Keep v1 small |
| 2026-12-08 | Deploy before merge ("deploy-then-merge") | `main` is always the live configuration; a failed deploy never reaches `main`, and the failure shows on the pull request that caused it |
| 2026-12-08 | Public repository, locked down: only collaborators open pull requests and issues | The whole system, including failures, stays visible |
| 2026-12-08 | Push deploys with deploy-rs from GitHub-hosted runners, not a self-hosted runner or comin | Nothing to manage on the device; magic rollback built in; no self-hosted runner on a public repo; the deployer cannot break itself |
| 2026-12-08 | GitHub runners reach cuttlefish through Tailscale workload identity federation and Tailscale SSH | No long-lived secret or SSH key in GitHub |
| 2026-12-08 | Merge queue with build concurrency 1, in a free organization (`cephalo-net`) | Several pull requests cannot compete for the machine; each trial tests the exact commit that becomes `main`. Merge queues need an organization-owned repo |
| 2026-12-08 | Services need durable state and automatic restart; no staging VM | A restart during a trial then costs seconds and loses nothing |
| 2026-12-08 | One apply step: switch, or reboot when initrd/kernel/kernel-modules change | Same rule as NixOS `system.autoUpgrade` with `allowReboot`; all changes take the same path |
| 2026-12-08 | Reboot changes use a one-time systemd-boot entry, with `panic=10` and the hardware watchdog | A kernel that does not boot falls back to the previous generation without the console |
| 2026-12-08 | A dedicated `deploy` user; local users have no sudo | Only CI can activate a system; emergency access is root through Tailscale SSH in check mode |
| 2026-12-08 | Non-essential parts moved to [upgrades.md](upgrades.md) | Keep v1 to what is needed |
| 2026-12-08 | No deploy-rs `deployChecks` | They embed the system path, so they would build the whole system, CUDA included, on GitHub's runners |
| 2026-12-08 | `DEPLOY_ENABLED` repository variable | Until cuttlefish runs NixOS, `trial` and `deploy` are skipped so pull requests can merge |
| 2026-12-08 | Auto-merge is turned on with the author's token (`open-pr` skill), not by a workflow | Auto-merge turned on by the github-actions bot never put a pull request into the merge queue |
| 2026-12-08 | User environment through home-manager as a NixOS module | One generation and one rollback for the machine and the user environment |
| 2026-12-08 | Claude Code from nixpkgs-unstable, self-updater off; remote control as a user service in `~/Projects` | Updates through `flake.lock` pull requests like everything else. A home directory is never trusted, so the service cannot start in `~` |
| 2026-12-08 | Skills live in `.agents/skills/`, with symlinks in `.claude/skills/` | The SKILL.md format is shared across agents, but each tool looks in its own folder. Claude Code follows the symlink (tested) |
| 2026-12-10 | Tailscale set up through its API: policy, federated identity, one-time install key | The default allow-all rule would have given CI runners access to every device; CI now reaches only SSH on `tag:server`, with policy tests |
| 2026-12-10 | cuttlefish joins the tailnet on first boot with a one-time key (`authKeyFile`) | No console login after the install |
| 2026-12-13 | Add nautilus as a test machine, sharing all modules with cuttlefish | Rehearse the install and the pipeline before cuttlefish. Its GTX 1060 (Pascal) needs the closed NVIDIA 580 driver, and Ollama uses Vulkan because CUDA 13 dropped Pascal |
| 2026-12-13 | The one-time boot finds systemd-boot entries by system path | Found in the nautilus install: NixOS 26.11 names entries `nixos-<hash>.conf`, not `nixos-generation-<N>.conf` |
| 2026-12-14 | Machine roles: cuttlefish compute, nautilus storage, karin (to be renamed) public edge, octopus laptop | Each machine has a specialization in the network; roles set the order of the open design problems |
| 2026-12-14 | Moving the karin.ink droplet waits for the general designs in design-backlog.md | It needs secrets, services, containers, public exposure, a BIOS/cloud platform, backups and a migration plan, none designed yet |
| 2026-12-16 | Operator layer: the tailnet policy and DigitalOcean resources are code in this repository, applied by CI. Agents hold only read-only credentials | Agents run the control planes without asking for access, with the same review, history and rollback as host changes. A prompt injection can at most open a pull request |
| 2026-12-16 | OpenTofu for DigitalOcean, with state in a private Spaces bucket | Open-source, in nixpkgs, same providers as Terraform. State stays in the same account as the resources |
| 2026-12-16 | Control-plane changes apply after the merge, not in the merge queue | Unlike a NixOS generation, a policy or cloud change cannot be rolled back by the trial. Tailscale's tests and the OpenTofu plan run before the merge |
| 2026-12-16 | A DigitalOcean plan that deletes or replaces anything waits for the owner (environment `infra-destroy`) | The one change that can lose data. Everything else applies without a person |
| 2026-12-16 | GitHub settings are not code | No declarative tool worth maintaining for GitHub; a script would only pretend. Settings are changed by hand or `gh api` and recorded in SETUP.md |
| 2026-12-16 | Rename the repository from `nix-config` to `infra`, during the operator-layer setup (SETUP.md) | It now holds the tailnet policy and the cloud resources, not only NixOS configuration |
| 2026-12-16 | Site content ships as Nix packages. Each site repo is a flake with `packages.site` and a contract file (`cephalo-site.json`: routes, domains, Directus version). This repository pins the site repos as flake inputs, and a bump pull request deploys them through the merge queue | One deploy path with one rollback for hosts and content. A site's content and the infra it needs arrive in one commit, so they cannot get out of step. No per-site SSH users on the edge. A few minutes from push to live is accepted |
| 2026-12-16 | A binary cache of our own is optional, first for cuttlefish | Site packages are small and nixpkgs comes from cache.nixos.org. CUDA builds on cuttlefish are where a cache pays off |
| 2026-12-16 | nautilus is storage only, not a test machine | The install rehearsal on 2026-12-13 was a one-off. The host that holds every backup is not reinstalled for practice |
| 2026-12-16 | nautilus holds backups, the Nix binary cache and bulk data. OpenTofu state, the off-site backup copy and the recovery keys stay off it | Large, local, rebuildable or copied data belongs at home. Anything needed to recover nautilus or the home network must not depend on them |
| 2026-12-16 | nautilus pulls backups from karin; karin never pushes | Keeps the one-way rule: the public edge reaches no server, so a compromised edge cannot touch the backups |
| 2026-12-16 | The off-site backup copy is in a bucket with object lock | Anyone who can merge is root on nautilus. Append-only mode protects only against clients; object lock also protects against root on nautilus |
| 2026-12-16 | Hosted services replace site packages: each service (site, Directus, OpenClaw) is a flake in `nikopoulospet/<service>` that exports a package and a service definition (`cephalo.services.<name>`). This repository only places it on a node and holds its secrets. Supersedes the 2026-12-16 entry on site packages and `cephalo-site.json` | One model for every service on every node. A service repository does not know its node. It gives data, checked against a fixed schema, never a NixOS module, so it cannot give itself root or raw configuration |
| 2026-12-16 | Encrypted secrets may live in this public repository, with post-quantum age keys | Owner's decision on the secret layer (problem 1) |
| 2026-12-16 | The public edge host is named bigfin. It replaces the karin.ink droplet, which keeps its name and tags until it is shut down | Owner's choice; the new host is built from scratch |
| 2026-12-16 | `nikopoulospet/ArtPages` is archived; nikopoulos.xyz moves to the new private `nikopoulospet/nikopoulos.xyz` | The site is static; the Express server, nginx files and public-SSH deploy were unused or unsafe |
| 2026-12-16 | The off-site backup copy is not built yet | Owner's decision. nautilus remains the only backup copy until then |
| 2026-12-16 | Authorization: a service requests, this repository grants; service repositories hold no credentials; version bumps are pulled by a timer on cuttlefish, not pushed by service repositories | A push-based dispatch needs write access to this repository, which is root on every node. Pulling keeps power flowing outward |
| 2026-12-16 | The owner provides credentials and approves deletes, and is otherwise not involved. Claude runs the rest | Owner's preference. Fewer credentials: the bump timer uses the existing `gh` login on cuttlefish instead of a GitHub App or a machine account |
| 2026-12-16 | The servers reach the karin droplet (network and Tailscale SSH as a non-root user); the droplet still reaches no server | Agents on the servers can inspect and run karin directly. The edge faces the internet, so the path stays one-way: a compromised edge cannot reach the servers |
| 2026-12-16 | DigitalOcean runs on two owner-made tokens (read, full access); Claude made the state bucket in `nyc3` and the bucket-scoped Spaces keys through the API | API tokens can only be made in the console, so the owner makes as few as possible. The delete approval guards against mistakes; a third token without delete is the upgrade if deliberate merges must be stopped too |
| 2026-12-16 | One commit deploys to every node: the trial runs one job per node whose system changes (commit stamp ignored), in parallel; if any fails, all return to main | A shared change (a module, flake.lock) reaches cuttlefish, nautilus and bigfin together; a service bump trials only its node |
| 2026-12-16 | Placement and grants live in one file, `services.nix`, not in each host | A service moves to another node with a one-line change; all grants are reviewable in one place |
| 2026-12-16 | Private service repositories are read with one read-only deploy key each, through SSH aliases | No owner action and no personal token: Claude can create deploy keys; each key reads one repository |
| 2026-12-16 | bigfin installed with nixos-anywhere from an Ubuntu droplet; GRUB (legacy BIOS); boot changes reboot without a one-time entry | DigitalOcean has no NixOS image and boots with BIOS; a failed boot needs the DigitalOcean console |
| 2026-12-16 | The karin droplet's inventory and data come from a copy made from a snapshot, not from the live droplet | No key opens the live droplet; the copy is read without touching production. Its Tailscale identity is removed at first boot |
| 2026-12-16 | FreshRSS (rss.nikopoulos.xyz) is a hosted service in the new private `nikopoulospet/freshrss`; postfix and the dead blog/social names are not moved | FreshRSS ran on the droplet with no repository. Postfix had no MX record and no use |
| 2026-12-16 | Secrets of bigfin are encrypted to bigfin's host key and an interim agent key on cuttlefish, until the owner's admin key replaces it | The owner gave no admin key yet; post-quantum keys tested with sops-nix in a VM |
| 2026-12-17 | The move to bigfin is done: DNS points to bigfin, bigfin takes its own Let's Encrypt certificates, the temporary root access for the data copy and the install port are removed | The karin droplet stays (protected against deletion) until the owner approves its removal and the blog/social records |
| 2026-12-17 | The karin droplet, its firewall and the dead blog/social records are removed; a final snapshot (karin-final-20261217) is kept until 2027-01-16 | Its Directus data matched bigfin's exactly and DNS had moved past its TTL. The snapshot is the way back for a month |
| 2026-12-17 | One admin key, made by the owner, kept in the password manager and on cuttlefish and nautilus (`~peter/.config/sops/age/keys.txt`). The servers decrypt with it; bigfin keeps its own key and never gets the admin key. The interim agent key is removed | Owner's choice: the simplest setup. It replaces "admin key not on cuttlefish": agents there could already read every secret through a merge. The edge stays isolated |
| 2026-12-17 | `tag:karin-server` and `tag:karin-ci` removed from the tailnet policy, with the karin droplet's device and karin.ink's old CI identity | The droplet is gone (approved by the owner); nothing uses these tags |
| 2026-12-17 | The service layer builds `kind = "exec"` (a sandboxed systemd service with a `DynamicUser`) and `expose.level = "tailnet"` (`tailscale serve`, plain HTTP on the service's port, `http://<node>.tail94370b.ts.net:<port>/`). First user: the architecture map on cuttlefish | The map is a long-running program that only the owner's devices should see. Tailnet HTTPS certificates are off and WireGuard already encrypts the traffic. The tailnet policy decides who reaches it: the owner's devices reach every node, the edge reaches no server |
| 2026-12-18 | The architecture map (`cephalo-map`) runs on cuttlefish, tailnet only. A parser draws the map from each commit; a local model (Ollama, `qwen3.5:9b`) annotates it in batches every two hours, with a second pass that checks its draft, and annotations kept only when they match the parsed facts and a quote from the files | The diagram must be exact, so it comes from the files; the model adds what a parser cannot (purpose, why, planned links). `qwen3.5:9b` fits in the 3070's 8 GB (about 4 minutes per batch of notes); `gemma4:12b` needed 30 minutes for one request |
| 2026-12-18 | Each tailnet service gets its own name: a Tailscale Service `svc:<tailnetName>`, reached at `http://<tailnetName>.tail94370b.ts.net/` on port 80 (the architecture map: `http://map.tail94370b.ts.net/`). The policy names each Service (grant and `autoApprovers`, checked on every pull request); CI creates the definitions after the merge | A service's address no longer depends on the node and port that run it, so a move does not change it. The servers host Services without a manual approval; the edge reaches none |
