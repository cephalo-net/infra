{ config, pkgs, ... }:
let
  gpu = config.cephalo.gpu;
in
{
  services.ollama = {
    enable = true;
    host = "127.0.0.1";
    package =
      if !gpu.enable then
        pkgs.ollama
      else if gpu.generation == "pascal" then
        pkgs.ollama-vulkan # CUDA 13 does not support Pascal
      else
        pkgs.ollama-cuda;
  };
}
