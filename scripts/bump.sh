#!/usr/bin/env bash
# bump: deploy new commits of the hosted service repositories (docs/service-layer.md).
# Runs every few minutes on cuttlefish as peter (systemd user timer cephalo-bump). For each
# service flake input whose repository's main has moved past flake.lock, it opens a pull request
# that updates only that input, with auto-merge on, so the merge queue deploys it. Service
# repositories hold no credentials for this repository: infra pulls (docs/authorization.md).
set -euo pipefail

REPO=cephalo-net/infra
WORK="${BUMP_DIR:-$HOME/.local/share/cephalo-bump}/infra"

if [[ ! -d "$WORK/.git" ]]; then
  mkdir -p "$(dirname "$WORK")"
  gh repo clone "$REPO" "$WORK" -- -q
fi
cd "$WORK"
git fetch -q origin main
git checkout -q -B main origin/main

# Service inputs: the flake inputs reached through a deploy-key alias (ssh://git@github-<name>/...).
inputs=$(jq -r '.nodes | to_entries[] | select((.value.original.url // "") | startswith("ssh://git@github-")) | .key' flake.lock)

# autoMerge per input: false if any service from that input sets autoMerge = false.
automerge=$(nix eval --json --impure --expr "
  let
    names = builtins.fromJSON ''$(jq -c '.nodes | keys' flake.lock)'';
    services = import ./services.nix { inputs = builtins.listToAttrs (map (n: { name = n; value = n; }) names); };
    byInput = builtins.groupBy (s: s.source) (builtins.attrValues services);
  in builtins.mapAttrs (_: ss: builtins.all (s: s.autoMerge or true) ss) byInput")

for input in $inputs; do
  url=$(jq -r --arg i "$input" '.nodes[$i].original.url' flake.lock)
  ref=$(jq -r --arg i "$input" '.nodes[$i].original.ref // "main"' flake.lock)
  locked=$(jq -r --arg i "$input" '.nodes[$i].locked.rev' flake.lock)
  remote=$(git ls-remote "$url" "refs/heads/$ref" | cut -f1)
  if [[ -z "$remote" || "$remote" == "$locked" ]]; then
    continue
  fi

  branch="bump/$input"
  echo "$input: ${locked:0:7} -> ${remote:0:7}"
  git checkout -q -B "$branch" origin/main
  nix flake update "$input" 2>&1 | grep -v '^warning' || true
  if git diff --quiet flake.lock; then
    continue
  fi
  git commit -q -am "Bump $input to ${remote:0:7}" -m "Deploys the latest main of the $input service repository."
  git push -q -f origin "$branch"

  if [[ -z "$(gh pr list -R "$REPO" --head "$branch" --state open --json number -q '.[].number')" ]]; then
    body="Automatic version bump from the cephalo-bump timer on cuttlefish (scripts/bump.sh).

- Service repository: \`$url\`
- From \`${locked:0:7}\` to \`${remote:0:7}\`
- Only \`flake.lock\` changes. The merge queue trials every node whose system changes."
    if [[ "$(jq -r --arg i "$input" '.[$i] // true' <<<"$automerge")" == true ]]; then
      .agents/skills/open-pr/open-pr.sh --head "$branch" --title "Bump $input to ${remote:0:7}" --body "$body"
    else
      gh pr create -R "$REPO" --head "$branch" --title "Bump $input to ${remote:0:7}" \
        --body "$body

autoMerge is false for this service: merge by hand after review."
    fi
  else
    echo "$input: pull request already open; its branch now points at ${remote:0:7}"
    gh pr merge -R "$REPO" --auto --squash "$branch" >/dev/null 2>&1 || true
  fi
  git checkout -q main
done
