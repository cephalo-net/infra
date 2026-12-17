#!/usr/bin/env bash
# dns-records: the public domains that services.nix grants, with the node that serves each,
# as OpenTofu variables: {"service_domains": {"<domain>": "<node>", ...}}.
# Reads services.nix without fetching any service repository (the sources are never forced).
#   scripts/dns-records.sh > digitalocean/services.auto.tfvars.json
set -euo pipefail
cd "$(dirname "$0")/.."
nix eval --json --impure --expr '
  let
    services = import ./services.nix { inputs = { }; };
    public = builtins.filter (s: (s.grant.expose or "none") == "public") (builtins.attrValues services);
    pairs = builtins.concatMap (s: map (d: { name = d; value = s.node; }) (s.grant.domains or [ ])) public;
  in { service_domains = builtins.listToAttrs pairs; }' | jq .
