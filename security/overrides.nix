# Packages taken from nixos-unstable because the stable channel has no fix yet for a CVE
# (docs/cve.md). Written by cephalo-cve or by hand. An override rebuilds everything
# that depends on the package, so cephalo-cve rejects one that adds too many builds; use it for
# leaf packages (tools, applications), not for libraries in the base system. Remove an entry
# when the stable channel has the fix. Example:
#
#   unzip = unstable.unzip; # CVE-2026-XXXXX, fixed in nixos-unstable only
{ inputs, pkgs, ... }:
let
  unstable = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };
in
{
  nixpkgs.overlays = [
    (final: prev: {
    })
  ];
}
