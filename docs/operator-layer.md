# Operator layer

Status: current design (v1) for Tailscale and DigitalOcean. Last updated 2026-12-16.

The operator layer lets agents run the control planes of cephalo net (the tailnet policy and the DigitalOcean account) without asking the owner for access each time. It uses the same model as the hosts: the desired state is code in this repository, agents change it through pull requests, and CI applies it with credentials that agents never hold.

## Rules

- **All changes through git.** The tailnet policy is `tailscale/policy.hujson`. DigitalOcean resources (droplets, cloud firewalls, DNS) are OpenTofu code in `digitalocean/`. A change in a web console is drift: the next apply overwrites it.
- **CI holds the write credentials. Agents hold read-only credentials.** An agent can inspect everything and change nothing directly. A prompt injection can at most open a bad pull request, which must pass the checks.
- **One human gate.** A DigitalOcean plan that deletes or replaces a resource waits for the owner's approval. Everything else merges and applies without a person.
- **GitHub is not code.** GitHub has no declarative tool that this repository wants to maintain. Repository settings are changed by hand or with `gh api`, and recorded in [SETUP.md](../SETUP.md).

## Components

```mermaid
flowchart TB
  subgraph Agent[Agent on cuttlefish]
    claude[Claude<br/>read-only Tailscale and DigitalOcean credentials]
  end
  subgraph GH[GitHub: cephalo-net/infra]
    pr[Pull request<br/>tailscale/policy.hujson, digitalocean/*.tf]
    tp[tailnet-policy workflow<br/>test on pull request, apply on main]
    dop[digitalocean workflow<br/>plan on pull request, gate and apply on main]
    envs[Environments<br/>tailnet-policy-test, tailnet-policy<br/>infra-plan, infra, infra-destroy]
  end
  subgraph TS[Tailscale]
    fed[Federated identities<br/>policy_file:read, policy_file]
    pol[Tailnet policy]
  end
  subgraph DO[DigitalOcean]
    api[API: droplets, firewalls, DNS]
    spaces[Spaces bucket<br/>OpenTofu state]
  end
  owner[Owner] -- approves deletes --> envs
  claude -- opens --> pr
  claude -. reads .-> pol & api
  pr --> tp & dop
  tp -- OIDC --> fed --> pol
  dop -- scoped token --> api
  dop -- Spaces key --> spaces
  envs --- tp & dop
```

## Tailscale

| Part | Value |
| --- | --- |
| Source of truth | `tailscale/policy.hujson`, with `tests` and `sshTests`. The Tailscale Services (`svc:<name>`) come from the tailnet services in `services.nix` |
| Tool | `tailscale/gitops-acl-action` (pinned version) |
| Pull request | `test`: Tailscale validates the file and runs its tests. Environment `tailnet-policy-test` (any branch). Federated identity with scope `policy_file:read` |
| Pull request, Services | `check` (`scripts/tailnet-services.sh check`, no credentials): each tailnet service in `services.nix` has its `autoApprovers` entry and a grant in the policy |
| After the merge | `apply`. Environment `tailnet-policy` (main only). Federated identity with scope `policy_file` |
| After the merge, Services | `services` (`scripts/tailnet-services.sh apply`): creates or updates the definition of each Service (port `tcp:80`). Same environment and identity, which also needs scope `services`; runs when `TAILNET_SERVICES_ENABLED` is `true`. A Service that `services.nix` no longer names is listed in the log, not deleted |
| Credentials in GitHub | None. GitHub's OIDC token is exchanged for a Tailscale token, as in deploys. The identities trust only their own environment |
| By hand | Run the workflow (`gh workflow run tailnet-policy`) to undo an edit made in the console |

## DigitalOcean

| Part | Value |
| --- | --- |
| Source of truth | `digitalocean/*.tf`, provider `digitalocean/digitalocean`, versions in `.terraform.lock.hcl` |
| Tool | OpenTofu from the flake's dev shell (`nix develop`), so CI and agents use the same version |
| State | Spaces bucket `cephalo-net-tofu-state` (private), settings in `digitalocean/backend.hcl`. The workflow's concurrency group is the only lock: OpenTofu has no lock on Spaces |
| Every pull request | `check` runs `tofu fmt -check` and `tofu validate`, with no credentials |
| Pull request | `plan` with a read-only token and a read-only Spaces key (environment `infra-plan`). The plan goes to the job summary |
| After the merge | `gate` plans again and counts deletes and replaces. `apply` runs in `infra` when there are none, else in `infra-destroy`, which waits for the owner. The apply plans again and refuses a plan with more deletes than the gate counted |
| Credentials in GitHub | `infra-plan`: read-only token and read-only Spaces key. `infra` and `infra-destroy` (main only): a full-access token and a read-write Spaces key. With one write token, the approval on `infra-destroy` catches mistakes but not a deliberate merge; a third token without delete, in `infra`, would close that gap |
| Existing resources | `scripts/do-import.sh` writes `import` blocks and generated configuration from the live account, with a read-only token and a throwaway local state. The first pull request after an import must plan no changes |

Why OpenTofu: it is the open-source fork of Terraform with the same providers, and it is in nixpkgs.

## Agent credentials

| Credential | Scope | Where |
| --- | --- | --- |
| GitHub | `gh` login of the agent's user (today the owner's account) | `~/.config/gh/hosts.yml` |
| Tailscale | OAuth client, `devices:core:read` and `policy_file:read` | `~/.config/cephalo/tailscale` (mode 600), until the secret layer moves it to sops |
| DigitalOcean | Token with read scopes only | `~/.config/cephalo/digitalocean` (mode 600), until the secret layer |

The owner keeps the credentials that can change the control planes outside git: Tailscale owner and admin, a full-access DigitalOcean token, GitHub organization admin. These are emergency access only.

## Apply after merge, not in the merge queue

Host changes deploy before they merge (deploy-then-merge), because a NixOS generation can be rolled back. A tailnet policy or a cloud change has no such rollback, and the trial job could not undo it when a host fails its health check. So control-plane changes are checked before the merge (Tailscale's own tests, the OpenTofu plan) and applied after it. A failed apply shows as a red run on `main`, and the fix goes through a new pull request.

## Not covered yet

- Drift detection: a scheduled plan and policy test that open an issue when the live state is not `main` ([upgrades.md](upgrades.md)).
- State encryption with OpenTofu's native encryption.
- Moving the agent's read-only credentials into sops (secret layer, problem 1).
