# Setup

One-time steps for the cuttlefish configuration. The design is in the
"Cuttlefish configuration management" doc.

## 1. GitHub

1. Create a free GitHub organization (the website only; the API cannot create one).
   Merge queues need an organization-owned repository.
2. Create a public repository in it, and push this repo to `main`.
3. Run `scripts/github-setup.sh cephalo-net/nix-config`. It sets the merge options, the
   fork approval policy, the `cuttlefish` environment and the ruleset on `main`
   (pull requests only, required checks `check` and `trial`, merge queue with one
   entry at a time).
4. In Settings > General > Features, set issue creation to collaborators only.
   (The script already limits pull request creation to collaborators.)
5. Give Claude a fine-grained token for this repository: contents and pull
   requests read and write, no administration.

## 2. Tailscale

Done through the Tailscale API on 2026-12-10:

- The tailnet policy has `tag:server` and `tag:ci`; CI (`tag:ci`) reaches only port 22 on
  `tag:server`; SSH rules: `tag:ci` → `deploy` (accept), your devices → `peter` (accept)
  and `root` (check). The policy's `tests` and `sshTests` check this on every save.
- A federated identity for GitHub Actions: scope `auth_keys`, tag `tag:ci`, issuer
  `https://token.actions.githubusercontent.com`, subject
  `repo:cephalo-net@366714953/nix-config@1489063321:environment:cuttlefish`.
  This repository uses GitHub's immutable subject format (owner and repo IDs), so the
  `repo:cephalo-net/nix-config:...` form would not match.
- Its client ID and audience are in the `TS_CLIENT_ID` and `TS_AUDIENCE` variables of the
  `cuttlefish` environment. Neither is secret.
- A one-time, pre-approved auth key tagged `tag:server`, for the install (expires 2026-12-17).

## 3. Firmware (at the machine)

Press Del at boot, then F7 for Advanced Mode.

1. Tool > ASUS EZ Flash 2: update from 0812 to the latest version (1701) from a FAT32 USB stick.
2. Advanced > CPU Configuration > Intel Virtualization Technology: Enabled.
3. Advanced > SATA Configuration > SATA Mode: AHCI (it is IDE today).
4. At install time only: Boot > CSM > Launch CSM: Disabled, so the installer boots in UEFI mode.

## 4. Before the reinstall

Back up to another machine on the tailnet:

- `~/Projects`, `~/pitch_sim`, `~/EveryMind`, `~/ml`, `~/duo-stock-watch`
- `~/openclaw-local/state`
- `~/.claude` (settings and history), `~/.claude.json` (folder trust), `~/.config/gh`, `~/.ssh`
- Not the Claude login (`~/.claude/.credentials.json`): log in again on the new machine.
  A login copied to another machine can stop working on both.

## 5. Install

1. Boot the NixOS 26.11 installer USB. In the F8 boot menu, select the entry that starts with "UEFI:".
2. Partition and install (this erases the disk):

   ```sh
   sudo nix --extra-experimental-features 'nix-command flakes' run github:nix-community/disko -- \
     --mode destroy,format,mount --flake github:cephalo-net/nix-config#cuttlefish
   sudo nixos-install --no-root-passwd --flake github:cephalo-net/nix-config#cuttlefish \
     --option extra-substituters https://cache.nixos-cuda.org \
     --option extra-trusted-public-keys cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=
   ```

3. Set the console root password (stored on the machine, not in git):

   ```sh
   sudo mkdir -p /mnt/var/lib/secrets
   mkpasswd | sudo install -m 600 /dev/stdin /mnt/var/lib/secrets/root-password-hash
   ```

4. Write the one-time Tailscale auth key, so cuttlefish joins the tailnet on first boot
   by itself (paste the key when asked):

   ```sh
   read -rsp 'auth key: ' k; echo "$k" | sudo install -m 600 /dev/stdin /mnt/var/lib/secrets/tailscale-authkey
   ```

