#!/usr/bin/env bash
# tailnet-dns: the DNS names of the hosted services exposed on the tailnet (docs/service-layer.md).
# Each one is reached at http://<dnsName>.cephalo.nikopoulos.xyz:<port>/, an A record (digitalocean/
# tailnet-dns.tf) to the Tailscale IP of the node that runs it. The records are public; the IPs answer
# only inside the tailnet.
#   check   digitalocean/services.auto.tfvars.json has tailnet_services = { <dnsName> = <node> } for
#           exactly the tailnet services in services.nix, and a tailnet_ips entry for each node
#           (runs in ci `check`; no credentials)
#   write   rewrite tailnet_services from services.nix; the other keys stay as they are
set -euo pipefail

TFVARS=digitalocean/services.auto.tfvars.json

# The tailnet services: dnsName (default the service name) -> node. services.nix is evaluated with
# stub inputs, as in bump.sh: no service repository is fetched.
services_json() {
  nix eval --json --impure --expr "
    let
      flake = import ./flake.nix;
      names = builtins.attrNames (flake.inputs or { }) ++ [ \"self\" ];
      inputs = builtins.listToAttrs (map (n: { name = n; value = n; }) names);
      services = import ./services.nix { inherit inputs; };
      tailnet = builtins.filter (n: (services.\${n}.grant.expose or \"none\") == \"tailnet\") (builtins.attrNames services);
    in builtins.listToAttrs (map (n: { name = services.\${n}.dnsName or n; value = services.\${n}.node; }) tailnet)"
}

check() {
  local want
  want=$(services_json)
  jq -r --argjson want "$want" '
    (.tailnet_services // {}) as $have | (.tailnet_ips // {}) as $ips |
    ($want | to_entries[] | "\(.key): \(.value) record=\(if $have[.key] == .value then "yes" else "MISSING" end) ip=\($ips[.value] // "MISSING")"),
    ($have | keys[] | select($want[.] == null) | "\(.): not a tailnet service in services.nix: STALE")
  ' "$TFVARS"
  jq -e --argjson want "$want" '
    (.tailnet_ips // {}) as $ips | (.tailnet_services // {}) == $want and all($want[]; . as $n | $ips | has($n))
  ' "$TFVARS" >/dev/null || {
    echo "run scripts/tailnet-dns.sh write, and add a tailnet_ips entry for a new node" >&2
    exit 1
  }
}

write() {
  local want tmp
  want=$(services_json)
  tmp=$(mktemp)
  jq --argjson want "$want" '.tailnet_services = $want' "$TFVARS" >"$tmp"
  mv "$tmp" "$TFVARS"
  check
}

cd "$(dirname "$0")/.."
case "${1:-}" in
check) check ;;
write) write ;;
*)
  echo "usage: $0 check|write" >&2
  exit 2
  ;;
esac
