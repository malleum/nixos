{
  flake.modules.nixos.gui = {pkgs, ...}: let
    # Browsers offer a copied image as both text/html (an <img> wrapper) and
    # image/*. wl-paste prefers any text type, so a bare watch stores the
    # wrapper and the image never reaches the history. Take the image instead,
    # unless there is plain text too (spreadsheet cells, say, which also offer
    # a rendering of themselves).
    store = pkgs.writeShellApplication {
      name = "cliphist-store";
      runtimeInputs = with pkgs; [cliphist coreutils gnugrep wl-clipboard];
      text = ''
        types=$(wl-paste --list-types 2>/dev/null) || types=
        if grep -qx 'text/html' <<<"$types" && ! grep -q '^text/plain' <<<"$types"; then
          image=$(grep -m1 -x 'image/png' <<<"$types" || grep -m1 '^image/' <<<"$types" || true)
          if [ -n "$image" ]; then
            # Finish the transfer on stdin before asking for another: an app
            # that serves one at a time would block on it and never send this.
            cat >/dev/null
            wl-paste --type "$image" | cliphist store
            exit
          fi
        fi
        exec cliphist store
      '';
    };
  in {
    systemd.user.services = {
      cliphist = {
        description = "Clipboard manager";
        wantedBy = ["graphical-session.target"];
        after = ["graphical-session.target"];
        partOf = ["graphical-session.target"];
        serviceConfig = {
          ExecStart = "${pkgs.wl-clipboard}/bin/wl-paste --watch ${store}/bin/cliphist-store";
          Restart = "always";
          RestartSec = 3;
        };
      };
    };
  };
}
