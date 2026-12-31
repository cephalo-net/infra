# Authorization

Status: current (v1). Last updated 2026-12-21. Who and what may change each part of cephalo net, and with which credential.

## Rules

- **A service requests; this repository grants.** A service definition (in its own repository) can use only what its grant in this repository allows. Widening a grant is a pull request here.
- **Power flows outward.** Service repositories hold no credentials: no token for this repository, no Tailscale access, no secrets. This repository pulls from them. The public edge (bigfin) reaches no server. nautilus pulls backups from the edge.
- **Merging here is the one root-equivalent action.** Only the owner and Claude merge. Every automatic path into this repository changes only pinned versions, inside the grants.
- **The owner provides credentials and approves deletes. Nothing else needs the owner.**

## Grants

The placement of a service on a node is a grant:

```nix
cephalo.services.karin-ink = {
  node = "bigfin";
  grant = {
    expose = "public";                       # none | tailnet | public | funnel
    domains = [ "karin.ink" "www.karin.ink" ];
    secrets = [ ];                           # secret names this service may read
    routesTo = [ "karin-ink-directus" ];     # services that may receive its routes
    sandboxes = false;                       # user namespaces, for sandboxes of its own
    resources.memoryMax = "512M";            # a ceiling, not a default
  };
  autoMerge = true;                          # false: version bumps wait for the owner
};
```

`check` fails when a service definition asks for more than its grant: another exposure level, a domain, a secret, a route target, or a higher resource limit. A service repository cannot grant itself anything. Whoever can push to a service repository controls that service (its code, its secrets, its data, its domains) and nothing more. Service repositories are private on a free plan, so they have no branch protection: a push to `main` is a deploy request. For a service whose secrets matter more than its content, set `autoMerge = false`.

## Steps and credentials

| # | Step | Runs as | May do | Credential and where it lives |
| --- | --- | --- | --- | --- |
| 1 | Push to a service repository | The owner, collaborators, Claude | Write that repository | Their GitHub accounts |
| 2 | Service repository CI (build, tests) | `GITHUB_TOKEN` | Read its own repository | None stored |
| 3 | Version bump | The scheduled `bump` workflow | Every 15 minutes: compare each service repository's `main` with `flake.lock`; push `bump/services` with every one that moved and open a pull request with auto-merge that changes only those inputs (`bump/<input>`, without auto-merge, if `autoMerge = false`) | Two 1-hour GitHub App tokens: read on the service repositories, write on `infra` only |
| 3b | CVE resolution ([cve.md](cve.md)) | `cephalo-cve` on nautilus, as `peter`: a daily scan, and `cephalo-cve fix` by hand | The scan writes the `cve` issues. The fix step can also push `cve/autofix` and open a pull request with auto-merge that changes only `security/` and nixpkgs in `flake.lock`. Its agent holds no credential | `peter`'s `gh` login |
| 4 | `check` | `GITHUB_TOKEN` + a GitHub App token (1 hour, contents read on the service repositories only) | Evaluate the configuration, including private service flakes. Check the grants. A pull request from a `bump/` branch may change only `flake.lock` entries of service inputs | The App's private key: repository secrets `APP_ID`, `APP_PRIVATE_KEY` |
| 5 | Merge queue | GitHub ruleset | Merge only after `check` and `trial`. No bypass, admins included | Repository settings |
| 6 | Build, release, trial | CI in the GitHub environment `deploy` (main and merge queue only): one Tailscale identity, `tag:ci` | Build every node, push it to the cache (signed), write the pointers (App token), read each node's status on port 9990. No SSH | Cache keys and the signing key: secrets of `deploy`. Tailscale: none stored |
| 7 | Activation | The pull agent `cephalo-pull`, root on the node | Copy its release (or candidate) from the cache, switch or reboot, check health, roll back | The cache read key on the node (sops); nothing else |
| 8 | Secrets to services | The node's age key | Decrypt that node's secrets; each service reads only the secrets in its grant, through `LoadCredential` | Key on the node, made by the node itself |
| 9 | Tailnet policy | Federated identities | Test (`policy_file:read`), apply (`policy_file`) | None stored |
| 10 | DigitalOcean | Tokens in environments | `infra-plan`: read. `infra`: full access, used only when the plan has no deletes. `infra-destroy`: the same token, after the owner's approval | Environment secrets |
| 11 | Backups | `backup` user on nautilus | Tailscale SSH to bigfin as a user that can only read the data to back up | Tailnet policy and a user on bigfin |

