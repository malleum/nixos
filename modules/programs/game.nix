{
  flake.modules.nixos.gam = {pkgs, ...}: {
    services.flatpak.enable = true;
    environment.systemPackages = [
      pkgs.gamescope
      # Steam launch option: `gamescoped %command%`. Nesting the game in a
      # fullscreen gamescope keeps the pointer from leaving the game for
      # another window or monitor under jay. --force-grab-cursor: by default
      # gamescope only locks the pointer while the game hides its cursor, so
      # in menus (War Thunder's hangar) it slid onto the other monitors.
      # XKB_* because gamescope's nested Xwayland doesn't pick up the
      # compositor's dvorak layout.
      (pkgs.writeShellScriptBin "gamescoped" ''
        export XKB_DEFAULT_LAYOUT=us XKB_DEFAULT_VARIANT=dvorak
        exec ${pkgs.gamescope}/bin/gamescope --backend wayland -W 1920 -H 1080 -r 180 -f --force-grab-cursor -- "$@"
      '')
    ];
    programs.steam = {
      enable = true;
      remotePlay.openFirewall = true;
      dedicatedServer.openFirewall = true;
      extraPackages = with pkgs; [
        gtk3
        glib
        libxrandr
        libx11
      ];
    };
  };
}
