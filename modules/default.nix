# Everything every node runs: base settings, access (users, sudo, Tailscale SSH), the service layer,
# the binary cache (server on nautilus only) and the pull agent. Servers add server.nix; the VM lockout
# test imports both.
{ ... }:
{
  imports = [
    ./base.nix
    ./access.nix
    ./services.nix
    ./cache.nix
    ./pull.nix
    ../security/overrides.nix # CVE fixes from nixos-unstable (docs/cve.md)
  ];
}
