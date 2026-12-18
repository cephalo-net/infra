#!/usr/bin/env bash
# tailnet-services: the Tailscale Services (svc:<name>) of the hosted services exposed on the tailnet
# (docs/service-layer.md). Each one is reached at http://<name>.<tailnet>.ts.net/ (port 80).
#   check   every tailnet service in services.nix has its autoApprovers entry and a grant in
#           tailscale/policy.hujson (runs on each pull request; no credentials)
#   apply   create or update each Service definition through the Tailscale API (runs after a merge
#           to main). Needs TS_ACCESS_TOKEN with OAuth scope `services`. Unknown Services are only listed.
set -euo pipefail

# The tailnet services: name in services.nix -> Service name (tailnetName, default the service name).
# services.nix is evaluated with stub inputs, as in bump.sh: no service repository is fetched.
services_json() {
  nix eval --json --impure --expr "
    let
      flake = import ./flake.nix;
      names = builtins.attrNames (flake.inputs or { }) ++ [ \"self\" ];
      inputs = builtins.listToAttrs (map (n: { name = n; value = n; }) names);
      services = import ./services.nix { inherit inputs; };
      tailnet = builtins.filter (n: (services.\${n}.grant.expose or \"none\") == \"tailnet\") (builtins.attrNames services);
    in builtins.listToAttrs (map (n: { name = n; value = services.\${n}.tailnetName or n; }) tailnet)"
}

check() {
  local svcs
  svcs=$(services_json)
  python3 - "$svcs" <<'PY'
import json, re, sys

svcs = json.loads(sys.argv[1])
text = open("tailscale/policy.hujson").read()
# HuJSON: drop comments outside strings, then trailing commas.
out, i = [], 0
while i < len(text):
    c = text[i]
    if c == '"':
        j = i + 1
        while text[j] != '"':
            j += 2 if text[j] == "\\" else 1
        out.append(text[i : j + 1]); i = j + 1
    elif text.startswith("//", i):
        i = text.find("\n", i)
    else:
        out.append(c); i += 1
policy = json.loads(re.sub(r",(\s*[}\]])", r"\1", "".join(out)))
approvers = policy.get("autoApprovers", {}).get("services", {})
failed = False
for name, svc in sorted(svcs.items()):
    sid = f"svc:{svc}"
    granted = any(sid in g.get("dst", []) for g in policy.get("grants", []))
    approved = bool(approvers.get(sid))
    print(f"{name}: {sid} autoApprovers={'yes' if approved else 'MISSING'} grant={'yes' if granted else 'MISSING'}")
    failed |= not (approved and granted)
if failed:
    sys.exit("a tailnet service needs an autoApprovers entry and a grant in tailscale/policy.hujson")
PY
}

apply() {
  : "${TS_ACCESS_TOKEN:?TS_ACCESS_TOKEN is not set}"
  local api="https://api.tailscale.com/api/v2/tailnet/-/services" name svc
  local svcs
  svcs=$(services_json)
  for name in $(jq -r 'keys[]' <<<"$svcs"); do
    svc="svc:$(jq -r --arg n "$name" '.[$n]' <<<"$svcs")"
    echo "$svc ($name)"
    jq -n --arg svc "$svc" --arg name "$name" \
      '{name: $svc, comment: ("cephalo-net/infra services.nix: " + $name + " (managed by CI)"), ports: ["tcp:80"]}' |
      curl -sSf -X PUT -H "Authorization: Bearer $TS_ACCESS_TOKEN" -H "Content-Type: application/json" \
        --data @- "$api/$svc" | jq -c '{name, addrs, ports}'
  done
  # Services that services.nix does not name: listed, never deleted (v1).
  curl -sSf -H "Authorization: Bearer $TS_ACCESS_TOKEN" "$api" |
    jq -r --argjson want "$(jq '[.[] | "svc:" + .]' <<<"$svcs")" \
      '(.vipServices // .services // [])[] | .name | select(. as $n | $want | index($n) | not) | "not in services.nix: " + .'
}

cd "$(dirname "$0")/.."
case "${1:-}" in
check) check ;;
apply) apply ;;
*)
  echo "usage: $0 check|apply" >&2
  exit 2
  ;;
esac
