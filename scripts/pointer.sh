#!/usr/bin/env bash
# pointer: change the release and candidate pointers on the `deploy` branch (docs/deployment.md).
#   scripts/pointer.sh "<commit message>" <operation>...
#     put <file> <json>     write a pointer
#     rm <file>             remove a pointer
#     drop <file> <rev>     remove a pointer only if it names commit <rev> (a newer trial may own it)
# <file> is releases/<node>.json or candidates/<node>.json. Runs in CI only, in the GitHub environment
# `deploy`: DEPLOY_BRANCH_KEY is the one deploy key that the `deploy` ruleset lets through. Retries when
# another job wrote the branch at the same time. Exits 0 without a commit if nothing changes.
set -euo pipefail

message="${1:?usage: pointer.sh <message> (put <file> <json> | rm <file> | drop <file> <rev>)...}"
shift

work="" known=""
key=$(mktemp)
trap 'rm -f "$key" "$known"; [[ -z "$work" ]] || rm -rf "$work"' EXIT
printf '%s\n' "${DEPLOY_BRANCH_KEY:?DEPLOY_BRANCH_KEY is not set}" >"$key"
chmod 600 "$key"
known=$(mktemp)
# GitHub's SSH host key (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints).
echo 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl' >"$known"
export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o UserKnownHostsFile=$known"
url="${POINTER_URL:-git@github.com:${GITHUB_REPOSITORY:-cephalo-net/infra}.git}" # POINTER_URL: tests only

work=$(mktemp -d)
git -C "$work" init -q
git -C "$work" config user.name "cephalo CI"
git -C "$work" config user.email "ci@cephalo.invalid"

apply_ops() {
  local op file
  while (($#)); do
    op="$1" file="$2"
    [[ "$file" =~ ^(releases|candidates)/[a-z0-9-]+\.json$ ]] || {
      echo "not a pointer file: $file" >&2
      return 2
    }
    case "$op" in
      put)
        jq -e . <<<"$3" >"$work/$file"
        git -C "$work" add "$file"
        shift 3
        ;;
      rm)
        git -C "$work" rm -q --ignore-unmatch "$file"
        shift 2
        ;;
      drop)
        if [[ -f "$work/$file" && "$(jq -r .rev "$work/$file")" == "$3" ]]; then
          git -C "$work" rm -q "$file"
        fi
        shift 3
        ;;
      *)
        echo "unknown operation: $op" >&2
        return 2
        ;;
    esac
  done
}

for attempt in 1 2 3 4 5; do
  git -C "$work" fetch -q --depth 1 "$url" deploy
  git -C "$work" checkout -q -f -B deploy FETCH_HEAD
  git -C "$work" clean -qfd
  apply_ops "$@"
  if git -C "$work" diff --cached --quiet; then
    echo "pointers already up to date"
    exit 0
  fi
  git -C "$work" commit -q -m "$message"
  if git -C "$work" push -q "$url" HEAD:refs/heads/deploy; then
    git -C "$work" log -1 --stat --format='%h %s'
    exit 0
  fi
  echo "push failed (attempt $attempt), retrying"
  sleep $((attempt * 3))
done
echo "could not write the deploy branch" >&2
exit 1