5. Wi-Fi only (no ethernet cable): copy the installer's Wi-Fi profile to the new system.
   The installed system has NetworkManager but no profile, so without this step it has no network.

   ```sh
   sudo install -d -m 700 /mnt/etc/NetworkManager/system-connections
   sudo install -m 600 /etc/NetworkManager/system-connections/*.nmconnection /mnt/etc/NetworkManager/system-connections/
   ```

6. In the Tailscale admin console, remove any old machine named `cuttlefish`. If it is still there,
   the new one joins as `cuttlefish-1`, and deploys go to the old name.

   Reboot, and remove the USB stick. cuttlefish joins as `tag:server`; no console login is needed.

7. Turn on deploys to cuttlefish:

   ```sh
   gh variable set DEPLOY_ENABLED --repo cephalo-net/nix-config --body true
   ```

   Until `DEPLOY_ENABLED` is `true`, the trial and deploy jobs are skipped. Each job picks its
   node from its matrix (`DEPLOY_HOST` is set per job, not as a repository variable).
8. Run the `health` workflow by hand. Then restore the backups (without the Claude login).
9. Remote control: the `claude-remote-control` user service starts at boot in `~/Projects`, and
   fails until you log in. Log in as `peter` once, on this machine:

   ```sh
   cd ~/Projects
   claude                    # accept the folder trust, run /login, then exit
   claude remote-control     # answer the one-time question, then press Ctrl+C
   systemctl --user restart claude-remote-control
   ```

## 6. Claude login renewal

The login has a fixed end date. Using Claude does not extend it, and only a person can renew it.
When it ends, remote control stops until you log in again. Renew it before then:

```sh
claude auth status --text    # "Sign-in ends: between <date> and <date>"
claude auth login            # before the first date
systemctl --user restart claude-remote-control
```

The long-lived token from `claude setup-token` cannot run remote control. It is only for
unattended jobs.

## 7. First tests on the real machine

- Open a small pull request (for example, a comment change). It goes through the queue and the trial.
- Open a pull request that changes the kernel (for example, `boot.kernelPackages`). It tests the one-time boot.
- Check that `bootctl set-oneshot` works on this firmware before the first real kernel change.

## 8. Operator layer (one sitting, about 30 minutes)

The design is in [docs/operator-layer.md](docs/operator-layer.md). Only the owner can create
these credentials. Afterwards agents run Tailscale and DigitalOcean through pull requests.

GitHub's OIDC subject contains the repository name, so do the rename and the Tailscale
identities together: deploys fail between the two steps.

1. **Rename the repository** to `cephalo-net/infra` (Settings > General). Then, in the Tailscale
   admin console (Settings > Trust credentials), change the subject of the existing deploy
   identity to `repo:cephalo-net@366714953/infra@1489063321:environment:cuttlefish`.
2. **Tailscale: policy identities.** Two federated identities, issuer
   `https://token.actions.githubusercontent.com`:

   | Identity | Scope | Subject |
   | --- | --- | --- |
   | policy test | `policy_file:read` | `repo:cephalo-net@366714953/infra@1489063321:environment:tailnet-policy-test` |
   | policy apply | `policy_file` | `repo:cephalo-net@366714953/infra@1489063321:environment:tailnet-policy` |

   If the test job gets "forbidden", give the test identity `policy_file` too.

   **Tailscale Services** (2026-12-18, removed 2026-12-20): the policy apply identity was given the
   scope `services` for them. Tailnet services now use DNS records (docs/service-layer.md), so the
   scope can be removed again. The Services `svc:map` and `svc:openrouter` were deleted by a one-off
   workflow on 2026-12-21.
3. **Tailscale: agent's read-only client.** An OAuth client with `devices:core:read` and
   `policy_file:read`. On cuttlefish, as peter:
   `install -m 600 /dev/stdin ~/.config/cephalo/tailscale <<< "<client id>:<secret>"`.
