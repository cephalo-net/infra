# nautilus: storage host (Alienware Aurora R7, i7-8700, GTX 1060 3 GB): backups, Nix cache, bulk data. docs/storage.md
# Used to rehearse installs and deploys before cuttlefish.
{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../common/boot.nix
    ../../modules
    ../../modules/server.nix
  ];

  networking.hostName = "nautilus";
  system.stateVersion = "26.11";

  cephalo.gpu.generation = "pascal";

  # The binary cache for every node (modules/cache.nix, docs/deployment.md).
  cephalo.cache.server = true;

  # The pull agent deploys nautilus (docs/deployment.md, cutover step 1). It is a canary: the merge queue
  # tries server changes here through candidate pointers.
  cephalo.pull.mode = "apply";

  # Shown at login. Proves a change reached the machine through the pipeline.
  users.motd = "nautilus: cephalo-net storage host. Configured by github.com/cephalo-net/infra, deployed through the merge queue.";

  # Wi-Fi only. NetworkManager keeps connection profiles (and their passwords)
  # in /etc/NetworkManager/system-connections on the machine, not in git.
  networking.networkmanager.enable = true;
}
