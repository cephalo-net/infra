# Keys and secrets

Status: accepted, not built. Last updated 2026-12-16. Solves problem 1 of [design-backlog.md](design-backlog.md).

Secrets are encrypted with sops and kept in this repository. Each host has its own key and can decrypt only its own secrets. A secret changes the same way as everything else: a pull request, a trial, a merge. The owner provides the admin key once; Claude does everything else.

## Decisions

| # | Question | Decision |
| --- | --- | --- |
| 1 | Is it acceptable to keep encrypted secrets in a public repository? | Yes, with post-quantum keys and the rotation rules below (owner, 2026-12-16) |
| 2 | Where does the admin key live? | Private key in the owner's password manager and on the owner's own machine. Not on cuttlefish, where agents run. The owner gives only the public key |
| 3 | What is the first use? | The secrets of bigfin, the new public edge host: Directus `KEY`, `SECRET` and admin password, and the Resend SMTP key. They are needed for the move from the karin.ink droplet. The long-lived Claude token waits until a job needs it |

## Requirements

- No secret that a host or service uses is readable in git, in the Nix store, in a CI log or on a GitHub runner. CI operator credentials (below) are the one exception, and they never reach a host.
- A host can read only its own secrets. A service can read only the secrets that it names.
- A new host gets access with one documented procedure.
- Each secret has an owner, an expiry date and a rotation procedure.
- A failed secret change rolls back like any other change.

## Who can read what

| Party | Can read |
| --- | --- |
| The public | Names of secrets, who can decrypt them, and ciphertext. Never values |
| GitHub and CI | The same as the public. CI evaluates the configuration and never decrypts |
| A host | Its own secrets |
| A service | The secrets in its `LoadCredential` |
| You (admin key) | All secrets in the repository |
| **Anyone who can merge** | **All secrets of every host that the pipeline deploys to** |

The last row is the limit of this design. A merged change runs as root, so it can read any secret on the host. Claude can merge, so Claude can read these secrets. Review rules on `secrets/` would not prevent this, because any module can read `/run/secrets`. The controls are:

- Give each credential the smallest scope that works, so a leak costs little.
- Never put a credential on a host that can do more than the pipeline can already do. Examples: the Tailscale admin credentials, a GitHub token with administration rights.
- The "author check for agent pull requests" in [upgrades.md](upgrades.md) is the real barrier, if other agents get merge access.

## Types of secret

| Type | Examples | Where it lives | Backup |
| --- | --- | --- | --- |
| Deployed secret | Claude token for jobs, API keys, Wi-Fi password, root password hash | `secrets/`, encrypted | Git |
| Host identity | Host age key, Tailscale node key | On the host, never copied | None. Make a new one |
| Login state | `~/.claude`, `~/.config/gh` | Home directory | Settings and history: problem 6. The Claude login itself: never copied, log in again on each machine |
| One-time install key | Tailscale auth key | Made at install, used once | None |
| Operator credential | Tailscale admin credentials, the admin age key | Password manager | Password manager |
| CI operator credential | DigitalOcean tokens and Spaces keys, `SERVICE_READ_TOKEN` ([authorization.md](authorization.md)) | GitHub environment or repository secrets, scoped to what the pipeline does | None. Make a new one |
| Agent read-only credential | Claude's read-only Tailscale client and DigitalOcean token | `secrets/cuttlefish/`, delivered with `owner = "peter"` and mode 0400: the exception to the `LoadCredential` rule, because Claude runs in `peter`'s session and these can only read | Git |

A login that renews or rewrites itself is state and cannot be a deployed secret: the host would change its copy, and the next deploy would put the old one back.

## Tool

**sops-nix**, with age keys.

| Option | Result |
| --- | --- |
| **sops-nix** | Chosen. Secrets go through the normal pipeline. Supports several keys per file, a check at build time, a password hash before users are created, and service restarts on change |
| agenix | Close second. Smaller, but one value per file only, and no templates |
| External manager (Vault, 1Password) | Hosts need it to start, and need a first secret to log in to it |
| Files placed by hand (today) | No history, no review, lost in a reinstall |

### Keys

