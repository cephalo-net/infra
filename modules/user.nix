# The user environment for peter, through home-manager as a NixOS module:
# one generation holds the machine and the user environment, and one rollback
# restores both.
{
  config,
  inputs,
  pkgs,
  ...
}:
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

  # home-manager reloads the user units only when `systemctl --user is-system-running` says running or
  # degraded. It says "starting" while any job from the start of peter's user manager still runs, such as a
  # CVE scan that the node missed while it was off. home-manager then links the new units but skips the
  # reload, and the manager keeps the old ones. So reload here in every case. A reload restarts nothing.
  # "-": it never fails the activation (and with it the pull agent's health check).
  systemd.services.home-manager-peter.serviceConfig.ExecStartPost =
    "-${pkgs.writeShellScript "reload-user-units" ''
      export XDG_RUNTIME_DIR="/run/user/$(${pkgs.coreutils}/bin/id -u)"
      # No user manager (early in the boot): it reads the new units when it starts.
      [[ -S "$XDG_RUNTIME_DIR/systemd/private" ]] || exit 0
      exec ${config.systemd.package}/bin/systemctl --user daemon-reload
    ''}";

  # Prebuilt Linux binaries (vendor CLIs, pip wheels) expect a normal loader.
  programs.nix-ld.enable = true;
}
