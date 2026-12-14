# Secret layer: high-level design

| | |
| --- | --- |
| Status | **Proposed.** Not decided. Nothing here is in the decision log yet |
| Date | 2026-12-14 |
| Owner | peter |
| Problem | Design backlog problem 1 ([design-backlog.md](design-backlog.md)) |
| Depends on | [configuration-management.md](configuration-management.md) (v1 pipeline) |
| Needed by | Service layer (2), platforms and install (5) |

## 1. Summary

Secrets are kept in the public repository, encrypted with [sops](https://github.com/getsops/sops) to [age](https://age-encryption.org) keys. [sops-nix](https://github.com/Mic92/sops-nix) decrypts them on each host during activation, into files under `/run/secrets` (tmpfs). Each host has its own age key, created at install, and can decrypt only the secrets meant for it. An admin key held by the owner can decrypt and edit everything.

CI never holds a decryption key. The deploy pipeline does not change: a secret is a file in a pull request, like any other change.

## 2. Context

Today three secrets are written by hand at install time and never change:

| Secret | Where today | Used by |
| --- | --- | --- |
| Root password hash | `/var/lib/secrets/root-password-hash` | `users.users.root.hashedPasswordFile` |
| Tailscale auth key (one-time) | `/var/lib/secrets/tailscale-authkey` | `services.tailscale.authKeyFile`, first boot only |
| Wi-Fi profile | `/etc/NetworkManager/system-connections/` (nautilus) | NetworkManager |

Coming soon: service credentials (database passwords, API tokens for agents, Directus keys), TLS or DNS-provider tokens for the public edge, and backup encryption keys. These change, must reach several hosts, and must survive a reinstall.

Constraints from earlier decisions:

- The repository is **public**. Nothing readable may be committed.
- Deploys are **push** from GitHub runners through Tailscale SSH. GitHub holds **no long-lived secrets** (OIDC only).
- Hosts run **no sshd**. So there are **no SSH host keys** to reuse as decryption keys.
- Agents (Claude, later others) change the system **through commits**, and pull requests auto-merge after CI.
- Local users have no sudo. Only `deploy` (from CI) and root have it.

## 3. Goals and non-goals

### Goals

- G1. Every machine secret is declared in the repository, next to the service that uses it.
- G2. A secret is readable only by the hosts that need it, and on a host only by the service that needs it.
- G3. Adding, changing or rotating a secret is a normal pull request, and deploys like any change.
- G4. A new host gets access to its secrets with one documented step at install.
- G5. No decryption key in GitHub, in CI, or in the Nix store.
- G6. Agents can add or replace a secret without being able to read existing ones.
- G7. Losing one key (a host, or the owner's laptop) has a documented recovery.

### Non-goals

- N1. **Personal login state**: Claude Code login, `gh auth`, browser sessions. These are created interactively and stay in the user's home directory. They are state, and belong to problem 6.
- N2. **Protection from the commit path.** Anyone who can merge to `main` is root on the hosts (option B), so can read any secret that host holds. Limiting this is a trust-layer question, later (see section 9).
- N3. Dynamic secrets, leases, or a secrets server.
- N4. Secrets for octopus (laptop), until problem 7 decides whether it is a deploy target.

## 4. Requirements

| # | Requirement | Goal |
| --- | --- | --- |
| R1 | Encrypted at rest in git; secret *values* never in plain text in git, CI logs, or `/nix/store` | G1, G5 |
| R2 | Per-host scope: a host's key decrypts only its files and the shared file | G2 |
| R3 | Decrypted to tmpfs, with owner, group and mode per secret | G2 |
| R4 | A changed secret restarts or reloads the services that use it | G3 |
| R5 | Works in the boot path, before users are created (root password) | G1 |
| R6 | Encryption needs only public keys | G6 |
| R7 | A `check` job fails if a secrets file is not encrypted, or a host cannot decrypt its file | G3 |
| R8 | The VM test runs with test secrets, not real ones | G5 |
| R9 | Two admin keys: daily and offline recovery | G7 |

## 5. Proposed architecture

### 5.1 Components

```mermaid
flowchart LR
  subgraph owner[Owner devices]
    admin[Admin age key<br/>octopus]
    recovery[Recovery age key<br/>offline: password manager on phone]
  end

  subgraph repo[Public repo: cephalo-net/nix-config]
    sopsyaml[.sops.yaml<br/>public keys + rules]
    files[secrets/*.yaml<br/>encrypted values]
    mods[modules: sops.secrets.*<br/>name, owner, restartUnits]
  end

  subgraph ci[GitHub runner]
    check[check: lint + VM test<br/>test key only]
    apply[trial / deploy<br/>no secret keys]
  end

  subgraph host[Host, e.g. cuttlefish]
    hostkey[/var/lib/sops-nix/key.txt<br/>host age key, root 0600/]
    act[sops-nix activation]
    run[/run/secrets/*<br/>tmpfs, per-service owner/]
    svc[services]
  end

  admin -- edit with sops --> files
  agent[Agent on a host] -- encrypt with public keys only --> files
  sopsyaml --> files
  files --> check
  files --> apply -- deploy-rs: store path with ciphertext --> act
  hostkey --> act --> run --> svc
```

### 5.2 Components and the features used

| Component | Feature used | For what |
| --- | --- | --- |
| age | X25519 recipients | One key pair per host, plus admin and recovery keys |
| sops | YAML files, `.sops.yaml` `creation_rules`, `updatekeys` | Encrypt values (keys stay readable for diffs), choose recipients by path, re-encrypt when recipients change |
| sops-nix | `sops.age.keyFile`, `sops.age.generateKey` | Use (and on first boot create) the host key at `/var/lib/sops-nix/key.txt` |
| sops-nix | `sops.secrets.<name>` with `owner`, `group`, `mode`, `restartUnits` / `reloadUnits` | Per-service files in `/run/secrets`, restarts on change (R3, R4) |
| sops-nix | `neededForUsers = true` | Root password hash, decrypted before users are created (R5) |
| sops-nix | `sops.templates` | Config files that embed a secret (for example an env file), rendered at activation, not in the store |
| systemd | `LoadCredential=` | Pass a secret to a `DynamicUser` service without a fixed owner |

### 5.3 Repository layout

```
.sops.yaml                  # recipients and rules (public keys only)
secrets/
  common.yaml               # all hosts: Wi-Fi PSK, shared tokens
  cuttlefish.yaml           # one file per host
  nautilus.yaml
  karin.yaml                # public edge: its own trust domain
tests/secrets/
  test.yaml                 # encrypted to tests/secrets/key.txt (a committed test-only key)
modules/secrets.nix         # sops-nix import, keyFile, defaultSopsFile = secrets/<host>.yaml
```

`.sops.yaml` (shape):

```yaml
keys:
  - &admin    age1...   # octopus
  - &recovery age1...   # offline
  - &cuttlefish age1...
  - &nautilus   age1...
  - &karin      age1...
creation_rules:
  - path_regex: secrets/cuttlefish\.yaml$
    key_groups: [{ age: [*admin, *recovery, *cuttlefish] }]
  - path_regex: secrets/nautilus\.yaml$
    key_groups: [{ age: [*admin, *recovery, *nautilus] }]
  - path_regex: secrets/karin\.yaml$
    key_groups: [{ age: [*admin, *recovery, *karin] }]
  - path_regex: secrets/common\.yaml$
    key_groups: [{ age: [*admin, *recovery, *cuttlefish, *nautilus] }]   # not karin
```

Karin is left out of `common.yaml`, so the public edge never holds a tailnet host's secret.

### 5.4 Use in a module

```nix
sops.secrets."ollama/api-token" = {
  owner = "ollama";
  restartUnits = [ "ollama.service" ];
};
# The service reads config.sops.secrets."ollama/api-token".path
```

## 6. Flows

### 6.1 Change a secret (normal path)

```mermaid
sequenceDiagram
  participant A as Owner or agent
  participant R as Repo (PR)
  participant C as CI check
  participant Q as Merge queue trial
  participant H as Host
  A->>R: sops edit / sops encrypt secrets/cuttlefish.yaml
  A->>R: open-pr (auto-merge)
  R->>C: lint: all values encrypted, recipients match .sops.yaml
  C->>Q: VM test passes (test key)
  Q->>H: apply (deploy-rs): new store path holds the ciphertext
  H->>H: activation: decrypt with host key to /run/secrets, restart listed units
  Q->>H: health check
  Q->>R: merge, or revert to main on failure
```

The deploy carries only ciphertext. If a host cannot decrypt (wrong recipients), activation fails, and deploy-rs rolls back as for any failed activation.

### 6.2 New host (replaces today's hand-written files)

```mermaid
flowchart TD
  a[Boot installer] --> b[age-keygen into /mnt/var/lib/sops-nix/key.txt<br/>print public key]
  b --> c[On octopus: add the key to .sops.yaml,<br/>sops updatekeys secrets/HOST.yaml and common.yaml]
  c --> d[Install from that branch: disko + nixos-install]
  d --> e[First boot: sops-nix decrypts root hash, Wi-Fi,<br/>Tailscale join key]
  e --> f[Host joins the tailnet as tag:server]
  f --> g[Open the PR from the same branch: CI deploys as usual]
```

The Tailscale join key stays a **one-time key made per install**, kept in `secrets/<host>.yaml` until first boot, then removed in a later PR. A reusable key on every host would let anyone holding a host key add machines to the tailnet.

### 6.3 Rotation and revocation

| Event | Steps |
| --- | --- |
| Rotate a value | Edit the value, open a PR. `restartUnits` applies it |
| Rotate a host key | New key on the host, replace it in `.sops.yaml`, `sops updatekeys`, PR |
| Host lost or stolen | Remove its key, `sops updatekeys`, **and change every value it could read**: old ciphertext stays in git history forever. Remove the node in Tailscale |
| Reinstall a host | Treated as a new host (6.2). The old key is gone with the OS disk |
| Admin key lost | Use the recovery key to add a new admin key, `updatekeys` on all files |
| Admin key leaked | As "host lost", for every file |

## 7. Alternatives considered

| Option | For | Against | Verdict |
| --- | --- | --- | --- |
| **sops-nix + age** | Per-host scoping by path; many values per file; readable key names for diffs; templates; `neededForUsers`; widely used | One more tool (sops) to learn | **Proposed** |
| agenix | Simpler: one file per secret, plain age | Built around SSH host keys (we run no sshd; plain age keys work through `age.identityPaths`); no templates; one file per secret | Close second |
| External manager (1Password, Bitwarden Secrets Manager) | Nice UI, phone access | A bootstrap token on every host, a network call at boot, a paid service in the deploy path; not in git | No |
| Vault / OpenBao | Dynamic secrets, audit | A server to run and secure; overkill for four machines | No |
| systemd-creds + TPM | Bound to hardware, no key file | Per-host only, no central edit, not all machines have a TPM | Later, to protect the host key (section 11) |
| Hand-written files (today) | No tooling | Not declared, not reproducible, lost on reinstall | Replace |

## 8. Security model

### What it protects against

| Threat | Control |
| --- | --- |
| Anyone reading the public repo | Values are age-encrypted. Only key names and recipients are visible |
| A compromised CI runner | CI has no decryption key. It deploys ciphertext only |
| Local non-root users (peter, Claude remote control, agents running as peter) | `/run/secrets` files are owned by the service user, mode 0400. peter has no sudo |
| One host compromised | It can read only its own file and `common.yaml`. Karin cannot read tailnet secrets |
| Secrets leaking into the Nix store (world-readable) | sops-nix writes only to `/run/secrets`; a `check` lint rejects plaintext files |

### What it does not protect against (accepted for now)

- **The commit path.** A merged change can give a secret to any user, or print it. Merge rights equal root (option B). See section 9.
- **Root or `deploy` on a host.** Both can read the host key.
- **Harvest now, decrypt later.** The ciphertext is public forever. If age's X25519 is broken in the future, all old values are readable. Mitigation: rotate long-lived values; keep the highest-value secrets (for example backup keys) out of the public repo if this risk matters.
- **Metadata.** Secret names and which hosts hold them are public.

## 9. Agents and secrets

- Agents can **write** secrets: `sops encrypt` needs only the public keys in `.sops.yaml`. An agent that creates a new service can generate its password and commit it encrypted, without any admin key.
- Agents **cannot read** existing secrets, either from git (no key) or on the host (not the owner of `/run/secrets/*`).
- Through a merged commit an agent *could* change a secret's `owner`. Possible later controls (in [upgrades.md](upgrades.md) style, not part of this design):
  - CODEOWNERS plus required human approval for `.sops.yaml`, `secrets/`, `modules/secrets.nix`;
  - a `check` rule that no secret is owned by `peter` or a login user.

## 10. Testing and rollout

1. Add sops-nix as a flake input; add `modules/secrets.nix`; lint in `check`.
2. VM test: decrypt `tests/secrets/test.yaml` with the committed test key; check file owner, mode, and that a changed value restarts the unit.
3. **nautilus first**: generate its key on the host (the only step outside a PR: it needs root through Tailscale SSH), add it to `.sops.yaml`, move the Wi-Fi PSK and root hash into `secrets/nautilus.yaml`, deploy through the queue.
4. cuttlefish: at its install, follow flow 6.2 from the start.
5. Update `SETUP.md` (install steps), `AGENTS.md` (secret rules), and the decision log.

## 11. Open questions

1. **Where the admin key lives.** A file on octopus (passphrase-protected), or a hardware key (`age-plugin-yubikey`, or Secure Enclave via `age-plugin-se`)?
2. **Recovery key storage.** The phone's password manager, as with the Tailscale key, or paper?
3. **Protect host keys at rest** with systemd-creds and the TPM? Needs a TPM on each machine.
4. **Backup encryption key** (problem 6): in this repo, or only offline, given harvest-now-decrypt-later?
5. **Do agents need human approval for secret-related files** (section 9), or does that wait for the trust-layer work?
6. **Wi-Fi**: declare profiles with NetworkManager `ensureProfiles` and a sops env file, or keep Wi-Fi as install-time state?