- **One age key for each host**, at `/var/lib/sops-nix/key.txt`. The usual choice, the SSH host key, does not exist here: there is no sshd.
- **One admin key**, yours. Every file is also encrypted to it, so you can edit secrets and recover when a host is lost.
- **All keys are post-quantum** (`age1pq1…`, the default of `age-keygen` 1.4). The ciphertext is public forever, so it must also resist future attacks. One classical key on a file removes this protection.
- cuttlefish has no TPM, so its key is a plain file. A stolen disk gives access to the secrets of that host: rotate them all.

### Layout

```text
.sops.yaml                                  who can decrypt each path
secrets/cuttlefish/claude-agent-token.yaml  one file for each secret
secrets/cuttlefish/root-password-hash.yaml
secrets/shared/wifi.yaml                    only for hosts that need it
```

```yaml
# .sops.yaml
keys:
  - &admin age1pq1...
  - &cuttlefish age1pq1...
  - &nautilus age1pq1...
creation_rules:
  - path_regex: ^secrets/cuttlefish/
    age: [*admin, *cuttlefish]
  - path_regex: ^secrets/nautilus/
    age: [*admin, *nautilus]
  - path_regex: ^secrets/shared/
    age: [*admin, *cuttlefish, *nautilus]
```

One file for each secret has a useful effect: encryption needs only the public keys. A secret can be added or replaced on any machine, without the admin key and without access to the other secrets. The public edge host (bigfin) never gets access to `secrets/shared/`.

## From git to a service

```mermaid
flowchart LR
  e[You encrypt a value] --> pr[Pull request] --> ci[check<br/>files are encrypted]
  ci --> t[trial<br/>host decrypts]
  t --> r["/run/secrets<br/>memory only, root only"]
  r --> c[LoadCredential] --> s[One service]
  t -- cannot decrypt --> rb[Activation fails<br/>automatic rollback]
```

A service declares the secret and loads it as a systemd credential:

```nix
sops.secrets.claude-agent-token = {
  sopsFile = ../../secrets/cuttlefish/claude-agent-token.yaml;
  key = "token";
};

systemd.services.example.serviceConfig.LoadCredential =
  "claude-token:${config.sops.secrets.claude-agent-token.path}";
```

Rules:

- The file stays owned by root with mode 0400. Do not use `owner` to give it to a user: use `LoadCredential`.
- A service reads `$CREDENTIALS_DIRECTORY/<name>`. Do not put secrets in `Environment=` or on a command line, where other users can see them.
- A long-running service sets `restartUnits` on its secret. A scheduled job reads the new value at its next start.

## Use case: long-lived Claude token

Claude Code has two kinds of credential. They are not interchangeable, and both are needed.

| | Interactive login | Long-lived token |
| --- | --- | --- |
| Made with | `/login` | `claude setup-token` |
| Stored in | `~/.claude/.credentials.json`, rewritten by Claude Code | Nowhere: shown once, then used as `CLAUDE_CODE_OAUTH_TOKEN` |
| Lifetime | Fixed end date, shown by `claude auth status --text`. Using Claude does not extend it, and only a person can renew it | One year |
| Remote control | Yes, until the login ends | **No** |
| Type here | Login state | Deployed secret |
| Used for | `claude-remote-control`, your own sessions | Unattended `claude -p` jobs and agents |

So the token does not remove the one login on each machine for remote control. It makes unattended jobs possible without a copy of your login.

### The remote control login ends

Nothing renews the login without you, and remote control accepts no other credential: not this token, not an API key. When the login ends, remote control stops until you log in again. The design makes this a planned task, not a surprise:

- Each machine has its own login. Never copy `.credentials.json` to another machine: a copied login can stop working on both. This is the most common cause of a login that ends early.
- Renew before the first date that `claude auth status --text` shows: `claude auth login`, then `systemctl --user restart claude-remote-control`.
- The weekly inventory workflow also reads that date on each host, as `peter`, and opens an issue 7 days before it.
- A remote control session stops when the login ends, but its machine keeps working: files and processes stay as they are.

### What the token works with

