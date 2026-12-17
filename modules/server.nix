# The home servers (cuttlefish, nautilus): NVIDIA GPU, Ollama, and peter's user environment
# with Claude Code remote control. Not on the public edge.
{ ... }:
{
  imports = [
    ./gpu.nix
    ./ollama.nix
    ./user.nix
  ];

  # Secrets: the servers decrypt with the owner's admin key, placed by the owner in peter's sops
  # config (also where agents and the sops CLI find it). The edge has its own key instead.
  sops.age.keyFile = "/home/peter/.config/sops/age/keys.txt";
  sops.age.sshKeyPaths = [ ];
  sops.gnupg.sshKeyPaths = [ ];

  # Encrypted to the admin key only: if a server's copy of the key is missing or wrong, the
  # activation fails and the trial rolls the server back.
  sops.secrets.admin-key-check.sopsFile = ../secrets/servers/admin-key-check.yaml;
  sops.secrets.admin-key-check.key = "check";
}
