# Placement and grants: which node runs each hosted service, and what it may use.
# A service repository (a flake input) defines the service; this file is the only place that
# gives it a node, a port, domains, secrets and route targets. Design: docs/authorization.md.
#
#   source    the flake input that defines the service (cephalo.services.<name>)
#   node      the host that runs it
#   port      127.0.0.1 port on that node (containers)
#   grant     the most the definition may ask for; `check` fails on anything more
#   autoMerge false: version bumps of this service wait for the owner
#   tailnetName  for tailnet services: the Tailscale Service svc:<tailnetName>, reached at
#             http://<tailnetName>.<tailnet>.ts.net/ (default: the service name). Needs its entry in
#             tailscale/policy.hujson (scripts/tailnet-services.sh check)
{ inputs }:
{
  karin-ink = {
    source = inputs.karin-ink;
    node = "bigfin";
    grant = {
      expose = "public";
      domains = [ "karin.ink" ];
      routesTo = [ "karin-ink-directus" ];
    };
    autoMerge = true;
  };

  karin-ink-directus = {
    source = inputs.karin-ink;
    node = "bigfin";
    port = 8055;
    grant.secrets = [
      "key"
      "secret"
      "admin-email"
      "admin-password"
      "smtp-password"
    ];
    autoMerge = true;
  };

  wedding = {
    source = inputs.wedding;
    node = "bigfin";
    grant = {
      expose = "public";
      domains = [ "peterandveronicafor.life" ];
    };
    autoMerge = true;
  };

  nikopoulos-xyz = {
    source = inputs.nikopoulos-xyz;
    node = "bigfin";
    grant = {
      expose = "public";
      domains = [ "nikopoulos.xyz" ];
    };
    autoMerge = true;
  };

  freshrss = {
    source = inputs.freshrss;
    node = "bigfin";
    port = 8001;
    grant = {
      expose = "public";
      domains = [ "rss.nikopoulos.xyz" ];
    };
    autoMerge = true;
  };

  # Demo: proves that a push to its repository deploys itself.
  cephalo-hello = {
    source = inputs.cephalo-hello;
    node = "bigfin";
    grant = {
      expose = "public";
      domains = [ "hello.nikopoulos.xyz" ];
    };
    autoMerge = true;
  };

  # The architecture map of cephalo net and the change log of this repository, for the tailnet only.
  cephalo-map = {
    source = inputs.cephalo-map;
    node = "cuttlefish";
    port = 8070;
    grant.expose = "tailnet";
    tailnetName = "map"; # http://map.tail94370b.ts.net/
    autoMerge = true;
  };

  # One OpenRouter endpoint for the tailnet: adds the shared key, so devices need none.
  # Your devices and the servers reach it; the edge and CI do not (tailscale/policy.hujson).
  openrouter-proxy = {
    source = inputs.openrouter-proxy;
    node = "nautilus";
    port = 8090;
    grant = {
      expose = "tailnet";
      secrets = [ "api-key" ];
    };
    tailnetName = "openrouter"; # http://openrouter.tail94370b.ts.net/api/v1
    autoMerge = true;
  };
}
