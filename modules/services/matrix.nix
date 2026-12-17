# Matrix Synapse server (minimus-only).
# Serves client and federation on 80/443 via nginx; Synapse listens on localhost:8008.
# Secrets (DB password, registration, livekit key) are in sops: modules/secrets/matrix.yaml.
#
# Before first deploy:
# 1. Put your generated secrets in modules/secrets/matrix.yaml (replace placeholders).
# 2. Encrypt: sops -e -i modules/secrets/matrix.yaml
# 3. Point DNS for ws42.top and admin.ws42.top to this host; open 80, 443, 5349/tcp, 3478/udp, UDP 50000-51000 in Oracle VCN.
#
# If Element shows "Cannot reach homeserver": from the server run
#   curl -sI https://ws42.top/_matrix/client/versions
# and check matrix-synapse + nginx (systemctl status matrix-synapse nginx; journalctl -u matrix-synapse -n 30).
{inputs, ...}: let
  matrixDomain = "ws42.top";
  adminDomain = "admin.ws42.top";
  # FluffyChat Web (trial alongside Element Web; separate origin, so no shared sessions)
  chatDomain = "chat.ws42.top";
  # s-comm Web (our FluffyChat fork, github:LibertyLutherMoffitt/s-comm)
  scommDomain = "s-comm.ws42.top";
  matrixSecretsFile = ../secrets/matrix.yaml;
  # Optional: custom background for Element login/startup page.
  # Set to a store path (e.g. ./my-bg.jpg) or a URL string (e.g. "https://example.com/bg.jpg").
  # Leave null for the default Element background.
  elementWelcomeBackground = ../style/wallpapers/ws42.png;
