# cephalo-net infra

NixOS configuration for every node of cephalo net (cuttlefish, nautilus, bigfin), the tailnet policy,
DigitalOcean, and the hosted services. GitHub Actions deploys it with deploy-rs.
The design is in [docs/](docs/README.md); read
[docs/configuration-management.md](docs/configuration-management.md) before
changing the pipeline.

## Rules

- Change the machine only through pull requests to this repository. Do not run
  `nixos-rebuild switch` or `test` on cuttlefish; local users have no sudo.
- Open every pull request with the `open-pr` skill
  ([.agents/skills/open-pr/SKILL.md](.agents/skills/open-pr/SKILL.md)). It turns
  on auto-merge, so the pull request joins the merge queue when `check` passes.
  The `trial` job then applies it to every node it changes and runs the health check.
- Format with `nix fmt -- $(git ls-files '*.nix')`. Before a push, run
  `nix flake check --no-build` and
  `nix eval --raw .#nixosConfigurations.cuttlefish.config.system.build.toplevel.drvPath`.
- Never put a secret in a `.nix` file. This repository is public.
- Services bind to 127.0.0.1. The firewall trusts only `tailscale0`.
- Change the tailnet policy and DigitalOcean only through this repository (`tailscale/`, `digitalocean/`), never in a web console or with a write token. Read-only credentials are in `~/.config/cephalo/`. Format OpenTofu with `nix develop -c tofu -chdir=digitalocean fmt`. See [docs/operator-layer.md](docs/operator-layer.md).
- A design change also updates the docs in `docs/`, in the same pull request.
  Record decisions in the decision log in `docs/README.md`.

## Layout

- `hosts/<name>/`: one folder per machine (hardware, disk). cuttlefish is compute; nautilus is storage (backups, Nix cache, bulk data); bigfin is the public edge (DigitalOcean)
- `services.nix`: hosted services: which node runs each one, its port and its grant. The services come from their own repositories (flake inputs)
- `hosts/common/boot.nix`: systemd-boot, panic=10, watchdog, shared by all hosts
- `modules/`: every node: base, access (users, sudo, Tailscale SSH), services (the service layer), cache (the binary cache: the Spaces bucket `cephalo-nix-cache`, no server; every node substitutes from it with a read key and trusts CI's signing key), pull (the pull agent `cephalo-pull`, docs/deployment.md). `modules/server.nix`: cuttlefish and nautilus only: gpu, user (home-manager). Models run through the shared OpenRouter proxy (`openrouter-proxy` in `services.nix`), not on the nodes
- `secrets/`, `.sops.yaml`: secrets encrypted with sops (post-quantum age keys)
- `home/peter.nix`: peter's tools and user services, including Claude Code remote control
- `scripts/apply.sh`: switch, or one-time boot when initrd/kernel/kernel-modules change (`DEPLOY_HOST` picks the host)
- `scripts/health.sh`: health check over the tailnet
- `scripts/github-setup.sh`: one-time repository settings
- `tailscale/policy.hujson`: the tailnet policy, applied by the `tailnet-policy` workflow
- `digitalocean/`: DigitalOcean resources in OpenTofu, applied by the `digitalocean` workflow
- `scripts/tofu-plan.sh`, `scripts/do-import.sh`: OpenTofu plan and apply for CI; import of existing resources
- `scripts/changed-hosts.sh`, `scripts/bump.sh`: which nodes a commit changes; version bumps of the services
- `scripts/tailnet-dns.sh`: the DNS names of the tailnet services (`<dnsName>.cephalo.nikopoulos.xyz`), checked against `services.nix`
- `tests/lockout.nix`: VM test run by `check`
- `.github/workflows/`: ci (check, trial), deploy, health, tailnet-policy, digitalocean
- `.agents/skills/open-pr/`: open a pull request with auto-merge on. Skills live in
  `.agents/skills/` (any agent); `.claude/skills/` holds symlinks so Claude Code finds them
- `docs/`: design docs and decision log
- `SETUP.md`: manual setup and install steps

## Architecture map

<http://map.cephalo.nikopoulos.xyz:8070/> (also <http://nautilus.tail94370b.ts.net:8070/>) (tailnet only): the current topology, tailnet access and a change log of this repository's architecture; `/model.json` and `/changelog.json` for scripts. Service `cephalo-map` (docs/service-layer.md).

## Logs and status on cuttlefish

- `journalctl -u <unit>` (peter is in systemd-journal)
- `nixos-version --configuration-revision` shows the deployed commit
