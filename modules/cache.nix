# The binary cache (docs/deployment.md): attic on the node that sets cephalo.cache.server (nautilus).
# CI pushes every node's system to it; nodes copy their system from it. It listens on 127.0.0.1 and
# `tailscale serve --tcp` publishes the port on the tailnet, at cache.cephalo.nikopoulos.xyz:8100.
# Reading is public inside the tailnet (the policy decides who reaches the port); pushing needs a
# token made from the secret below (atticadm make-token), held only by the GitHub environment `deploy`.
{
  config,
  lib,
  ...
}:
let
  cfg = config.cephalo.cache;
in
{
  options.cephalo.cache = {
    server = lib.mkEnableOption "the attic binary cache on this node";
    port = lib.mkOption {
      type = lib.types.port;
      default = 8100;
      description = "Port of the cache, on 127.0.0.1 and on the tailnet.";
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "http://cache.cephalo.nikopoulos.xyz:${toString cfg.port}";
      description = "The cache's address on the tailnet (an A record to nautilus, digitalocean/).";
    };
    publicKey = lib.mkOption {
      type = lib.types.str;
      # Made by attic when the cache `cephalo` was created (2026-12-21); its private half is in
      # attic's database on nautilus.
      default = "cephalo:ZOAgn3ZpIdaesyNoYy4PSl9hP36nsOIK4eZfpSo7mUk=";
      description = "The public key of the cache `cephalo`, trusted by every node.";
    };
  };

  config = lib.mkMerge [
    {
      # Every node copies its system from the cache (docs/deployment.md). cache.nixos.org stays
      # first; the cache holds only what is our own. A short timeout keeps builds going while the
      # cache is unreachable.
      nix.settings = {
        extra-substituters = [ "${cfg.url}/cephalo" ];
        extra-trusted-public-keys = [ cfg.publicKey ];
        connect-timeout = 5;
        fallback = true;
      };
    }
    (lib.mkIf cfg.server {
      services.atticd = {
        enable = true;
        environmentFile = config.sops.templates."atticd.env".path;
        settings = {
          listen = "127.0.0.1:${toString cfg.port}";
          api-endpoint = "http://cache.cephalo.nikopoulos.xyz:${toString cfg.port}/";
          # Local storage in /var/lib/atticd and SQLite (the module's defaults). No retention period:
          # a node that was offline must still find its release when it returns.
          compression.type = "zstd";
          # No chunking: one object per NAR. Chunking writes a database row per 64 KiB chunk, and SQLite on
          # nautilus's slow disk ran out of connections under the first full push (2026-12-21).
          chunking = {
            nar-size-threshold = 0;
            min-size = 16384;
            avg-size = 65536;
            max-size = 262144;
          };
        };
      };

      # attic signs its tokens with this RSA key (base64 PEM). The cache's own signing key is made by
      # attic and kept in its database (decision log, 2026-12-21).
      sops.secrets."atticd/token-rs256" = {
        sopsFile = ../secrets/nautilus/atticd.yaml;
        key = "token-rs256";
      };
      sops.templates."atticd.env" = {
        content = "ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=${config.sops.placeholder."atticd/token-rs256"}";
        restartUnits = [ "atticd.service" ];
      };

      cephalo.tailnet.extraPorts = [ cfg.port ];
    })
  ];
}