in {
  flake.modules.nixos.matrix = {
    pkgs,
    hostConfig,
    config,
    ...
  }: let
    acmeEmail = hostConfig.user.email;
    lkJwtPort = 8080;
    # Not a secret: it's in every login URL. Registered on rhysfuller.com with
    # redirect URI https://ws42.top/_synapse/client/oidc/callback.
    rhysfullerClientId = "nwAwqsWuZodlwSTwOf1g8D9s8yeBdQESYkUclUwP";
    # Must match exactly between Synapse's matrix_rtc transport and lk-jwt-service.
    livekitWsUrl = "wss://${matrixDomain}/_livekit/";
    # Optional welcome background: URL to use in Element config (null = no custom branding)
    welcomeBgUrl =
      if elementWelcomeBackground == null
      then null
      else if builtins.isPath elementWelcomeBackground
      then "https://${matrixDomain}/custom/welcome-bg"
      else elementWelcomeBackground;
    # Directory with custom/welcome-bg so nginx can use root (avoids alias path-traversal warning)
    welcomeBgRoot = pkgs.runCommandLocal "element-welcome-bg-root" {} ''
      mkdir -p $out/custom
      cp ${elementWelcomeBackground} $out/custom/welcome-bg
    '';
    # Element Web with ws42.top as default homeserver (login/signup pre-configured)
    elementWeb = pkgs.element-web.override {
      conf = {
        default_server_config = {
          "m.homeserver" = {
            base_url = "https://${matrixDomain}";
            server_name = matrixDomain;
          };
        };
        default_theme = "dark";
        # On mobile: stay on the web app for sign-up/login instead of prompting to download the app
        mobile_guide_toast = false;
        # The phone app we recommend is FluffyChat: Element Classic can't do
        # Element Call (its group calls fall back to Jitsi), and Element X has
        # the stuck-send bug. These links show on Element Web's
        # unsupported-browser page; its "get the app" page (/mobile_guide/)
        # only knows Element's own apps, so nginx redirects that instead.
        mobile_builds = {
          ios = "https://apps.apple.com/app/fluffychat/id1551469600";
          android = "https://play.google.com/store/apps/details?id=chat.fluffy.fluffychat";
          fdroid = "https://f-droid.org/packages/chat.fluffy.fluffychat/";
        };
        branding = pkgs.lib.optionalAttrs (welcomeBgUrl != null) {
          welcome_background_url = welcomeBgUrl;
        };
        # Element Call: use LiveKit-backed calls instead of Jitsi
        element_call = {
          url = "https://call.element.io";
          use_exclusively = true;
          brand = "Element Call";
        };
        features = {
          feature_group_calls = true;
          feature_video_rooms = true;
          feature_element_call_video_rooms = true;
        };
      };
    };

    # FluffyChat Web with ws42.top preset (skips the homeserver picker).
    # Keys: see config.sample.json in the FluffyChat source.
    #
    # nixpkgs' build skips upstream's scripts/prepare-web.sh, so it lacks the
    # LiveKit E2EE worker (e2ee.worker.dart.js, HKDF-patched) and the
    # native_executor/Imaging helpers. Without the worker, calls die with
    # "Null check operator used on a null value" on join. Take those files from
    # the upstream release of the same version, whose pubspec.lock is identical.
    fluffychatUpstreamWeb = pkgs.fetchzip {
      url = "https://github.com/krille-chan/fluffychat/releases/download/v${pkgs.fluffychat-web.version}/fluffychat-web.tar.gz";
      hash = "sha256-mH6rqJn9hwZBM+5oshtulpcH/TaUc9FjfZIlHlxbY9E=";
    };
    fluffychatWeb = pkgs.runCommandLocal "fluffychat-web-configured" {} ''
      cp -r ${pkgs.fluffychat-web} $out
      chmod -R +w $out
      # Fails the build (instead of serving a mismatched worker) if nixpkgs
      # bumps fluffychat-web: update the hash above then.
      cmp ${pkgs.fluffychat-web}/version.json ${fluffychatUpstreamWeb}/web/version.json
      for f in e2ee.worker.dart.js native_executor.js Imaging.js Imaging.wasm; do
        cp ${fluffychatUpstreamWeb}/web/$f $out/$f
      done
      cat > $out/config.json <<'JSON'
      ${builtins.toJSON {
        applicationName = "ws42";
        defaultHomeserver = matrixDomain;
        presetHomeserver = matrixDomain;
      }}
      JSON
    '';

    # s-comm Web, ws42.top preset. Its flake's web build already includes the
    # E2EE worker and Imaging files. The output is plain files with no store
    # references, so take the x86_64 build: minimus is deployed from magnus,
    # and this avoids compiling Flutter under aarch64 emulation.
    scommWeb = pkgs.runCommandLocal "s-comm-web-configured" {} ''
      cp -r ${inputs.s-comm.packages.x86_64-linux.s-comm-web} $out
      chmod -R +w $out
      cat > $out/config.json <<'JSON'
      ${builtins.toJSON {
        applicationName = "s-comm";
        defaultHomeserver = matrixDomain;
        presetHomeserver = matrixDomain;
      }}
      JSON
    '';

    # Synapse Admin with ws42.top as default homeserver (using the main domain for API)
    synapseAdmin = pkgs.runCommandLocal "synapse-admin-configured" {} ''
      cp -r ${pkgs.synapse-admin} $out
      chmod -R +w $out
      echo '{"restrictBaseUrl": "https://${adminDomain}"}' > $out/config.json
    '';
  in {
    # --- Sops: Matrix secrets (DB password, registration shared secret, LiveKit key) ---
    sops.secrets.matrix-db-password = {
      sopsFile = matrixSecretsFile;
      key = "matrix_db_password";
    };
    sops.secrets.matrix-registration-secret = {
      sopsFile = matrixSecretsFile;
      key = "matrix_registration_secret";
      restartUnits = ["matrix-synapse.service"];
    };
    # lk-jwt-service as a Synapse application service (see the lk-jwt section).
    sops.secrets.lk-jwt-as-token = {
      sopsFile = matrixSecretsFile;
      key = "lk_jwt_as_token";
    };
    sops.secrets.lk-jwt-hs-token = {
      sopsFile = matrixSecretsFile;
      key = "lk_jwt_hs_token";
    };
    # Read by Synapse (app_service_config_files) and, through LoadCredential,
    # by lk-jwt-service, so both always hold the same pair of tokens.
    sops.templates.lk-jwt-registration = {
      content = builtins.toJSON {
        id = "lk-jwt-service";
        as_token = config.sops.placeholder.lk-jwt-as-token;
        hs_token = config.sops.placeholder.lk-jwt-hs-token;
        sender_localpart = "_lk_jwt_service";
        # It must cover every local user to check room membership, but needs
        # no events (url = null) and claims nobody (exclusive = false).
        namespaces.users = [
          {
            exclusive = false;
            regex = ".*";
          }
        ];
        url = null;
        rate_limited = false;
        "io.element.msc4502.scopes" = ["urn:matrix:client:io.element.msc4502:rooms:is_joined"];
        # Synapse forwards /_matrix/{client,federation}/.../rtc/livekit/* here.
        "io.element.msc4512.proxy_prefix" = "rtc/livekit";
        "io.element.msc4512.proxy_url" = "http://127.0.0.1:${toString lkJwtPort}";
      };
      owner = "matrix-synapse";
      group = "matrix-synapse";
      mode = "0440";
      restartUnits = ["matrix-synapse.service" "lk-jwt-service.service"];
    };

    # "Continue with rhysfuller.com" (OIDC). The secret is the one registered
    # for client `rhysfullerClientId` on rhysfuller.com; Synapse reads it from
    # the file (client_secret_path), so it never enters the Nix store.
    sops.secrets.rhysfuller-oidc-client-secret = {
      sopsFile = matrixSecretsFile;
      key = "rhysfuller_oidc_client_secret";
      owner = "matrix-synapse";
      group = "matrix-synapse";
      mode = "0440";
      restartUnits = ["matrix-synapse.service"];
    };

    sops.secrets.matrix-livekit-key = {
      sopsFile = matrixSecretsFile;
      key = "matrix_livekit_key";
      restartUnits = ["livekit.service" "lk-jwt-service.service"];
    };

    # Template: Synapse extra config (registration_shared_secret, database).
    sops.templates.matrix-synapse-secrets = {
      content = ''
        registration_shared_secret: "${config.sops.placeholder.matrix-registration-secret}"
        database:
          name: psycopg2
          args:
            user: matrix-synapse
            database: matrix-synapse
            host: localhost
            password: "${config.sops.placeholder.matrix-db-password}"
      '';
      path = "/run/secrets/matrix-synapse-extra.yaml";
      owner = "matrix-synapse";
      group = "matrix-synapse";
      mode = "0440";
    };

    # Template: PostgreSQL init script (DB password from sops)
    sops.templates.matrix-db-init = {
      content = ''
        CREATE ROLE "matrix-synapse" WITH LOGIN PASSWORD $sops$${config.sops.placeholder.matrix-db-password}$sops$;
        CREATE DATABASE "matrix-synapse" WITH OWNER "matrix-synapse"
          TEMPLATE template0
          LC_COLLATE = "C"
          LC_CTYPE = "C";
      '';
      path = "/run/secrets/matrix-db-init.sql";
      owner = "postgres";
      group = "postgres";
      mode = "0440";
    };

    # --- PostgreSQL for Synapse ---
    services.postgresql = {
      enable = true;
      package = pkgs.postgresql_15;
      dataDir = "/var/lib/postgresql/15";
      initialScript = config.sops.templates.matrix-db-init.path;
    };
    # Ensure sops renders the DB init script before PostgreSQL first starts
    systemd.services.postgresql.after = ["sops-nix.service"];
    systemd.services.postgresql.wants = ["sops-nix.service"];

    # --- Synapse ---
    services.matrix-synapse = {
      # Added to the module's default extras: authlib, for rhysfuller.com login.
      extras = ["oidc"];
      enable = true;
      extraConfigFiles = [config.sops.templates.matrix-synapse-secrets.path];
      settings = {
        server_name = matrixDomain;
        public_baseurl = "https://${matrixDomain}/";
        enable_registration = true;
        # Newer Element mobile: sign up only with a registration token (create via admin API / register_new_matrix_user -c).
        registration_requires_token = true;
        # Federation disabled: do not send or accept federation.
        federation_domain_whitelist = [];
        # database (name, args with password) is in extraConfigFiles (matrix-synapse-secrets) so the secret is not in the Nix store.
        listeners = [
          {
            port = 8008;
            bind_addresses = ["127.0.0.1" "::1"];
            type = "http";
            tls = false;
            x_forwarded = true;
            resources = [
              {
                names = ["client" "federation"];
                compress = true;
              }
            ];
          }
        ];
        max_upload_size = "50M";
        max_image_pixels = "32M";
        url_preview_enabled = true;
        report_stats = false;
        presence.enabled = true;

        # Experimental features (needed for Element Call / MatrixRTC)
        experimental_features = {
          msc3266_enabled = true; # Room summary API
          msc4222_enabled = true; # SyncV2 state_after (reliable call state tracking)
          msc4143_enabled = true; # unstable /rtc/transports, for clients that haven't moved to v1
          msc4502_enabled = true; # lets lk-jwt-service check room membership
          msc4512_enabled = true; # proxies /rtc/livekit/* to lk-jwt-service
        };

        # MSC4140: delayed events for call participation signalling (prevents stuck calls)
        max_event_delay_duration = "24h";

        # "Continue with rhysfuller.com" on every client's login page. One
        # registration covers all clients (web on any subdomain, phones,
        # desktop): they all log in through Synapse, and rhysfuller.com only
        # ever returns to Synapse's callback. Passwords keep working too.
        oidc_providers = [
          {
            idp_id = "rhysfuller";
            idp_name = "rhysfuller.com";
            discover = true;
            issuer = "https://rhysfuller.com/o";
            client_id = rhysfullerClientId;
            client_secret_path = config.sops.secrets.rhysfuller-oidc-client-secret.path;
            client_auth_method = "client_secret_post";
            pkce_method = "always";
            # linked_accounts carries matrix_username; without it every login
            # looks like a new user.
            scopes = ["openid" "profile" "email" "linked_accounts"];
            user_profile_method = "userinfo_endpoint";
            # Existing ws42.top accounts are linked by matching username, on
            # first login; after that Synapse follows the rhysfuller.com `sub`.
            allow_existing_users = true;
            user_mapping_provider.config = {
              subject_claim = "sub";
              # matrix_username is set by Rhys, so it's trusted to match an
              # existing account ("x", "@x" or "@x:ws42.top"; another
              # server's ID is ignored). Without one, the suggestion gets a
              # "new-" prefix so it can never match, and so take over, an
              # existing account (bots included); confirm_localpart then lets
              # a new user pick any free name.
              localpart_template = ''
                {%- set m = (user.matrix_username or "") | trim -%}
                {%- if m and (":" not in m or m.endswith(":${matrixDomain}")) -%}
                {{ m.split(":")[0].lstrip("@") }}
                {%- else -%}
                new-{{ user.preferred_username }}
                {%- endif -%}
              '';
              confirm_localpart = true;
              # These only apply when a new account is created.
              display_name_template = "{{ user.name or user.preferred_username }}";
              email_template = "{% if user.email_verified %}{{ user.email }}{% endif %}";
            };
          }
        ];
        # Web clients we trust skip Synapse's "Continue to …?" page after SSO.
        sso.client_whitelist = [
          "https://${matrixDomain}/"
          "https://element.${matrixDomain}/"
          "https://chat.${matrixDomain}/"
          "https://s-comm.${matrixDomain}/"
        ];

        # lk-jwt-service runs as an application service (registration above).
        app_service_config_files = [config.sops.templates.lk-jwt-registration.path];

        # MatrixRTC transports, served at /_matrix/client/v1/rtc/transports.
        # m.livekit: current clients, which get tokens through Synapse
        # (proxied to lk-jwt-service). livekit + livekit_service_url: the
        # legacy shape, same as the rtc_foci in .well-known, for older clients.
        # The url must equal lk-jwt-service's LIVEKIT_URL exactly.
        matrix_rtc = {
          transports = [
            {
              type = "m.livekit";
              url = livekitWsUrl;
            }
            {
              type = "livekit";
              livekit_service_url = "https://${matrixDomain}/_lk-jwt/";
            }
          ];
          advertise_msc4195_stable = true;
        };

        # Rate limits tuned for call heartbeats / E2EE key sharing
        rc_message = {
          per_second = 0.5;
          burst_count = 30;
        };
        rc_delayed_event_mgmt = {
          per_second = 1;
          burst_count = 20;
        };
      };
    };

    # --- LiveKit (SFU for Matrix voice/video via Element Call) ---
    # Shared group so both nginx and livekit can read the ACME TLS certs (needed for TURN TLS)
    users.groups.acme-ws42 = {};
    security.acme.certs.${matrixDomain} = {
      group = "acme-ws42";
      # Restart livekit when certs renew so it picks up the new files
      reloadServices = ["livekit.service"];
    };
    users.users.nginx.extraGroups = ["acme-ws42"];
    systemd.services.livekit.serviceConfig.SupplementaryGroups = ["acme-ws42"];

    services.livekit = {
      enable = true;
      keyFile = config.sops.secrets.matrix-livekit-key.path;
      settings = {
        port = 7880;

        # --- Call/screenshare diagnostics ("medium") ---
        # Read with: journalctl -u livekit -o cat | jq -c 'select(.level != "debug" or (.logger | endswith(".cc")))'
        logging = {
          level = "info";
          json = true;
          # pion (WebRTC stack) defaults to error; warn surfaces ICE/DTLS/
          # connection trouble without per-packet noise.
          pion_level = "warn";
          # Congestion control: bandwidth estimates and layer allocation,
          # i.e. why a screenshare drops resolution or stutters.
          component_levels."transport.cc" = "debug";
        };
        # Prometheus metrics (packet loss, jitter, NACK/PLI, bitrate, forward
        # latency). Not in allowedTCPPorts, so only reachable on the box:
        #   curl -s localhost:6789/metrics | grep -E 'livekit_(packet|jitter|nack|pli|forward)'
        prometheus.port = 6789;

        # Participant join/leave events to lk-jwt-service, which uses them to
        # end a dropped user's call membership instead of leaving a ghost in
        # the call. api_key is the key's *name* (the secret stays in sops) and
        # must be the one lk-jwt-service signs with.
        webhook = {
          api_key = "lk-jwt-service";
          urls = ["http://127.0.0.1:${toString lkJwtPort}/sfu_webhook"];
        };
        # Live room/track state during a call: curl -s localhost:7070/debug/rooms
        debug_handler.port = 7070;

        rtc = {
          # Periodic SFU forwarding-latency summaries in the log
          forward_stats = {
            summary_interval = "1m";
            report_interval = "1m";
            report_window = "5m";
          };
          port_range_start = 50000;
          port_range_end = 51000;
          # STUN discovers external IP and creates NAT mapping (158.101.121.4/10.0.0.221)
          # so LiveKit binds to the internal IP but advertises the external one.
          # This mapping is needed for TURN relay to work on Oracle Cloud NAT.
          use_external_ip = true;
          node_ip = "158.101.121.4";
        };
        turn = {
          enabled = true;
          domain = matrixDomain;
          udp_port = 3478;
          tls_port = 5349;
          # TURN relay range must match firewall — default is 1024-30000 which is blocked
          relay_range_start = 50000;
          relay_range_end = 51000;
          cert_file = "/var/lib/acme/${matrixDomain}/fullchain.pem";
          key_file = "/var/lib/acme/${matrixDomain}/key.pem";
        };
      };
    };

    # --- LiveKit JWT Service ---
    services.lk-jwt-service = {
      enable = true;
      keyFile = config.sops.secrets.matrix-livekit-key.path;
      livekitUrl = livekitWsUrl;
      port = lkJwtPort;
      # TEMPORARY: nixpkgs' cargo setup hook now exports AWS_LC_SYS_USE_SYSTEM=1
      # for every Rust build, and lk-jwt-service 0.9.0 does not list aws-lc, so
      # its aws-lc-sys panics ("requires a system-installed AWS-LC") and there
      # is no cached build either. Unsetting it builds the bundled copy, as
      # before. Drop once nixpkgs' lk-jwt-service builds on its own again.
      package = pkgs.lk-jwt-service.overrideAttrs (old: {
        preBuild =
          (old.preBuild or "")
          + ''
            unset AWS_LC_SYS_USE_SYSTEM
          '';
      });
    };
    # Application-service mode (required from 0.11; supported since 0.10).
    # Clients on the current MatrixRTC API ask Synapse for tokens and Synapse
    # proxies to this service; older clients still hit /sfu/get and /get_token
    # through nginx's /_lk-jwt/, which now also verify room membership.
    systemd.services.lk-jwt-service = {
      environment = {
        LIVEKIT_HS_SERVER_NAME = matrixDomain;
        LIVEKIT_AS_REGISTRATION_FILE = "/run/credentials/lk-jwt-service.service/registration";
        # Talk to Synapse directly rather than out through the public URL.
        LIVEKIT_CS_API_URL_OVERRIDES = "${matrixDomain}=http://127.0.0.1:8008";
        # Backstop for missed webhooks: re-check delegated leaves this often.
        LIVEKIT_SANITY_CHECK_INTERVAL_SECONDS = "30";
        # 0.10.x refuses to start without it; 0.11 removed it -- drop then.
        LIVEKIT_FULL_ACCESS_HOMESERVERS = matrixDomain;
      };
      serviceConfig.LoadCredential = ["registration:${config.sops.templates.lk-jwt-registration.path}"];
      after = ["matrix-synapse.service"];
    };

    # --- TLS with ACME (Let's Encrypt); use your userconfig email ---
    security.acme = {
      acceptTerms = true;
      defaults.email = acmeEmail;
    };

    # --- Nginx: 80 and 443 (Matrix client + federation) ---
    services.nginx = {
      enable = true;
      recommendedGzipSettings = true;
      recommendedBrotliSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
      clientMaxBodySize = "50m"; # match Synapse max_upload_size

      virtualHosts.${matrixDomain} = {
        forceSSL = true;
        enableACME = true;

        # Element Web at / – login/signup with homeserver already set to ws42.top
        root = elementWeb;
        # SPA: serve index.html for client-side routes (e.g. /login, /register)
        locations =
          {
            "/" = {
              tryFiles = "$uri $uri/ /index.html";
            };
            # Element Web's "get the app" page, hard-wired to Element's apps.
            # FluffyChat's site has the store and F-Droid links instead.
            "/mobile_guide/".return = "302 https://fluffychat.im/";
            "/.well-known/matrix/server" = {
              return = "200 '{\"m.server\": \"${matrixDomain}:443\"}'";
              extraConfig = ''
                default_type application/json;
                add_header Access-Control-Allow-Origin *;
              '';
            };
            "/.well-known/matrix/client" = {
              return = "200 '{\"m.homeserver\": {\"base_url\": \"https://${matrixDomain}\"}, \"org.matrix.msc4143.rtc_foci\": [{\"type\": \"livekit\", \"livekit_service_url\": \"https://${matrixDomain}/_lk-jwt/\"}]}'";
              extraConfig = ''
                default_type application/json;
                add_header Access-Control-Allow-Origin *;
              '';
            };
            # Element Classic (and some clients) open this URL for sign-up; Synapse no longer serves it.
            # Redirect straight to Element Web sign-up so users land on the form (smooth for non-tech users).
            "/_matrix/static/client/register" = {
              return = "302 https://${matrixDomain}/#/register";
              extraConfig = "add_header Cache-Control \"no-store\";";
            };
            "/_matrix/static/client/register/" = {
              return = "302 https://${matrixDomain}/#/register";
              extraConfig = "add_header Cache-Control \"no-store\";";
            };
            "/_matrix/" = {
              proxyPass = "http://127.0.0.1:8008";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_connect_timeout 10s;
                proxy_read_timeout 60s;
              '';
            };
            "/_synapse/client/" = {
              proxyPass = "http://127.0.0.1:8008";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_connect_timeout 10s;
                proxy_read_timeout 60s;
              '';
            };
            "/_synapse/admin/" = {
              proxyPass = "http://127.0.0.1:8008";
              proxyWebsockets = true;
              extraConfig = ''
                allow 127.0.0.1;
                allow ::1;
                deny all;
                proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                proxy_set_header X-Forwarded-Proto $scheme;
                proxy_set_header Host $host;
                proxy_connect_timeout 10s;
                proxy_read_timeout 60s;
              '';
            };
            # LiveKit proxy (websocket support via proxyWebsockets)
            "/_livekit/" = {
              proxyPass = "http://127.0.0.1:7880/";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_connect_timeout 10s;
                proxy_read_timeout 86400s;
              '';
            };
            # lk-jwt-service proxy
            "/_lk-jwt/" = {
              proxyPass = "http://127.0.0.1:8080/";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_connect_timeout 10s;
                proxy_read_timeout 60s;
              '';
            };
          }
          // (pkgs.lib.optionalAttrs (builtins.isPath elementWelcomeBackground) {
            "/custom/" = {
              root = welcomeBgRoot;
              extraConfig = "default_type image/png;";
            };
          });
      };

      # --- FluffyChat Web at chat.ws42.top (static; talks to ws42.top directly) ---
      virtualHosts.${chatDomain} = {
        forceSSL = true;
        enableACME = true;
        root = fluffychatWeb;
        locations."/" = {
          tryFiles = "$uri $uri/ /index.html";
        };
        # Don't let browsers keep a stale app shell after a deploy
        locations."= /index.html".extraConfig = "add_header Cache-Control \"no-cache\";";
        locations."= /config.json".extraConfig = "add_header Cache-Control \"no-cache\";";
        locations."= /flutter_service_worker.js".extraConfig = "add_header Cache-Control \"no-cache\";";
      };

      # --- s-comm Web at s-comm.ws42.top (static; talks to ws42.top directly) ---
      virtualHosts.${scommDomain} = {
        forceSSL = true;
        enableACME = true;
        root = scommWeb;
        locations."/" = {
          tryFiles = "$uri $uri/ /index.html";
        };
        # A missing script must 404, not fall back to index.html: the browser
        # would load the HTML as the E2EE worker and calls would hang on join.
        locations."~ \\.(js|wasm|mjs)$".tryFiles = "$uri =404";
        # Don't let browsers keep a stale app shell after a deploy
        locations."= /index.html".extraConfig = "add_header Cache-Control \"no-cache\";";
        locations."= /config.json".extraConfig = "add_header Cache-Control \"no-cache\";";
        locations."= /flutter_service_worker.js".extraConfig = "add_header Cache-Control \"no-cache\";";
      };

      # --- Synapse Admin UI at admin.ws42.top ---
      virtualHosts.${adminDomain} = {
        forceSSL = true;
        enableACME = true;

        root = synapseAdmin;

        locations."/" = {
          tryFiles = "$uri $uri/ /index.html";
        };
        locations."/_matrix/" = {
          proxyPass = "http://127.0.0.1:8008";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header Host ${matrixDomain};
            proxy_connect_timeout 10s;
            proxy_read_timeout 60s;
          '';
        };
        locations."/_synapse/" = {
          proxyPass = "http://127.0.0.1:8008";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header Host ${matrixDomain};
            proxy_connect_timeout 10s;
            proxy_read_timeout 60s;
          '';
        };
      };
    };

    # Push rules for call suppression already applied to all current users.
    # To apply for new users, log in as @admin:ws42.top via Element and use
    # the admin API manually. No persistent admin token stored.

    # --- Firewall: HTTP/HTTPS and LiveKit (UDP 50000-51000) ---
    networking.firewall = {
      allowedTCPPorts = [80 443 3478 5349 7881];
      allowedUDPPortRanges = [
        {
          from = 3478;
          to = 3478;
        }
        {
          from = 50000;
          to = 51000;
        }
      ];
    };
  };
}
