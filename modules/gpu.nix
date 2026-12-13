# NVIDIA GPU. Each host sets its card's generation; the VM test turns the GPU off.
#   cuttlefish: RTX 3070 (Ampere): open kernel module, current driver, CUDA.
#   nautilus:   GTX 1060 (Pascal): closed driver from the 580 branch, the last
#               branch that supports Pascal. CUDA 13 dropped Pascal, so Ollama
#               uses Vulkan there.
{ config, lib, ... }:
let
  cfg = config.cephalo.gpu;
  pascal = cfg.generation == "pascal";
in
{
  options.cephalo.gpu = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Use the NVIDIA GPU.";
    };
    generation = lib.mkOption {
      type = lib.types.enum [
        "turing-or-newer"
        "pascal"
      ];
      default = "turing-or-newer";
      description = "NVIDIA GPU generation. Sets the driver branch, the kernel module and the Ollama backend.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.xserver.videoDrivers = [ "nvidia" ];
    hardware.graphics.enable = true;
    hardware.nvidia = {
      open = !pascal; # the open kernel module needs Turing or newer
      modesetting.enable = true;
      nvidiaPersistenced = true;
      package =
        if pascal then
          config.boot.kernelPackages.nvidiaPackages.legacy_580
        else
          config.boot.kernelPackages.nvidiaPackages.stable;
    };
  };
}