4. **DigitalOcean.** The owner made two API tokens in the console (API > Tokens), because tokens
   cannot be made through the API. Claude did the rest on 2026-12-16 with them:
   - `cephalo-read` (Read Only, 1 year): `~/.config/cephalo/digitalocean` on cuttlefish, and
     `DIGITALOCEAN_TOKEN` in `infra-plan`.
   - `cephalo-admin` (Full Access, 1 year): `~/.config/cephalo/digitalocean-admin` on cuttlefish
     (setup only), and `DIGITALOCEAN_TOKEN` in `infra` and `infra-destroy`.
   - Spaces bucket `cephalo-net-tofu-state` in `nyc3` (next to the droplet in `nyc1`), private,
     versioning on.
   - Spaces keys limited to that bucket: `cephalo-tofu-state-read` (`infra-plan`, and
     `~/.config/cephalo/spaces-read` for the agent) and `cephalo-tofu-state-readwrite` (`infra`,
     `infra-destroy`).

   To write a token file on cuttlefish without Ctrl-D:
   `read -rsp 'token: ' t && printf '%s\n' "$t" | install -D -m 600 /dev/stdin <file>; unset t`.
5. **GitHub environments.** Created on 2026-12-16 with the branch rules and reviewer below; fill in the variables and secrets:

   | Environment | Branches | Variables | Secrets |
   | --- | --- | --- | --- |
   | `tailnet-policy-test` | all | `TS_POLICY_CLIENT_ID`, `TS_POLICY_AUDIENCE` (test identity) | none |
   | `tailnet-policy` | `main` | `TS_POLICY_CLIENT_ID`, `TS_POLICY_AUDIENCE` (apply identity) | none |
   | `infra-plan` | all | none | `DIGITALOCEAN_TOKEN` (read-only), `SPACES_ACCESS_KEY_ID`, `SPACES_SECRET_ACCESS_KEY` (read-only) |
   | `infra` | `main` | none | `DIGITALOCEAN_TOKEN` (CI token), Spaces read-write key |
   | `infra-destroy` | `main`, required reviewer: you | none | same as `infra` |

6. Set the repository variables `TAILNET_POLICY_ENABLED=true` and `INFRA_ENABLED=true`.
7. Run `gh workflow run tailnet-policy` once. The first apply only changes the comments in the policy.

## 9. bigfin (public edge) install, 2026-12-16

Done by Claude from cuttlefish; repeat the same way for a new droplet.

1. `digitalocean/bigfin.tf` creates the droplet from Ubuntu with the `cephalo-install` SSH key
   (private key: `~/.ssh/cephalo-install` on cuttlefish) and a firewall that allows 22 for the install.
2. Files placed by the install (`--extra-files`, never in git):
   - `/var/lib/sops-nix/key.txt`: the host's post-quantum age key (`age-keygen -pq`); its public key is in `.sops.yaml`.
   - `/var/lib/secrets/tailscale-authkey`: a one-time, pre-approved key tagged `tag:edge`, 2 hours.
   - `/var/lib/secrets/root-password-hash`: console root password (the password: `~/.config/cephalo/bigfin-root-password` on cuttlefish).
   - `/var/lib/cephalo-certs/<domain>/`: the TLS certificates copied from the karin droplet, used until DNS points to bigfin.
3. `nix run github:nix-community/nixos-anywhere -- --flake .#bigfin --target-host root@<ip> -i ~/.ssh/cephalo-install --extra-files <dir>`.
4. bigfin joins the tailnet as `tag:edge`. CI deploys it from the `bigfin` environment (`tag:ci-edge`).
5. Data: `scripts/migrate-from-karin.sh <ip of a copy of the karin droplet made from a snapshot>`, once at install and again just before the DNS change. Needs the temporary tailnet rule that lets the servers log in to bigfin as root (removed after the move).
6. After DNS points to bigfin: `cephalo.edge.certs = "acme"`, and remove the install rule for port 22 from `digitalocean/bigfin.tf`.

