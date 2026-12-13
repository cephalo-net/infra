# nautilus: test machine (Alienware Aurora R7, i7-8700, GTX 1060 3 GB).
# Used to rehearse installs and deploys before cuttlefish.
{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../common/boot.nix
    ../../modules
  ];

  networking.hostName = "nautilus";
  system.stateVersion = "26.11";

  cephalo.gpu.generation = "pascal";

  # Wi-Fi only. NetworkManager keeps connection profiles (and their passwords)
  # in /etc/NetworkManager/system-connections on the machine, not in git.
  networking.networkmanager.enable = true;
}
