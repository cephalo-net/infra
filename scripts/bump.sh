#!/usr/bin/env bash
# bump: deploy new commits of the hosted service repositories (docs/service-layer.md, docs/deployment.md).
# Runs in the `bump` workflow, in a checkout of infra's main. Every service flake input
# (github:cephalo-net/<repo>) whose repository's main has moved past flake.lock goes into one pull
# request, bump/services, with auto-merge on, so all of them take one turn in the merge queue. A service
# with autoMerge = false gets its own, bump/<input>, and waits for the owner. Service repositories hold
# no credentials for this repository: infra pulls (docs/authorization.md).
#
# A pull request that failed stays open and is not tried again with the same commits. As soon as a
# service has a newer commit (the fix, or any other), it is rebuilt from main and tried again.
#   GH_TOKEN      GitHub App token: contents and pull requests write on cephalo-net/infra only
#   SOURCES_TOKEN GitHub App token: contents read on the service repositories (also in NIX_CONFIG)
set -euo pipefail

REPO=cephalo-net/infra
: "${GH_TOKEN:?}" "${SOURCES_TOKEN:?}"
git config user.name "cephalo-bump"
git config user.email "bump@cephalo.invalid"
git fetch -q origin main
git checkout -q -B main origin/main

# Service inputs: the flake inputs that live in the cephalo-net organization.
inputs=$(jq -r '.nodes | to_entries[] | select(.value.original.type == "github" and .value.original.owner == "cephalo-net") | .key' flake.lock)

# autoMerge per input: false if any service from that input sets autoMerge = false.
automerge=$(nix eval --json --impure --expr "
  let
    names = builtins.fromJSON ''$(jq -c '.nodes | keys' flake.lock)'';
    services = import ./services.nix { inputs = builtins.listToAttrs (map (n: { name = n; value = n; }) names); };
    byInput = builtins.groupBy (s: s.source) (builtins.attrValues services);
  in builtins.mapAttrs (_: ss: builtins.all (s: s.autoMerge or true) ss) byInput")

locked_rev() { jq -r --arg i "$1" '.nodes[$i].locked.rev'; } # from a flake.lock on stdin

# bump <branch> <auto|manual> <input...>: open or update one pull request that updates these inputs.
# Every step returns on failure: `set -e` is off in a function called from a condition.
bump() {
  local branch="$1" merge="$2" pr pr_lock same input old new title body lines=""
  shift 2

  # Already open: leave it alone if it sits in the merge queue (GitHub refuses pushes to a queued
  # branch; the next run picks up anything newer once it has merged), or if it already pins these
  # commits, failed or not. If it conflicts with main, rebuild it.
  pr=$(gh pr list -R "$REPO" --head "$branch" --state open --json number -q '.[0].number // empty') || return 1
  if [[ -n "$pr" ]]; then
    if [[ "$(gh api graphql -f query="query{repository(owner:\"cephalo-net\",name:\"infra\"){pullRequest(number:$pr){isInMergeQueue}}}" \
      -q .data.repository.pullRequest.isInMergeQueue)" == true ]]; then
      echo "$branch: #$pr is in the merge queue; anything newer follows after it merges"
      return 0
    fi
    git fetch -q origin "$branch" || return 1
    pr_lock=$(git show FETCH_HEAD:flake.lock) || return 1
    same=1
    for input in "$@"; do
      [[ "$(locked_rev "$input" <<<"$pr_lock")" == "${latest[$input]}" ]] || same=0
    done
    if ((same)) && [[ "$(gh pr view -R "$REPO" "$pr" --json mergeable -q .mergeable)" != CONFLICTING ]]; then
      echo "$branch: #$pr already has the latest of: $*"
      return 0
    fi
  fi

  git checkout -q -B "$branch" origin/main || return 1
  nix flake update "$@" || return 1
  for input in "$@"; do
    old=$(git show origin/main:flake.lock | locked_rev "$input")
    new=$(locked_rev "$input" <flake.lock)
    lines+="- \`$input\`: \`${old:0:7}\` to \`${new:0:7}\`"$'\n'
  done
  if (($# == 1)); then title="Bump $1 to ${new:0:7}"; else title="Bump $# services: $*"; fi
  body="Automatic version bump from the \`bump\` workflow (scripts/bump.sh).

$lines
Only \`flake.lock\` changes. The merge queue tries every node whose system changes."
  [[ "$merge" == auto ]] || body+="

autoMerge is false for this service: merge by hand after review."
  git commit -q -am "$title" -m "$lines" || return 1
  git push -q -f origin "$branch" || return 1
  git checkout -q main || return 1

  echo "$branch: $title"
  if [[ -n "$pr" ]]; then
    gh pr edit -R "$REPO" "$pr" --title "$title" --body "$body" >/dev/null || return 1
    # A failed pull request lost its auto-merge when it left the queue.
    [[ "$merge" != auto ]] || gh pr merge -R "$REPO" --auto --squash "$pr" >/dev/null
  elif [[ "$merge" == auto ]]; then
    .agents/skills/open-pr/open-pr.sh -R "$REPO" --head "$branch" --title "$title" --body "$body"
  else
    gh pr create -R "$REPO" --head "$branch" --title "$title" --body "$body"
  fi
}

# The inputs that moved, and the latest commit of each. One that cannot be read does not stop the rest.
declare -A latest=()
auto=() manual=() failed=()
for input in $inputs; do
  repo=$(jq -r --arg i "$input" '.nodes[$i].original.repo' flake.lock)
  ref=$(jq -r --arg i "$input" '.nodes[$i].original.ref // "main"' flake.lock)
  if ! rev=$(GH_TOKEN="$SOURCES_TOKEN" gh api "repos/cephalo-net/$repo/commits/$ref" --jq .sha) || [[ -z "$rev" ]]; then
    echo "$input: cannot read cephalo-net/$repo" >&2
    failed+=("$input")
    continue
  fi
  [[ "$rev" != "$(locked_rev "$input" <flake.lock)" ]] || continue
  latest[$input]="$rev"
  # Not `// true`: jq's // also replaces false.
  if [[ "$(jq -r --arg i "$input" '.[$i] == false' <<<"$automerge")" == true ]]; then
    manual+=("$input")
  else
    auto+=("$input")
  fi
done

try() {
  if ! (bump "$@"); then
    echo "$1: FAILED" >&2
    failed+=("$1")
    git checkout -q -f main
  fi
}
if ((${#auto[@]})); then try bump/services auto "${auto[@]}"; fi
for input in "${manual[@]}"; do try "bump/$input" manual "$input"; done

if ((${#failed[@]})); then
  echo "Failed: ${failed[*]}" >&2
  exit 1
fi
