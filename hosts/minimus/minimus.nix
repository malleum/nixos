{
  hosts.minimus = {
    tags = [
      "balefire"
      "cerbo-client"
      "efi"
      "heartstone"
      "malleusite"
      "matrix"
      # "mc" -- Minecraft retired here 2026-12-16 (disk space); world backed
      # up to magnus:~/mc-backups/minecraft-backup-2026-12-16.tar.gz
      # Off since 2026-12-16 because they were unused. The modules are kept, so
      # uncomment a tag to bring its relay back:
      # "mechphyll"        -- ~1 KB of traffic in a week
      # "pipedream"        -- last visitor Oct 10
      # "ultimate-grapple" -- no players; it only sent idle traffic out
      "reverse-ssh-hub"
      "swade"
    ];

    modules = [
      ./_hardware-configuration.nix
      ./_network.nix
      ./_server.nix
    ];
  };
}
