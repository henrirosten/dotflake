# Loopback llama-server for a model profile, on the nixpkgs llama-cpp service.
# Importers set services.llama-cpp.settings.model.
{
  profile,
  port,
}:
{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  services.llama-cpp = {
    enable = true;
    # From nixpkgs-master until nixos-unstable has llama.cpp >= 1.1.1 (see flake.nix).
    package = inputs.nixpkgs-master.legacyPackages.${pkgs.stdenv.hostPlatform.system}.llama-cpp;
    # null values are left out of the command line.
    settings = {
      inherit port;
      host = "127.0.0.1";
      alias = lib.toLower profile.name;
      ctx-size = profile.contextSize;
      parallel = 1;
      offline = true;
      no-ui = true;
      no-agent = true;
      cors-origins = "localhost";
      no-cors-credentials = true;
      jinja = true;
      reasoning = "off";
      inherit (profile) threads;
      threads-batch = if profile.threadsBatch != null then profile.threadsBatch else profile.threads;
    }
    // profile.serverSettings;
  };

  systemd.services.llama-cpp.serviceConfig = {
    # nixpkgs keeps devices for GPU offload; these profiles run on the CPU.
    PrivateDevices = lib.mkForce true;
    IPAddressDeny = "any";
    IPAddressAllow = "localhost";
    MemoryMax = profile.memoryMax;
    RestartSec = lib.mkForce 5;
  }
  // lib.optionalAttrs (profile.memorySwapMax != null) {
    MemorySwapMax = profile.memorySwapMax;
  };
}
