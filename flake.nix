{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # llama.cpp >= 1.1.1 for Qwen 4; drop once nixos-unstable has it. Pinned to a
    # tested master commit so automatic flake updates leave it alone.
    nixpkgs-master.url = "github:nixos/nixpkgs/9b74401155f4a209fdf39f411b3df5fd80e1d3a3";

    git-hooks-nix = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      url = "github:nixos/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:Mic92/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sbomnix = {
      url = "github:tiiuae/sbomnix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Keep the upstream nixpkgs pin to use the dependency versions tested in CI.
    llm-agents.url = "github:numtide/llm-agents.nix";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ self, ... }:
    let
      inherit (self) outputs;

      stateVersion = "23.11";
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      defaultSystem = "x86_64-linux";
      forAllSystems = inputs.nixpkgs.lib.genAttrs systems;
      mkPkgs = system: inputs.nixpkgs.legacyPackages.${system};

      moduleOutputs = {
        nixosModules = import ./modules/nixos;
        homeModules = import ./modules/home;
      };

      specialArgs = {
        inherit
          inputs
          outputs
          stateVersion
          ;
      };

      mkPreCommitCheck = import ./flake/pre-commit-check.nix {
        inherit
          inputs
          self
          ;
      };

      nixosConfigurations = import ./flake/nixos-configurations.nix {
        inherit
          inputs
          specialArgs
          ;
      };

      # Standalone home-manager configuration entrypoint
      # Available through 'home-manager switch --flake .#hrosten'
      # Cross-system entries are also exported as:
      # - hrosten-x86_64-linux
      # - hrosten-aarch64-linux
      homeConfigurations = import ./flake/home-configurations.nix {
        inherit
          inputs
          systems
          defaultSystem
          mkPkgs
          specialArgs
          ;
      };

      apps = import ./flake/apps-vm.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          nixosConfigurations
          ;
      };

      packages = import ./flake/packages.nix {
        inherit
          forAllSystems
          mkPkgs
          agentVms
          localAgentVms
          nocturnLocalAgentVms
          nocturnRemoteAgentVms
          ;
        agentSystem = nixosConfigurations.generic.pkgs.stdenv.hostPlatform.system;
      };

      agentVms = import ./flake/apps-vm.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          nixosConfigurations
          ;
        agentMode = true;
        guestPackages = packages;
      };

      localAgentVms = import ./flake/apps-vm.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          nixosConfigurations
          ;
        agentMode = true;
        backend = "local";
        guestPackages = packages;
      };

      nocturnLocalAgentVms = import ./flake/apps-vm.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          nixosConfigurations
          ;
        agentMode = true;
        backend = "local";
        localProfile = (import ./flake/local-model-profiles.nix).nocturn;
        guestPackages = packages;
      };

      nocturnRemoteAgentVms = import ./flake/apps-vm.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          nixosConfigurations
          ;
        agentMode = true;
        backend = "remote";
        localProfile = (import ./flake/local-model-profiles.nix).nocturn;
        guestPackages = packages;
      };

      checks = import ./flake/checks.nix {
        inherit
          inputs
          forAllSystems
          mkPkgs
          mkPreCommitCheck
          defaultSystem
          stateVersion
          packages
          ;
        moduleOutputs = moduleOutputs;
      };

      formatter = import ./flake/formatter.nix {
        inherit
          forAllSystems
          mkPkgs
          checks
          ;
      };

      devShells = import ./flake/dev-shells.nix {
        inherit
          forAllSystems
          mkPkgs
          checks
          ;
      };
    in
    {
      inherit (moduleOutputs)
        nixosModules
        homeModules
        ;

      inherit
        homeConfigurations
        nixosConfigurations
        apps
        packages
        formatter
        checks
        devShells
        ;
    };
}
