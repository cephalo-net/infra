# Service layer design

Status: current (v1), built 2026-12-16 in `modules/services.nix` and `services.nix`; `exec` and tailnet exposure built 2026-12-17.

The service layer defines how a long-running service runs on any node of cephalo net: cuttlefish, nautilus or bigfin. Every service comes in the same way, whether it is a static site, Directus or OpenClaw.

## Hosted services

A hosted service is a flake in its own repository, `nikopoulospet/<service>`. The repository can be private and stays on the owner's account. The flake does not know which node runs it. This repository decides that.

```mermaid
flowchart LR
  svc["nikopoulospet/service<br/>flake: package + service definition"] -- "push: dispatch" --> bump["bump pull request here<br/>nix flake update service"]
  bump --> q["check, merge queue, trial<br/>only on nodes whose system changed"]
  q --> node["target node<br/>new NixOS generation"]
  place["hosts/node: cephalo.services.enable"] --> q
```

### What a service flake exports

- `packages.<system>.<name>`: the built service: a program, or files to serve.
- `cephalo.services.<name>`: one **service definition** for each service, as plain data. One repository can hold several services: karin.ink has the site and Directus.

  ```nix
  cephalo.services.karin-ink = {
    description = "Karin's art gallery";
    kind = "static";               # static | exec | container
    # exec = { command = "bin/<name>"; args = [ ]; env = { }; secretEnv = { }; };
    # container: image pinned by digest
    port = null;                    # for exec and container: 127.0.0.1 only
    health = { type = "http"; path = "/"; };
    expose = {
      level = "public";             # none | tailnet | public
      domains = [ "karin.ink" "www.karin.ink" ];
      routes = { "/api/" = "karin-ink-directus"; };  # paths sent to another service
      maxUpload = "100M";
      proxyProtocol = false;        # tailnet: pass the client's address in a PROXY v1 line
    };
    secrets = [ ];                  # names only; values are sops secrets here
    state = { dirs = [ ]; backup = false; reason = "files are in the package"; };
    resources = { memoryMax = "256M"; };
    after = [ ];                    # other services on the same node
  };
  ```

The flake gives data, never a NixOS module. The service layer reads the definition against a fixed schema and turns it into configuration. Thus a service repository cannot give itself root, extra capabilities, other users' files or raw nginx configuration, and a bad definition fails `check`.

### What this repository adds

- The flake as an input in `flake.nix`, pinned in `flake.lock`.
- One entry per service in `services.nix`: the node, the 127.0.0.1 port (containers) and the grant (docs/authorization.md). Placement is in one file for all nodes, so a service moves with a one-line change.
- The values of the secrets that the definition names, as sops secrets for that node.

### What the service layer builds from a definition

