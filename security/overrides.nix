# Packages taken from nixos-unstable, or patched here with an upstream fix, because the stable channel
# has no fix yet for a CVE (docs/cve.md). Written by cephalo-cve or by hand. An override rebuilds everything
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
      # CVE-2025-52194: the undefined float-to-int cast of the sample rate in an IRCAM header. Upstream fix
      # 7ff854d (issue 1082); no release and neither nixpkgs channel has it yet. Remove it when stable does.
      libsndfile = prev.libsndfile.overrideAttrs (old: {
        patches = old.patches ++ [
          (final.fetchpatch {
            name = "CVE-2025-52194.patch";
            url = "https://github.com/libsndfile/libsndfile/commit/7ff854d1e0bd9a751a9ff52ed980c62afced91fe.patch";
            hash = "sha256-D3IgGI2swqu6LTpk8aGxiyZS08Dc09cUVs2pVErDogE=";
          })
        ];
      });
    })
  ];
}
