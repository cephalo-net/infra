# Service layer: runs the hosted services that services.nix places on this node.
# Design: docs/service-layer.md (definitions) and docs/authorization.md (grants).
#
# A service repository exports plain data (`cephalo.services.<name>`) and packages.
# This module checks the definition against the grant in services.nix, then builds:
#   static     files served by nginx
#   exec       a sandboxed systemd service (DynamicUser) on 127.0.0.1:<port>, state in /var/lib/<name>
#   container  a Podman container on 127.0.0.1:<port>, state in /var/lib/<name>
# plus nginx virtual hosts (public edge only), `tailscale serve` for tailnet exposure, secrets
# through sops, and a health check.
{
  config,
  lib,
  pkgs,
  cephaloServices,
  ...
}:
let
  inherit (lib)
    mkIf
    mkOption
    types
    filterAttrs
    mapAttrs
    mapAttrs'
    mapAttrsToList
    nameValuePair
    concatMap
    concatStringsSep
    optional
    optionals
    optionalAttrs
    optionalString
    attrValues
    elem
    all
    splitString
    ;

  cfg = config.cephalo;
  host = config.networking.hostName;
  system = pkgs.stdenv.hostPlatform.system;

  rank = {
    none = 0;
    tailnet = 1;
    public = 2;
    funnel = 3; # the internet, through Tailscale Funnel
  };

  # Every service placed on this node, with its definition and package.
  services = mapAttrs (
    name: s:
    let
      def = s.source.cephalo.services.${name} or null;
    in
    {
      inherit name def;
      inherit (s) node;
      port = s.port or null;
      # Limits and ways in that services.nix sets and the definition cannot change (docs/service-layer.md).
      egress = s.egress or null;
      httpsPorts = s.httpsPorts or [ ];
      grant = {
        expose = "none";
        domains = [ ];
        secrets = [ ];
        routesTo = [ ];
        sandboxes = false;
      }
      // (s.grant or { });
      pkg = s.source.packages.${system}.${name} or null;
      kind = def.kind or null;
      expose = {
        level = "none";
        domains = [ ];
        routes = [ ];
        proxyRoot = false;
        maxUpload = null;
        proxyProtocol = false;
      }
      // (def.expose or { });
      container = {
        env = { };
        secretEnv = { };
        state = { };
        files = { };
        owner = null;
      }
      // (def.container or { });
      exec = {
        command = "bin/${name}";
        args = [ ];
        env = { };
        secretEnv = { };
        sandboxes = false;
      }
      // (def.exec or { });
      memoryMax = def.resources.memoryMax or null;
      static = {
        tryExtensions = [ ];
        cleanUrls = false;
        cacheAssets = false;
      }
      // (def.static or { });
      healthPath = def.health.path or "/";
    }
  ) (filterAttrs (_: s: s.node == host) cephaloServices);

  list = attrValues services;
  containers = filter (s: s.kind == "container") list;
  execs = filter (s: s.kind == "exec") list;
  filter = builtins.filter;
  vhostServices = filter (s: s.expose.domains != [ ]) list;
  tailnetServices = filter (s: s.expose.level == "tailnet" && s.httpsPorts == [ ]) list;
  httpsServices = filter (s: s.httpsPorts != [ ] && s.expose.level != "none") list;
  confined = filter (s: s.egress != null) execs;

  # Secrets reach containers and exec services the same way: an environment file from sops.
  secretEnvOf =
    s:
    if s.kind == "exec" then
      s.exec.secretEnv
    else if s.kind == "container" then
      s.container.secretEnv
    else
      { };
  usesSecrets = filter (s: secretEnvOf s != { }) list;
  unitOf = s: if s.kind == "exec" then "${s.name}.service" else "podman-${s.name}.service";

  validPath = p: builtins.match "^(= |~ |~\\* |\\^~ )?[^;{}\"'\\\\]+$" p != null;

  # ---- Grant checks: a definition may use only what its grant allows. ----
  checks = concatMap (
    s:
    let
      routeTargets = map (r: r.to) s.expose.routes;
      secretNames = attrValues (secretEnvOf s);
      m = msg: "cephalo service ${s.name}: ${msg}";
    in
    [
      {
        assertion = s.def != null;
        message = m "its source flake has no cephalo.services.${s.name}";
      }
      {
        assertion = elem s.kind [
          "static"
          "exec"
          "container"
        ];
        message = m "kind must be static, exec or container, not ${toString s.kind}";
      }
      {
        assertion = rank ? ${s.expose.level} && rank.${s.expose.level} <= rank.${s.grant.expose};
        message = m "exposure ${s.expose.level} is not granted (grant: ${s.grant.expose})";
      }
      {
        assertion = s.expose.level != "public" || cfg.edge.enable;
        message = m "public exposure is only possible on the public edge";
      }
      {
        assertion = s.expose.level != "tailnet" || (s.kind != "static" && s.port != null);
        message = m "tailnet exposure needs a port in services.nix (an exec or container service)";
      }
      {
        assertion = s.expose.level != "funnel" || (s.kind == "exec" && s.httpsPorts != [ ]);
        message = m "funnel exposure needs an exec service with httpsPorts in services.nix";
      }
      {
        assertion = s.expose.level != "funnel" || s.egress != null;
        message = m "a service on the internet from inside the tailnet needs an egress list in services.nix";
      }
      {
        assertion = all (
          p:
          elem p [
            443
            8443
            10000
          ]
        ) s.httpsPorts;
        message = m "httpsPorts may be 443, 8443 and 10000, the ports of Tailscale Funnel";
      }
      {
        assertion = s.egress == null || s.kind == "exec";
        message = m "only an exec service can have an egress list";
      }
      {
        assertion = !s.exec.sandboxes || s.grant.sandboxes;
        message = m "sandboxes of its own (user namespaces) are not granted";
      }
      {
        assertion = all (d: elem d s.grant.domains) s.expose.domains;
        message = m "domains ${toString s.expose.domains} are not all granted (${toString s.grant.domains})";
      }
      {
        assertion = all (
          t: elem t s.grant.routesTo && services ? ${t} && services.${t}.port != null
        ) routeTargets;
        message = m "routes may only go to granted services with a port on this node";
      }
      {
        assertion = all (r: validPath r.path) s.expose.routes;
        message = m "a route path has characters that are not allowed";
      }
      {
        assertion = all (n: elem n s.grant.secrets) secretNames;
        message = m "secrets ${toString secretNames} are not all granted (${toString s.grant.secrets})";
      }
      {
        assertion = s.kind != "container" || s.port != null;
        message = m "a container needs a port in services.nix";
      }
      {
        assertion = s.kind != "exec" || s.port != null;
        message = m "an exec service needs a port in services.nix";
      }
      {
        assertion = s.kind != "exec" || s.pkg != null;
        message = m "an exec service needs packages.${system}.${s.name}";
      }
      {
        assertion = s.kind != "exec" || builtins.match "[A-Za-z0-9._/-]+" s.exec.command != null;
        message = m "exec.command must be a path inside the package, such as bin/${s.name}";
      }
      {
        assertion = s.kind != "static" || s.pkg != null;
        message = m "a static service needs packages.${system}.${s.name}";
      }
      {
        assertion = s.container.files == { } || s.pkg != null;
        message = m "container files come from packages.${system}.${s.name}";
      }
      {
        assertion =
          s.kind != "container" || builtins.match ".*@sha256:[0-9a-f]{64}$" s.container.image != null;
        message = m "the container image must be pinned by digest";
      }
    ]
  ) list;

  # ---- nginx ----
  tls =
    domain:
    if cfg.edge.certs == "acme" then
      { enableACME = true; }
    else
      {
        sslCertificate = "/var/lib/cephalo-certs/${domain}/fullchain.pem";
        sslCertificateKey = "/var/lib/cephalo-certs/${domain}/privkey.pem";
      };

  headers = ''
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
  '';

  proxyTo = port: "http://127.0.0.1:${toString port}";

  routeLocations =
    s:
    builtins.listToAttrs (
      map (
        r:
        nameValuePair r.path {
          proxyPass = proxyTo services.${r.to}.port;
          proxyWebsockets = r.websocket or false;
          priority = 500; # before the asset rules below
          extraConfig = optionalString ((r.stripPrefix or null) != null) ''
            rewrite ^${r.stripPrefix}/([^\r\n]*)$ /$1 break;
          '';
        }
      ) s.expose.routes
    );

  staticLocations =
    s:
    {
      "/".tryFiles = concatStringsSep " " (
        [ "$uri" ]
        ++ map (e: "$uri${e}") (s.static.tryExtensions ++ optional s.static.cleanUrls ".html")
        ++ [
          "$uri/"
          "=404"
        ]
      );
      "~ /\\." = {
        priority = 400;
        extraConfig = "deny all;";
      };
    }
    // optionalAttrs s.static.cacheAssets {
      "~* \\.(?:css|js|png|jpe?g|gif|ico|svg|webp|avif|woff2?|ttf)$" = {
        priority = 900;
        tryFiles = "$uri =404";
        # add_header here replaces the server's headers, so they are repeated.
        extraConfig = ''
          expires 1y;
          add_header Cache-Control "public, immutable";
        ''
        + headers;
      };
    }
    // optionalAttrs s.static.cleanUrls {
      # /page.html -> /page, as the site was served before.
      "~ ^([^\\r\\n]+)\\.html$" = {
        priority = 950;
        return = "301 $scheme://$host$1";
      };
    };

  vhost =
    s: domain:
    nameValuePair domain (
      {
        forceSSL = true;
        extraConfig =
          headers
          + optionalString (s.expose.maxUpload != null) ''
            client_max_body_size ${s.expose.maxUpload};
          '';
        locations =
          (
            if s.kind == "static" then
              staticLocations s
            else
              optionalAttrs s.expose.proxyRoot {
                "/" = {
                  proxyPass = proxyTo s.port;
                  proxyWebsockets = true;
                  extraConfig = "proxy_buffering off;";
                };
              }
          )
          // routeLocations s;
      }
      // optionalAttrs (s.kind == "static") { root = "${s.pkg}"; }
      // tls domain
    );

  # ---- containers ----
  ownerParts = s: if s.container.owner == null then null else splitString ":" s.container.owner;

  stateRules =
    s:
    [ "d /var/lib/${s.name} 0755 root root -" ]
    ++ concatMap (
      sub:
      let
        p = "/var/lib/${s.name}/${sub}";
        o = ownerParts s;
      in
      if o == null then
        [ "d ${p} - - - -" ]
      else
        [
          "d ${p} 0750 ${builtins.elemAt o 0} ${builtins.elemAt o 1} -"
          "Z ${p} - ${builtins.elemAt o 0} ${builtins.elemAt o 1} -"
        ]
    ) (attrValues s.container.state);

  container = s: {
    inherit (s.container) image;
    ports = [ "127.0.0.1:${toString s.port}:${toString s.container.port}" ];
    environment = s.container.env;
    environmentFiles = optional (
      s.container.secretEnv != { }
    ) config.sops.templates."${s.name}.env".path;
    volumes =
      mapAttrsToList (path: sub: "/var/lib/${s.name}/${sub}:${path}") s.container.state
      ++ mapAttrsToList (path: sub: "${s.pkg}/${sub}:${path}:ro") s.container.files;
  };

  # ---- exec ----
  execService = s: {
    description = s.def.description or s.name;
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ] ++ optional (s.egress != null) "firewall.service";
    wants = [ "network-online.target" ];
    startLimitIntervalSec = 300;
    startLimitBurst = 5;
    environment = s.exec.env // {
      PORT = toString s.port;
      BIND = "127.0.0.1";
      HOME = "/var/lib/${s.name}";
    };
    serviceConfig = {
      ExecStart = lib.escapeShellArgs ([ "${s.pkg}/${s.exec.command}" ] ++ s.exec.args);
      EnvironmentFile = optional (s.exec.secretEnv != { }) config.sops.templates."${s.name}.env".path;
      DynamicUser = true;
      StateDirectory = s.name;
      WorkingDirectory = "/var/lib/${s.name}";
      Restart = "always";
      RestartSec = "5s";
      # Sandbox. Outbound network stays open; unix sockets (nix-daemon, tailscaled) are reachable.
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      CapabilityBoundingSet = "";
      SystemCallArchitectures = "native";
      LockPersonality = true;
    }
    // optionalAttrs (s.memoryMax != null) { MemoryMax = s.memoryMax; }
    # Its own sandboxes (bubblewrap) need namespaces, a netlink socket to bring up their loopback, and a
    # /proc without mounts on top: the kernel refuses a new /proc otherwise. Without root, those settings
    # only hide files that such a user cannot write.
    // optionalAttrs s.exec.sandboxes {
      RestrictNamespaces = false;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
      ];
      ProtectKernelTunables = false;
      ProtectKernelLogs = false;
      ProtectHostname = false;
    }
    // optionalAttrs (s.egress != null) {
      # A fixed user, for the firewall rules. No sockets of the node (nix-daemon, tailscaled, D-Bus, nscd):
      # they act or answer for whoever asks. Names come from its own hosts file, so it needs no DNS.
      DynamicUser = false;
      User = s.name;
      Group = s.name;
      StateDirectoryMode = "0700";
      RemoveIPC = true;
      TemporaryFileSystem = [ "/run:ro" ];
      InaccessiblePaths = [ "/nix/var" ];
      BindReadOnlyPaths = [ "${hostsFile s}:/etc/hosts" ];
      # As root: no rules, no start.
      ExecStartPre = "+${pkgs.writeShellScript "${s.name}-is-confined" ''
        for t in iptables ip6tables; do
          ${pkgs.iptables}/bin/$t -w -C OUTPUT ${ownerRule s} && ${pkgs.iptables}/bin/$t -w -C ${chainOf s} -j REJECT || exit 1
        done
      ''}";
    };
  };

  # ---- egress: what a confined service may reach ----
  # `egress` in services.nix: { local = [ <port on 127.0.0.1> ]; https = { "<name>" = "<IPv4>"; }; }.
  # Everything else is refused: the internet, the home network, the tailnet, and the other services on
  # this node. The rules follow the service's user, so its child processes have them too.
  chainOf = s: "out-${builtins.substring 0 24 s.name}";
  ownerRule = s: "-m owner --uid-owner ${s.name} -j ${chainOf s}";
  hostsFile =
    s:
    pkgs.writeText "${s.name}-hosts" ''
      127.0.0.1 localhost
      ::1 localhost
      ${concatStringsSep "\n" (mapAttrsToList (name: ip: "${ip} ${name}") (s.egress.https or { }))}
    '';
  confine =
    s:
    let
      chain = chainOf s;
      # iptables-restore replaces the chain in one step, so a reload leaves no gap.
      restore =
        tool: rules:
        "${tool}-restore -w --noflush <<'RULES'\n"
        + concatStringsSep "\n" (
          [
            "*filter"
            ":${chain} - [0:0]"
            "-A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN"
          ]
          ++ rules
          ++ [
            "-A ${chain} -j REJECT"
            "COMMIT"
          ]
        )
        + "\nRULES\n"
        + "${tool} -w -C OUTPUT ${ownerRule s} 2>/dev/null || ${tool} -w -I OUTPUT ${ownerRule s}\n";
    in
    restore "iptables" (
      map (port: "-A ${chain} -o lo -d 127.0.0.1/32 -p tcp -m tcp --dport ${toString port} -j RETURN") (
        s.egress.local or [ ]
      )
      ++ map (ip: "-A ${chain} -d ${ip}/32 -p tcp -m tcp --dport 443 -j RETURN") (
        attrValues (s.egress.https or { })
      )
    )
    + restore "ip6tables" [ ];

  # ---- tailnet ----
  # `tailscale serve --tcp` on the node's Tailscale IP, on the service's own port: tailscaled answers
  # that port inside its netstack, so it does not clash with the 127.0.0.1 listener. TCP, not --http:
  # the HTTP mode answers only the node's own host names, so the DNS name below would get a 404. The
  # service sees connections from 127.0.0.1, without Tailscale identity headers. With
  # expose.proxyProtocol, tailscaled first sends a PROXY (version 1) line with the client's address;
  # the service must accept connections with and without it (health checks connect directly).
  # Plain HTTP: tailnet certificates are off, and WireGuard already encrypts the traffic.
  # Clients use the DNS name <dnsName>.cephalo.nikopoulos.xyz:<port> (services.nix), an A record to the
  # node's Tailscale IP made in digitalocean/ (scripts/tailnet-dns.sh), so a move changes no client.
  tailnetUrl = s: "http://${host}.${cfg.tailnet.domain}:${toString s.port}/";

  # The tailnet services, and the node's own infrastructure ports (the cache, the pull agent's status).
  tailnetPorts =
    map (s: {
      inherit (s) port;
      inherit (s.expose) proxyProtocol;
    }) tailnetServices
    ++ map (port: {
      inherit port;
      proxyProtocol = false;
    }) cfg.tailnet.extraPorts;

  # HTTPS on the node's own name, ended by tailscaled with a tailnet certificate; needs "HTTPS
  # Certificates" on in the tailnet. All ports go to the service's one port, which tells them apart by
  # Host. `funnel` also answers the internet; the policy lets only this node do that (nodeAttrs). Without
  # the setting or the right, the command would wait for an answer: fail instead.
  serveHttps =
    s:
    map (
      port:
      "timeout 60 tailscale ${
        if s.expose.level == "funnel" then "funnel" else "serve"
      } --bg --https=${toString port} http://127.0.0.1:${toString s.port} </dev/null"
    ) s.httpsPorts;

  tailnetServe = pkgs.writeShellApplication {
    name = "cephalo-tailnet-serve";
    runtimeInputs = [
      config.services.tailscale.package
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      # Makes `tailscale serve` match the tailnet services that services.nix places on this node.
      # A marker in the state directory records that this unit owns the serve config, so a node
      # that never had tailnet services keeps whatever it has.
      marker=/var/lib/cephalo-tailnet-serve/managed
      # At boot tailscaled answers before it has the tailnet's state, and then refuses a serve config
      # ("netMap is nil"): wait until it is connected.
      wait_tailscaled() {
        for _ in $(seq 60); do
          if tailscale status --json --peers=false 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null; then
            return 0
          fi
          sleep 1
        done
        echo "tailscaled is not connected after 60 seconds" >&2
        return 1
      }
    ''
    + (
      if tailnetPorts == [ ] && httpsServices == [ ] then
        ''
          if [[ -e "$marker" ]]; then
            wait_tailscaled
            tailscale serve reset
            rm -f "$marker"
          fi
        ''
      else
        ''
          wait_tailscaled
          tailscale serve reset
          ${concatStringsSep "\n" (
            map (
              { port, proxyProtocol }:
              "tailscale serve --bg ${optionalString proxyProtocol "--proxy-protocol=1 "}--tcp=${toString port} tcp://127.0.0.1:${toString port}"
            ) tailnetPorts
          )}
          ${concatStringsSep "\n" (concatMap serveHttps httpsServices)}
          touch "$marker"
        ''
    );
  };

  # ---- health ----
  healthCheck =
    s:
    if s.kind == "static" then
      let
        d = builtins.head s.expose.domains;
      in
      "check ${s.name} curl -skf -o /dev/null --resolve ${d}:443:127.0.0.1 https://${d}${s.healthPath}"
    else
      "check ${s.name} curl -sf -o /dev/null http://127.0.0.1:${toString s.port}${s.healthPath}";

  health = pkgs.writeShellApplication {
    name = "cephalo-health";
    runtimeInputs = [ pkgs.curl ];
    text = ''
      # Checks every hosted service on this node. Called by the pull agent's health check (cephalo-node-health) after each change.
      failed=0
      # shellcheck disable=SC2329 # unused on a node without services
      check() {
        local name="$1"
        shift
        if "$@"; then echo "  ok      $name"; else echo "  FAILED  $name"; failed=1; fi
      }
      ${concatStringsSep "\n" (map healthCheck list)}
      exit "$failed"
    '';
  };
in
{
  options.cephalo.tailnet.domain = mkOption {
    type = types.str;
    default = "tail94370b.ts.net";
    description = "The tailnet's MagicDNS suffix, for the URLs of tailnet services.";
  };

  options.cephalo.tailnet.extraPorts = mkOption {
    type = types.listOf types.port;
    default = [ ];
    description = "Ports of this node's own infrastructure (not hosted services) that `tailscale serve --tcp` publishes from 127.0.0.1 on the tailnet. The tailnet policy decides who reaches them.";
  };

  options.cephalo.edge = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "This node is the public edge: it may serve public services on 80 and 443.";
    };
    certs = mkOption {
      type = types.enum [
        "seeded"
        "acme"
      ];
      default = "acme";
      description = ''
        Where the TLS certificates come from. "seeded": files in /var/lib/cephalo-certs/<domain>,
        copied at install, used until DNS points here. "acme": Let's Encrypt through HTTP-01.
      '';
    };
  };

  config = {
    assertions = checks;

    environment.systemPackages = [ health ];
    environment.etc."cephalo/services.json".text = builtins.toJSON (
      map (s: {
        inherit (s) name kind port;
        domains = s.expose.domains;
        url =
          if s.httpsPorts != [ ] && s.expose.level != "none" then
            "https://${host}.${cfg.tailnet.domain}/"
          else if s.expose.level == "tailnet" then
            tailnetUrl s
          else if s.expose.domains != [ ] then
            "https://${builtins.head s.expose.domains}/"
          else
            null;
        health = s.healthPath;
        backup = s.def.state.backup or false;
      }) list
    );

    services.nginx = mkIf (vhostServices != [ ]) {
      enable = true;
      recommendedTlsSettings = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      virtualHosts = builtins.listToAttrs (concatMap (s: map (vhost s) s.expose.domains) vhostServices);
    };

    security.acme = mkIf (cfg.edge.enable && cfg.edge.certs == "acme") {
      acceptTerms = true;
      defaults.email = "acme@nikopoulos.xyz";
    };

    networking.firewall.allowedTCPPorts = mkIf cfg.edge.enable [
      80
      443
    ];
    networking.firewall.extraCommands = concatStringsSep "\n" (map confine confined);

    users.users = builtins.listToAttrs (
      map (
        s:
        nameValuePair s.name {
          isSystemUser = true;
          group = s.name;
          description = "service ${s.name}";
        }
      ) confined
    );
    users.groups = builtins.listToAttrs (map (s: nameValuePair s.name { }) confined);

    virtualisation.podman.enable = mkIf (containers != [ ]) true;
    virtualisation.oci-containers = mkIf (containers != [ ]) {
      backend = "podman";
      containers = builtins.listToAttrs (map (s: nameValuePair s.name (container s)) containers);
    };

    systemd.services = builtins.listToAttrs (map (s: nameValuePair s.name (execService s)) execs) // {
      cephalo-tailnet-serve = {
        description = "tailscale serve for the tailnet services on this node";
        wantedBy = [ "multi-user.target" ];
        after = [
          "tailscaled.service"
          "network-online.target"
        ];
        wants = [
          "tailscaled.service"
          "network-online.target"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # Booted without a network: try again until there is one.
          Restart = "on-failure";
          RestartSec = 30;
          StateDirectory = "cephalo-tailnet-serve";
          # The script holds the list of services: a change to the list restarts this unit.
          ExecStart = lib.getExe tailnetServe;
        };
      };
    };

    systemd.tmpfiles.rules =
      concatMap stateRules containers
      # Copied certificates: readable by nginx, which does not run as root.
      ++ optionals (cfg.edge.enable && cfg.edge.certs == "seeded") [
        "Z /var/lib/cephalo-certs 0750 root nginx -"
      ];

    sops.secrets = builtins.listToAttrs (
      concatMap (
        s:
        map (
          secret:
          nameValuePair "${s.name}/${secret}" {
            sopsFile = ../secrets + "/${host}/${s.name}.yaml";
            key = secret;
          }
        ) (attrValues (secretEnvOf s))
      ) usesSecrets
    );
    sops.templates = builtins.listToAttrs (
      map (
        s:
        nameValuePair "${s.name}.env" {
          content = concatStringsSep "\n" (
            mapAttrsToList (env: secret: "${env}=${config.sops.placeholder."${s.name}/${secret}"}") (
              secretEnvOf s
            )
          );
          restartUnits = [ (unitOf s) ];
        }
      ) usesSecrets
    );
  };
}
