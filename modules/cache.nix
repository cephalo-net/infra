# The binary cache (docs/deployment.md): the private DigitalOcean Spaces bucket `cephalo-nix-cache`
# (nyc3). No cache server runs anywhere: every node's Nix daemon substitutes from the bucket directly,
# and CI pushes to it with `nix copy` (scripts/build-push.sh). A node that is down therefore blocks
# neither merges nor the other nodes.
#
# Trust comes from signatures, not from the bucket: CI signs every path with the key
# `cephalo-nix-cache-1` (private half only in the GitHub environment `deploy`), and nodes trust only
# its public half. The bucket's read key (sops) lets a node read; it cannot write.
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
    url = lib.mkOption {
      type = lib.types.str;
      # Spaces speaks the S3 API; the region is required by the client but not used.
      default = "s3://cephalo-nix-cache?endpoint=nyc3.digitaloceanspaces.com&region=us-east-1";
      description = "The cache as a Nix store URL.";
    };
    publicKey = lib.mkOption {
      type = lib.types.str;
      # Made on 2026-12-21 (`nix key generate-secret`); the private half is the secret
      # NIX_CACHE_SIGNING_KEY of the GitHub environment `deploy`, and nowhere else.
      default = "cephalo-nix-cache-1:/zglBsP3/8quuf+qCJTLtOnFWjpaqnpX9bqI6/ozbhs=";
      description = "The public key that signs every path in the cache, trusted by every node.";
    };
    credentialsFile = lib.mkOption {
      type = lib.types.path;
      # The servers decrypt with the admin key; bigfin has its own copy, encrypted to its own key.
      default = ../secrets/servers/nix-cache.yaml;
      description = "sops file with `env`: AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY of the bucket's read key.";
    };
  };

  config = {
    # cache.nixos.org stays first; the cache holds only what is our own. A short timeout and fallback
    # keep builds going while Spaces cannot be reached.
    nix.settings = {
      extra-substituters = [ cfg.url ];
      extra-trusted-public-keys = [ cfg.publicKey ];
      connect-timeout = 5;
      fallback = true;
    };

    # The daemon does the substituting (the pull agent too, through nix-store --realise), so it gets
    # the read key. The "-" makes the file optional: without it the daemon still starts, it only
    # cannot read the cache (fallback builds), so a sops problem never takes Nix down on a node.
    sops.secrets."nix-cache/env" = {
      sopsFile = cfg.credentialsFile;
      key = "env";
      restartUnits = [ "nix-daemon.service" ];
    };
    # Only while the secret is defined: the VM lockout test empties sops.secrets.
    systemd.services.nix-daemon.serviceConfig.EnvironmentFile = lib.optional (
      config.sops.secrets ? "nix-cache/env"
    ) "-${config.sops.secrets."nix-cache/env".path}";
  };
}
