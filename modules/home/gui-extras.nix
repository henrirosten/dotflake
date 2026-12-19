{ pkgs, lib, ... }:
{
  imports = [
    ./vscode.nix
  ];

  home = {
    packages = with pkgs; [
      # Re-enable once nixpkgs burpsuite no longer requires a flaky vendor fetch at build time.
      # burpsuite
      chromium
      firefox
      flameshot
      gedit
      gnome-terminal
      gnome-tweaks
      google-chrome
      keepass
      libreoffice-stable
      meld
    ];
  };

  dconf.settings = {
    "org/gnome/desktop/interface" = {
      color-scheme = "prefer-dark";
      show-battery-percentage = lib.hm.gvariant.mkBoolean true;
      gtk-enable-primary-paste = lib.hm.gvariant.mkBoolean true;
    };
    # Keyboard repeat settings are configured system-wide in modules/nixos/gui.nix
    # via services.xserver.autoRepeatDelay and autoRepeatInterval
    "org/gnome/desktop/sound" = {
      event-sounds = lib.hm.gvariant.mkBoolean false;
    };
    "org/gnome/desktop/notifications" = {
      show-banners = lib.hm.gvariant.mkBoolean false;
    };
    "org/gnome/desktop/calendar" = {
      show-weekday = lib.hm.gvariant.mkBoolean true;
    };
    "org/gnome/shell" = {
      favorite-apps = [
        "org.gnome.Nautilus.desktop"
        "org.gnome.Terminal.desktop"
        "google-chrome.desktop"
        "keepass.desktop"
      ];
    };
  };
}
