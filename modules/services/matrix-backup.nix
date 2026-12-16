# Off-box Matrix backups: minimus pushes to magnus over the reverse tunnel,
# using the same `oracle` key as everything else (magnus already accepts it).
# The user copy at ~/.ssh/oracle only exists while logged in (it lives in
# /run/user), so system sops decrypts the same key for the service too.
# Nothing to configure on magnus.
#
# What is backed up (everything not reproducible from this repo/sops):
#   * Postgres `matrix-synapse` (pg_dump custom format: messages, state, accounts)
#   * /var/lib/matrix-synapse/media_store (uploads)
#   * /var/lib/matrix-synapse/homeserver.signing.key
#
# When: minimus checks hourly. If the last success is < 20h old, or magnus is
# off (no reverse tunnel on minimus:2222), it does nothing. magnus is on about
# 08:00-23:00 ET, so in practice this settles at one run a day, shortly after
# magnus comes up in the morning. A run cut off by magnus shutting down just
# fails and is retried the next hour it's reachable.
#
# Nothing is staged on minimus: the dump streams straight into ssh, and media
# goes over rsync (only new files are sent).
#
# On magnus: ~/backups/matrix/
#   snapshots/<stamp>/{matrix-synapse.dump, homeserver.signing.key, media_store/, COMPLETE}
#   latest -> snapshots/<newest complete stamp>
# Media snapshots hardlink unchanged files to the previous one (--link-dest),
# so each day only costs the dump plus new uploads. Kept: the 14 newest, plus
# the newest of each month for 12 months; unfinished snapshots go after 2 days.
#
# Restore (on a rebuilt minimus with this config deployed):
#   systemctl stop matrix-synapse
#   sudo -u postgres pg_restore --clean --if-exists -d matrix-synapse <snap>/matrix-synapse.dump
#   rsync -a <snap>/media_store <snap>/homeserver.signing.key /var/lib/matrix-synapse/
#   chown -R matrix-synapse:matrix-synapse /var/lib/matrix-synapse
#   systemctl start matrix-synapse
#
# Run now, ignoring the 20h check:  sudo systemctl start matrix-backup-now
# Watch:                            journalctl -u matrix-backup -u matrix-backup-now -f
{
  flake.modules.nixos.matrix = {
    config,
    hostConfig,
    pkgs,
    ...
  }: let
    tunnelPort = 2222;
    user = hostConfig.user.username;
    postgres = config.services.postgresql.package;

    # ssh to magnus through its reverse tunnel; used directly and as rsync -e.
    backupSsh = pkgs.writeShellScript "matrix-backup-ssh" ''
      exec ${pkgs.openssh}/bin/ssh -F /dev/null \
        -i "$CREDENTIALS_DIRECTORY/oracle" \
        -p ${toString tunnelPort} \
        -o IdentitiesOnly=yes -o BatchMode=yes \
        -o HostKeyAlias=magnus -o StrictHostKeyChecking=yes \
        -o GlobalKnownHostsFile=/etc/ssh/ssh_known_hosts \
        -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 \
        "$@"
    '';

    # Runs ON magnus (sent over ssh as `bash -s`), from the home directory.
    pruner = pkgs.writeText "matrix-backup-prune.sh" ''
      set -euo pipefail
      cd backups/matrix/snapshots
      # unfinished snapshots older than 2 days
      for d in */; do
        d=''${d%/}
        if [ ! -e "$d/COMPLETE" ] && [ -n "$(find "$d" -maxdepth 0 -mtime +2)" ]; then
          echo "removing unfinished $d"; rm -rf "$d"
        fi
      done
      mapfile -t complete < <(for d in */; do d=''${d%/}; [ -e "$d/COMPLETE" ] && echo "$d"; done | sort -r)
      declare -A keep=() months=()
      i=0
      for s in "''${complete[@]}"; do
        m=''${s:0:7}
        [ $i -lt 14 ] && keep[$s]=1
        if [ -z "''${months[$m]:-}" ] && [ "''${#months[@]}" -lt 12 ]; then
          months[$m]=1; keep[$s]=1
        fi
        i=$((i + 1))
      done
      for s in "''${complete[@]}"; do
        [ -n "''${keep[$s]:-}" ] || { echo "pruning $s"; rm -rf "$s"; }
      done
    '';

    sender = pkgs.writeShellApplication {
      name = "matrix-backup";
      runtimeInputs = with pkgs; [coreutils rsync util-linux postgres];
      text = ''
        ssh_cmd=${backupSsh}
        remote="${user}@localhost"
        state=/var/lib/matrix-backup
        last="$state/last-success"

        if [ -z "''${MATRIX_BACKUP_FORCE:-}" ] && [ -e "$last" ] &&
          [ $(( $(date +%s) - $(stat -c %Y "$last") )) -lt $((20 * 3600)) ]; then
          echo "last backup $(date -r "$last" -Is), less than 20h ago; nothing to do"
          exit 0
        fi

        # magnus off <=> its reverse tunnel isn't listening here.
        if ! (exec 3<>/dev/tcp/127.0.0.1/${toString tunnelPort}) 2>/dev/null; then
          echo "magnus unreachable (no tunnel on :${toString tunnelPort}); will retry next hour"
          exit 0
        fi

        stamp=$(date -u +%Y-%m-%dT%H%MZ)
        snap="backups/matrix/snapshots/$stamp"
        latest=$("$ssh_cmd" "$remote" 'readlink backups/matrix/latest 2>/dev/null | xargs -r basename')
        echo "==> snapshot $stamp (previous: ''${latest:-none})"
        "$ssh_cmd" "$remote" "umask 077; mkdir -p $snap"

        echo "==> streaming pg_dump"
        sumfile=$(mktemp)
        trap 'rm -f "$sumfile"' EXIT
        runuser -u postgres -- pg_dump -Fc matrix-synapse |
          tee >(sha256sum | cut -d' ' -f1 > "$sumfile") |
          "$ssh_cmd" "$remote" "cat > $snap/matrix-synapse.dump"
        for _ in $(seq 100); do [ -s "$sumfile" ] && break; sleep 0.1; done
        sum=$(cat "$sumfile")
        [ -n "$sum" ] || { echo "no checksum computed" >&2; exit 1; }

        echo "==> rsync media + signing key"
        link_dest=()
        if [ -n "$latest" ]; then link_dest=(--link-dest="../$latest"); fi
        rsync -rlpt "''${link_dest[@]}" -e "$ssh_cmd" \
          /var/lib/matrix-synapse/homeserver.signing.key \
          /var/lib/matrix-synapse/media_store \
          "$remote:$snap/"

        echo "==> verify + commit"
        got=$("$ssh_cmd" "$remote" "sha256sum < $snap/matrix-synapse.dump | cut -d' ' -f1")
        if [ "$got" != "$sum" ]; then
          echo "dump checksum mismatch on magnus (truncated transfer?)" >&2
          exit 1
        fi
        "$ssh_cmd" "$remote" "date -Is > $snap/COMPLETE && ln -sfn snapshots/$stamp backups/matrix/latest && du -sh $snap/matrix-synapse.dump"
        touch "$last"

        echo "==> prune"
        "$ssh_cmd" "$remote" 'bash -s' < ${pruner}
        echo "==> done: $stamp"
      '';
    };

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${sender}/bin/matrix-backup";
      StateDirectory = "matrix-backup";
      LoadCredential = "oracle:${config.sops.secrets.matrix-backup-oracle-key.path}";
      # Stay out of the way of Synapse/LiveKit on this small box.
      Nice = 19;
      IOSchedulingClass = "idle";
      # Generous: the first run sends all media; later ones a few hundred MB.
      TimeoutStartSec = "6h";
    };
  in {
    sops.secrets.matrix-backup-oracle-key = {
      sopsFile = ../secrets/oracle-ssh.yaml;
      key = "private_key";
    };

    systemd.services.matrix-backup = {
      description = "Push Matrix DB/media/signing key backup to magnus";
      after = ["postgresql.service" "network-online.target"];
      wants = ["network-online.target"];
      inherit serviceConfig;
    };
    systemd.services.matrix-backup-now = {
      description = "Push Matrix backup to magnus now (skip the 20h check)";
      after = ["postgresql.service" "network-online.target"];
      wants = ["network-online.target"];
      environment.MATRIX_BACKUP_FORCE = "1";
      inherit serviceConfig;
    };

    systemd.timers.matrix-backup = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "hourly";
        RandomizedDelaySec = "5m";
        Persistent = true;
      };
    };
  };
}
