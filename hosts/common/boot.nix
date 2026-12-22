# Boot setup for the one-time boot used by reboot changes (the pull agent, modules/pull.nix).
{ ... }:
{
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 20;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  # A broken kernel must reboot by itself, so the one-time boot falls back
  # to the previous generation without a console visit.
  boot.kernelParams = [ "panic=10" ];
  boot.kernel.sysctl."kernel.panic_on_oops" = 1;

  # Hardware watchdog (iTCO_wdt on this board): a hung system reboots.
  systemd.settings.Manager = {
    RuntimeWatchdogSec = "30s";
    RebootWatchdogSec = "5min";
  };
}
