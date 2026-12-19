# The QEMU VM of a NixOS configuration, for the host VM apps (apps-vm.nix)
# and, with agentMode, for the agent VM launchers (packages.nix).
{
  nixosConfig,
  cores,
  ramGb,
  diskGb,
  # Agent VMs bring their guest modules instead of the VM app module.
  agentMode ? false,
  modules ? [ ],
}:
let
  inherit ((import ../users/hrosten/hrosten.nix).user) username;
in
(nixosConfig.extendModules {
  modules = [
    (
      { lib, ... }:
      {
        virtualisation.vmVariant = {
          virtualisation = {
            graphics = lib.mkForce (!agentMode);
            cores = lib.mkForce cores;
            memorySize = lib.mkForce (ramGb * 1024);
            diskSize = lib.mkForce (diskGb * 1024);
            writableStore = lib.mkForce true;
            useNixStoreImage = lib.mkForce false;
            mountHostNixStore = lib.mkForce true;
            writableStoreUseTmpfs = lib.mkForce false;
            restrictNetwork = lib.mkForce false;
            forwardPorts = lib.optionals (!agentMode) [
              {
                from = "host";
                host.address = "127.0.0.1";
                host.port = 2222;
                guest.port = 22;
              }
            ];
            qemu.consoles = lib.mkForce [ "ttyS0,115200n8" ];
            # In-process 9p needs no shared-memory backend.
            qemu.enableSharedMemory = lib.mkForce false;
            qemu.options = lib.mkAfter (
              lib.optionals (!agentMode) [
                "-display none"
                "-serial mon:stdio"
              ]
              ++ [
                "-device virtio-balloon"
                "-enable-kvm"
                # Ask QEMU to self-restrict host-side capabilities.
                "-sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny"
                # Unprivileged virtiofsd retains inode descriptors and can
                # exhaust its guest FD budget. QEMU's 9p server reclaims FDs.
                "-virtfs local,path=${builtins.storeDir},mount_tag=nix-store,security_model=none,readonly=on"
              ]
            );
            sharedDirectories = lib.mkForce { };
            fileSystems = {
              "/nix/.ro-store" = {
                device = "nix-store";
                fsType = "9p";
                neededForBoot = true;
                options = [
                  "trans=virtio"
                  "version=9p2000.L"
                  "msize=524288"
                  "cache=loose"
                  "ro"
                ];
              };
            };
          };
        };
        services.getty.autologinUser = lib.mkForce username;
        # The VM runs with `-display none` so tty1 is unused. Disable its
        # autovt to avoid a lastlog2.db lock race with the ttyS0 autologin.
        systemd.services."autovt@tty1".enable = lib.mkForce false;
        # Keep VM boot logs deterministic for CI/smoke runs: auditd emits
        # spurious startup errors in these ephemeral QEMU guests and we do
        # not rely on kernel audit trails inside test VMs.
        security.audit.enable = lib.mkForce false;
        security.auditd.enable = lib.mkForce false;
        # Laptop-oriented throttling service can fail in QEMU guests and
        # cause degraded boot state; keep it disabled in VM variants.
        services.throttled.enable = lib.mkForce false;
        security.sudo.wheelNeedsPassword = lib.mkForce false;
        # Disable systemd-ssh-generator auto sockets to avoid AF_VSOCK probe errors in VM logs.
        boot.kernelParams = lib.mkAfter [ "systemd.ssh_auto=0" ];
        # The hosts' min-free (20 GiB) exceeds the 8 GiB host-app VM disks,
        # so builds there would keep collecting garbage; use VM-sized
        # thresholds for the disk-backed writable store.
        nix.settings = {
          min-free = lib.mkForce (128 * 1024 * 1024);
          max-free = lib.mkForce (512 * 1024 * 1024);
        };
        home-manager.users.${username} = {
          programs.starship.settings = {
            format = lib.mkForce "\${custom.vm_indicator}$all";
            custom.vm_indicator = {
              when = true;
              command = "echo vm";
              format = "[[$output](bold yellow)]($style) ";
              style = "bold yellow";
            };
          };
        };
      }
    )
  ]
  ++ (if agentMode then [ ] else [ ../modules/nixos/vm/app.nix ])
  ++ modules;
}).config.virtualisation.vmVariant.system.build.vm
