#!/usr/bin/env bash
# bump: deploy new commits of the hosted service repositories (docs/service-layer.md, docs/deployment.md).
# Runs in the scheduled `bump` workflow, in a checkout of infra's main. For each service flake input
# (github:cephalo-net/<repo>) whose repository's main has moved past flake.lock, it pushes bump/<input>
# with only that input updated and opens a pull request with auto-merge on, so the merge queue deploys
# it. Service repositories hold no credentials for this repository: infra pulls (docs/authorization.md).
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

# One service input: open or update its bump pull request. Returns non-zero on failure.
bump_one() {
  local input="$1" repo ref locked remote branch pr pr_rev queued body
  repo=$(jq -r --arg i "$input" '.nodes[$i].original.repo' flake.lock)
  ref=$(jq -r --arg i "$input" '.nodes[$i].original.ref // "main"' flake.lock)
  locked=$(jq -r --arg i "$input" '.nodes[$i].locked.rev' flake.lock)
  remote=$(GH_TOKEN="$SOURCES_TOKEN" gh api "repos/cephalo-net/$repo/commits/$ref" --jq .sha)
  if [[ -z "$remote" || "$remote" == "$locked" ]]; then
    return 0
  fi
  branch="bump/$input"

  # A bump pull request is already open: leave it alone if it already pins this commit, or if it
  # sits in the merge queue (GitHub refuses pushes to a queued branch). The next run picks up
  # anything newer once it has merged.
  pr=$(gh pr list -R "$REPO" --head "$branch" --state open --json number -q '.[0].number // empty')
  if [[ -n "$pr" ]]; then
    git fetch -q origin "$branch"
    pr_rev=$(git show FETCH_HEAD:flake.lock | jq -r --arg i "$input" '.nodes[$i].locked.rev')
    queued=$(gh api graphql -f query="query{repository(owner:\"cephalo-net\",name:\"infra\"){pullRequest(number:$pr){isInMergeQueue}}}" \
      -q .data.repository.pullRequest.isInMergeQueue)
    if [[ "$queued" == true ]]; then
      echo "$input: #$pr is in the merge queue; ${remote:0:7} follows after it merges"
      return 0
    fi
    # Another bump merged first and this one now conflicts in flake.lock: rebuild it from main.
    if [[ "$pr_rev" == "$remote" && "$(gh pr view -R "$REPO" "$pr" --json mergeable -q .mergeable)" != CONFLICTING ]]; then
      echo "$input: #$pr already deploys ${remote:0:7}"
      return 0
    fi
  fi

  echo "$input: ${locked:0:7} -> ${remote:0:7}"
  git checkout -q -B "$branch" origin/main
  nix flake update "$input" 2>&1 | grep -v '^warning' || true
  if git diff --quiet flake.lock; then
    git checkout -q main
    return 0
  fi
  git commit -q -am "Bump $input to ${remote:0:7}" -m "Deploys the latest main of the $input service repository."
  git push -q -f origin "$branch"
  git checkout -q main

  if [[ -n "$pr" ]]; then
    echo "$input: #$pr now points at ${remote:0:7}"
    gh pr merge -R "$REPO" --auto --squash "$branch" >/dev/null 2>&1 || true
    return 0
  fi
  body="Automatic version bump from the \`bump\` workflow (scripts/bump.sh).

- Service repository: \`cephalo-net/$repo\`
- From \`${locked:0:7}\` to \`${remote:0:7}\`
- Only \`flake.lock\` changes. The merge queue tries every node whose system changes."
  if [[ "$(jq -r --arg i "$input" '.[$i] // true' <<<"$automerge")" == true ]]; then
    .agents/skills/open-pr/open-pr.sh -R "$REPO" --head "$branch" --title "Bump $input to ${remote:0:7}" --body "$body"
  else
    gh pr create -R "$REPO" --head "$branch" --title "Bump $input to ${remote:0:7}" \
      --body "$body

autoMerge is false for this service: merge by hand after review."
  fi
}

# Every input gets its turn, even if another one fails.
failed=()
for input in $inputs; do
  if ! (bump_one "$input"); then
    echo "$input: FAILED" >&2
    failed+=("$input")
    git checkout -q -f main
  fi
done
if ((${#failed[@]})); then
  echo "Failed: ${failed[*]}" >&2
  exit 1
fi
