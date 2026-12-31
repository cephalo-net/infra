# Read-only: lists the BIOS settings Dell's SMBIOS interface exposes on nautilus, to learn
# whether SATA Operation (RAID On -> AHCI) can be changed without someone at the machine.
# The new M.2 NVMe drive stays hidden from Linux in Intel RST RAID mode (docs/storage.md).
# Read the result with `journalctl -u bios-tokens-dump`. Remove this file once read.
{ pkgs, ... }:
{
  systemd.services.bios-tokens-dump = {
    description = "List Dell BIOS tokens (read-only)";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = [
        "-${pkgs.libsmbios}/bin/smbios-sys-info"
        "-${pkgs.libsmbios}/bin/smbios-token-ctl --dump-tokens"
      ];
    };
  };
}
