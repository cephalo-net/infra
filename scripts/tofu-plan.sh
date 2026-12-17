#!/usr/bin/env bash
# tofu-plan: plan (and with --apply, apply) one OpenTofu directory. Used by CI.
#   scripts/tofu-plan.sh <dir>            plan; report changes and destructive changes
#   scripts/tofu-plan.sh <dir> --apply    plan again, refuse more deletes than MAX_DESTRUCTIVE, apply
# Credentials come from the environment (DIGITALOCEAN_TOKEN, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY).
# In GitHub Actions it writes the plan to the job summary and `changes` and `destructive` to the step outputs.
set -euo pipefail

DIR="${1:?usage: tofu-plan.sh <dir> [--apply]}"
MODE="${2:-}"
PLAN="$(mktemp -d)/plan.tfplan"

# DNS records of the hosted services come from the grants in services.nix.
if [[ -f "$DIR/dns.tf" ]]; then
  "$(dirname "$0")/dns-records.sh" >"$DIR/services.auto.tfvars.json"
fi
tofu -chdir="$DIR" init -input=false -backend-config=backend.hcl >/dev/null
tofu -chdir="$DIR" plan -input=false -lock=false -out="$PLAN" >/dev/null

JSON="$(tofu -chdir="$DIR" show -json "$PLAN")"
# A replace shows as ["delete","create"] or ["create","delete"]: both count as destructive.
CHANGES="$(jq '[.resource_changes[]? | select((.change.actions != ["no-op"] and .change.actions != ["read"]) or .change.importing != null)] | length' <<<"$JSON")"
DESTRUCTIVE="$(jq '[.resource_changes[]? | select(.change.actions | index("delete"))] | length' <<<"$JSON")"
TEXT="$(tofu -chdir="$DIR" show -no-color "$PLAN")"

echo "$TEXT"
echo "Changes: $CHANGES. Deletes or replaces: $DESTRUCTIVE."

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### $DIR: $CHANGES changes, $DESTRUCTIVE deletes or replaces"
    echo
    jq -r '.resource_changes[]? | select((.change.actions != ["no-op"] and .change.actions != ["read"]) or .change.importing != null)
           | "- `\(if .change.importing != null and .change.actions == ["no-op"] then "import" else (.change.actions | join("/")) end)` \(.address)"' <<<"$JSON"
    echo
    echo '<details><summary>Full plan</summary>'
    echo
    echo '```'
    echo "$TEXT"
    echo '```'
    echo '</details>'
  } >>"$GITHUB_STEP_SUMMARY"
fi
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "changes=$CHANGES" >>"$GITHUB_OUTPUT"
  echo "destructive=$DESTRUCTIVE" >>"$GITHUB_OUTPUT"
fi

if [[ "$MODE" == "--apply" ]]; then
  if ((DESTRUCTIVE > ${MAX_DESTRUCTIVE:-0})); then
    echo "The plan now deletes or replaces $DESTRUCTIVE resources; the gate approved ${MAX_DESTRUCTIVE:-0}. Not applying." >&2
    exit 1
  fi
  tofu -chdir="$DIR" apply -input=false -lock=false "$PLAN"
fi
