{ inputs, specialArgs }:
inputs.nixpkgs.lib.genAttrs
  [
    "generic"
    "x1"
    "t480"
    "t14s"
    "nocturn"
  ]
  (
    host:
    inputs.nixpkgs.lib.nixosSystem {
      inherit specialArgs;
      modules = [ ../hosts/${host}/configuration.nix ];
    }
  )
