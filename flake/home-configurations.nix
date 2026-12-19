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
        modules = [ ../users/hrosten/home.nix ];
      };
    }) systems
  );
in
perSystem // { hrosten = perSystem."hrosten-${defaultSystem}"; }
