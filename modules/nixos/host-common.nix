# Common host configuration shared between all NixOS machines
{
  lib,
  inputs,
  pkgs,
  ...
}:
{
  environment.systemPackages = [ pkgs.nmap ];

  # Record the flake revision in the deployed system so hosts can report
  # the exact dotflake build with:
  #   nixos-version --configuration-revision
  system.configurationRevision = toString (
    inputs.self.rev or inputs.self.dirtyRev or inputs.self.lastModified or "unknown"
  );

  boot.kernelPackages = pkgs.linuxPackages_latest;

  boot.loader = {
    systemd-boot.enable = lib.mkDefault true;
    systemd-boot.configurationLimit = lib.mkDefault 5;
    efi.canTouchEfiVariables = lib.mkDefault true;
  };

  # disable ssh askpass
  programs.ssh.askPassword = "";

  services.fwupd.enable = true;
}
