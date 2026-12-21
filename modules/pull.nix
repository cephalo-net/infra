# The pull agent (docs/deployment.md). On every node, at boot and every minute, cephalo-pull:
#   1. reads this node's pointer on the `deploy` branch of cephalo-net/infra (git over HTTPS, no credential);
#   2. copies the system it names from the binary cache (signed; nothing is built here);
#   3. switches to it, or reboots into it when initrd, kernel or kernel modules change;
#   4. checks the node's health, and 5. rolls back by itself if the check fails;
#   6. publishes its status at http://<node>:9990/status.json (tailnet only, read-only).
# mode = "dry-run" does 1, 2 and 6 and reports what it would do.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cephalo.pull;
  node = config.networking.hostName;
  stateDir = "/var/lib/cephalo-pull";

  health = pkgs.writeShellApplication {
    name = "cephalo-node-health";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      config.systemd.package
      config.services.tailscale.package
    ];
    text = ''
      # The node's health, checked on the node after each change. Exits 0 when healthy.
      # Retries for up to HEALTH_TIMEOUT seconds (default 180). Uses the running system's tools.
      export PATH="$PATH:/run/current-system/sw/bin"
      timeout="''${HEALTH_TIMEOUT:-180}"

      check() {
        echo "- No failed system units"
        local failed
        failed=$(systemctl --failed --no-legend --plain) || return 1
        if [[ -n "$failed" ]]; then
          echo "$failed"
          return 1
        fi
        echo "- Tailscale is running"
        tailscale status --peers=false >/dev/null || return 1
        echo "- The deploy branch is reachable"
        git ls-remote --exit-code ${cfg.repository} refs/heads/${cfg.branch} >/dev/null || return 1
        echo "- Hosted services (cephalo-health)"
        if command -v cephalo-health >/dev/null; then cephalo-health || return 1; fi
        echo "- GPU driver and kernel module match"
        if command -v nvidia-smi >/dev/null; then nvidia-smi -L || return 1; fi
      }

      deadline=$((SECONDS + timeout))
      until check; do
        if ((SECONDS > deadline)); then
          echo "Health check failed after ''${timeout}s" >&2
          exit 1
        fi
        echo "Not healthy yet, retrying in 15s"
        sleep 15
      done
      echo "Healthy"
    '';
  };

  agent = pkgs.writeShellApplication {
    name = "cephalo-pull";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.git
      pkgs.jq
      config.nix.package
      config.systemd.package
      health
    ];
    text = ''
      # The running system's tools (nixos-version, cephalo-health) come after the agent's own.
      export PATH="$PATH:/run/current-system/sw/bin"
      # Through the Nix daemon, which holds the cache's read key (modules/cache.nix). Root would otherwise
      # open the store itself and reach the bucket without a key.
      export NIX_REMOTE=daemon
      node=${node}
      mode=${cfg.mode}
      state=${stateDir}
      profile=/nix/var/nix/profiles/system
      pending="$state/pending.json"
      failed="$state/failed"
      status_file="$state/www/status.json"

      install -d -m 755 "$state" "$state/www"
      touch "$failed"

      # ---- status ----
      # Target fields are kept in these variables; status() writes the whole file each time.
      t_source="" t_rev="" t_path=""
      status() {
        local st="$1" msg="$2" tmp
        tmp=$(mktemp "$state/www/.status.XXXXXX")
        jq -n --arg node "$node" --arg mode "$mode" --arg state "$st" --arg message "$msg" \
          --arg current "$(readlink -f /run/current-system)" \
          --arg currentRev "$(nixos-version --configuration-revision 2>/dev/null || true)" \
          --arg booted "$(readlink -f /run/booted-system)" \
          --arg source "$t_source" --arg rev "$t_rev" --arg path "$t_path" \
          --argjson failedPaths "$(jq -R . "$failed" | jq -s .)" \
          --arg time "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
          { node: $node, mode: $mode, state: $state, message: $message, time: $time,
            current: { storePath: $current, rev: $currentRev }, booted: $booted,
            target: { source: $source, rev: $rev, storePath: $path }, failedPaths: $failedPaths }' >"$tmp"
        chmod 644 "$tmp"
        mv "$tmp" "$status_file"
        echo "$st: $msg"
      }

      # ---- helpers ----
      boot_links() { readlink "$1"/{initrd,kernel,kernel-modules} 2>/dev/null || true; }
      is_failed() { grep -qxF "$1" "$failed"; }
      mark_failed() { is_failed "$1" || echo "$1" >>"$failed"; }
      systemd_boot() { [[ -d /boot/loader/entries ]]; }
      # systemd-boot entry of a system: NixOS names entries by hash, so match the init= line.
      entry_for() {
        local f
        f=$(grep -l "init=$1/init" /boot/loader/entries/*.conf | head -n 1) || return 1
        basename "$f"
      }
      set_profile() { nix-env -p "$profile" --set "$1"; }
      # The system this agent last put in place (applied, or returned to). A system that someone else put
      # in place (the old push deploys, by hand) is not followed back to an older commit: see ahead().
      adopt() { readlink -f /run/current-system >"$state/applied"; }
      # True if the running system's commit is a descendant of the target's: the node is ahead.
      ahead() {
        local cur
        cur=$(nixos-version --configuration-revision 2>/dev/null || true)
        [[ "$cur" =~ ^[0-9a-f]{40}$ && "$t_rev" =~ ^[0-9a-f]{40}$ && "$cur" != "$t_rev" ]] || return 1
        git -C "$state/repo" fetch -q --depth 200 origin "$cur" 2>/dev/null || return 1
        git -C "$state/repo" merge-base --is-ancestor "$t_rev" "$cur" 2>/dev/null
      }

      # ---- rollback and resume ----
      # After a failed health check: back to the previous system. A switch is undone with a switch;
      # after a reboot, the previous system is booted again (one more reboot).
      rollback() {
        local new="$1" prev="$2" why="$3"
        mark_failed "$new"
        set_profile "$prev"
        if [[ "$(boot_links "$prev")" == "$(boot_links /run/booted-system)" ]]; then
          "$prev/bin/switch-to-configuration" switch || true
          rm -f "$pending"
          adopt
          status failed "$why; switched back to the previous system"
        else
          "$prev/bin/switch-to-configuration" boot || true
          if systemd_boot; then bootctl set-default "$(entry_for "$prev")" || true; fi
          jq -n --arg new "$new" --arg prev "$prev" --arg why "$why" \
            '{phase: "rollback", new: $new, prev: $prev, why: $why}' >"$pending"
          status rebooting "$why; rebooting into the previous system"
          systemctl reboot
          exit 0
        fi
      }

      # A change that was under way when the agent stopped (a reboot, a power cut): finish or undo it.
      resume() {
        local phase new prev booted
        phase=$(jq -r .phase "$pending")
        new=$(jq -r .new "$pending")
        prev=$(jq -r .prev "$pending")
        t_source=$(jq -r '.source // ""' "$pending")
        t_rev=$(jq -r '.rev // ""' "$pending")
        t_path="$new"
        booted=$(readlink -f /run/current-system)
        if [[ "$phase" == rollback ]]; then
          rm -f "$pending"
          status failed "$(jq -r .why "$pending.bak" 2>/dev/null || echo "health check failed"); rolled back"
          return
        fi
        if [[ "$booted" == "$new" ]]; then
          if cephalo-node-health; then
            if [[ "$phase" == reboot ]] && systemd_boot; then bootctl set-default "$(entry_for "$new")"; fi
            rm -f "$pending"
            adopt
            status applied "applied $t_rev ($phase)"
          else
            rollback "$new" "$prev" "health check failed after the $phase"
          fi
        else
          # The new system is not running: the one-time boot fell back, or the switch never finished.
          mark_failed "$new"
          set_profile "$booted"
          "$booted/bin/switch-to-configuration" boot || true
          if systemd_boot; then bootctl set-default "$(entry_for "$booted")" || true; fi
          rm -f "$pending"
          adopt
          status failed "the node runs $booted, not $new: the $phase did not complete"
        fi
      }

      # ---- read the pointer ----
      read_target() {
        local dir="$state/repo" json now
        if [[ ! -d "$dir" ]]; then
          git init -q --bare "$dir"
          git -C "$dir" remote add origin ${cfg.repository}
        fi
        git -C "$dir" fetch -q --depth 1 origin ${cfg.branch} || return 1
        now=$(date +%s)
        json=$(git -C "$dir" show "FETCH_HEAD:candidates/$node.json" 2>/dev/null || true)
        if [[ -n "$json" ]] && jq -e --argjson now "$now" '.expires > $now' <<<"$json" >/dev/null &&
          ! is_failed "$(jq -r .storePath <<<"$json")"; then
          t_source=candidate
        else
          json=$(git -C "$dir" show "FETCH_HEAD:releases/$node.json" 2>/dev/null || true)
          t_source=release
        fi
        if [[ -z "$json" ]]; then
          t_source=""
          return 0
        fi
        t_rev=$(jq -r '.rev // ""' <<<"$json")
        t_path=$(jq -r '.storePath // ""' <<<"$json")
        # Only a NixOS system of this node, by its store path name.
        if [[ ! "$t_path" =~ ^/nix/store/[0-9a-df-np-sv-z]{32}-nixos-system-"$node"-[^/]+$ ]]; then
          status failed "pointer names no system of $node: $t_path"
          exit 0
        fi
      }

      # ---- main ----
      if [[ -f "$pending" ]]; then
        cp "$pending" "$pending.bak"
        resume
        exit 0
      fi

      if ! read_target; then
        status unreachable "cannot fetch the ${cfg.branch} branch"
        exit 0
      fi
      if [[ -z "$t_source" ]]; then
        status idle "no pointer for $node yet"
        exit 0
      fi

      current=$(readlink -f /run/current-system)
      if [[ "$t_path" == "$current" ]]; then
        [[ "$mode" == dry-run ]] || adopt
        status "$([[ "$mode" == dry-run ]] && echo dry-run || echo applied)" "up to date ($t_source $t_rev)"
        exit 0
      fi
      if is_failed "$t_path"; then
        status failed "$t_source $t_rev failed here before; waiting for a new pointer"
        exit 0
      fi
      if [[ "$(cat "$state/applied" 2>/dev/null || true)" != "$current" ]] && ahead; then
        status ahead "this node runs a newer commit than $t_source $t_rev, put in place outside the agent; waiting for a newer pointer"
        exit 0
      fi

      # No cached "not in the cache" answers: a pointer may name a path that was uploaded a moment ago.
      if ! nix-store --realise "$t_path" --add-root "$state/target" --option narinfo-cache-negative-ttl 0 >/dev/null; then
        status failed "cannot copy $t_path from the cache; will retry"
        exit 0
      fi
      if [[ ! -x "$t_path/bin/switch-to-configuration" ]]; then
        mark_failed "$t_path"
        status failed "$t_path is not a NixOS system"
        exit 0
      fi

      if [[ "$(boot_links "$t_path")" == "$(boot_links /run/booted-system)" ]]; then action=switch; else action=reboot; fi

      if [[ "$mode" == dry-run ]]; then
        status dry-run "would $action to $t_source $t_rev"
        exit 0
      fi

      jq -n --arg phase "$action" --arg new "$t_path" --arg prev "$current" \
        --arg source "$t_source" --arg rev "$t_rev" \
        '{phase: $phase, new: $new, prev: $prev, source: $source, rev: $rev}' >"$pending"
      set_profile "$t_path"

      if [[ "$action" == switch ]]; then
        status applying "switching to $t_source $t_rev"
        if "$t_path/bin/switch-to-configuration" switch && cephalo-node-health; then
          rm -f "$pending"
          adopt
          status applied "applied $t_source $t_rev (switch)"
        else
          rollback "$t_path" "$current" "switch or health check failed"
        fi
        exit 0
      fi

      status rebooting "rebooting into $t_source $t_rev"
      "$t_path/bin/switch-to-configuration" boot
      if systemd_boot; then
        # The current system stays the default; only the next boot uses the new one.
        bootctl set-default "$(entry_for "$current")"
        bootctl set-oneshot "$(entry_for "$t_path")"
      fi
      systemctl reboot
    '';
  };
in
{
  options.cephalo.pull = {
    mode = lib.mkOption {
      type = lib.types.enum [
        "off"
        "dry-run"
        "apply"
      ];
      default = "dry-run";
      description = "off: no agent. dry-run: read, copy and report only. apply: switch, check and roll back.";
    };
    repository = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/cephalo-net/infra.git";
      description = "The repository that holds the pointers (public; read without a credential).";
    };
    branch = lib.mkOption {
      type = lib.types.str;
      default = "deploy";
      description = "The branch with releases/<node>.json and candidates/<node>.json.";
    };
    statusPort = lib.mkOption {
      type = lib.types.port;
      default = 9990;
      description = "Port of the read-only status endpoint, on 127.0.0.1 and on the tailnet.";
    };
  };

  config = lib.mkIf (cfg.mode != "off") {
    environment.systemPackages = [
      agent
      health
    ];

    systemd.services.cephalo-pull = {
      description = "cephalo-pull: apply this node's release pointer (docs/deployment.md)";
      after = [
        "network-online.target"
        "tailscaled.service"
      ];
      wants = [ "network-online.target" ];
      # The agent switches the system itself: a switch must not stop or restart it.
      restartIfChanged = false;
      stopIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe agent;
        # Copying a large system over a slow disk takes a while.
        TimeoutStartSec = "2h";
      };
    };

    systemd.timers.cephalo-pull = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitInactiveSec = "60s";
      };
    };

    # The status endpoint: one static file, read-only, no listing.
    systemd.services.cephalo-pull-status = {
      description = "cephalo-pull status endpoint";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStartPre = "+${pkgs.coreutils}/bin/install -d -m 755 ${stateDir} ${stateDir}/www";
        ExecStart = "${lib.getExe pkgs.darkhttpd} ${stateDir}/www --addr 127.0.0.1 --port ${toString cfg.statusPort} --no-listing --no-server-id";
        DynamicUser = true;
        Restart = "always";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
      };
    };

    cephalo.tailnet.extraPorts = [ cfg.statusPort ];

    # peter may pause and resume the agent (and start a run now), and nothing else.
    security.polkit.enable = true;
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "peter") {
          var unit = action.lookup("unit"), verb = action.lookup("verb");
          if ((unit == "cephalo-pull.timer" || unit == "cephalo-pull.service") &&
              (verb == "start" || verb == "stop")) {
            return polkit.Result.YES;
          }
        }
      });
    '';
  };
}
