# Sygnal: the push gateway that wakes s-comm on Android (minimus-only).
#
# Android apps can't keep a connection to ws42.top open in the background, so
# Synapse POSTs each notification to the app's push gateway, which asks
# Firebase Cloud Messaging to wake the phone. Only the holder of the Firebase
# credentials for an app can wake it, so FluffyChat's gateway can't wake s-comm
# and s-comm needs this one. Element and FluffyChat users keep their own
# apps' gateways; this serves only s-comm. Plan: S-COMM.md, "Push
# notifications (Android)".
#
# Gateway URL (built into s-comm): https://ws42.top/_matrix/push/v1/notify
# s-comm registers its pusher with app ID `top.ws42.scomm.<device ID>` and
# format `event_id_only`, so Google only ever sees an event ID; the phone
# fetches and decrypts the message from ws42.top itself.
#
# Nothing in nixpkgs packages Sygnal, so it's built here from its release tag.
#
# The secret: secrets/sygnal.yaml holds one key, `fcm_service_account`, the
# Firebase service-account JSON (Firebase console > Project settings > Service
# accounts > Generate new private key). The Firebase project ID is read from
# that JSON when the service starts, so it is written down nowhere else. To
# replace the key: `sops modules/secrets/sygnal.yaml`. Without the file this
# module only prints a warning, so minimus keeps building.
#
# Check after a switch (an app ID it doesn't serve, so nothing is sent):
#   curl -s https://ws42.top/_matrix/push/v1/notify \
#     -d '{"notification":{"devices":[{"app_id":"test","pushkey":"x"}]}}'
# answers {"rejected": ["x"]}. `journalctl -u sygnal` shows each push; an
# "invalid_grant" there means Google refused the key.
{...}: let
  matrixDomain = "ws42.top";
  port = 5050;
  # Must match AppConfig.pushNotificationsAppId in s-comm, plus the device ID
  # FluffyChat appends: `top.ws42.scomm.ABCDEFGHIJ`.
  appIdPattern = "top.ws42.scomm.*";
  keyFile = ../secrets/sygnal.yaml;
  hasKey = builtins.pathExists keyFile;
in {
  flake.modules.nixos.sygnal = {
    pkgs,
    lib,
    config,
    ...
  }: let
    py = pkgs.python3Packages;

    # Not in nixpkgs. Sygnal imports it unconditionally, even with tracing off.
    opentracing = py.buildPythonPackage rec {
      pname = "opentracing";
      version = "2.4.0";
      pyproject = true;
      src = pkgs.fetchPypi {
        inherit pname version;
        hash = "sha256-oXMRfm71gNVYdHNNH6fstvNlUWC4uJdKKh6Y5eychA0=";
      };
      build-system = [py.setuptools];
      doCheck = false;
      pythonImportsCheck = ["opentracing"];
    };

    sygnal = py.buildPythonApplication rec {
      pname = "matrix-sygnal";
      version = "0.17.0";
      pyproject = true;
      src = pkgs.fetchFromGitHub {
        owner = "element-hq";
        repo = "sygnal";
        rev = "v${version}";
        hash = "sha256-3edws4rGMBRy5fMbV1pjz3e7WaSvaTcn2RkJbGTz3P4=";
      };
      # Sygnal makes a second Twisted reactor and runs only that one. On Python
      # 3.14 the two no longer share an event loop, and Twisted's TLS code
      # schedules its writes on the first, so requests to Firebase were never
      # sent and every push hung. Run the installed reactor instead. Still
      # needed on Sygnal's main as of 2026-12-23.
      postPatch = ''
        substituteInPlace sygnal/sygnal.py --replace-fail \
          'custom_reactor = cast(SygnalReactor, asyncioreactor.AsyncioSelectorReactor())' \
          'from twisted.internet import reactor as custom_reactor'
      '';
      build-system = [py.poetry-core];
      # Pinned below what nixpkgs has; the parts Sygnal uses haven't changed
      # (aioapns is only loaded for iOS pushkins, which we don't configure).
      pythonRelaxDeps = ["aioapns" "prometheus_client"];
      # Only imported when Jaeger tracing is switched on, and not in nixpkgs.
      pythonRemoveDeps = ["jaeger-client"];
      dependencies = with py; [
        aioapns
        aiohttp
        attrs
        cryptography
        google-auth
        idna
        matrix-common
        opentracing
        prometheus-client
        py-vapid
        pyopenssl
        pywebpush
        pyyaml
        sentry-sdk
        service-identity
        twisted
        zope-interface
      ];
      # Its test suite needs the dev group (mypy, tox, ...); the import check
      # covers what we run.
      doCheck = false;
      pythonImportsCheck = ["sygnal.sygnal" "sygnal.gcmpushkin"];
      meta.mainProgram = "sygnal";
    };

    # Everything but the project ID, which comes from the key at start-up.
    baseConfig = pkgs.writeText "sygnal-base.json" (builtins.toJSON {
      http = {
        bind_addresses = ["127.0.0.1"];
        inherit port;
      };
      log = {
        setup = {
          version = 1;
          formatters.normal.format = "%(levelname)s %(name)s %(message)s";
          handlers.journal = {
            class = "logging.StreamHandler";
            formatter = "normal";
            stream = "ext://sys.stderr";
          };
          root = {
            handlers = ["journal"];
            level = "INFO";
          };
          disable_existing_loggers = false;
        };
        # Behind nginx: log the phone's real address, not 127.0.0.1.
        access.x_forwarded_for = true;
      };
      apps.${appIdPattern} = {
        type = "gcm";
        api_version = "v1";
        service_account_file = "/run/credentials/sygnal.service/fcm";
      };
    });

    start = pkgs.writeShellScript "sygnal-start" ''
      set -euo pipefail
      cred=/run/credentials/sygnal.service/fcm
      project=$(${lib.getExe pkgs.jq} -er .project_id "$cred")
      ${lib.getExe pkgs.jq} --arg p "$project" \
        '.apps[].project_id = $p' ${baseConfig} > "$RUNTIME_DIRECTORY/sygnal.yaml"
      export SYGNAL_CONF="$RUNTIME_DIRECTORY/sygnal.yaml"
      exec ${lib.getExe sygnal}
    '';
  in
    {
      warnings = lib.optional (!hasKey) ''
        sygnal: modules/secrets/sygnal.yaml is missing, so the s-comm push
        gateway is off. Put the Firebase key there under fcm_service_account.
      '';
    }
    // lib.optionalAttrs hasKey {
      sops.secrets.sygnal-fcm = {
        sopsFile = keyFile;
        key = "fcm_service_account";
        restartUnits = ["sygnal.service"];
      };

      systemd.services.sygnal = {
        description = "Sygnal push gateway for s-comm";
        wantedBy = ["multi-user.target"];
        after = ["network-online.target"];
        wants = ["network-online.target"];
        serviceConfig = {
          ExecStart = start;
          # The key stays root-only on disk; systemd hands this unit a copy.
          LoadCredential = ["fcm:${config.sops.secrets.sygnal-fcm.path}"];
          DynamicUser = true;
          RuntimeDirectory = "sygnal";
          RuntimeDirectoryMode = "0700";
          Restart = "on-failure";
          RestartSec = 5;
          # No database or files of its own: lock it down.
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
        };
      };

      # Synapse doesn't serve /_matrix/push/, so the longer prefix sends only
      # this path here; the rest of /_matrix/ still goes to Synapse.
      services.nginx.virtualHosts.${matrixDomain}.locations."/_matrix/push/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        extraConfig = ''
          proxy_connect_timeout 10s;
          proxy_read_timeout 60s;
        '';
      };
    };
}
