# The user environment for peter, through home-manager as a NixOS module:
# one generation holds the machine and the user environment, and one rollback
# restores both.
{ inputs, pkgs, ... }:
let
  pkgs-unstable = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true; # claude-code
  };
in
{
  imports = [ inputs.home-manager.nixosModules.home-manager ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = {
      inherit pkgs-unstable;
      inherit (inputs.cephalo-cve.packages.${pkgs.stdenv.hostPlatform.system}) cephalo-cve;
    };
    users.peter = import ../home/peter.nix;
  };

  # Prebuilt Linux binaries (vendor CLIs, pip wheels) expect a normal loader.
  programs.nix-ld.enable = true;
}
