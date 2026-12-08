# Savage Table (github:malleum/swadesite): the private Savage Worlds virtual tabletop, at
# https://swade.joshammer.com. One Node process serves the page, the API and the live table's
# WebSocket; everything it keeps (games, characters, the table logs, accounts) is under its state
# directory.
#
# Sign-in is "Log in with rhysfuller.com", like malleusite. Until the site has a registration of
# its own (modules/secrets/swade.yaml with client_id / client_secret), it borrows malleusite's
# (secrets/rhysfuller.yaml), which needs https://swade.joshammer.com/auth/callback added to that
# client's redirect URIs on rhysfuller.com. Either way the rulebook is invite-only: the owner
# (malleum) and players who joined a game with the GM's invite code.
#
# The GM's assistant: `swade-agent` (on PATH) drives the table from this machine for an AI agent
# (see `swade-agent docs`). It authenticates with a token in /var/lib/swade-agent/token, readable
# by the swade-agent group (the service and the main user); nginx hides /api/agent/.
#
# DNS: swade.joshammer.com needs an A record to minimus (158.101.121.4), like balefire's.
# No new ports: nginx already owns 80/443 (matrix.nix) and the Oracle VCN allows them.
{inputs, ...}: {
  flake.modules.nixos.swade = {
    config,
    hostConfig,
    lib,
    pkgs,
    ...
  }: let
    domain = "swade.joshammer.com";
    port = 8095;
    upstream = "http://127.0.0.1:${toString port}";
    pkg = inputs.swadesite.packages.${pkgs.stdenv.hostPlatform.system}.default;

    ownSecrets = ../secrets/swade.yaml;
    hasOwn = builtins.pathExists ownSecrets;
    clientId =
      if hasOwn
      then config.sops.secrets.swade_client_id.path
      else config.sops.secrets.rhysfuller_client_id.path;
    clientSecret =
      if hasOwn
      then config.sops.secrets.swade_client_secret.path
      else config.sops.secrets.rhysfuller_client_secret.path;
  in {
    assertions = [
      {
        assertion = hasOwn || config.sops.secrets ? rhysfuller_client_id;
        message = "swade: without modules/secrets/swade.yaml it borrows malleusite's rhysfuller.com registration; enable the malleusite tag too.";
      }
    ];

    sops.secrets = lib.mkIf hasOwn {
      swade_client_id = {
        sopsFile = ownSecrets;
        key = "client_id";
      };
      swade_client_secret = {
        sopsFile = ownSecrets;
        key = "client_secret";
      };
    };

    users.groups.swade = {};
    users.groups.swade-agent = {};
    users.users.${hostConfig.user.username}.extraGroups = ["swade-agent"];
    environment.systemPackages = [pkg];
    users.users.swade = {
      isSystemUser = true;
      group = "swade";
      description = "Savage Table (swade.joshammer.com) service user";
    };

    systemd.services.swade = {
      description = "Savage Table, the Savage Worlds virtual tabletop (${domain})";
      after = ["network-online.target"];
      wants = ["network-online.target"];
      wantedBy = ["multi-user.target"];

      environment = {
        NODE_ENV = "production";
        HOST = "127.0.0.1";
        PORT = toString port;
        DATA_DIR = "/var/lib/swade";
        # Must match a redirect URI registered on rhysfuller.com exactly.
        OIDC_REDIRECT_URI = "https://${domain}/auth/callback";
        # The rhysfuller.com account that owns the site (can always open the rulebook and make games).
        SWADE_OWNER = "malleum";
        AGENT_TOKEN_FILE = "/var/lib/swade-agent/token";
      };

      serviceConfig = {
        ExecStart = lib.getExe pkg;
        # The assistant's token: made once, readable by the service and the swade-agent group.
        ExecStartPre = "+${pkgs.writeShellScript "swade-agent-token" ''
          install -d -m 0750 -o root -g swade-agent /var/lib/swade-agent
          if [ ! -s /var/lib/swade-agent/token ]; then
            (umask 0027; ${pkgs.openssl}/bin/openssl rand -hex 32 > /var/lib/swade-agent/token)
          fi
          chown root:swade-agent /var/lib/swade-agent/token
          chmod 0640 /var/lib/swade-agent/token
        ''}";
        SupplementaryGroups = ["swade-agent"];
        User = "swade";
        Group = "swade";
        StateDirectory = "swade";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/swade";
        Restart = "always";
        RestartSec = 3;
        LoadCredential = [
          "oidc-client-id:${clientId}"
          "oidc-client-secret:${clientSecret}"
        ];

        # Hardening: it only needs its state directory and the network.
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictSUIDSGID = true;
        RestrictNamespaces = true;
        LockPersonality = true;
        RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
        CapabilityBoundingSet = "";
        SystemCallArchitectures = "native";
        UMask = "0077";
      };
    };

    services.nginx.virtualHosts.${domain} = {
      forceSSL = true;
      enableACME = true;

      locations."/" = {
        proxyPass = upstream;
        extraConfig = "client_max_body_size 12m;";
      };
      # The assistant's API is for this machine only.
      locations."/api/agent/".return = "404";
      # The live table. Split out so the Upgrade headers and the long read timeout apply only here.
      locations."~ ^/api/games/[^/]+/ws$" = {
        proxyPass = upstream;
        proxyWebsockets = true;
        extraConfig = "proxy_read_timeout 3600s;";
      };

      extraConfig = let
        csp = lib.concatStringsSep "; " [
          "default-src 'self'"
          "script-src 'self'"
          "style-src 'self' 'unsafe-inline'"
          "img-src 'self' data: blob:"
          "font-src 'self' data:"
          "connect-src 'self' wss://${domain}"
          "media-src 'self' data: blob:"
          "object-src 'none'"
          "base-uri 'self'"
          "form-action 'self'"
          "frame-ancestors 'self'"
        ];
      in ''
        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "same-origin" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header X-Robots-Tag "noindex, nofollow" always;
        add_header Content-Security-Policy "${csp}" always;
        add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
      '';
    };
  };
}
