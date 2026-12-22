#!/usr/bin/env bash
# changed-hosts: the nodes whose system differs between two checkouts, as `changed=<JSON list>`.
#   scripts/changed-hosts.sh <new-dir> <old-dir>
# The commit stamp (system.configurationRevision) is set to the same value on both sides, so a
# commit that changes nothing for a node does not count. A node missing from <old-dir>, or one that
# does not evaluate there, counts as changed.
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

changed=()
for host in $(nix eval --json "path:$new#nixosConfigurations" --apply builtins.attrNames | jq -r '.[]'); do
  a=$(drv "$new" "$host")
  b=$(drv "$old" "$host")
  if [[ -z "$a" ]]; then
    echo "$host: does not evaluate" >&2
    exit 1
  elif [[ "$a" != "$b" ]]; then
    echo "$host: changes" >&2
    changed+=("$host")
  else
    echo "$host: no change" >&2
  fi
done
printf 'changed=%s\n' "$(printf '%s\n' "${changed[@]}" | jq -R . | jq -cs 'map(select(. != ""))')"