## 10. Identities and environments (current)

Every credential that CI or an agent uses. None is a long-lived secret unless the Secrets column says so.

**Tailscale federated identities** (issuer `https://token.actions.githubusercontent.com`, subject
`repo:cephalo-net@366714953/infra@1489063321:environment:<environment>`):

| Identity | Scope and tag | GitHub environment |
| --- | --- | --- |
| cuttlefish deploy | `auth_keys`, `tag:ci` | `cuttlefish` |
| nautilus deploy | `auth_keys`, `tag:ci` | `nautilus` |
| bigfin deploy | `auth_keys`, `tag:ci-edge` | `bigfin` |
| CI (deployment v2; replaces the three above at the cutover) | `auth_keys`, `tag:ci` | `deploy` |
| policy test | `policy_file:read` | `tailnet-policy-test` |
| policy apply | `policy_file` (plus `services` until the owner removes it, issue 59) | `tailnet-policy` |

Other Tailscale credentials: the agents' read-only OAuth client (`devices:core:read`,
`policy_file:read`, `~/.config/cephalo/tailscale`), and the one-time install keys (section 2, 9).

**GitHub environments:**

| Environment | Branches | Variables | Secrets |
| --- | --- | --- | --- |
| `cuttlefish`, `nautilus`, `bigfin` | `main`, `gh-readonly-queue/main/*` | `TS_CLIENT_ID`, `TS_AUDIENCE` (that node's deploy identity) | none |
| `deploy` | `main`, `gh-readonly-queue/main/*` | `TS_CLIENT_ID`, `TS_AUDIENCE` (the one CI identity, `tag:ci`; owner step C of issue 59) | `NIX_CACHE_SIGNING_KEY` (signs every path in the cache), `NIX_CACHE_ACCESS_KEY_ID` and `NIX_CACHE_SECRET_ACCESS_KEY` (the cache bucket's read-write key). The `deploy` branch is written with a 1-hour GitHub App token, the ruleset's only bypass |
| `tailnet-policy-test` | all | `TS_POLICY_CLIENT_ID`, `TS_POLICY_AUDIENCE` | none |
| `tailnet-policy` | `main` | `TS_POLICY_CLIENT_ID`, `TS_POLICY_AUDIENCE` | none |
| `infra-plan` | all | none | DigitalOcean read token, Spaces read key |
| `infra` | `main` | none | DigitalOcean admin token, Spaces read-write key |
| `infra-destroy` | `main`, reviewer: the owner | none | same as `infra` |

Repository secrets `APP_ID`, `APP_PRIVATE_KEY`: the GitHub App (docs/authorization.md). There are no deploy keys on the service repositories.
Repository variables: `DEPLOY_ENABLED`, `OFFLINE_HOSTS`, `TAILNET_POLICY_ENABLED`, `INFRA_ENABLED`, `BUMP_ENABLED` (the `bump` workflow), `CACHE_PUSH_ENABLED` (the `cache` job of the deploy workflow runs once the `deploy` identity exists).

The `deploy` branch has a ruleset (`deploy`): no updates, deletions or force pushes, except by the GitHub App `cephalo-ci`. The binary cache (docs/deployment.md) is the Spaces bucket `cephalo-nix-cache` in `nyc3`, private, made by the owner in the console on 2026-12-21 with two keys limited to it: `cephalo-nix-cache-read` (Read; in sops as `secrets/servers/nix-cache.yaml` and `secrets/bigfin/nix-cache.yaml`, key `env`, in the form `AWS_ACCESS_KEY_ID=...` and `AWS_SECRET_ACCESS_KEY=...` on two lines) and `cephalo-nix-cache-readwrite` (Read/Write/Delete; the two `NIX_CACHE_*_KEY*` secrets of `deploy`). The signing key was made with `nix key generate-secret --key-name cephalo-nix-cache-1`; its public half is `cephalo.cache.publicKey`.
