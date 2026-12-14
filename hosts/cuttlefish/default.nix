{ ... }:
{
  imports = [
    ./hardware.nix
    ./disk.nix
    ../common/boot.nix
    ../../modules
  ];

  networking.hostName = "cuttlefish";
  system.stateVersion = "26.11";

  # Wi-Fi only for now (USB adapter, no ethernet cable). NetworkManager keeps
  # connection profiles (and their passwords) in /etc/NetworkManager/system-connections
  # on the machine, not in git. Same setup as nautilus.
  networking.networkmanager.enable = true;
}
