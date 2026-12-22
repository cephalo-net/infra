# Everything every node runs: base settings, access (users, sudo, Tailscale SSH), the service layer,
# the binary cache (server on nautilus only) the pull agent and ident (which service owns a connection). Servers add server.nix; the VM lockout
# test imports both.
{ ... }:
{
  imports = [
    ./base.nix
    ./access.nix
    ./services.nix
    ./cache.nix
    ./pull.nix
    ./ident.nix
    ../security/overrides.nix # CVE fixes from nixos-unstable (docs/cve.md)
  ];
}
