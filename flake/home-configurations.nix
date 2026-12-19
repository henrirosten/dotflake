{
  inputs,
  systems,
  defaultSystem,
  mkPkgs,
  specialArgs,
}:
let
  perSystem = builtins.listToAttrs (
    map (system: {
      name = "hrosten-${system}";
      value = inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = mkPkgs system;
        extraSpecialArgs = specialArgs;
        modules = [
          ../users/hrosten/home.nix
          # NixOS hosts share the system nixpkgs instead (useGlobalPkgs).
          { nixpkgs.config.allowUnfree = true; }
        ];
      };
    }) systems
  );
in
perSystem // { hrosten = perSystem."hrosten-${defaultSystem}"; }
