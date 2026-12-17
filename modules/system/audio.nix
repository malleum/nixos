{
  flake.modules.nixos.gui = {hostConfig, ...}: {
    security.rtkit.enable = true;

    services = {
      pulseaudio.enable = false;

      pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
        wireplumber.enable = true;
      };
    };

    # Never restart PipeWire from a switch; changes land at the next login.
    # Jay forks its screencast portal (`jay portal`) once at startup, it
    # exits when its PipeWire connection drops, and nothing respawns it -- so
    # a switch that stop-started pipewire.service silently broke screen
    # sharing for the rest of the session ("A backend call failed: The name is
    # not activatable"). Jay cannot hand the portal to systemd (no option to
    # disable the built-in one), so the fix is not dropping the connection.
    # The sockets need nothing: switch-to-configuration only stops them along
    # with their service.
    systemd.user.services = {
      pipewire.restartIfChanged = false;
      pipewire-pulse.restartIfChanged = false;
      wireplumber.restartIfChanged = false;
    };
    users.users.${hostConfig.user.username}.extraGroups = ["audio"];
  };
}