## Access matrix (tailnet)

The tailnet policy (`tailscale/policy.hujson`) allows exactly this, and its `tests` and `sshTests` check every row on each pull request and before each apply. Anything not listed is denied.

| Source | Destination | Network (ports) | Tailscale SSH users | Policy tests |
| --- | --- | --- | --- | --- |
| Your devices (`autogroup:member`) | Everything | All | Servers: `peter` (accept), `root` (check). Edge: `root` and normal users (check). Your own devices: check. Two check rules: one for normal users would make `peter` on the servers `check` | `tests` row 1; `sshTests` rows 1, 2 |
| Servers (`tag:server`: cuttlefish, nautilus) | Your devices, the servers, the edge | All | Edge: normal users (accept), not `root`. Servers: none | `tests` row 2; `sshTests` rows 3, 4 |
| Edge (`tag:edge`: bigfin) | Nothing on the tailnet | None (it reads the cache in Spaces over the internet) | None | `tests` row 3; `sshTests` row 5 |
| CI (`tag:ci`, environment `deploy`) | Servers and edge | `tcp:9990` only (the pull agents' read-only status) | None | `tests` row 4; `sshTests` row 6 |

## Identities

| Identity | Effective power |
| --- | --- |
| Owner | Everything. Approves deletes in DigitalOcean. Emergency access |
| Claude (`peter`'s `gh` login on cuttlefish, read-only Tailscale and DigitalOcean credentials) | Root on every node through merges. No deletes in DigitalOcean, no GitHub administration |
| `bump` workflow | The GitHub App, write on `infra` only. Its pull requests are limited by step 4 and the merge queue |
| Service collaborators | Their service, inside its grant |
| CI (`tag:ci`, environment `deploy`) | Reads the status ports; writes the cache and the pointers. Root on no node: nodes decide what to apply, check it and roll back |
| Nodes | bigfin reaches nothing. Servers reach bigfin. nautilus pulls backups |

## Credentials the owner provides

Each goes directly into GitHub settings or a file on cuttlefish, never into a chat.

| Credential | Scope | Where |
| --- | --- | --- |
| Tailscale policy identities (2) | `policy_file:read`, `policy_file` | Environments `tailnet-policy-test`, `tailnet-policy` |
| Tailscale CI identity | `auth_keys`, tag `tag:ci` | Environment `deploy` (branches `main` and `gh-readonly-queue/main/*`) |
| Tailscale read client | `devices:core:read`, `policy_file:read` | `~/.config/cephalo/tailscale` on cuttlefish |
| Tailscale one-time key | Pre-approved, tag of the new node | On the new node, at install |
| DigitalOcean tokens (2) | `cephalo-read`: read. `cephalo-admin`: full access | read: `infra-plan` and `~/.config/cephalo/digitalocean`. admin: `infra`, `infra-destroy` |
| Spaces keys (2) | State bucket only: read, read-write | `infra-plan`; `infra` and `infra-destroy` |
| GitHub App (`cephalo-net`) | Contents read and write, pull requests read and write; installed on `infra` and the service repositories. Jobs mint 1-hour tokens narrowed per job | Repository secrets `APP_ID`, `APP_PRIVATE_KEY`. No deploy keys on the service repositories |
| sops admin key | Post-quantum age key | Private part in the owner's password manager; public part in `.sops.yaml` |
