{
  hosts.minimus = {
    tags = [
      "balefire"
      "cerbo-client"
      "efi"
      # s-comm's GIF search through Klipy. Stays off (with a warning) until
      # modules/secrets/klipy.yaml holds the API key; see services/gif-proxy.nix.
      "gif-proxy"
      "heartstone"
      "malleusite"
      "matrix"
      # Minecraft. Off 2026-12-16 to 2026-12-17 for disk space; the world was
      # restored from magnus:~/mc-backups/minecraft-backup-2026-12-16.tar.gz
      "mc"
      # Off since 2026-12-16 because they were unused. The modules are kept, so
      # uncomment a tag to bring its relay back:
      # "mechphyll"        -- ~1 KB of traffic in a week
      # "pipedream"        -- last visitor Oct 10
      # "ultimate-grapple" -- no players; it only sent idle traffic out
      "reverse-ssh-hub"
      "swade"
      # s-comm's Android push gateway. Stays off (with a warning) until
      # modules/secrets/sygnal.yaml holds the Firebase key; see services/sygnal.nix.
      "sygnal"
    ];

    modules = [
      ./_hardware-configuration.nix
      ./_network.nix
      ./_server.nix
    ];
  };
}