| Works | Does not work |
|---|---|
| `claude -p` in scripts, timers and agents | Remote control |
| Claude Code in GitHub Actions (`CLAUDE_CODE_OAUTH_TOKEN`) | claude.ai connectors (Gmail, Drive and others) |
| Claude Code in a terminal, for example in `tmux` over SSH | `claude --bare` |
| MCP servers that you configure locally | Products for other people: they need an API key |

Not stated in the documentation that we read: the Agent SDK and direct API calls. Use an API key for those.

A terminal session with the token is a way to keep a long task running when the login ends. It is only reachable over SSH, not from the Claude app.

**The token must never reach your own sessions.** `CLAUDE_CODE_OAUTH_TOKEN` has priority over the interactive login, so if it is set globally, remote control stops working. It does not go in `home.nix`, a shell profile or `/etc/environment`. The remote control unit also gets `UnsetEnvironment=CLAUDE_CODE_OAUTH_TOKEN`.

### How a job gets it

Each job runs as its own system user, not as `peter`, so it cannot read `~/.claude` or `~/.config/gh`. Claude Code reads the token from its environment, so a small wrapper moves it there for that one process:

```nix
claude-job = pkgs.writeShellApplication {
  name = "claude-job";
  text = ''
    CLAUDE_CODE_OAUTH_TOKEN=$(< "$CREDENTIALS_DIRECTORY/claude-token")
    export CLAUDE_CODE_OAUTH_TOKEN
    # Commands, hooks and MCP servers that Claude starts do not get the token.
    export CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1
    exec ${claude-code}/bin/claude "$@"
  '';
};
```

- `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB` limits accidents. It is not a security boundary: commands run as the same user and can still read the credential file. Treat the token as readable by the job.
- Do not use `--bare`: it ignores this token.
- Jobs use the limits of your Claude subscription, shared with your own sessions.

### Life of the token

1. **Create.** Run `claude setup-token` on your own machine, signed in to the right account. Make one token for each host, so one leak does not affect the others.
2. **Store.** In `bash`, at the root of the repository, paste it into the encrypt command, not into a file or a chat:

   ```sh
   read -rsp 'token: ' t; printf 'token: %s\n' "$t" \
     | sops encrypt --filename-override secrets/cuttlefish/claude-agent-token.yaml \
         --input-type yaml --output-type yaml /dev/stdin \
     > secrets/cuttlefish/claude-agent-token.yaml; unset t
   ```

3. **Deploy.** Open a pull request. Add the expiry date to the inventory below.
4. **Rotate** after 11 months, or at once after a leak: create a new token, deploy it, check one job, then revoke the old one.

How to revoke a token is not in the Claude Code documentation that we read. Find and test it before the first token is deployed. Until then, plan for a leaked token to work until it expires.

## Other uses

| Secret | Today | Design |
| --- | --- | --- |
| **Claude's GitHub token** | `gh` login in the home directory | Stays login state for `peter`. A job that opens pull requests gets its own fine-grained token as a deployed secret: this repository only, contents and pull requests, no administration. It can merge, so it is equal to root on the hosts. By default, GitHub limits these tokens in an organization to 366 days |
| **Wi-Fi** | NetworkManager profile copied at install | `networking.networkmanager.ensureProfiles`, with the network name and password from `secrets/shared/wifi.yaml`. The name is also secret: a public network name can show where the machine is. Keep the hand-placed profile until a reboot with the new one works |
| **Root password** | Hash placed at install | `root-password-hash.yaml` with `neededForUsers = true`. If decryption breaks, the previous generation in the boot menu still works. Use a long random password, because the encrypted hash is public |
| **Tailscale auth key** | One-time key placed at install | No change. It is used once and lasts 90 days at most, so a stored copy would be expired at the next reinstall. An OAuth secret would not need this, but it could add new servers to the tailnet, so it does not belong on a host |
| **App API keys** | None | One file for each key, through `LoadCredential` |

## Procedures

### New host

1. In the installer, after disko, make the key: `age-keygen -o /mnt/var/lib/sops-nix/key.txt` (directory 0700, file 0600). Only the public key leaves the machine.
2. In a pull request, add the public key to `.sops.yaml`. A new host gets new secret values, encrypted to its key and the admin key with public keys only, so Claude does this without the owner. Only giving the host an existing secret (`sops updatekeys`) needs the admin key.
3. After the merge, run `nixos-install` from `main`.

