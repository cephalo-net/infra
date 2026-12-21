# Who can reach a node and who can change it.
# No local user can become root: the pull agent (modules/pull.nix), a root service, activates systems.
{ ... }:
{
  users.mutableUsers = false;

  # Emergency access is root through Tailscale SSH in check mode. The console
  # password hash is a file you create at install; it is not in git.
  users.users.root.hashedPasswordFile = "/var/lib/secrets/root-password-hash";

  users.users.peter = {
    isNormalUser = true;
    extraGroups = [ "systemd-journal" ]; # read logs; no wheel, no sudo
    hashedPassword = "!"; # no password login; Tailscale SSH only
    linger = true;
  };

  services.tailscale = {
    enable = true;
    openFirewall = true;
    extraSetFlags = [ "--ssh" ];
    # First boot only: a one-time, pre-approved key tagged tag:server, written
    # here at install time (not in git). Once logged in, the file is not used.
    authKeyFile = "/var/lib/secrets/tailscale-authkey";
    extraUpFlags = [ "--ssh" ];
  };

  # Tailscale SSH replaces sshd; nothing listens on the LAN.
  services.openssh.enable = false;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
  };
}
