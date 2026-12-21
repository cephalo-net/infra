#!/usr/bin/env bash
# trial: try the merge queue commit on the online canaries through candidate pointers (docs/deployment.md).
#   SYSTEMS='{"<node>": "<store path>", ...}' CANARIES='["nautilus", ...]' DEPLOY_TOKEN=... scripts/trial.sh
# Runs in CI on the tailnet as tag:ci. For each canary that answers on its status endpoint, it writes
# candidates/<node>.json and waits until the node's agent reports the candidate applied (pass) or failed
# (fail: the node rolled back by itself). A canary that does not answer is skipped: an offline node never
# blocks the queue, and catches up through its release pointer. On a failure, every candidate of this
# commit is removed, so the canaries return to their release. On success they stay; the release job
# after the merge replaces them.
set -euo pipefail

sha="${GITHUB_SHA:?}"
domain="${TAILNET_DOMAIN:-tail94370b.ts.net}"
timeout="${TRIAL_TIMEOUT:-2400}" # 40 minutes: a reboot of a slow node included
status() { curl -sf -m 10 "http://$1.${domain}:9990/status.json"; }

online=()
for node in $(jq -r '.[]' <<<"${CANARIES:?}"); do
  s=""
  for _ in 1 2 3; do
    if s=$(status "$node"); then break; fi
    s=""
    sleep 5
  done
  # The agent rewrites its status every minute. A status older than 5 minutes means the agent is stopped
  # (paused by hand): the node would never take the candidate, so it counts as offline.
  age=0
  [[ -z "$s" ]] || age=$(($(date +%s) - $(jq -r '.time // "1970-01-01T00:00:00Z" | fromdateiso8601' <<<"$s")))
  if [[ -z "$s" ]]; then
    echo "::warning::$node does not answer on its status endpoint: skipped (offline). It catches up through its release."
  elif ((age > 300)); then
    echo "::warning::$node's agent has not run for ${age}s (paused): skipped. It catches up through its release."
  else
    online+=("$node")
  fi
done
if ((${#online[@]} == 0)); then
  echo "No online canary changes: nothing to try."
  exit 0
fi

drop_all() {
  local args=()
  for node in "${online[@]}"; do args+=(drop "candidates/$node.json" "$sha"); done
  scripts/pointer.sh "Trial ${sha:0:7}: remove its candidates" "${args[@]}" || true
}

expires=$(($(date +%s) + timeout + 600))
run="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-cephalo-net/infra}/actions/runs/${GITHUB_RUN_ID:-0}"
args=()
for node in "${online[@]}"; do
  pointer=$(jq -c --arg n "$node" --arg rev "$sha" --argjson exp "$expires" --arg run "$run" \
    '{node: $n, rev: $rev, storePath: .[$n], expires: $exp, run: $run}' <<<"$SYSTEMS")
  args+=(put "candidates/$node.json" "$pointer")
done
trap 'echo "Trial interrupted"; drop_all' INT TERM
scripts/pointer.sh "Trial ${sha:0:7}: candidates for ${online[*]}" "${args[@]}"

declare -A verdict last
deadline=$((SECONDS + timeout))
while ((SECONDS < deadline)); do
  pending=0
  for node in "${online[@]}"; do
    [[ -n "${verdict[$node]:-}" ]] && continue
    path=$(jq -r --arg n "$node" '.[$n]' <<<"$SYSTEMS")
    s=$(status "$node" || echo '{"state": "unreachable", "message": "no answer (rebooting?)"}')
    line="$(jq -r '"\(.state): \(.message)"' <<<"$s")"
    [[ "$line" != "${last[$node]:-}" ]] && echo "$node: $line" && last[$node]="$line"
    if jq -e --arg p "$path" '(.failedPaths // []) | index($p)' <<<"$s" >/dev/null; then
      verdict[$node]=fail
    elif jq -e --arg p "$path" '.state == "applied" and .current.storePath == $p' <<<"$s" >/dev/null; then
      verdict[$node]=pass
    else
      pending=1
    fi
  done
  ((pending)) || break
  sleep 15
done

failed=0
for node in "${online[@]}"; do
  echo "$node: ${verdict[$node]:-timeout}"
  [[ "${verdict[$node]:-}" == pass ]] || failed=1
done
if ((failed)); then
  drop_all
  exit 1
fi
echo "Every online canary applied ${sha:0:7}."
