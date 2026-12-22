# bigfin: the public edge, a DigitalOcean droplet (s-1vcpu-2gb, nyc1). Runs the public hosted
# services that services.nix places here, behind nginx. Created by digitalocean/bigfin.tf,
# installed once with nixos-anywhere (SETUP.md), then deployed like every node.
{ modulesPath, ... }:
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ./disk.nix
    ./network.nix
    ../../modules
  ];

  networking.hostName = "bigfin";
  system.stateVersion = "26.11";

  # DigitalOcean boots with legacy BIOS: GRUB on the disk (disko sets the device).
  boot.loader.grub.enable = true;
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_scsi"
    "virtio_blk"
    "ahci"
    "sd_mod"
  ];
  boot.kernelParams = [
    "panic=10"
    "console=ttyS0"
  ];
  boot.kernel.sysctl."kernel.panic_on_oops" = 1;

  # 2 GB of memory: compressed swap in RAM for peaks (Directus start, image pulls).
  zramSwap.enable = true;

  # The pull agent deploys bigfin (docs/deployment.md, cutover step 1). It is the canary for the edge.
  cephalo.pull.mode = "apply";

  cephalo.edge = {
    enable = true;
    # Let's Encrypt (HTTP-01). The certificates copied from the karin droplet served the move.
    certs = "acme";
  };

  # The host's own age key, made at install; it never leaves the host (docs/secret-layer.md).
  # The cache read key, encrypted to bigfin's own key (modules/cache.nix).
  cephalo.cache.credentialsFile = ../../secrets/bigfin/nix-cache.yaml;
  sops.age.keyFile = "/var/lib/sops-nix/key.txt";
  sops.age.sshKeyPaths = [ ];
  sops.gnupg.sshKeyPaths = [ ];

  users.motd = "bigfin: cephalo-net public edge. Configured by github.com/cephalo-net/infra, deployed through the merge queue.";
}
