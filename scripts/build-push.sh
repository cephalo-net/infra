#!/usr/bin/env bash
# build-push: build the system of every node and push it to the binary cache (docs/deployment.md).
#   NIX_CACHE_SIGNING_KEY=<secret key> NIX_CACHE_ACCESS_KEY_ID=<id> NIX_CACHE_SECRET_ACCESS_KEY=<secret> \
#     scripts/build-push.sh
# Prints `systems=<JSON {node: storePath}>` (for $GITHUB_OUTPUT). Runs in CI, in the GitHub environment
# `deploy`. The cache is the Spaces bucket cephalo-nix-cache (modules/cache.nix): `nix copy` signs each
# path with the cache key as it uploads it. A system that is already in the cache (the merge queue built
# it) is not built again, and a build takes from the cache what earlier commits built, such as the NVIDIA
# driver: only what this commit changes is built. cuttlefish is built even while it is offline: its agent
# fetches the result when it is back.
set -euo pipefail

cache=$(nix eval --json .#nixosConfigurations.nautilus.config.cephalo.cache --apply 'c: { inherit (c) url publicKey; }')
cache_url=$(jq -r .url <<<"$cache")
cache_public_key=$(jq -r .publicKey <<<"$cache")

# The S3 client reads its key from the environment: this script's own nix commands (`path-info --store`
# and `copy --to`) from here, and the runner's Nix daemon, which fetches for the builds, from a drop-in.
export AWS_ACCESS_KEY_ID="${NIX_CACHE_ACCESS_KEY_ID:?NIX_CACHE_ACCESS_KEY_ID is not set}"
export AWS_SECRET_ACCESS_KEY="${NIX_CACHE_SECRET_ACCESS_KEY:?NIX_CACHE_SECRET_ACCESS_KEY is not set}"
printf 'AWS_ACCESS_KEY_ID=%s\nAWS_SECRET_ACCESS_KEY=%s\n' "$AWS_ACCESS_KEY_ID" "$AWS_SECRET_ACCESS_KEY" |
  sudo install -D -m 600 /dev/stdin /run/nix-cache.env
printf '[Service]\nEnvironmentFile=/run/nix-cache.env\n' |
  sudo install -D -m 644 /dev/stdin /run/systemd/system/nix-daemon.service.d/cache.conf
sudo systemctl daemon-reload
sudo systemctl restart nix-daemon.service
key=$(mktemp)
trap 'rm -f "$key"' EXIT
printf '%s\n' "${NIX_CACHE_SIGNING_KEY:?NIX_CACHE_SIGNING_KEY is not set}" >"$key"

systems='{}'
for node in $(nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]'); do
  echo "::group::$node" >&2
  out=$(nix eval --raw ".#nixosConfigurations.${node}.config.system.build.toplevel.outPath")
  if nix path-info --store "$cache_url" "$out" >/dev/null 2>&1; then
    echo "$node: already in the cache" >&2
  else
    # --fallback: build what the cache cannot give. The cache only saves time here.
    nix build --no-link -L --fallback \
      --extra-substituters "$cache_url" --extra-trusted-public-keys "$cache_public_key" \
      ".#nixosConfigurations.${node}.config.system.build.toplevel"
    # Uploads the closure's missing paths, each signed with the cache key on the way.
    nix copy --to "${cache_url}&secret-key=${key}&compression=zstd" "$out"
  fi
  echo "::endgroup::" >&2
  echo "$node: $out" >&2
  systems=$(jq -c --arg n "$node" --arg p "$out" '. + {($n): $p}' <<<"$systems")
done
echo "systems=$systems"
