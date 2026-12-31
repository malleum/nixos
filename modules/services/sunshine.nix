# Remote desktop over the LAN: Sunshine streams this machine's screen and sound
# and takes keyboard/mouse input back; Moonlight is the client.
#
#   sunshine   the machine being controlled (magnus)
#   moonlight  the machine you sit at (malleum)
#
# First use: set a login at https://localhost:47990 on the host, open Moonlight
# on the client, pick the host, and type its PIN into the web UI's PIN page.
# Logins and pairings are kept in ~/.config/sunshine, not here.
{
  flake.modules.nixos.sunshine = {
    # Firewall ports, uinput access and mDNS publishing (so Moonlight finds the
    # host by itself). The unit it ships is replaced below.
    services.sunshine = {
      enable = true;
      openFirewall = true;
      autoStart = false;
    };
  };

  flake.modules.homeManager.sunshine = {
    lib,
    nixosConfig,
    pkgs,
    ...
  }: let
    mkSessionUnit = import ../programs/jay/_session-unit.nix {inherit lib pkgs;};
  in {
    # Shadows the NixOS module's unit of the same name. jay exposes
    # wlr-screencopy to privileged clients only, hence run-privileged. Input
    # goes through uinput and needs nothing from jay.
    #
    # Options are arguments rather than `services.sunshine.settings`, because
    # setting those makes the web UI read-only.
    #
    # The adapter is magnus's discrete GPU by PCI address, since renderD128 is
    # the iGPU on some boots (see modules/hardware/amd.nix).
    systemd.user.services.sunshine = mkSessionUnit {
      description = "Sunshine remote desktop host";
      exec = "${pkgs.jay}/bin/jay run-privileged -- ${lib.getExe nixosConfig.services.sunshine.package} capture=wlr encoder=vaapi adapter_name=/dev/dri/by-path/pci-0000:03:00.0-render system_tray=disabled";
    };
  };

  flake.modules.homeManager.moonlight = {pkgs, ...}: {
    home.packages = [pkgs.moonlight-qt];
  };
}
