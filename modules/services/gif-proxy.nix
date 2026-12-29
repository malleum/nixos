# s-comm's GIF server (minimus-only): GIF search through Klipy, at
# https://ws42.top/_scomm/gifs/ (s-comm's default; lib/s_comm/gifs/ there).
#
# Klipy is the GIF service Discord and WhatsApp moved to after Google shut
# the Tenor API down in 2026. s-comm searches here instead of at Klipy, so
# the API key stays on minimus and Klipy never sees users' IP addresses: it
# only ever talks to minimus, pictures included. Only ws42.top accounts are
# served (s-comm proves who asks with a Matrix OpenID token, which Synapse
# checks). Picked GIFs are uploaded to the homeserver and sent as ordinary
# pictures, and favourites live in each account's account data, so this
# server only does search. Searches are never logged. How it works:
# gif-proxy.py.
#
# The secret: secrets/klipy.yaml holds one key, `api_key`, from
# https://partner.klipy.com (API Keys > create a platform). Create the file
# with `sops modules/secrets/klipy.yaml` and the line
#   api_key: <the key>
# Without the file this module only prints a warning, so minimus keeps
# building and s-comm's GIFs tab says the server can't be reached.
#
# A new Klipy key is in testing mode: 100 requests an hour for everyone
# together. Production access (Partner Panel) lifts that.
#
# Check after a switch (no token, so it's refused):
#   curl -s https://ws42.top/_scomm/gifs/trending   ->  {"error": "unknown token"}
# `journalctl -u gif-proxy` shows each request (paths only) and Klipy errors.
{...}: let
  matrixDomain = "ws42.top";
  port = 5060;
  keyFile = ../secrets/klipy.yaml;
  hasKey = builtins.pathExists keyFile;
in {
  flake.modules.nixos.gif-proxy = {
    pkgs,
    lib,
    config,
    ...
  }:
    {
      warnings = lib.optional (!hasKey) ''
        gif-proxy: modules/secrets/klipy.yaml is missing, so s-comm's GIF
        search is off. Put the Klipy API key there under api_key.
      '';
    }
    // lib.optionalAttrs hasKey {
      sops.secrets.klipy-api-key = {
        sopsFile = keyFile;
        key = "api_key";
        restartUnits = ["gif-proxy.service"];
      };

      systemd.services.gif-proxy = {
        description = "s-comm's GIF search through Klipy";
        wantedBy = ["multi-user.target"];
        after = ["network-online.target" "matrix-synapse.service"];
        wants = ["network-online.target"];
        environment = {
          PORT = toString port;
          SERVER_NAME = matrixDomain;
          SYNAPSE_URL = "http://127.0.0.1:8008";
          PUBLIC_URL = "https://${matrixDomain}/_scomm/gifs";
          KLIPY_KEY_FILE = "/run/credentials/gif-proxy.service/klipy";
        };
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.python3} ${./gif-proxy.py}";
          # The key stays root-only on disk; systemd hands this unit a copy.
          LoadCredential = ["klipy:${config.sops.secrets.klipy-api-key.path}"];
          DynamicUser = true;
          Restart = "on-failure";
          RestartSec = 5;
          # No files of its own: lock it down.
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          NoNewPrivileges = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          RestrictNamespaces = true;
          LockPersonality = true;
          SystemCallArchitectures = "native";
          MemoryMax = "256M";
        };
      };

      # The trailing slash drops the prefix: /_scomm/gifs/search -> /search.
      # Nothing about the asker is passed on to Klipy; nginx's forwarded
      # headers stop at gif-proxy.py.
      services.nginx.virtualHosts.${matrixDomain}.locations."/_scomm/gifs/" = {
        proxyPass = "http://127.0.0.1:${toString port}/";
        extraConfig = ''
          proxy_connect_timeout 10s;
          proxy_read_timeout 60s;
          client_max_body_size 4k;
        '';
      };
    };
}
