# Placement and grants: which node runs each hosted service, and what it may use.
# A service repository (a flake input) defines the service; this file is the only place that
# gives it a node, a port, domains, secrets and route targets. Design: docs/authorization.md.
#
#   source    the flake input that defines the service (cephalo.services.<name>)
#   node      the host that runs it
#   port      127.0.0.1 port on that node (containers)
#   grant     the most the definition may ask for; `check` fails on anything more
#   autoMerge false: version bumps of this service wait for the owner
#   dnsName   for tailnet services: reached at http://<dnsName>.cephalo.nikopoulos.xyz:<port>/ (default:
#             the service name), an A record to the node's Tailscale IP. Its entry in
#             digitalocean/services.auto.tfvars.json is checked by scripts/tailnet-dns.sh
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
    node = "nautilus"; # moved from cuttlefish (offline since 2026-12-18)
    port = 8070;
    grant.expose = "tailnet";
    dnsName = "map"; # http://map.cephalo.nikopoulos.xyz:8070/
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
    dnsName = "openrouter"; # http://openrouter.cephalo.nikopoulos.xyz:8090/api/v1
    autoMerge = true;
  };

  # OpenClaw: a personal agent on OpenRouter models through openrouter-proxy, tailnet only. Upstream's
  # official image (kind container, pinned by digest in cephalo-net/openclaw); the flake makes its config.
  openclaw = {
    source = inputs.openclaw;
    node = "nautilus";
    port = 18789;
    grant = {
      expose = "tailnet";
      secrets = [ "gateway-token" ];
    };
    dnsName = "openclaw"; # http://openclaw.cephalo.nikopoulos.xyz:18789/
    autoMerge = true;
  };
}
