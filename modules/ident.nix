# Which service on this node owns a TCP connection? A small ident server (RFC 1413) answers that to
# the other servers, so a service such as openrouter-proxy can name its callers `<node>-<service>`
# without any change in them (docs/service-layer.md).
#
#   question   "<client port> , <server port>"
#   answer     "<client port> , <server port> : USERID : UNIX : <systemd service>"
#              "... : ERROR : NO-USER" when no service owns such a connection
#
# The name is the systemd unit of the client's socket, system or user (from its cgroup), so it is
# the kernel's word, not the client's. Listens on 127.0.0.1; `tailscale serve` publishes it on the
# tailnet, where the policy lets your devices and the servers ask, not the edge or CI.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 113;

  ident = pkgs.writeShellApplication {
    name = "cephalo-ident";
    runtimeInputs = [ pkgs.iproute2 ];
    text = ''
      IFS= read -r -t 5 -n 64 line || true
      line="''${line%$'\r'}"
      if ! [[ "$line" =~ ^[[:space:]]*([0-9]{1,5})[[:space:]]*,[[:space:]]*([0-9]{1,5})[[:space:]]*$ ]]; then
        exit 0
      fi
      client=$((10#''${BASH_REMATCH[1]}))
      server=$((10#''${BASH_REMATCH[2]}))
      if ((client < 1 || client > 65535 || server < 1 || server > 65535)); then
        printf '%d , %d : ERROR : INVALID-PORT\r\n' "$client" "$server"
        exit 0
      fi
      name=""
      while IFS= read -r socket; do
        [[ "$socket" =~ cgroup:([^[:space:]]+) ]] || continue
        # The innermost service: a user service is below user@<uid>.service.
        unit=""
        IFS=/ read -ra parts <<<"''${BASH_REMATCH[1]}"
        for part in "''${parts[@]}"; do
          if [[ "$part" == *.service && "$part" != user@*.service ]]; then unit="''${part%.service}"; fi
        done
        # tailscaled only carries connections of others.
        if [[ -z "$unit" || "$unit" == tailscaled ]]; then continue; fi
        unit="''${unit#podman-}"
        name="''${unit%%@*}"
        break
      done < <(ss -Htne state connected "sport = :$client and dport = :$server")
      if [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
        printf '%d , %d : USERID : UNIX : %s\r\n' "$client" "$server" "$name"
      else
        printf '%d , %d : ERROR : NO-USER\r\n' "$client" "$server"
      fi
    '';
  };
in
{
  systemd.sockets.cephalo-ident = {
    description = "Ident: which service owns a connection";
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "127.0.0.1:${toString port}" ];
    socketConfig = {
      Accept = true;
      MaxConnections = 32;
    };
  };

  systemd.services."cephalo-ident@" = {
    description = "Ident: one question";
    # A question that goes wrong leaves no failed unit behind.
    unitConfig.CollectMode = "inactive-or-failed";
    serviceConfig = {
      ExecStart = lib.getExe ident;
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";
      RuntimeMaxSec = 15;
      DynamicUser = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      ProtectControlGroups = true;
      CapabilityBoundingSet = "";
      # ss reads the sockets over netlink.
      RestrictAddressFamilies = [
        "AF_NETLINK"
        "AF_UNIX"
      ];
    };
  };

  cephalo.tailnet.extraPorts = [ port ];
}
