# User configuration for hrosten
let
  user = {
    name = "Henri Rosten";
    username = "hrosten";
    homedir = "/home/hrosten";
    email = "henri.rosten@unikie.com";
    keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHFuB+uEjhoSdakwiKLD3TbNpbjnlXerEfZQbtRgvdSz"
    ];
  };
in
{
  inherit user;

  # The system user and their Home Manager profile. Hosts add host-specific
  # Home Manager modules through home-manager.users.<username>.imports.
  nixosModule =
    {
      inputs,
      outputs,
      pkgs,
      stateVersion,
      ...
    }:
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      users.users."${user.username}" = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
          "networkmanager"
        ];
        initialPassword = "changemeonfirstlogin";
        home = user.homedir;
        shell = pkgs.bash;
        openssh.authorizedKeys.keys = user.keys;
      };

      home-manager = {
        # Reuse the system nixpkgs (allowUnfree from common-nix) instead of
        # evaluating a second instance per user.
        useGlobalPkgs = true;
        extraSpecialArgs = {
          inherit
            inputs
            outputs
            stateVersion
            ;
        };
        users.${user.username}.imports = [ ./home.nix ];
      };
    };
}
