#!/usr/bin/env bash
# changed-hosts: the nodes whose system differs between two checkouts, as `changed=<JSON list>`.
#   scripts/changed-hosts.sh <new-dir> <old-dir>
# Nodes named in OFFLINE_HOSTS (a repository variable: names separated by spaces or commas) are left
# out: they are known to be down, and a trial cannot reach them. They still have to evaluate. When one
# is back, take it off the list and run the deploy workflow by hand, which applies main to it.
# The commit stamp (system.configurationRevision) is set to the same value on both sides, so a
# commit that changes nothing for a node does not count. A node missing from <old-dir> counts.
set -euo pipefail

new="$(realpath "$1")"
old="$(realpath "$2")"

drv() {
  # Prints the system's derivation without the commit stamp, or nothing if the node is absent.
  nix eval --raw --impure --expr "
    let
      f = builtins.getFlake \"path:$1\";
      c = f.nixosConfigurations.$2 or null;
    in
    if c == null then \"\" else
      (c.extendModules {
        modules = [ { system.configurationRevision = f.inputs.nixpkgs.lib.mkForce \"any\"; } ];
      }).config.system.build.toplevel.drvPath" 2>/dev/null || true
}

offline=" ${OFFLINE_HOSTS:-} "
offline="${offline//,/ }"
changed=()
for host in $(nix eval --json "path:$new#deploy.nodes" --apply builtins.attrNames | jq -r '.[]'); do
  a=$(drv "$new" "$host")
  b=$(drv "$old" "$host")
  if [[ -z "$a" ]]; then
    echo "$host: does not evaluate" >&2
    exit 1
  elif [[ "$a" != "$b" && "$offline" == *" $host "* ]]; then
    echo "$host: changes, but skipped: offline (OFFLINE_HOSTS)" >&2
  elif [[ "$a" != "$b" ]]; then
    echo "$host: changes" >&2
    changed+=("$host")
  else
    echo "$host: no change" >&2
  fi
done
printf 'changed=%s\n' "$(printf '%s\n' "${changed[@]}" | jq -R . | jq -cs 'map(select(. != ""))')"
