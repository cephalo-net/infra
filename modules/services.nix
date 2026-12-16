# Service layer: runs the hosted services that services.nix places on this node.
# Design: docs/service-layer.md (definitions) and docs/authorization.md (grants).
#
# A service repository exports plain data (`cephalo.services.<name>`) and packages.
# This module checks the definition against the grant in services.nix, then builds:
#   static     files served by nginx
#   container  a Podman container on 127.0.0.1:<port>, state in /var/lib/<name>
# plus nginx virtual hosts (public edge only), secrets through sops, and a health check.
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
      grant = {
        expose = "none";
        domains = [ ];
        secrets = [ ];
        routesTo = [ ];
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
  filter = builtins.filter;
  vhostServices = filter (s: s.expose.domains != [ ]) list;
  usesSecrets = filter (s: s.container.secretEnv != { }) containers;

  validPath = p: builtins.match "^(= |~ |~\\* |\\^~ )?[^;{}\"'\\\\]+$" p != null;

  # ---- Grant checks: a definition may use only what its grant allows. ----
  checks = concatMap (
    s:
    let
      routeTargets = map (r: r.to) s.expose.routes;
      secretNames = attrValues s.container.secretEnv;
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
          "container"
        ];
        message = m "kind must be static or container, not ${toString s.kind}";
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
        assertion = s.expose.level != "tailnet";
        message = m "tailnet exposure is not built yet";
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
      # Checks every hosted service on this node. Called by scripts/health.sh during each trial.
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

    virtualisation.podman.enable = mkIf (containers != [ ]) true;
    virtualisation.oci-containers = mkIf (containers != [ ]) {
      backend = "podman";
      containers = builtins.listToAttrs (map (s: nameValuePair s.name (container s)) containers);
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
        ) (attrValues s.container.secretEnv)
      ) usesSecrets
    );
    sops.templates = builtins.listToAttrs (
      map (
        s:
        nameValuePair "${s.name}.env" {
          content = concatStringsSep "\n" (
            mapAttrsToList (
              env: secret: "${env}=${config.sops.placeholder."${s.name}/${secret}"}"
            ) s.container.secretEnv
          );
          restartUnits = [ "podman-${s.name}.service" ];
        }
      ) usesSecrets
    );
  };
}