A reinstall makes a new key and replaces the old one in `.sops.yaml`.

### Existing hosts (cuttlefish, nautilus)

They make their own key through a deploy: a oneshot unit runs before sops-nix, creates `/var/lib/sops-nix/key.txt` if it is missing, and writes the public key to `/var/lib/sops-nix/key.pub` (readable by all). Claude reads the public key and adds it to `.sops.yaml` in the next pull request. The private key never leaves the host.

### Rotation

Always in this order: create the new value, deploy it, check it, then revoke the old one. A rollback restores the old value, so the old value must work until the new one has passed its trial.

### Leak or lost host

1. Revoke every secret that the host could read, at the provider.
2. Remove its key from `.sops.yaml` and run `sops updatekeys`.
3. Make new values for all those secrets.

Step 2 alone does not help: the old ciphertext stays in the git history, and the old key still opens it. If the admin key leaks, do this for every secret in the repository.

### Inventory

This table moves to `secrets/README.md` when the first secret is added. A weekly workflow reads it and opens an issue 30 days before an expiry. An expired token must not fail the deploy health check, because that would block the deploy that replaces it.

| Secret | Host | Scope | Expires |
| --- | --- | --- | --- |
| `claude-agent-token` | cuttlefish | Claude subscription, no remote control | One year after creation |
| Claude login of `peter` (login state, not in git) | cuttlefish | Remote control | Shown by `claude auth status --text` |

## Checks

- **CI:** each file in `secrets/` is encrypted (`sops filestatus`), and each one includes the admin key and only post-quantum keys. This catches a plain-text file only after it is pushed, so treat that value as leaked.
- **GitHub push protection:** turn it on. It knows Anthropic API keys, but its documentation does not name the `setup-token` format, so do not rely on it for this token.
- **VM test:** uses a throwaway key and fake secrets, kept in `tests/`. It never uses real ones.

## Tested

On 2026-12-14, in a throwaway VM with fake secrets, sops 3.13.3, age 1.4.0 and post-quantum keys:

| Test | Result |
| --- | --- |
| A service gets the token through `LoadCredential` | Works |
| `peter`, or the service user, reads `/run/secrets/...` directly | Refused. The file is root only, in memory |
| A password hash is decrypted to `/run/secrets-for-users` | Works. A login with it was not tested |
| Add or replace a secret with only public keys | Works |
| Switch to a build on a host with the wrong key | The switch fails (exit code 2), which makes deploy-rs roll back. The previous secrets stay readable |

Not tested: the rollback through the real pipeline, the Wi-Fi profile, and a real Claude token.

## Rollout

One pull request for each step, on cuttlefish (the pipeline host). nautilus is storage, not a test machine.

1. Add sops-nix, the keys and one fake secret, with the VM test and the CI checks.
2. Deploy a secret that the host cannot decrypt, on purpose, and confirm that the pipeline rolls back.
3. Add the secrets of bigfin as the first real use (Directus and Resend), when bigfin is built. The Claude token and its first job come when a job needs it.
4. Move the root password hash, then Wi-Fi.
5. Update [SETUP.md](../SETUP.md): the host key replaces the hand-placed password hash and Wi-Fi profile.

Sandboxing, resource limits and health checks for the jobs themselves belong to the [service layer](service-layer.md) (problem 2).

## Sources

- Claude Code: [authentication](https://code.claude.com/docs/en/authentication), [remote control](https://code.claude.com/docs/en/remote-control), [environment variables](https://code.claude.com/docs/en/env-vars)
- [sops-nix](https://github.com/Mic92/sops-nix)
- Tailscale: [auth keys](https://tailscale.com/docs/features/access-control/auth-keys), [OAuth clients](https://tailscale.com/docs/features/oauth-clients)
- GitHub: [token policy](https://docs.github.com/en/organizations/managing-programmatic-access-to-your-organization/setting-a-personal-access-token-policy-for-your-organization), [secret scanning patterns](https://docs.github.com/en/code-security/secret-scanning/introduction/supported-secret-scanning-patterns)
