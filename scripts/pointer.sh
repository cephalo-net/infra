#!/usr/bin/env bash
# pointer: change the release and candidate pointers on the `deploy` branch (docs/deployment.md).
#   scripts/pointer.sh "<commit message>" <operation>...
#     put <file> <json>     write a pointer
#     rm <file>             remove a pointer
#     drop <file> <rev>     remove a pointer only if it names commit <rev> (a newer trial may own it)
# <file> is releases/<node>.json or candidates/<node>.json. Runs in CI only, in the GitHub environment
# `deploy`, with DEPLOY_TOKEN: a 1-hour GitHub App token (contents write on infra), the one actor that the
# `deploy` branch ruleset lets through. Retries when another job wrote the branch at the same time.
# Exits 0 without a commit if nothing changes.
set -euo pipefail

message="${1:?usage: pointer.sh <message> (put <file> <json> | rm <file> | drop <file> <rev>)...}"
shift

work=""
trap '[[ -z "$work" ]] || rm -rf "$work"' EXIT
# The token goes to git through the environment, not the command line or the remote URL.
auth=$(printf 'x-access-token:%s' "${DEPLOY_TOKEN:?DEPLOY_TOKEN is not set}" | base64 -w0)
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader
export GIT_CONFIG_VALUE_0="AUTHORIZATION: basic ${auth}"
url="${POINTER_URL:-https://github.com/${GITHUB_REPOSITORY:-cephalo-net/infra}.git}" # POINTER_URL: tests only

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
