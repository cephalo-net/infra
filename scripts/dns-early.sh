#!/usr/bin/env bash
# dns-early: in the merge queue, before the trial, create the DNS records of newly granted public
# domains, so that Let's Encrypt can validate them while the trial deploys the service.
# Only creates are applied here. If the records would change or be deleted, nothing is applied:
# that waits for the normal apply after the merge (and deletes for the owner's approval).
# A record created for a trial that then fails stays; it points at a node that does not serve it yet.
set -euo pipefail
DIR=digitalocean
PLAN="$(mktemp -d)/dns.tfplan"

scripts/dns-records.sh >"$DIR/services.auto.tfvars.json"
tofu -chdir="$DIR" init -input=false -backend-config=backend.hcl >/dev/null
if ! tofu -chdir="$DIR" plan -input=false -lock=false -target=digitalocean_record.service -out="$PLAN" >/dev/null 2>"$PLAN.err"; then
  # For example: records still at their old addresses in the state (moved blocks). The normal
  # apply after the merge handles them; new records are created then.
  echo "No targeted plan possible; new records wait for the apply after the merge:"
  grep -m1 "Error" "$PLAN.err" || true
  exit 0
fi

actions=$(tofu -chdir="$DIR" show -json "$PLAN" |
  jq -c '[.resource_changes[]? | select(.address | startswith("digitalocean_record.service")) | {address, actions: .change.actions}]')
creates=$(jq '[.[] | select(.actions == ["create"])] | length' <<<"$actions")
others=$(jq '[.[] | select(.actions != ["create"] and .actions != ["no-op"])] | length' <<<"$actions")
jq -r '.[] | select(.actions != ["no-op"]) | "  \(.actions | join("/")) \(.address)"' <<<"$actions"

if ((others > 0)); then
  echo "Service records would change or be deleted: nothing applied before the merge."
elif ((creates == 0)); then
  echo "No new service records."
else
  if [[ -n "${DRY_RUN:-}" ]]; then echo "DRY_RUN: would apply"; exit 0; fi
  tofu -chdir="$DIR" apply -input=false -lock=false "$PLAN"
  echo "Created ${creates} service record(s) before the trial."
fi
