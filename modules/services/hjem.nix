# hjem (github:malleum/hjem) -- the wall panel. A duodecimal ring clock, the
# weather, a verse of the day in Esperanto that translates itself one phrase
# per dwell through the afternoon, an Esperanto root a day with the words the
# corpus builds out of it, and a background that answers the sky: the real
# stars and planets over Easley when it is clear, and an aurora when NOAA says
# the oval has come far enough south to be worth walking outside for. All on an
# old 12" Dell that does nothing else.
#
# The app's own flake carries the server and its NixOS module; this file is the
# part that only minoris needs: where the weather is, the power profile for a
# machine that is not a laptop any more, and the kiosk session that puts the
# panel full-screen at boot -- the native one (hjem-panel, Godot), with the
# browser page kept as the fallback.
#
# Nothing here is enabled by a host unless it lists `hjem` in its module set,
# which is why the greetd autologin below cannot surprise another machine.
{inputs, ...}: {
  flake.modules.nixos.hjem = {
    config,
    pkgs,
    lib,
    hostConfig,
    ...
  }: let
    inherit (hostConfig.user) username;

    port = 8080;
    url = "http://127.0.0.1:${toString port}";

    # Extra .ics feeds, merged with whatever Google returns. Empty by default;
    # the calendar proper comes from the API, so this is for the occasional
    # shared feed someone sends you. Lives in the state directory so adding one
    # is an edit and a restart rather than a rebuild.
    calendarFile = "/var/lib/hjem/calendars";

    calendarTemplate = pkgs.writeText "hjem-calendars" ''
      # Extra .ics feeds, one URL per line. Lines starting with # are ignored.
      # These are merged with the Google calendar; duplicates collapse.
      #
      # A *private* Google iCal address is a bearer credential -- anyone
      # holding the URL can read the calendar -- so if you put one here, note
      # that this file is only as private as its 0640 hjem:hjem permissions.
      # The OAuth path (modules/secrets/hjem.yaml) is the better answer.
      #
      # Then: sudo systemctl restart hjem
    '';

    # The webcam, doing two jobs (see hjem's server/camera.py):
    #
    #   presence    at night, bring the backlight up while someone is standing
    #               in front of the panel, and let it fall when the room empties
    #   lightMeter  whenever the room is dark -- lights off, curtains drawn --
    #               turn the panel off (black page, backlight 0) until the
    #               lights come back or someone touches it
    #
    # On, both. Going dark with the room is what makes a wall panel livable in a
    # bedroom, and presence is what makes a dimmed one readable when you walk
    # up to it; each is a little strange without the other.
    #
    # The server reads the camera (camera = "server" below), not the page: the
    # native panel has no camera of its own, and the browser's was the part
    # that kept dying -- suspended with the screen at night and never back,
    # which left the panel lit in a dark room. ffmpeg reads /dev/video0 at two
    # frames a second, scaled down to 48x36; the hjem module lets the service
    # into the video group and the video devices through its sandbox. With
    # the camera on the server the page (the fallback below) leaves it alone,
    # so the browser needs no camera flag any more.
    #
    # Nothing leaves the machine and no image is kept: each frame is reduced
    # to "did something move" and one number, its mean brightness, and
    # dropped.
    presence = true;
    lightMeter = true;

    # The native panel, from wherever the running system has it, so that a
    # restart after the menu's update button picks up the new build; the one
    # this kiosk was built with if that is missing.
    panel = "/run/current-system/sw/bin/hjem-panel";
    panelBuilt = lib.getExe config.services.hjem.panelPackage;

    # The fallback, for when the native panel will not start: the same panel
    # as a page in chromium, which is what ran here before. Chromium rather
    # than Firefox: this page leans on canvas, and chromium's is faster on
    # the integrated graphics in a machine of this vintage.
    # --kiosk hides everything; the rest suppress the first-run, crash-restore
    # and translate furniture that would otherwise sit over the clock forever.
    # (Translate in --disable-features is a no-op in current Chromium; the
    # translate bubble is kept away by the page's own notranslate meta.)
    browserFlags = lib.concatStringsSep " " [
      "--kiosk"
      "--ozone-platform=wayland"
      "--enable-features=UseOzonePlatform"
      "--noerrdialogs"
      "--no-first-run"
      "--no-default-browser-check"
      "--disable-infobars"
      "--disable-session-crashed-bubble"
      "--disable-features=Translate,TranslateUI,InfiniteSessionRestore"
      "--hide-scrollbars"
      "--overscroll-history-navigation=0"
      "--autoplay-policy=no-user-gesture-required"
      "--password-store=basic"
      "--check-for-update-interval=31536000"
      # The output is powered down every night (DPMS), and chromium takes a
      # window on no screen for a hidden one: it throttles the page's timers
      # and suspends its media -- the camera that meters the room included,
      # which more than once never came back, leaving the panel lit all the
      # next night. The page has to stay fully awake while the screen sleeps.
      "--disable-background-timer-throttling"
      "--disable-renderer-backgrounding"
      "--disable-backgrounding-occluded-windows"
      "--disable-background-media-suspend"
    ];

    # cage, with DPMS patched in (wlr-output-power-management; the patch is
    # _hjem-cage-dpms.patch next to this file). The panel used to go off by
    # disabling the output with wlr-randr, but that takes it out of cage's
    # layout: chromium is told to size itself to nothing, shrinks to 500x1,
    # and every so often never comes back to full screen -- the clock and the
    # weather in a strip in the top-left corner and the rest of the panel
    # blank. DPMS powers the panel down and leaves the layout, and so the
    # window, alone. wlroots implements the protocol; cage only has to create
    # the manager and act on its requests, and the generated protocol header
    # the wlroots one includes is made here, since cage has no use for it.
    cage = pkgs.cage.overrideAttrs (old: {
      patches = (old.patches or []) ++ [./_hjem-cage-dpms.patch];
      nativeBuildInputs = old.nativeBuildInputs ++ [pkgs.wayland-scanner];
      postPatch =
        (old.postPatch or "")
        + ''
          wayland-scanner server-header \
            ${pkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-output-power-management-unstable-v1.xml \
            wlr-output-power-management-unstable-v1-protocol.h
        '';
    });

    # What cage runs: the panel -- `native` (hjem-panel) or `browser` (the
    # page in chromium), the first argument -- and, once it is up, the pointer
    # parked in the bottom-right corner. cage warps the pointer to the middle
    # of the screen as it starts and draws its arrow there, over the clock,
    # until a client hides it, and the page's `cursor: none` only applies once
    # the pointer has moved over it. cage speaks the virtual-pointer protocol,
    # so wlrctl can make that move -- into the corner, where what is left of
    # the arrow is off the edge of the screen. Twice, because the first can
    # land before the panel is up. The native panel hides the pointer itself
    # (HJEM_KIOSK); the park stays for the page.
    #
    # The native panel runs on Wayland directly, so touch reaches it as touch
    # (Godot's wl_touch), not as chromium's emulated mouse. HJEM_KIOSK also
    # makes it check in with the server every second (/api/display?frame=),
    # so a panel that stops drawing is noticed and restarted the same way as
    # the browser below, and makes its own "restart" quit, for this loop to
    # bring it back.
    #
    # And the panel's off switch. In a dark room hjem sets the backlight to 0
    # and the page to black, but this amdgpu panel is still lit at 0 -- only
    # powering the output down makes it dark. That is DPMS, through wlopm and
    # the patched cage below; the server says which on /api/display, polled
    # every second. swayidle passes input to the server as well -- any input
    # after a second of none is a "resume" -- so any touch wakes the panel,
    # whatever the page makes of it. If the server stops answering, the
    # output comes back on rather than leaving a dead black panel.
    session = pkgs.writeShellApplication {
      name = "hjem-kiosk-session";
      runtimeInputs = [pkgs.chromium pkgs.wlrctl pkgs.wlopm pkgs.swayidle pkgs.curl pkgs.coreutils pkgs.gnugrep];
      text = ''
        mode=$1
        if [ "$mode" = native ]; then
          app=${panel}
          [ -x "$app" ] || app=${panelBuilt}
          # Godot prints to stdout; send it where cage's stderr goes, the
          # journal (journalctl -b -t hjem-kiosk). Without libdecor: cage
          # draws no decorations, so libdecor draws a title bar of its own,
          # off the top of the screen, and Godot takes its height off the
          # bottom of the panel.
          HJEM_KIOSK=1 HJEM_URL=${url} GODOT_WAYLAND_DISABLE_LIBDECOR=1 \
            "$app" --display-driver wayland >&2 &
        else
          # A leftover lock from a hard power cut makes chromium refuse to start.
          rm -f "$2/Singleton"*
          chromium ${browserFlags} --user-data-dir="$2" ${url} &
        fi
        browser=$!
        trap 'kill "$browser" 2>/dev/null || true' TERM INT

        park() { wlrctl pointer move 100000 100000 >/dev/null 2>&1 || true; }
        (sleep 5 && park && sleep 20 && park) &
        parker=$!

        power() { wlopm --"$1" '*' || true; }
        # What the output is actually doing, as against what this loop last
        # told it: wlopm with no arguments lists each output and its mode. A
        # power call can fail, and the output can come back on by some other
        # road -- and the loop used to only ever act on a change of mind, so
        # either left the panel lit and black until the next one.
        powered() { wlopm 2>/dev/null | grep -qw "$1"; }
        display() {
          shown=on
          misses=0
          restarts=""
          while sleep 1; do
            want=on
            if reply=$(curl -fsS --max-time 2 ${url}/api/display 2>/dev/null); then
              misses=0
              case "$reply" in *'"off": true'*) want=off ;; esac
              # hjem asking for the panel to be restarted -- the page saying
              # its window has shrunk to a corner of the panel, or the panel
              # (either kind) not having drawn since the screen came back on
              # -- which no reload can fix: stop it, and the kiosk loop brings
              # cage and the panel back up. The count only rises while hjem
              # runs; a lower one is a restarted server.
              if [[ $reply =~ \"restarts\":\ ([0-9]+) ]]; then
                count=''${BASH_REMATCH[1]}
                if [ -n "$restarts" ] && [ "$count" -gt "$restarts" ]; then
                  echo "hjem asks for a panel restart; restarting it" >&2
                  power on
                  shown=on
                  # A panel that has stopped drawing may not be listening for
                  # TERM either; five seconds to go quietly, then KILL.
                  kill "$browser" 2>/dev/null || true
                  sleep 5
                  kill -KILL "$browser" 2>/dev/null || true
                fi
                restarts=$count
              fi
            else
              misses=$((misses + 1))
              # A restart mid-update is a few seconds; keep the state until
              # it has been gone longer than that.
              [ "$misses" -lt 10 ] && continue
            fi
            if [ "$want" != "$shown" ]; then
              echo "display: $want" >&2
              power "$want"
              shown=$want
              continue
            fi
            other=off
            [ "$want" = off ] && other=on
            if powered "$other"; then
              echo "display: the output is $other but should be $want; again" >&2
              power "$want"
            fi
          done
        }
        display &
        watcher=$!

        swayidle timeout 1 true \
          resume 'curl -fsS -X POST --max-time 2 ${url}/api/touch >/dev/null 2>&1 || true' &
        idler=$!

        trap 'kill "$browser" "$watcher" "$idler" 2>/dev/null || true' TERM INT
        wait "$browser" || true
        kill "$parker" "$watcher" "$idler" 2>/dev/null || true
      '';
    };

    kiosk = pkgs.writeShellApplication {
      name = "hjem-kiosk";
      runtimeInputs = [cage pkgs.curl pkgs.coreutils pkgs.systemd];
      text = ''
        # greetd stops the session by signalling this script; exit cleanly so
        # the greeter comes back rather than the restart loop below fighting it.
        trap 'exit 0' TERM INT

        # Everything this script and cage say goes to the journal under one tag,
        # because a greetd session's stderr otherwise goes nowhere you can read
        # afterwards:  journalctl -b -t hjem-kiosk
        # `|| true` because this runs under errexit, and a journal that is not up
        # yet must not be what takes the panel down.
        say() { echo "$*" | systemd-cat -t hjem-kiosk -p info || true; }

        profile="''${XDG_CACHE_HOME:-$HOME/.cache}/hjem-kiosk"
        mkdir -p "$profile"

        # The native panel first; three immediate exits in a row and the rest
        # of this boot is the browser page, which is what ran here before and
        # draws the same panel. The next boot tries the native one again.
        mode=native

        # amdgpu loads from udev in stage 2, and greetd can get here first. With
        # no /dev/dri/card* cage has nothing to open and exits at once -- five of
        # those and this script used to give up before the GPU ever arrived.
        #
        # A glob, not `compgen -G`: nixpkgs' script bash is built without
        # programmable completion, so compgen does not exist in it, and every
        # check printed "command not found" to the console for the full minute.
        gpu() {
          for card in /dev/dri/card*; do
            [ -e "$card" ] && return 0
          done
          return 1
        }
        for _ in $(seq 1 60); do
          if gpu; then break; fi
          sleep 1
        done
        gpu || say "no DRM device after 60s; trying anyway"

        # Wait for the server rather than letting chromium cache a connection
        # error as the page -- chromium does not retry an error page on its own,
        # so a panel that loaded too early would show "site can't be reached"
        # until someone walked up with a keyboard. (The native panel retries on
        # its own, but has nothing to draw until the server answers either.)
        # hjem no longer waits for the network before it listens, so this is
        # normally a second or two.
        for _ in $(seq 1 180); do
          if curl -fsS --max-time 2 ${url}/api/health >/dev/null 2>&1; then break; fi
          sleep 1
        done

        # Consecutive *immediate* exits mean something is actually broken (no
        # GPU, no seat, a bad flag). Two in a row and the next attempts use
        # software rendering -- wlroots' for cage, Mesa's for the panel: a panel
        # drawn slowly beats a black one, and it is the difference between "the
        # GPU driver is unhappy" and "the machine is dead" when you are looking
        # at it from across a room. For the native panel a third is the switch
        # to the browser, which starts the count again; five with the browser
        # and we stand down, so greetd shows a login prompt to debug from.
        fails=0
        while true; do
          started=$(date +%s)

          if [ "$fails" -ge 2 ]; then
            export WLR_RENDERER=pixman LIBGL_ALWAYS_SOFTWARE=1
            say "$mode, after $fails fast exits: software rendering"
          else
            unset WLR_RENDERER LIBGL_ALWAYS_SOFTWARE
          fi

          cage -s -- ${lib.getExe session} "$mode" "$profile" \
            2> >(systemd-cat -t hjem-kiosk -p warning) || true

          if [ $(( $(date +%s) - started )) -lt 15 ]; then
            fails=$(( fails + 1 ))
            say "cage ($mode) exited after $(( $(date +%s) - started ))s ($fails in a row)"
          else
            fails=0
          fi

          if [ "$mode" = native ] && [ "$fails" -ge 3 ]; then
            say "the native panel will not start; the browser for the rest of this boot"
            mode=browser
            fails=0
          fi
          if [ "$fails" -ge 5 ]; then
            say "five immediate exits; handing back to greetd"
            exit 1
          fi
          sleep 2
        done
      '';
    };
  in {
    imports = [inputs.hjem.nixosModules.hjem];

    # Calendar and tasks are OFF for now -- no Google keys to mint, nothing to
    # log in to. Everything they need is still here and still built; turning
    # them back on is this block plus the three options below it:
    #
    #   sops.secrets.hjem_google = {
    #     sopsFile = ../secrets/hjem.yaml;
    #     key = "google_credentials";
    #     owner = "hjem";
    #     group = "hjem";
    #     mode = "0400";
    #   };
    #
    # modules/secrets/hjem.yaml is already in the repo with a placeholder; run
    # `nix run github:malleum/hjem#google-auth` and `sops` it in. With no
    # calendar configured the panel simply drops the agenda card, so nothing
    # sits there reporting its own absence.

    # joshammer.com/workout (malleusite.nix) is this panel's workout on a phone;
    # the two keep one log of days done, and hjem signs in to the site with the
    # page's own password. Root-only here: systemd reads it and hands it to the
    # service as a credential (services.hjem.workoutSync.passwordFile).
    sops.secrets.hjem_workout_password = {
      sopsFile = ../secrets/workout.yaml;
      key = "password";
    };

    services.hjem = {
      enable = true;
      inherit port;

      # Explicit coordinates rather than `place = "Easley"`: there are Easleys
      # in Alabama, Missouri and Iowa, and more to the point the sky scene
      # draws the actual sky from these numbers, so the panel should not have
      # to reach the geocoder before it knows where it is standing.
      latitude = "34.82984";
      longitude = "-82.60152";
      place = "Easley";

      # Celsius for temperature, imperial for everything else.
      temperatureUnit = "celsius";
      windUnit = "mph";
      precipitationUnit = "inch";

      # calendarEmail = "malleustempus@gmail.com";
      # inherit calendarFile;
      #
      # Calendar *and* tasks from one credential. The calendar stays private --
      # no shareable .ics URL exists for it -- and recurrence is expanded by the
      # API rather than by our own RRULE code. The tasks card is Google Tasks,
      # which is where Keep's reminders live; consumer Keep itself has no API.
      # googleCredentialsFile = config.sops.secrets.hjem_google.path;

      # The countdown inside the ring, in the clock's own units. The panel
      # shows the soonest of these and moves on to the next as each passes, so
      # this is a chain rather than a list: Taiwan, then Christmas, then
      # Easter, and from there Christmas and Easter alternate on their own for
      # as long as the panel is on the wall.
      #
      # Taiwan is a dated one-off and drops out once it is behind us. The other
      # two recur -- `easter` is computed each year rather than written down,
      # which is the only reason server/events.py contains a computus.
      #
      # Add `until = "2026-11-…";` to the Taiwan entry and the panel will count
      # the trip down to its end once it has started, instead of moving
      # straight on to Christmas on the morning of the 1st.
      events = [
        {
          name = "Taiwan";
          nameEo = "Tajvano";
          on = "2026-10-31";
        }
        {
          name = "Christmas";
          nameEo = "Kristnasko";
          on = "12-25";
        }
        {
          name = "Easter";
          nameEo = "Pasko";
          on = "easter";
        }
      ];

      language = "eo";
      clock = "duod";
      fx = "full";

      # `lap` already turns on hardware.acpilight, which is what gives the
      # service's `video` group write access to the backlight.
      backlight = "auto";
      # On at full brightness or off, nothing in between: the night palette
      # (amber) is the only difference after dark, and a dark room turns the
      # panel off (below). 0.18 made the clock hard to read, and the dead
      # hours took it down to 0 whatever the room was doing.
      nightBrightness = 1.0;
      deadHours = "off";

      # The other half of the camera switches at the top of this file.
      inherit presence lightMeter;
      camera = "server";
      #
      # The dark-room threshold, from the panel's light log (menu > lumo >
      # registri): lamps on read 37, lamps off with the panel lit read 3. So
      # 10, and the room counts as lit again above 16 (1.6x). 25 came back
      # only above 40, which the lamps never reach, so one lights-off left the
      # panel off with them on again. Record another log after changing the
      # lamps or moving the panel.
      darkRoomLevel = 10.0;
      # Seconds a touch (or movement) keeps the panel on in a dark room; it
      # goes off the moment this runs out. The module default is 120.
      presenceGrace = 30;
      # 0 = off: the backlight at 0 was never dark on this amdgpu panel, so
      # the page goes pure black as well. Raise it (0.06 was the old value)
      # to dim instead of switching off.
      darkRoomBrightness = 0.0;

      # The menu's update button (two taps): git pull in this repo and
      # `nh os build -U hjem`, both as you, then the switch as root, with the
      # panel showing how it went and reloading onto the new build. The log is
      # `journalctl -u hjem-update`. The pull runs with no terminal and no ssh
      # agent, so the remote has to answer that way: https, or a key without a
      # passphrase.
      selfUpdate = {
        enable = true;
        flake = hostConfig.flakePath;
        user = username;
      };

      # Done on the phone, ticked here -- and the other way round. See above.
      workoutSync = {
        url = "https://joshammer.com";
        passwordFile = config.sops.secrets.hjem_workout_password.path;
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/hjem 0750 hjem hjem -"
      # Seeded even while the calendar is off, so the file is there to edit the
      # day it goes back on.
      "C ${calendarFile} 0640 hjem hjem - ${calendarTemplate}"
    ];

    # cage is a wlroots compositor; without this there is no EGL and it exits
    # before the panel ever starts. minoris does not list the `amd` module, which
    # would otherwise have pulled it in.
    hardware.graphics.enable = true;

    # Undo the silent console that modules/services/login_manager.nix asks for.
    # There, `quiet` plus loglevel 0 exists so that late-boot kernel and unit
    # output does not paint over the tuigreet form; here the kiosk covers the
    # screen the moment it starts, so there is nothing to protect -- and the
    # screen is the only diagnostic this machine has. A panel with no keyboard
    # in front of it that shows absolutely nothing for the length of a boot
    # cannot be told apart from one that failed to boot, which is how a slow
    # boot gets power-cycled halfway through. Let it narrate.
    #
    # 4 is KERN_WARNING: warnings and errors from the kernel, not the full
    # amdgpu firmware dump. It lands after `quiet` on the kernel command line,
    # so it wins -- for the kernel.
    #
    # That was only half of it, and the photo of the boot shows which half:
    # four kernel lines and then nothing. The unit lines come from systemd, not
    # the kernel, and systemd reads `quiet` too -- per systemd(1) in 261,
    # show_status "defaults to enabled, unless quiet is passed ... in which case
    # it defaults to error". So loglevel alone gave the kernel its voice back and
    # left PID 1 printing failures only. Setting show_status explicitly
    # overrides the quiet-derived default regardless of where it sits on the
    # command line; the rd. form is the same switch for the initrd's systemd.
    boot.consoleLogLevel = lib.mkForce 4;
    boot.kernelParams = [
      "systemd.show_status=true"
      "rd.systemd.show_status=true"
    ];

    # The `lap` TLP profile is tuned for a laptop in a bag. minoris is a wall
    # panel on mains power whose entire job is compositing a canvas, so the AC
    # side of that profile is undone here. The battery side is left exactly as
    # it was: unplugged, it should still behave like a laptop.
    #
    # The governor is the line that matters. `powersave` means "the normal
    # dynamic governor" under intel_pstate and amd_pstate in *active* mode --
    # but under acpi-cpufreq, which is what an AMD chip without CPPC gets, it
    # pins the core to its lowest frequency and leaves it there. This host is
    # AMD and does not carry the `amd` module, so it never gets the
    # amd_pstate=active kernel parameter. schedutil is right for every driver
    # that has it; where it is missing (pstate in active mode) TLP warns and
    # leaves the existing governor, which is already correct there. `ondemand`
    # is the fallback on a kernel without schedutil.
    #
    # CPU_MAX_PERF/ENERGY_PERF_POLICY only do anything under a pstate driver,
    # so on an older AMD part they are a no-op rather than the fix -- set
    # correctly for the case where they do apply.
    #
    # Check what this box actually has:
    #   cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver
    #   cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors
    #
    # mkForce because modules/hardware/battery.nix sets these for every `lap`
    # host; this module is imported by minoris alone, so nothing else moves.
    services.tlp.settings = {
      CPU_SCALING_GOVERNOR_ON_AC = lib.mkForce "schedutil";
      CPU_ENERGY_PERF_POLICY_ON_AC = lib.mkForce "balance_performance";
      CPU_BOOST_ON_AC = lib.mkForce 1;
      CPU_MAX_PERF_ON_AC = lib.mkForce 100;

      # Always on mains, so hold the battery at 70% instead of topping it off.
      # As of BIOS 1.3.0 this Inspiron 3185's firmware refuses the request:
      # dell_laptop exposes charge_control_*_threshold and charge_types, but
      # every read or write returns EIO, so TLP logs a failure and nothing
      # changes. It's kept here so a BIOS update that adds "Primary Battery
      # Charge Configuration" picks it up with no further edits. Check with:
      #   cat /sys/class/power_supply/BAT0/charge_control_end_threshold
      START_CHARGE_THRESH_BAT0 = 65;
      STOP_CHARGE_THRESH_BAT0 = 70;
    };

    # The AT&T gateway's DNS (192.168.1.254) is the first thing to go when the
    # wifi is busy, which is exactly what an update does: with the panel's 16
    # substitution jobs pulling from cache.nixos.org, queries to the gateway
    # timed out or took 1-2 s while 1.1.1.1 still answered. The substitutions
    # ride on connections the daemon already has open, so they carry on; the
    # fixed-output fetches (the Firefox add-ons from addons.mozilla.org)
    # resolve fresh inside the build sandbox, get nothing, and fail the whole
    # update -- the menu's update button failed that way every time from
    # October on. This narrows it rather than ending it: with the link fully
    # saturated even 1.1.1.1 goes unanswered, which is why hjem-update now
    # retries a failed build once. NetworkManager puts these ahead of the DHCP
    # server's, and glibc only falls through on a timeout, so the gateway is
    # now a last resort. Nothing on this host needs its attlocal.net names:
    # magnus is reached through minimus.
    networking.networkmanager.insertNameservers = ["1.1.1.1" "9.9.9.9"];

    environment.systemPackages = [kiosk cage pkgs.chromium config.services.hjem.panelPackage];

    # initial_session logs straight into the panel at boot. default_session is
    # still tuigreet (modules/services/login_manager.nix), so quitting the kiosk
    # gives you a normal login and a normal session -- this is an autologin, not
    # a one-way door.
    services.greetd.settings.initial_session = {
      command = lib.getExe kiosk;
      user = username;
    };
  };
}
