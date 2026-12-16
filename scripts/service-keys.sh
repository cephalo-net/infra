#!/usr/bin/env bash
# service-keys: let this machine read the private service repositories (flake inputs).
# Each repository has its own read-only deploy key; flake.nix reaches each through an SSH alias
# (github-<name>) that picks the right key. Used by CI; cuttlefish has the same setup in ~/.ssh.
#   SERVICE_KEY_<NAME>=<private key> scripts/service-keys.sh   (NAME: KARIN_INK, WEDDING, ...)
set -euo pipefail

install -d -m 700 ~/.ssh ~/.ssh/cephalo-deploy
for var in $(compgen -v SERVICE_KEY_); do
  alias=$(echo "${var#SERVICE_KEY_}" | tr '[:upper:]_' '[:lower:]-')
  printf '%s\n' "${!var}" >~/.ssh/cephalo-deploy/"$alias"
  chmod 600 ~/.ssh/cephalo-deploy/"$alias"
  printf 'Host github-%s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/cephalo-deploy/%s\n  IdentitiesOnly yes\n\n' \
    "$alias" "$alias" >>~/.ssh/config
done
chmod 600 ~/.ssh/config
# GitHub's published host keys, so the first connection is verified.
auth=()
if [[ -n "${GITHUB_TOKEN:-}" ]]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
curl -fsS --retry 5 --retry-all-errors "${auth[@]}" https://api.github.com/meta |
  jq -r '.ssh_keys[] | "github.com " + .' >>~/.ssh/known_hosts
