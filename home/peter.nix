# peter's tools, settings and user services. Changes go through pull requests
# like the rest of the machine.
{
  lib,
  osConfig,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  claude-code = pkgs-unstable.claude-code;
in
{
  home.stateVersion = "26.11";

  home.packages = with pkgs; [
    claude-code
    curl
    fd
    file
    htop
    jq
    nvd
    ripgrep
    tree
    unzip
  ];

  programs.bash = {
    enable = true;
    shellAliases = {
      ls = "ls --color=auto";
      grep = "grep --color=auto";
    };
  };

  programs.git = {
    enable = true;
    settings.user = {
      name = "nikopoulospet";
      email = "25710547+nikopoulospet@users.noreply.github.com";
    };
  };

  # The GitHub token lives in ~/.config/gh/hosts.yml (state, not Nix).
  # gh is also git's credential helper, so git over HTTPS uses the same token.
  programs.gh = {
    enable = true;
    settings.git_protocol = "https";
    gitCredentialHelper.enable = true;
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.tmux = {
    enable = true;
    extraConfig = builtins.readFile ./tmux/tmux.conf;
  };
  xdg.configFile."tmux/host-color.sh" = {
    source = ./tmux/host-color.sh;
    executable = true;
  };

  # Remote control: start at boot (linger is on for peter) and restart on failure.
  # It runs in ~/Projects: Claude Code never saves trust for a home directory,
  # so a service cannot start there. Sessions can still work in any directory.
  systemd.user.services.claude-remote-control = {
    Unit = {
      Description = "Claude Code remote control";
      After = [ "network-online.target" ];
    };
    Service = {
      # "-": a missing directory is not an error. systemd enters it before every
      # command, ExecStartPre included, so without "-" the mkdir could never run.
      WorkingDirectory = "-%h/Projects";
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/Projects";
      # Named after the machine, so each host shows up as itself in the Claude app.
      ExecStart = "${claude-code}/bin/claude remote-control --name ${osConfig.networking.hostName}";
      Environment = [
        # Nix updates Claude Code through flake.lock pull requests.
        "DISABLE_AUTOUPDATER=1"
        # Sessions use the user's tools.
        "PATH=/etc/profiles/per-user/peter/bin:/run/current-system/sw/bin:/run/wrappers/bin"
      ];
      Restart = "always";
      RestartSec = 10;
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Version bumps of the hosted services (scripts/bump.sh), on cuttlefish only: every 5 minutes,
  # a service repository whose main moved gets a pull request in cephalo-net/infra. Uses peter's
  # gh login and the read-only deploy keys in ~/.ssh/cephalo-deploy (state, not Nix).
  systemd.user.services.cephalo-bump = lib.mkIf (osConfig.networking.hostName == "cuttlefish") {
    Unit.Description = "Open pull requests that deploy new commits of the hosted services";
    Service = {
      Type = "oneshot";
      ExecStart = lib.getExe (
        pkgs.writeShellApplication {
          name = "cephalo-bump";
          runtimeInputs = with pkgs; [
            git
            gh
            jq
            openssh
            coreutils
            gnugrep
          ];
          text = builtins.readFile ../scripts/bump.sh;
        }
      );
      Environment = [ "PATH=/run/current-system/sw/bin" ];
    };
  };
  systemd.user.timers.cephalo-bump = lib.mkIf (osConfig.networking.hostName == "cuttlefish") {
    Unit.Description = "Check the hosted service repositories every 5 minutes";
    Timer = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
