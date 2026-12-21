# Authorization

Status: current (v1). Last updated 2026-12-16. Who and what may change each part of cephalo net, and with which credential.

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
    expose = "public";                       # none | tailnet | public
    domains = [ "karin.ink" "www.karin.ink" ];
    secrets = [ ];                           # secret names this service may read
    routesTo = [ "karin-ink-directus" ];     # services that may receive its routes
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
| 3 | Version bump | `cephalo-bump` timer on cuttlefish, as `peter` | Every few minutes: compare each service repository's `main` with `flake.lock`; open a pull request with auto-merge (`open-pr`) that changes only that input | `peter`'s `gh` login on cuttlefish |
| 4 | `check` | `GITHUB_TOKEN` + `SERVICE_KEYS` (one read-only deploy key per service repository) | Evaluate the configuration, including private service flakes. Check the grants. A pull request from a `bump/` branch may change only `flake.lock` entries of service inputs | `SERVICE_READ_TOKEN`: fine-grained token, contents read on the service repositories only. Repository secret |
| 5 | Merge queue | GitHub ruleset | Merge only after `check` and `trial`. No bypass, admins included | Repository settings |
| 6 | `trial`, `deploy` for node X | GitHub OIDC → Tailscale federated identity for node X | Tailscale SSH as `deploy`, port 22: `tag:ci` (environments cuttlefish, nautilus) reaches the servers, `tag:ci-edge` (environment bigfin) reaches the edge | None stored. The identity trusts only environment X |
| 7 | Activation | `deploy`, then root on node X | Switch the system | sudo rule on the node |
| 8 | Secrets to services | The node's age key | Decrypt that node's secrets; each service reads only the secrets in its grant, through `LoadCredential` | Key on the node, made by the node itself |
| 9 | Tailnet policy | Federated identities | Test (`policy_file:read`), apply (`policy_file`) | None stored |
| 10 | DigitalOcean | Tokens in environments | `infra-plan`: read. `infra`: full access, used only when the plan has no deletes. `infra-destroy`: the same token, after the owner's approval | Environment secrets |
| 11 | Backups | `backup` user on nautilus | Tailscale SSH to bigfin as a user that can only read the data to back up | Tailnet policy and a user on bigfin |

## Identities

| Identity | Effective power |
| --- | --- |
| Owner | Everything. Approves deletes in DigitalOcean. Emergency access |
| Claude (`peter`'s `gh` login on cuttlefish, read-only Tailscale and DigitalOcean credentials) | Root on every node through merges. No deletes in DigitalOcean, no GitHub administration |
| `cephalo-bump` timer | Same login as Claude. Its pull requests are limited by step 4 |
| Service collaborators | Their service, inside its grant |
| CI node identities | Root on one node, only from workflows in this repository |
| Nodes | bigfin reaches nothing. Servers reach bigfin. nautilus pulls backups |

## Credentials the owner provides

Each goes directly into GitHub settings or a file on cuttlefish, never into a chat.

| Credential | Scope | Where |
| --- | --- | --- |
| Tailscale policy identities (2) | `policy_file:read`, `policy_file` | Environments `tailnet-policy-test`, `tailnet-policy` |
| Tailscale deploy identity per node (3) | `auth_keys`; tag `tag:ci` (cuttlefish, nautilus) or `tag:ci-edge` (bigfin) | Environment `<node>` (branches `main` and `gh-readonly-queue/main/*`) |
| Tailscale read client | `devices:core:read`, `policy_file:read` | `~/.config/cephalo/tailscale` on cuttlefish |
| Tailscale one-time key | Pre-approved, tag of the new node | On the new node, at install |
| DigitalOcean tokens (2) | `cephalo-read`: read. `cephalo-admin`: full access | read: `infra-plan` and `~/.config/cephalo/digitalocean`. admin: `infra`, `infra-destroy` |
| Spaces keys (2) | State bucket only: read, read-write | `infra-plan`; `infra` and `infra-destroy` |
| Service deploy keys | Read-only deploy key per service repository, made by Claude (no owner action) | `SERVICE_KEYS` repository secret; `~/.ssh/cephalo-deploy` on cuttlefish and on nautilus (the CI set, rotated 2026-12-20; the older keys on cuttlefish stay valid) |
| sops admin key | Post-quantum age key | Private part in the owner's password manager; public part in `.sops.yaml` |