| From | It builds |
| --- | --- |
| `kind` | `static`: files served by nginx (public) or a small static server (tailnet). `exec`: a systemd unit. `container`: a Podman unit, for images without a Nix package, or whose Nix package cannot be used: not in any binary cache (nixpkgs marks it insecure, so Hydra does not build it) and too heavy to build on our nodes, as for OpenClaw |
| Every service | Its own user, `StateDirectory`, `Restart=always` with start limits, the sandbox defaults (`ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `NoNewPrivileges`), resource limits |
| `expose.level = "tailnet"` | `tailscale serve` on the node's Tailscale IP to the service on 127.0.0.1 (exec and container only) |
| `expose.level = "public"` | An nginx virtual host with ACME, the routes and the upload limit. Allowed only on a node with the public-edge role (bigfin). DNS records are OpenTofu code in `digitalocean/` |
| `health` | An entry in `/etc/cephalo/services.json`. the pull agent's health check (`cephalo-node-health`) runs `cephalo-health`, which checks every entry, after each change |
| `secrets` | `LoadCredential` from sops, read by the service from `$CREDENTIALS_DIRECTORY` |
| `state.backup` | An entry that the backup pull on nautilus reads ([storage.md](storage.md)) |

### Deploys

1. A merge to `main` in the service repository sends a `repository_dispatch` to this repository.
2. A workflow runs `nix flake update <service>` and opens a pull request with auto-merge. It uses a GitHub App token: auto-merge turned on by the github-actions bot does not join the merge queue. The same app lets CI read private service repositories.
3. The pull request goes through `check`, the merge queue and a trial. The trial deploys only the nodes whose system changed, so a service update does not wait for other nodes.
4. Push to live takes a few minutes. A failed trial rolls the node back, like any other change.

Data that a service writes (a database, uploads) is state on its node, backed up as [storage.md](storage.md) says. It is not part of the package.

### As built

- **Kinds:** `static` (nginx serves the package), `exec` and `container` (Podman, image pinned by digest, state in `/var/lib/<name>`, files from the package mounted read-only).
- **exec:** a systemd service `<name>.service` that runs `exec.command` (a path in `packages.<system>.<name>`, default `bin/<name>`) with `exec.args`. It gets `PORT` (its port from `services.nix`), `BIND=127.0.0.1`, `HOME=/var/lib/<name>` and `exec.env`; `exec.secretEnv` maps variables to granted secrets, as for containers. It runs as a `DynamicUser` with `StateDirectory=<name>`, `Restart=always` (5 s, at most 5 starts in 5 minutes), `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `PrivateDevices`, no capabilities, and `MemoryMax` from `resources.memoryMax`. Outbound network and local sockets (nix-daemon, tailscaled) stay open. The package brings its own `PATH`: the unit's is minimal.
- **exec, sandboxes of its own:** `exec.sandboxes = true`, with `grant.sandboxes = true`, lets a service use user namespaces (bubblewrap). It gets `AF_NETLINK` and a `/proc` without mounts on top, which bubblewrap needs.
- **exec, egress list:** `egress` in `services.nix`, a limit that the definition cannot change: `{ local = [ <port on 127.0.0.1> ]; https = { "<name>" = "<IPv4>"; }; }`. The service then runs as a fixed user of its own name, and firewall rules for that user refuse every other connection, to the internet, the home network, the tailnet and the node. It gets no DNS (its `/etc/hosts` has the listed names) and no sockets from `/run` or the Nix daemon. It does not start without the rules. `tests/confined.nix` checks this in a VM.
- **HTTPS and Funnel:** `httpsPorts` in `services.nix` (443, 8443, 10000) serves an exec service at `https://<node>.tail94370b.ts.net`, ended by tailscaled; all ports go to the service's one port, which reads `Host`. `expose.level = "tailnet"` keeps it on the tailnet, `"funnel"` (a grant of its own) opens it to the internet through Tailscale Funnel, and needs an egress list. Both need HTTPS certificates on in the tailnet.
- **Tailnet exposure:** `expose.level = "tailnet"` needs a grant of `tailnet` or `public` and a port, so only exec and container services. On any node, the `cephalo-tailnet-serve` unit runs `tailscale serve --tcp=<port> tcp://127.0.0.1:<port>` for each, after `tailscale serve reset`: tailscaled answers that port on the Tailscale IP inside its own network stack, so it does not clash with the 127.0.0.1 listener. TCP forwarding, not `--http`: the HTTP mode answers only the node's own host names and gave a 404 to the DNS name. The service sees connections from 127.0.0.1, without the `Tailscale-User-*` identity headers. A service that sets `expose.proxyProtocol = true` gets a PROXY protocol (version 1) line with the client's real address first (`--proxy-protocol=1`); it must also accept connections without the line, because the health check and local clients connect directly. Clients use `http://<dnsName>.cephalo.nikopoulos.xyz:<port>/` (`dnsName` in `services.nix`, default the service name): an A record in `digitalocean/tailnet-dns.tf` to the Tailscale IP of the node, so a move to another node changes the record, not the clients. The record is public, but the address answers only inside the tailnet. `scripts/tailnet-dns.sh check` (ci `check`) fails when `digitalocean/services.auto.tfvars.json` does not match `services.nix`; `scripts/tailnet-dns.sh write` updates it. `url` in `/etc/cephalo/services.json` is the node address `http://<node>.tail94370b.ts.net:<port>/` (option `cephalo.tailnet.domain`). Plain HTTP: tailnet HTTPS certificates are off, and WireGuard already encrypts the traffic. Who reaches it is the tailnet policy: the owner's devices reach every node, the servers reach each other, the edge and CI reach no service port. The unit leaves `tailscale serve` alone on a node where it never set it up.
- **Private service repositories** live in the `cephalo-net` organization; `flake.nix` names them `github:cephalo-net/<repo>`. CI reads them with a 1-hour GitHub App token (contents read on those repositories only), given to Nix as `access-tokens` (`.github/actions/sources`); locally, `access-tokens = github.com=<token>` in `NIX_CONFIG`. A new service repository is added to the App installation and to the list in `.github/actions/sources/action.yml`. Nodes never fetch sources (docs/deployment.md).
- **Version bumps** come from the scheduled `bump` workflow (`scripts/bump.sh`), every 15 minutes, with GitHub App tokens, not from the service repositories: a push dispatch would need write access to this repository. All services that moved share one pull request (docs/deployment.md). No node takes part.
- **TLS** on the edge: `cephalo.edge.certs = "seeded"` uses certificates copied into `/var/lib/cephalo-certs` (for a move, until DNS points to the new host); `"acme"` uses Let's Encrypt with HTTP-01.
- **Health:** every node has `cephalo-health`, which checks each of its services; the pull agent runs it after each change, through `cephalo-node-health`, and rolls back if it fails.
- **Services today:** karin-ink, karin-ink-directus, wedding, nikopoulos-xyz, freshrss and cephalo-hello, all on bigfin; cephalo-map, openrouter-proxy and cephalo-cve-status on nautilus (tailnet only); karin-studio on nautilus ([karin-studio.md](karin-studio.md)).

### The architecture map

`cephalo-map` (`nikopoulospet/cephalo-map`, exec, tailnet) draws how every node, service, domain, CI pipeline and tailnet rule connects, and keeps a change log of the architecture built from the git history of this repository: <http://map.cephalo.nikopoulos.xyz:8070/>. It reads this public repository over https, so it needs no credentials. The diagram comes from parsing the files at each commit. It runs on nautilus. Its cartographer annotates the map in batches, at most every two hours (a summary of each commit, a note per component and connections that the docs describe), with a model reached through the shared OpenRouter proxy (`LLM_BASE_URL`, `LLM_MODEL` in the service definition). Each annotation is checked against the parsed facts and the files before it is shown.
## Service requirements

A deploy can restart any service at any time. Each service must survive this without loss.

- **Durable state.** All state goes in `StateDirectory` (`/var/lib/<service>`). Agents and remote sessions save their progress to disk as they go, and continue after a restart. Nothing that matters lives only in memory or in `/tmp`.
- **Automatic restart.** `Restart=always` with a short `RestartSec`. Set start limits so that a crash loop becomes a failed unit, which the trial health check finds.
- **Clients that retry.** Clients retry with backoff when a dependency restarts. Example: agents that call the OpenRouter proxy, which a deploy can restart.
- **Start order.** `After=` and `Wants=` set the order, for example an agent after the OpenRouter proxy on the same node. Client retries cover the gap.
- **Health endpoint.** Each service gives a check that the trial health check can call.

## User environment

`peter`'s tools, settings and user services are in `home/peter.nix`, through home-manager as a NixOS module (`modules/user.nix`). One generation holds the machine and the user environment.

- **Claude Code** comes from nixpkgs-unstable (nixpkgs keeps up with Claude Code releases; 26.11 is one release behind). Its self-updater is off (`DISABLE_AUTOUPDATER=1`): updates come through `flake.lock` pull requests.
- **Remote control** is the user service `claude-remote-control`: `claude remote-control --name cuttlefish`, `Restart=always`. Linger is on for `peter`, so it starts at boot without a login.
- It runs in `~/Projects`, not `~`: Claude Code never saves trust for a home directory, so a headless start in `~` fails with "Workspace not trusted". `~/Projects` is trusted once, interactively, and the trust is kept in `~/.claude.json`. Sessions can still work in any directory.
- **Logins are state, not Nix**: `~/.claude/.credentials.json`, `~/.claude.json`, `~/.config/gh/hosts.yml`. They are restored from backup at install, or created by one login.
- **Other tools**: git (with gh as credential helper), gh, direnv with nix-direnv, tmux (with the per-host status color), ripgrep, fd, jq, nvd. `programs.nix-ld` lets prebuilt Linux binaries run.
- A deploy that changes the remote-control unit restarts it. Remote sessions keep their state on disk and reconnect.
- **New user units always load.** home-manager skips its reload while the user manager is still starting, for example during a CVE scan that the node missed while it was off. On 2026-12-28 nautilus kept an old `cephalo-cve` unit that way. So `modules/user.nix` reloads the user manager after each activation; that restarts nothing.

## To design later

- Sandboxing for each service: users, `ProtectHome`, `ProtectSystem`
- Tailnet exposure for each service
- Secrets for each service
- OpenClaw details (its models come from the shared OpenRouter proxy, not a local model)
- Resource limits: memory, GPU and VRAM

### The OpenRouter proxy

`openrouter-proxy` (`nikopoulospet/openrouter-proxy`, exec, tailnet, on nautilus) gives every device one OpenRouter endpoint: `http://openrouter.cephalo.nikopoulos.xyz:8090/api/v1` (also `/v1`; on nautilus itself also `http://127.0.0.1:8090`). Clients send any API key; the proxy removes it and the `Tailscale-*` identity headers, adds the shared key (sops secret `api-key` in `secrets/nautilus/openrouter-proxy.yaml`) and forwards to `https://openrouter.ai`, streaming included. Key management paths (`/keys`, `/auth/`) are blocked. It logs the method, path, status and caller of each request, never the body. The caller comes from the connection, so clients configure nothing: every caller is `<node>-<service>`: the node from `tailscale whois`, the service from that node's ident responder (`modules/ident.nix`: the systemd unit that owns the client's socket). A caller that is no service (your own devices, a shell, a container) gets the name of its program instead, from `X-Title` or `User-Agent`. `GET /usage.json` has requests, tokens and cost per day, caller, app and model; cephalo-map shows it at `/openrouter`. Your devices and the servers reach it; the edge and CI do not (policy tests). Being on the tailnet is the only authentication, so the key's credit limit on OpenRouter is the spending cap.
