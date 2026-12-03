{
  forAllSystems,
  mkPkgs,
  agentVms ? { },
  localAgentVms ? { },
  nocturnLocalAgentVms ? { },
  nocturnRemoteAgentVms ? { },
  agentSystem ? null,
}:
forAllSystems (
  system:
  let
    pkgs = mkPkgs system;
    localProfiles = import ./local-model-profiles.nix;
    hostTools = [ pkgs.git ];
    guestTools = with pkgs; [
      git
      coreutils
      util-linux
      python3
    ];
    mkAgentLauncher =
      {
        name,
        vm,
        backend ? "cloud",
        localModelName ? localProfiles.laptop.name,
        defaultInstance ? if backend == "cloud" then "default" else backend,
        defaultCpus ? if backend == "cloud" then "2" else "4",
        defaultRamMb ? "8192",
      }:
      let
        replacements = {
          mktemp = "${pkgs.coreutils}/bin/mktemp";
          secretTool = "${pkgs.libsecret}/bin/secret-tool";
          qemuImg = "${pkgs.qemu}/bin/qemu-img";
          mkfsExt4 = "${pkgs.e2fsprogs}/bin/mkfs.ext4";
          vmRunner = "${vm}/bin/run-generic-vm";
          launcherName = name;
          inherit
            backend
            localModelName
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
          (import ./packages.nix { inherit forAllSystems mkPkgs; }).${system}.dotflake-agent
        ];
        text = builtins.replaceStrings (map (key: "@${key}@") (
          builtins.attrNames replacements
        )) (builtins.attrValues replacements) (builtins.readFile ../scripts/dotflake-vm.sh);
      };
  in
  {
    dotflake-agent = pkgs.runCommand "dotflake-agent" { } ''
      mkdir -p "$out/bin" "$out/lib"
      cp ${../scripts/agent-state.py} "$out/lib/dotflake_agent_state.py"
      substitute ${../scripts/dotflake-agent.py} "$out/bin/dotflake-agent" \
        --replace-fail '#!/usr/bin/env python3' '#!${pkgs.python3}/bin/python3' \
        --replace-fail '@git@' '${pkgs.git}/bin/git' \
        --replace-fail '@modulePath@' "$out/lib" \
        --replace-fail '@runtimePath@' '${pkgs.lib.makeBinPath hostTools}'
      chmod +x "$out/bin/dotflake-agent"
    '';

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
  }
  // pkgs.lib.optionalAttrs (system == agentSystem) {
    dotflake-agent-vm = agentVms.${system}.generic-vm;
    dotflake-vm = mkAgentLauncher {
      name = "dotflake-vm";
      vm = agentVms.${system}.generic-vm;
    };
    dotflake-local-vm = mkAgentLauncher {
      name = "dotflake-local-vm";
      vm = localAgentVms.${system}.generic-vm;
      backend = "local";
    };
    dotflake-local-vm-nocturn = mkAgentLauncher {
      name = "dotflake-local-vm-nocturn";
      vm = nocturnLocalAgentVms.${system}.generic-vm;
      backend = "local";
      localModelName = localProfiles.nocturn.name;
      defaultInstance = "local-nocturn";
      defaultCpus = "16";
      defaultRamMb = "45056";
    };
    dotflake-remote-vm-nocturn = mkAgentLauncher {
      name = "dotflake-remote-vm-nocturn";
      vm = nocturnRemoteAgentVms.${system}.generic-vm;
      backend = "remote";
      localModelName = localProfiles.nocturn.name;
      defaultInstance = "remote-nocturn";
    };
  }
)
