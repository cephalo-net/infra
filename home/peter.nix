# peter's tools, settings and user services. Changes go through pull requests
# like the rest of the machine.
{
  cephalo-cve,
  lib,
  osConfig,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  claude-code = pkgs-unstable.claude-code;
  # cephalo-cve runs on one node: next to the OpenRouter proxy, with peter's gh login (docs/cve.md).
  runsCve = osConfig.networking.hostName == "nautilus";
in
{
  home.stateVersion = "26.11";

  home.packages =
    with pkgs;
    [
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
    ]
    ++ lib.optional runsCve cephalo-cve;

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
  # Daily CVE scan (docs/cve.md): vulnix on every node, one issue per CVE with peter's gh login. No agent
  # and no pull request; `cephalo-cve fix` does those and is only started by hand.
  systemd.user.services.cephalo-cve = lib.mkIf runsCve {
    Unit.Description = "Scan every node for CVEs and post them as issues";
    Service = {
      Type = "oneshot";
      ExecStart = "${lib.getExe cephalo-cve} run";
      Environment = [
        "PATH=/etc/profiles/per-user/peter/bin:/run/current-system/sw/bin:/run/wrappers/bin"
      ];
      # Building and scanning three systems must not slow the services on this node's disk.
      Nice = 10;
      # Not "idle": on this busy disk the scan then hardly gets a turn.
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 7;
    };
  };
  systemd.user.timers.cephalo-cve = lib.mkIf runsCve {
    Unit.Description = "Daily CVE scan";
    Timer = {
      OnCalendar = "*-*-* 08:30:00 UTC";
      Persistent = true; # the node was off: scan after it starts
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
