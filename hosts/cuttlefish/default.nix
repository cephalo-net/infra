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
}
