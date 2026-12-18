{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../common/boot.nix
    ../../modules
    ../../modules/server.nix
  ];

  networking.hostName = "cuttlefish";
  system.stateVersion = "26.11";

  # Shown at login. Proves a change reached the machine through the pipeline.
  users.motd = "cuttlefish: cephalo-net compute server. Configured by github.com/cephalo-net/infra, deployed through the merge queue.";

  # Wi-Fi only for now (USB adapter, no ethernet cable). NetworkManager keeps
  # connection profiles (and their passwords) in /etc/NetworkManager/system-connections
  # on the machine, not in git. Same setup as nautilus.
  networking.networkmanager.enable = true;

  # Models that Ollama pulls at start (a model is state in /var/lib/ollama, not Nix).
  # qwen3.5:9b fits in the RTX 3070's 8 GB: the cephalo-map cartographer uses it.
  services.ollama.loadModels = [ "qwen3.5:9b" ];
}
