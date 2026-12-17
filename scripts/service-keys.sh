#!/usr/bin/env bash
# service-keys: let this machine read the private service repositories (flake inputs).
# Each repository has its own read-only deploy key; flake.nix reaches each through an SSH alias
# (github-<name>) that picks the right key. Used by CI; cuttlefish has the same setup in ~/.ssh.
#   SERVICE_KEYS='{"<name>": "<private key>", ...}' scripts/service-keys.sh
# Adding a service repository adds one entry to the SERVICE_KEYS secret; the workflows do not change.
set -euo pipefail

install -d -m 700 ~/.ssh ~/.ssh/cephalo-deploy
for alias in $(jq -r 'keys[]' <<<"${SERVICE_KEYS:?SERVICE_KEYS is not set}"); do
  jq -r --arg a "$alias" '.[$a]' <<<"$SERVICE_KEYS" >~/.ssh/cephalo-deploy/"$alias"
  chmod 600 ~/.ssh/cephalo-deploy/"$alias"
  printf 'Host github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/cephalo-deploy/%s\n  IdentitiesOnly yes\n\n' \
    "$alias" "$alias" >>~/.ssh/config
done
chmod 600 ~/.ssh/config
# GitHub's SSH host keys (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).
# Written here: api.github.com/meta answers 403 to GitHub Actions runners.
cat >>~/.ssh/known_hosts <<'KEYS'
github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
KEYS
