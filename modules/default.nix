# Everything every node runs: base settings, access (users, sudo, Tailscale SSH), the service layer
# and the binary cache (server on nautilus only). Servers add server.nix; the VM lockout test imports both.
{ ... }:
{
  imports = [
    ./base.nix
    ./access.nix
    ./services.nix
    ./cache.nix
  ];
}
