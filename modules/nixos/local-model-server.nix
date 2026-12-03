# Serves the Nocturn model profile on host loopback from weights that
# `sudo dotflake-models sync` installs outside /nix/store.
{ pkgs, ... }:
let
  profile = (import ../../flake/local-model-profiles.nix).nocturn;
  inherit (profile.model) name url sha256;
  dir = "${profile.modelsDir}/${sha256}";
  model = "${dir}/${name}";
  dotflakeModels = pkgs.writeShellApplication {
    name = "dotflake-models";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
    ];
    text = ''
      dir="${dir}"
      model="${model}"
      partial="$dir/.${name}.partial"
      if [ "''${1:-}" != sync ] || [ "$#" -gt 2 ]; then
        echo "Usage: dotflake-models sync [FILE]" >&2
        echo "Download (or copy FILE), verify and install $model" >&2
        exit 2
      fi
      if [ -e "$model" ]; then
        echo "${sha256}  $model" | sha256sum --check
        exit
      fi
      install -d -m 0755 "$dir"
      if [ "$#" -eq 2 ]; then
        cp -- "$2" "$partial"
      else
        # An interrupted download leaves the partial file for the next run to resume.
        curl --fail --location --retry 3 --retry-all-errors --continue-at - \
          --output "$partial" "${url}"
      fi
      if ! echo "${sha256}  $partial" | sha256sum --check; then
        rm -f -- "$partial"
        exit 1
      fi
      chmod 0444 "$partial"
      sync -- "$partial"
      mv -- "$partial" "$model"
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
  systemd.services.llama-cpp.unitConfig.ConditionFileNotEmpty = model;
}
