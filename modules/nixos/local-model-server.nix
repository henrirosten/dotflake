# Serves the Nocturn model profile on host loopback from weights that
# `sudo dotflake-models sync` installs outside /nix/store.
{ lib, pkgs, ... }:
let
  profile = (import ../../flake/local-model-profiles.nix).nocturn;
  files = [ profile.model ] ++ profile.extraModelFiles;
  # llama-server finds the parts of a split GGUF next to the first. Name the
  # directory after every part, so changing any part gives a new directory.
  dir = "${profile.modelsDir}/${
    builtins.hashString "sha256" (lib.concatMapStrings (file: file.sha256) files)
  }";
  model = "${dir}/${profile.model.name}";
  dotflakeModels = pkgs.writeShellApplication {
    name = "dotflake-models";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      dir="${dir}"
      if [ "''${1:-}" != sync ] || [ "$#" -gt 2 ]; then
        echo "Usage: dotflake-models sync [DIR]" >&2
        echo "Download (or copy from DIR), verify and install into $dir:" >&2
        printf '  %s\n' ${lib.escapeShellArgs (map (file: file.name) files)} >&2
        exit 2
      fi
      source=''${2:-}
      install -d -m 0755 "$dir"

      sync_file() {
        local name=$1 url=$2 sha256=$3
        local target="$dir/$name" partial="$dir/.$name.partial"
        if [ -e "$target" ]; then
          echo "$sha256  $target" | sha256sum --check
          return
        fi
        if [ -n "$source" ]; then
          cp -- "$source/$name" "$partial"
        else
          # An interrupted download leaves the partial file for the next run to resume.
          curl --fail --location --retry 3 --retry-all-errors --continue-at - \
            --output "$partial" "$url"
        fi
        if ! echo "$sha256  $partial" | sha256sum --check; then
          rm -f -- "$partial"
          exit 1
        fi
        chmod 0444 "$partial"
        sync -- "$partial"
        mv -- "$partial" "$target"
      }

      ${lib.concatMapStringsSep "\n" (
        file:
        "sync_file ${
          lib.escapeShellArgs [
            file.name
            file.url
            file.sha256
          ]
        }"
      ) files}
    '';
  };
in
{
  imports = [
    (import ../../flake/llama-server.nix {
      inherit profile;
      port = profile.hostPort;
    })
  ];

  environment.systemPackages = [ dotflakeModels ];

  services.llama-cpp.settings = {
    inherit model;
    # Unload the model after 15 idle minutes; the next request reloads it.
    sleep-idle-seconds = 900;
    # Relayed guests reach the whole API; /slots would show them other sessions' prompts.
    no-slots = true;
  };

  # Let deploys succeed before the weights are installed.
  systemd.services.llama-cpp.unitConfig.ConditionFileNotEmpty = map (
    file: "${dir}/${file.name}"
  ) files;
}
