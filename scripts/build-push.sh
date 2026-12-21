#!/usr/bin/env bash
# build-push: build the system of every node and push it to the binary cache (docs/deployment.md).
#   ATTIC_TOKEN=<push token> scripts/build-push.sh
# Prints `systems=<JSON {node: storePath}>` (for $GITHUB_OUTPUT). Runs in CI, in the GitHub environment
# `deploy`, on the tailnet as tag:ci. Builds substitute from the cache, so a system that the merge
# queue already built is only checked again. cuttlefish is built even while it is offline: its agent
# fetches the result when it is back.
set -euo pipefail

cache_url=$(nix eval --raw .#nixosConfigurations.nautilus.config.cephalo.cache.url)
cache_key=$(nix eval --raw .#nixosConfigurations.nautilus.config.cephalo.cache.publicKey)
attic() { nix run --inputs-from . nixpkgs#attic-client -- "$@"; }
attic login cephalo "$cache_url" "${ATTIC_TOKEN:?ATTIC_TOKEN is not set}" >/dev/null

systems='{}'
for node in $(nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]'); do
  echo "::group::$node" >&2
  out=$(nix build --no-link --print-out-paths -L \
    --option extra-substituters "$cache_url/cephalo" \
    --option extra-trusted-public-keys "$cache_key" \
    ".#nixosConfigurations.${node}.config.system.build.toplevel")
  # Two uploads at a time: the cache sits on a slow disk.
  for attempt in 1 2 3; do
    attic push --jobs 2 cephalo:cephalo "$out" >&2 && break
    ((attempt < 3)) || exit 1
    echo "push failed, retrying" >&2
    sleep 30
  done
  echo "::endgroup::" >&2
  echo "$node: $out" >&2
  systems=$(jq -c --arg n "$node" --arg p "$out" '. + {($n): $p}' <<<"$systems")
done
echo "systems=$systems"
