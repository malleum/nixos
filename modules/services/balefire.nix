# balefire (github:malleum/balefire) — a survival roguelite. The game is static
# files plus a small relay that hands out room codes and forwards bytes between
# players. The relay serves both, so this is one upstream on one port.
#
# Interim: the checkout lives in ~/balefire and is built by hand with npm; this
# module only exposes and supervises it. After `npm run build` there:
#   sudo systemctl restart balefire
#
# Isolation: the relay faces the internet, and the checkout is in a home
# directory whose owner has passwordless sudo, so it must not run as that user.
# Each start, a root step copies just what runs (relay bundle, client build and
# its one runtime dependency, ws) into /run/balefire; the relay itself runs as a
# throwaway DynamicUser that can't see /home at all, under a tight sandbox.
#
# Abuse limits: nginx caps connections and request rate per address, and the
# service is memory-capped and restarted if it dies. The relay itself caps
# messages at 1 MiB and rooms at 500 (since balefire 865fe50).
#
# Builds before 865fe50 crash on a request like GET /%FF (an unguarded
# decodeURIComponent), so nginx rejects non-ASCII percent-escapes before they
# reach the relay. Harmless once minimus runs a fixed build; kept as a guard.
#
# No new ports — nginx already owns 80/443 (enabled by the matrix module) and
# the Oracle VCN already permits them. 8090 rather than the obvious 8080, which
# lk-jwt-service already has.
{
  flake.modules.nixos.balefire = {
    hostConfig,
    pkgs,
    ...
  }: let
    domain = "balefire.joshammer.com";
    port = 8090;
    upstream = "http://127.0.0.1:${toString port}";
    checkout = "/home/${hostConfig.user.username}/balefire";
    run = "/run/balefire";

    # Runs as root ("+" below), outside the sandbox: the only step that reads
    # the checkout. Fails loudly if the build is missing rather than serving
    # the relay's "no client build" page.
    stage = pkgs.writeShellScript "balefire-stage" ''
      set -eu
      for p in packages/relay/dist/index.js packages/client/dist/index.html node_modules/ws/package.json; do
        [ -e "${checkout}/$p" ] || { echo "balefire: missing ${checkout}/$p (run npm run build)" >&2; exit 1; }
      done
      cd ${run}
      rm -rf relay client node_modules
      mkdir -p relay node_modules
      cp -r --no-preserve=ownership ${checkout}/packages/relay/dist/. relay/
      cp -r --no-preserve=ownership ${checkout}/packages/client/dist client
      cp -r --no-preserve=ownership ${checkout}/node_modules/ws node_modules/ws
      chmod -R a+rX,go-w .
    '';
  in {
    # Per-address limits for this site only (zones are http-level, so named).
    services.nginx.appendHttpConfig = ''
      limit_req_zone $binary_remote_addr zone=balefire_req:10m rate=20r/s;
      limit_conn_zone $binary_remote_addr zone=balefire_conn:10m;
    '';

    services.nginx.virtualHosts.${domain} = {
      forceSSL = true;
      enableACME = true;

      extraConfig = ''
        # See the header comment: older relay builds crash on these.
        if ($request_uri ~* "%[89a-f][0-9a-f]") { return 400; }
        client_max_body_size 64k;
        limit_req_status 429;
        limit_conn_status 429;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "strict-origin-when-cross-origin" always;
      '';

      # The page and its one JavaScript file.
      locations."/" = {
        proxyPass = upstream;
        extraConfig = "limit_req zone=balefire_req burst=40 nodelay;";
      };

      # The websocket. Split out from "/" rather than folded into it so the
      # Upgrade headers and the long read timeout apply only where they mean
      # something; nginx picks the longest matching prefix. Without
      # proxyWebsockets the page loads perfectly and *joining a room* fails,
      # which is a confusing way to find out.
      locations."/ws" = {
        proxyPass = upstream;
        proxyWebsockets = true;
        extraConfig = ''
          proxy_read_timeout 3600s;
          # A player needs one socket; a few allows reconnects and tabs.
          limit_conn balefire_conn 8;
          limit_req zone=balefire_req burst=10 nodelay;
        '';
      };
    };

    systemd.services.balefire = {
      description = "balefire relay";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];

      environment = {
        PORT = toString port;
        # Only nginx talks to it; it used to listen on every interface.
        HOST = "127.0.0.1";
        CLIENT_DIR = "${run}/client";
        NODE_ENV = "production";
      };

      serviceConfig = {
        ExecStartPre = "+${stage}";
        ExecStart = "${pkgs.nodejs_22}/bin/node ${run}/relay/index.js";
        WorkingDirectory = run;
        RuntimeDirectory = "balefire";
        RuntimeDirectoryMode = "0755";
        DynamicUser = true;
        Restart = "always";
        RestartSec = 2;

        # Contain abuse: big messages or endless rooms run into these, and the
        # restart above brings it back.
        MemoryMax = "384M";
        TasksMax = 64;
        LimitNOFILE = 4096;

        # Sandbox. (No MemoryDenyWriteExecute: V8's JIT needs W+X pages.)
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateUsers = true;
        ProtectHostname = true;
        ProtectClock = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        RemoveIPC = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = ["@system-service" "~@privileged" "~@resources"];
        UMask = "0077";
      };
    };
  };
}
