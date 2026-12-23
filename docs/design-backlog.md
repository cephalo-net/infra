# Design backlog

Status: open. Last updated 2026-12-21.

Moving the karin.ink droplet onto this system raised several design problems at once. Each one is general: a solution here applies to every future host and service. They are solved one at a time, each in its own doc in `docs/`, rehearsed on a test host where possible, as the configuration layer was.

## Machine roles

Each machine has a role in the network. These roles are the direction, not finished designs; they decide which problems matter first.

| Machine | Role | Notes |
| --- | --- | --- |
| cuttlefish | Compute | Better CPU and GPU (RTX 3070). Agents, builds. Models run through the shared OpenRouter proxy on nautilus, not locally |
| nautilus | Storage | Backups, the Nix binary cache and bulk data ([storage.md](storage.md)). To be fitted with a large amount of slow HDD storage. Not a test machine |
| bigfin (today the karin.ink droplet) | Public edge | The outward-facing machine: public websites and services. A DigitalOcean droplet today | The current droplet is replaced by a new NixOS droplet named bigfin
| octopus | Laptop | The primary development endpoint |

What the roles mean for the problems below:

- **Storage (nautilus)** makes it the natural backup and bulk-data target (problem 6), and needs a disk layout for many large, slow disks (problem 5). Data disks are mounted by the configuration but never formatted by the install, so a reinstall of the OS disk keeps them.
- **Public edge (bigfin)** is the first host that the internet can reach (problem 4), and a cloud VM that boots with legacy BIOS (problem 5). The servers can reach it, but it cannot reach them: a compromise of the edge stays at the edge (problem 7).
- **Compute (cuttlefish)** holds the services with the most state and GPU needs (problems 2 and 6).
- **Laptop (octopus)** is not always on and moves between networks. Whether it is a deploy target like the servers, or only a client of them, is open (problem 7).

## Problems

| # | Problem | What it must answer | State today |
| --- | --- | --- | --- |
| 1 | **Secret layer** | How secrets reach hosts and services: the tool, who can read and edit, how a new host gets access, rotation, and what replaces today's install-time files (Wi-Fi profile, Tailscale key, root password) | Accepted in [secret-layer.md](secret-layer.md), not built |
| 2 | **Service layer** | How a long-running service is declared: user and sandboxing, state directory, restart, start order, health endpoint (and how the health check finds it), resource limits, ports | Proposed in [service-layer.md](service-layer.md): hosted services, the schema and what it builds. Not built |
| 3 | **Container policy** | When, if ever, a container is allowed, and in which form: native Nix package, NixOS `oci-containers` (Podman), or NixOS containers (systemd-nspawn). The rule for choosing | Rule today: no containers. Directus (Docker) is the first real case against it |
| 4 | **Exposure model** | How a service is reached: tailnet only (`tailscale serve` ports, or a name per service), or the public internet (open ports, TLS and ACME, reverse proxy, DNS, rate limits). How public hosts stay separate in the trust model | Built in the service layer ([service-layer.md](service-layer.md)): public services through nginx and ACME on bigfin; tailnet services through `tailscale serve` (plain HTTP) on any node |
| 5 | **Platforms and install** | Which host types are supported, and how each installs and boots: bare-metal UEFI (systemd-boot), legacy BIOS (GRUB, `grub-reboot` for the one-time boot), cloud VMs (provider networking, `nixos-anywhere` over SSH). Networking: wired, Wi-Fi (NetworkManager), cloud. Disk layouts, including many large disks | Only bare-metal UEFI installed from USB is tested (nautilus) |
| 6 | **State, backup and restore** | Where state lives, what is backed up and where, how restores are tested, and how a stateful service (database, uploads) moves between hosts | Storage and backup proposed in [storage.md](storage.md). Moving a stateful service between hosts is still problem 9 |
| 7 | **Multi-host deploy and trust** | Deploying to several hosts (one at a time or all), per-host GitHub environments and Tailscale identities, which CI may reach which host, tag groups per trust domain, and which machines are deploy targets | Built (2026-12-21, [deployment.md](deployment.md)): every node pulls its release and checks itself; the merge queue tries changes on the online canaries (nautilus, bigfin). One CI identity and tag (`tag:ci`, status ports only, no SSH). Tags: `tag:server`, `tag:edge`, `tag:ci` |
| 8 | **App deploys and OS configuration** | Where the host configuration ends and an application begins. How an app repository (for example the karin.ink site and Directus schema) ships to a host that this repository configures: flake input, an artifact the host pulls, or its own pipeline | Decided: hosted services are flakes pinned here as inputs ([service-layer.md](service-layer.md)). Not built |
| 9 | **Moving a live service** | Moving a running service to a new host: data copy, DNS change, accepted downtime, rollback, and checks before the old host is shut down | Not designed |
| 10 | **Operator layer** | How agents run the control planes (Tailscale, DigitalOcean, GitHub) without asking for access | Tailscale and DigitalOcean designed in [operator-layer.md](operator-layer.md). GitHub stays manual |
| 11 | **Notifications for failed bumps** | A lane that tells the owner, and the agent that fixes it, when a bump pull request fails in `check` or in the merge queue: where it goes, what it carries (services, commits, failed job), and how the agent picks it up | Wanted (2026-12-23), not designed. Until then a failed bump only shows as an open `bump/services` pull request ([deployment.md](deployment.md)) |

## Dependencies and order

```mermaid
flowchart LR
  s1[1 Secret layer] --> s2[2 Service layer]
  s2 --> s3[3 Container policy]
  s2 --> s4[4 Exposure model]
  s2 --> s6[6 State, backup, restore]
  s1 --> s5[5 Platforms and install]
  s6 --> s9[9 Moving a live service]
  s7[7 Multi-host deploy and trust] --> s8[8 App deploys and OS config]
  s8 --> s9
  s4 --> s9
  s5 --> s9
```

Suggested order:

1. Secret layer: most other problems need it.
2. Service layer, with the container policy decided as part of it.
3. State, backup and restore: before anything stateful moves. Nautilus's storage role fits here.
4. Exposure model: before the first public service.
5. Platforms and install: independent; GRUB and cloud are needed for karin.
6. Multi-host deploy and trust, then app deploys and OS configuration.
7. Moving a live service: the karin.ink droplet is the first case.
