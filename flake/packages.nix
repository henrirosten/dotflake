{
  inputs,
  forAllSystems,
  mkPkgs,
  nixosConfigurations,
}:
forAllSystems (
  system:
  let
    pkgs = mkPkgs system;
    inherit (pkgs) lib;
    inherit (import ../users/hrosten/hrosten.nix) user;
    localProfiles = import ./local-model-profiles.nix;
    # Agent VMs extend the generic host, so they exist only for its system.
    agentHost = nixosConfigurations.generic;
    agentSystem = agentHost.pkgs.stdenv.hostPlatform.system;
    dotflake-agent = pkgs.callPackage ./dotflake-agent.nix { };
    guestTools = with pkgs; [
      git
      coreutils
      util-linux
      python3
    ];
    dotflake-agent-guest = pkgs.symlinkJoin {
      name = "dotflake-agent-guest";
      paths =
        map
          (
            name:
            pkgs.writeShellApplication {
              inherit name;
              runtimeInputs = guestTools;
              text = builtins.readFile ../scripts/${name}.sh;
            }
          )
          [
            "agent-init"
            "agent-export"
            "agent-update"
          ];
    };
    # backend: cloud (hosted agents), local (in-VM model) or remote (host model over vsock).
    agentVm =
      {
        backend ? "cloud",
        profile ? localProfiles.laptop,
      }:
      import ./vm.nix {
        nixosConfig = agentHost;
        cores = if backend == "cloud" then 2 else 4;
        ramGb = 8;
        diskGb = 100;
        agentMode = true;
        modules = [
          {
            virtualisation.vmVariant = import ../modules/nixos/vm/agent.nix {
              inherit (user) username;
              homeDir = user.homedir;
              inherit backend;
              guestPackage = dotflake-agent-guest;
            };
          }
        ]
        ++ lib.optional (backend != "cloud") {
          virtualisation.vmVariant = import ../modules/nixos/vm/local-agent.nix {
            agentPackage = inputs.llm-agents.packages.${system}.pi;
            remote = backend == "remote";
            inherit profile;
          };
        };
      };
    # Shared by dotflake-agent-vm and dotflake-vm, so it is evaluated once.
    cloudVm = agentVm { };
    mkAgentLauncher =
      {
        name,
        backend ? "cloud",
        profile ? localProfiles.laptop,
        vm ? agentVm { inherit backend profile; },
        defaultInstance ? if backend == "cloud" then "default" else backend,
        defaultCpus ? if backend == "cloud" then "2" else "4",
        defaultRamMb ? "8192",
      }:
      let
        replacements = {
          mktemp = "${pkgs.coreutils}/bin/mktemp";
          secretTool = "${pkgs.libsecret}/bin/secret-tool";
          qemuImg = "${pkgs.qemu-utils}/bin/qemu-img";
          mkfsExt4 = "${pkgs.e2fsprogs}/bin/mkfs.ext4";
          vmRunner = "${vm}/bin/run-generic-vm";
          launcherName = name;
          localModelName = profile.name;
          inherit
            backend
            defaultInstance
            defaultCpus
            defaultRamMb
            ;
          upstreamPort = toString localProfiles.nocturn.hostPort;
          defaultNetwork = if backend == "cloud" then "online" else "offline";
          defaultExec = if backend == "cloud" then "" else "local-agent";
        };
      in
      pkgs.writeShellApplication {
        inherit name;
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.util-linux
          pkgs.jq
          pkgs.nix
          pkgs.passt
          pkgs.iproute2
          pkgs.socat
          dotflake-agent
        ];
        text = builtins.replaceStrings (map (key: "@${key}@") (
          builtins.attrNames replacements
        )) (builtins.attrValues replacements) (builtins.readFile ../scripts/dotflake-vm.sh);
      };
  in
  {
    inherit dotflake-agent dotflake-agent-guest;
  }
  // lib.optionalAttrs (system == agentSystem) {
    dotflake-agent-vm = cloudVm;
    dotflake-vm = mkAgentLauncher {
      name = "dotflake-vm";
      vm = cloudVm;
    };
    dotflake-local-vm = mkAgentLauncher {
      name = "dotflake-local-vm";
      backend = "local";
      defaultRamMb = "12288";
    };
    dotflake-local-vm-nocturn = mkAgentLauncher {
      name = "dotflake-local-vm-nocturn";
      backend = "local";
      profile = localProfiles.nocturn;
      defaultInstance = "local-nocturn";
      defaultCpus = "16";
      defaultRamMb = "45056";
    };
    dotflake-remote-vm-nocturn = mkAgentLauncher {
      name = "dotflake-remote-vm-nocturn";
      backend = "remote";
      profile = localProfiles.nocturn;
      defaultInstance = "remote-nocturn";
    };
  }
)
