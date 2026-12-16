# The home servers (cuttlefish, nautilus): NVIDIA GPU, Ollama, and peter's user environment
# with Claude Code remote control. Not on the public edge.
{ ... }:
{
  imports = [
    ./gpu.nix
    ./ollama.nix
    ./user.nix
  ];
}
