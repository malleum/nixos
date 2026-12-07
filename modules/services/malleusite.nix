{inputs, ...}: let
  domain = "joshammer.com";
  port = 3000;
in {
  flake.modules.nixos.malleusite = {
    config,
    hostConfig,
    lib,
    pkgs,
    ...
  }: let
    malleusitePkg = inputs.malleusite.packages.${pkgs.stdenv.hostPlatform.system}.default;
    inherit (hostConfig.user) username;

    # joshammer.com/lerni is the Esperanto drill on a phone, with the terminal
    # tool's own progress. The tool syncs by reading and writing
    # ~/.cache/lerni/progress.json on this box over ssh; the website serves
    # that same file. It lives in the site's state, group-writable, and the
    # path the tool knows is a symlink to it (lerni-progress-link below), so
    # neither side needs to know about the other.
    # The site's state stays at /var/lib/grapple, the name from before the
    # rename: moving it would strand the lerni progress and anything else the
    # site has written. systemd re-owns it to the malleusite user on start.
    stateDirName = "grapple";
    stateDir = "/var/lib/${stateDirName}";
    lerniDir = "${stateDir}/lerni";
    lerniProgress = "${lerniDir}/progress.json";
    lerniLink = "${config.users.users.${username}.home}/.cache/lerni/progress.json";
  in {
    # --- malleusite User & Group ---
    users.groups.malleusite = {};
    users.users.malleusite = {
      isSystemUser = true;
      group = "malleusite";
      description = "malleusite website service user";
    };

    users.users.joshammer.extraGroups = ["malleusite"];

    # setgid, so whichever of the two writes the file it stays the group's.
    systemd.tmpfiles.rules = ["d ${lerniDir} 2775 malleusite malleusite -"];

    # Moves the progress the tool already synced here into the site's state,
    # once, and leaves a symlink where it was. Runs as the user: the directory
    # is group-writable and ${username} is in the group.
    systemd.services.lerni-progress-link = {
      description = "Share lerni's progress file with the website";
      after = ["systemd-tmpfiles-setup.service"];
      before = ["malleusite.service"];
      wantedBy = ["multi-user.target"];
      path = [pkgs.coreutils];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = username;
        UMask = "0002";
      };
      script = ''
        link=${lerniLink}
        mkdir -p "$(dirname "$link")"
        if [ -f "$link" ] && [ ! -L "$link" ]; then
          # The site's copy wins only if there already is one; either way the
          # old file is kept beside the link rather than deleted.
          [ -e ${lerniProgress} ] || cp "$link" ${lerniProgress}
          mv "$link" "$link.before-website"
        fi
        [ ! -e ${lerniProgress} ] || chmod 664 ${lerniProgress} || true
        ln -sfn ${lerniProgress} "$link"
      '';
    };

    # "Log in with rhysfuller.com": the site's registration there (client
    # "malleusite", redirect https://joshammer.com/auth/callback). Root-only;
    # systemd hands them to the service as the credentials `oidc-client-id`
    # and `oidc-client-secret`, which is where malleusite looks for them.
    sops.secrets.rhysfuller_client_id = {
      sopsFile = ../secrets/rhysfuller.yaml;
      key = "client_id";
    };
    sops.secrets.rhysfuller_client_secret = {
      sopsFile = ../secrets/rhysfuller.yaml;
      key = "client_secret";
    };

    # The old /workout password, kept as hjem's device key: posting it to
    # /api/workout/login signs hjem's server in as malleum, since it can't do
    # a browser sign-in. Handed over as the credential `workout-password`.
    sops.secrets.workout_password = {
      sopsFile = ../secrets/workout.yaml;
      key = "password";
    };

    # --- Systemd Service ---
    systemd.services.malleusite = {
      description = "malleusite website (joshammer.com)";
      after = ["network.target"];
      wantedBy = ["multi-user.target"];

      serviceConfig = {
        ExecStart = "${malleusitePkg}/bin/malleusite";
        WorkingDirectory = stateDir;
        Restart = "always";
        User = "malleusite";
        Group = "malleusite";
        StateDirectory = stateDirName;
        LoadCredential = [
          "workout-password:${config.sops.secrets.workout_password.path}"
          "oidc-client-id:${config.sops.secrets.rhysfuller_client_id.path}"
          "oidc-client-secret:${config.sops.secrets.rhysfuller_client_secret.path}"
        ];
        Environment = [
          "PORT=${toString port}"
          "HOME=${stateDir}"
          # joshammer.com/mc reads the Minecraft server's per-player stats
          # straight off disk (mc.nix). Paper writes them world-readable, so
          # this is all it takes. Deliberately NOT the minecraft group:
          # server.properties is 0640 because it holds the RCON password, and
          # an internet-facing process has no business being able to read it.
          "MC_DIR=/var/lib/minecraft"
          "MALLEUSITE_LERNI=${lerniProgress}"
          # Must match the redirect URI registered on rhysfuller.com exactly.
          "OIDC_REDIRECT_URI=https://${domain}/auth/callback"
        ];

        # Hardening
        ProtectSystem = "full";
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    # --- Nginx Virtual Host ---
    services.nginx.virtualHosts."${domain}" = {
      forceSSL = true;
      enableACME = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        proxyWebsockets = true;
      };
      # Legi only works under its trailing slash.
      locations."= /legi".return = "301 /legi/$is_args$args";

      # Server-level, so every location inherits them as long as it adds no
      # add_header of its own (nginx drops inherited ones if it does). No
      # includeSubDomains on HSTS so a subdomain without TLS can't be locked out.
      #
      # The CSP lists everything the site really loads: since malleusite
      # self-hosts its fonts and bundles Phaser, the only outside hosts a browser
      # touches are mc-heads.net, for the player faces on /mc, and openbible.com,
      # whose recordings /workout plays for the Advent reading (straight from
      # there, chapter by chapter: without it in media-src every chapter fails
      # and the phone says the reading won't play). Inline scripts and
      # styles stay allowed because the homepage, /hanzi, /legi and the 404 page
      # carry small inline ones; the policy still stops scripts, frames and
      # plugins from anywhere else, and keeps forms and <base> on this site.
      # The geolocation lookup (ip-api) is made by the server, not the browser,
      # so it needs no entry here.
      extraConfig = let
        csp = lib.concatStringsSep "; " [
          "default-src 'self'"
          "script-src 'self' 'unsafe-inline'"
          "style-src 'self' 'unsafe-inline'"
          "img-src 'self' data: blob: https://mc-heads.net"
          "font-src 'self' data:"
          "connect-src 'self' wss://${domain}"
          "media-src 'self' data: blob: https://openbible.com"
          "worker-src 'self' blob:"
          "object-src 'none'"
          "base-uri 'self'"
          "form-action 'self'"
          "frame-ancestors 'self'"
        ];
      in ''
        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header Content-Security-Policy "${csp}" always;
        add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
      '';
    };

    # Redirect joshammer.xyz -> joshammer.com (301 permanent)
    services.nginx.virtualHosts."joshammer.xyz" = {
      forceSSL = true;
      enableACME = true;
      globalRedirect = "joshammer.com";
    };
  };
}
