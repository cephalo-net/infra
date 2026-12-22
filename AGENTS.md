# cephalo-net infra

NixOS configuration for every node of cephalo net (cuttlefish, nautilus, bigfin), the tailnet policy,
DigitalOcean, and the hosted services. GitHub Actions builds every node and points it at its release;
each node's pull agent applies it. The design is in [docs/](docs/README.md); read
[docs/deployment.md](docs/deployment.md) before changing the pipeline.

## Rules

- Change the machine only through pull requests to this repository. Do not run
  `nixos-rebuild switch` or `test` on cuttlefish; local users have no sudo.
- Open every pull request with the `open-pr` skill
  ([.agents/skills/open-pr/SKILL.md](.agents/skills/open-pr/SKILL.md)). It turns
  on auto-merge, so the pull request joins the merge queue when `check` passes.
  The merge queue then tries it on each online canary it changes (nautilus, bigfin) through a
  candidate pointer; the node applies it, checks its health and rolls back by itself.
- Format with `nix fmt -- $(git ls-files '*.nix')`. Before a push, run
  `nix flake check --no-build` and
  `nix eval --raw .#nixosConfigurations.cuttlefish.config.system.build.toplevel.drvPath`.
- Never put a secret in a `.nix` file. This repository is public.
- Services bind to 127.0.0.1. The firewall trusts only `tailscale0`.
- Change the tailnet policy and DigitalOcean only through this repository (`tailscale/`, `digitalocean/`), never in a web console or with a write token. Read-only credentials are in `~/.config/cephalo/`. Format OpenTofu with `nix develop -c tofu -chdir=digitalocean fmt`. See [docs/operator-layer.md](docs/operator-layer.md).
- A design change also updates the docs in `docs/`, in the same pull request.
  Record decisions in the decision log in `docs/README.md`.

## Layout

- `hosts/<name>/`: one folder per machine (hardware, disk). cuttlefish is compute; nautilus is storage (backups, bulk data); bigfin is the public edge (DigitalOcean)
- `services.nix`: hosted services: which node runs each one, its port and its grant. The services come from their own repositories (flake inputs)
- `hosts/common/boot.nix`: systemd-boot, panic=10, watchdog, shared by all hosts
- `modules/`: every node: base, access (users, sudo, Tailscale SSH), services (the service layer), cache (the binary cache: the Spaces bucket `cephalo-nix-cache`, no server; every node substitutes from it with a read key and trusts CI's signing key), pull (the pull agent `cephalo-pull`, docs/deployment.md), ident (which service owns a connection). `modules/server.nix`: cuttlefish and nautilus only: gpu, user (home-manager). Models run through the shared OpenRouter proxy (`openrouter-proxy` in `services.nix`), not on the nodes
- `security/`: triaged CVEs (`vulnix-whitelist.toml`) and packages taken from nixos-unstable for a CVE fix (`overrides.nix`), written by `cephalo-cve` (docs/cve.md; a daily scan on nautilus posts issues; `cephalo-cve fix`, by hand, edits these files)
- `secrets/`, `.sops.yaml`: secrets encrypted with sops (post-quantum age keys)
- `home/peter.nix`: peter's tools and user services, including Claude Code remote control
- `scripts/build-push.sh`, `scripts/pointer.sh`, `scripts/trial.sh`: build and push every node, write the release and candidate pointers, try a commit on the canaries (docs/deployment.md)
- `scripts/github-setup.sh`: one-time repository settings
- `tailscale/policy.hujson`: the tailnet policy, applied by the `tailnet-policy` workflow
- `digitalocean/`: DigitalOcean resources in OpenTofu, applied by the `digitalocean` workflow
- `scripts/tofu-plan.sh`, `scripts/do-import.sh`: OpenTofu plan and apply for CI; import of existing resources
- `scripts/changed-hosts.sh`, `scripts/bump.sh`: which nodes a commit changes; version bumps of the services
- `scripts/tailnet-dns.sh`: the DNS names of the tailnet services (`<dnsName>.cephalo.nikopoulos.xyz`), checked against `services.nix`
- `tests/lockout.nix`: VM test run by `check`
- `.github/workflows/`: ci (check, build, candidates, trial), deploy (release pointers), bump, health (status endpoints), tailnet-policy, digitalocean
- `.agents/skills/open-pr/`: open a pull request with auto-merge on. Skills live in
  `.agents/skills/` (any agent); `.claude/skills/` holds symlinks so Claude Code finds them
- `docs/`: design docs and decision log
- `SETUP.md`: manual setup and install steps

## Architecture map

<http://map.cephalo.nikopoulos.xyz:8070/> (also <http://nautilus.tail94370b.ts.net:8070/>) (tailnet only): the current topology, tailnet access and a change log of this repository's architecture; `/model.json` and `/changelog.json` for scripts. Service `cephalo-map` (docs/service-layer.md).

## Logs and status on a node

- `journalctl -u <unit>` (peter is in systemd-journal); `journalctl -u cephalo-pull` shows each pull
- `nixos-version --configuration-revision` shows the deployed commit
- `http://<node>.tail94370b.ts.net:9990/status.json`: the pull agent's state, current system and target
- Pause a node's agent: `systemctl stop cephalo-pull.timer` (and `start` to resume); peter may do this
