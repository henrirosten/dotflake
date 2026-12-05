# Host VM apps (docs/vm-apps.md): X11 forwarding over SSH, read-only host
# directory shares from `--share-dir`, and VPN secrets found in those shares.
{
  lib,
  pkgs,
  ...
}:
let
  inherit (import ../../../users/hrosten/hrosten.nix) user;
  inherit (user) username;
  homeDir = user.homedir;
in
{
  services.openssh.settings.X11Forwarding = lib.mkForce true;
  programs.ssh.setXAuthLocation = lib.mkForce true;
  systemd.tmpfiles.rules = [
    "d /mnt/host-share 0755 ${username} users -"
  ];
  systemd.services.host-share-mount = {
    description = "Mount optional host shares at /mnt/host-share";
    after = [ "local-fs.target" ];
    wants = [ "local-fs.target" ];
    before = [ "getty.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      share_root=/mnt/host-share
      share_state_dir=/run/vm-host-shares
      share_list="$share_state_dir/paths"
      mounted_any=0

      ${pkgs.coreutils}/bin/mkdir -p "$share_root" "$share_state_dir"
      ${pkgs.coreutils}/bin/rm -f "$share_list"

      for tag in /sys/bus/virtio/drivers/9pnet_virtio/virtio*/mount_tag; do
        [ -r "$tag" ] || continue

        tag_name="$(${pkgs.coreutils}/bin/cat "$tag")"
        case "$tag_name" in
          host-share)
            mount_path="$share_root"
            ;;
          host-share-*)
            share_name="''${tag_name#host-share-}"
            mount_path="$share_root/$share_name"
            ${pkgs.coreutils}/bin/mkdir -p "$mount_path"
            ;;
          *)
            continue
            ;;
        esac

        if ! ${pkgs.util-linux}/bin/mountpoint -q "$mount_path"; then
          ${pkgs.util-linux}/bin/mount -t 9p \
            -o trans=virtio,version=9p2000.L,ro,msize=104857600,nosuid,nodev \
            "$tag_name" "$mount_path"
        fi

        printf '%s\n' "$mount_path" >> "$share_list"
        mounted_any=1
      done

      if [ "$mounted_any" -eq 0 ]; then
        ${pkgs.coreutils}/bin/rm -f "$share_list"
      fi
    '';
  };
  systemd.services."home-manager-${username}" = {
    after = [ "host-share-mount.service" ];
    wants = [ "host-share-mount.service" ];
  };
  environment.loginShellInit = lib.mkAfter ''
    if [ "$USER" = "${username}" ] && [ -z "''${SSH_CONNECTION:-}" ]; then
      tty_path="$(tty 2>/dev/null || true)"
      share_list=/run/vm-host-shares/paths
      case "$tty_path" in
        /dev/tty1|/dev/ttyS0)
          if [ -s "$share_list" ]; then
            echo "Host-shared directories:"
            while IFS= read -r share_path; do
              [ -n "$share_path" ] || continue
              echo "  $share_path"
            done < "$share_list"
          fi
          ;;
      esac
    fi
  '';
  home-manager.users.${username} =
    { lib, ... }:
    {
      home.activation.linkSharedVpnSecrets = lib.hm.dag.entryBetween [ "sops-nix" ] [ "writeBoundary" ] ''
        share_root=/mnt/host-share
        share_list=/run/vm-host-shares/paths
        share_paths=()

        cleanup_shared_link() {
          target="$1"
          [ -L "$target" ] || return 0

          link_target="$(${pkgs.coreutils}/bin/readlink "$target" || true)"
          case "$link_target" in
            "$share_root" | "$share_root"/*)
              ${pkgs.coreutils}/bin/rm -f "$target"
              ;;
          esac
        }

        if [ -r "$share_list" ]; then
          mapfile -t share_paths < "$share_list"
        elif ${pkgs.util-linux}/bin/mountpoint -q "$share_root"; then
          share_paths=("$share_root")
        fi

        if [ "''${#share_paths[@]}" -eq 0 ]; then
          cleanup_shared_link "${homeDir}/.config/dotflake/secrets/vpn.yaml"
          cleanup_shared_link "${homeDir}/.config/sops/age/keys.txt"
          exit 0
        fi

        link_if_shared() {
          target="$1"
          shift
          source_path=""
          for share_path in "''${share_paths[@]}"; do
            for relative_path in "$@"; do
              candidate="$share_path/$relative_path"
              if [ -f "$candidate" ]; then
                source_path="$candidate"
                break 2
              fi
            done
          done

          if [ -z "$source_path" ]; then
            cleanup_shared_link "$target"
            return 0
          fi

          target_dir="$(${pkgs.coreutils}/bin/dirname "$target")"
          ${pkgs.coreutils}/bin/mkdir -p "$target_dir"

          if [ -e "$target" ] && [ ! -L "$target" ]; then
            return 0
          fi

          ${pkgs.coreutils}/bin/ln -snf "$source_path" "$target"
        }

        link_if_shared \
          "${homeDir}/.config/dotflake/secrets/vpn.yaml" \
          "vpn.yaml" \
          "dotflake/secrets/vpn.yaml" \
          ".config/dotflake/secrets/vpn.yaml"

        link_if_shared \
          "${homeDir}/.config/sops/age/keys.txt" \
          "keys.txt" \
          "sops/age/keys.txt" \
          ".config/sops/age/keys.txt"
      '';
    };
}
