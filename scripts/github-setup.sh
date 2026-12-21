#!/usr/bin/env bash
# One-time GitHub settings for the config repository. Run as a repository admin:
#   scripts/github-setup.sh cephalo-net/nix-config
# Idempotent except the ruleset: it updates the ruleset named "main" if it exists.
set -euo pipefail
REPO="${1:?usage: github-setup.sh cephalo-net/nix-config}"

echo "Merge settings: squash only, auto-merge on, delete merged branches"
gh api -X PATCH "repos/${REPO}" \
  -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false \
  -F allow_auto_merge=true -F delete_branch_on_merge=true \
  -f pull_request_creation_policy=collaborators_only >/dev/null

echo "Actions: approval for all outside collaborators"
gh api -X PUT "repos/${REPO}/actions/permissions/fork-pr-contributor-approval" \
  -f approval_policy=all_external_contributors >/dev/null

for env in cuttlefish nautilus bigfin; do
  echo "Environment: ${env} (branches main and gh-readonly-queue/main/*)"
  gh api -X PUT "repos/${REPO}/environments/${env}" --input - >/dev/null <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
  existing=$(gh api "repos/${REPO}/environments/${env}/deployment-branch-policies" --jq '.branch_policies[].name')
  for branch in main 'gh-readonly-queue/main/*'; do
    grep -qxF "$branch" <<<"$existing" ||
      gh api -X POST "repos/${REPO}/environments/${env}/deployment-branch-policies" -f name="$branch" -f type=branch >/dev/null
  done
done

echo "Ruleset on main: pull requests only, checks check + trial, merge queue (one at a time)"
ruleset=$(
  cat <<'JSON'
{
  "name": "main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "bypass_actors": [],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "require_extra_approval_for_unattributed_changes": false,
        "allowed_merge_methods": ["squash"]
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": false,
        "required_status_checks": [{ "context": "check" }, { "context": "trial" }]
      }
    },
    {
      "type": "merge_queue",
      "parameters": {
        "merge_method": "SQUASH",
        "grouping_strategy": "ALLGREEN",
        "max_entries_to_build": 1,
        "min_entries_to_merge": 1,
        "max_entries_to_merge": 1,
        "min_entries_to_merge_wait_minutes": 0,
        "check_response_timeout_minutes": 60
      }
    }
  ]
}
JSON
)
existing=$(gh api "repos/${REPO}/rulesets" --jq '.[] | select(.name == "main") | .id')
if [[ -n "$existing" ]]; then
  gh api -X PUT "repos/${REPO}/rulesets/${existing}" --input - <<<"$ruleset" >/dev/null
else
  gh api -X POST "repos/${REPO}/rulesets" --input - <<<"$ruleset" >/dev/null
fi

cat <<'EOF'
Done. Set these by hand (no API, or values come from Tailscale):
  - Settings > General > Features: issue creation: collaborators only (pull requests are set above)
  - Environment variables (after the Tailscale federated identity exists):
      gh variable set TS_CLIENT_ID --env cuttlefish --repo cephalo-net/nix-config --body <client id>
      gh variable set TS_AUDIENCE  --env cuttlefish --repo cephalo-net/nix-config --body <audience>
EOF
