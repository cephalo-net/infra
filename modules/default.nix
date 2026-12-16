# Everything every node runs: base settings, access (users, sudo, Tailscale SSH) and the
# service layer. Servers add server.nix; the VM lockout test imports both.
{ ... }:
{
  imports = [
    ./base.nix
    ./access.nix
    ./services.nix
  ];
}
