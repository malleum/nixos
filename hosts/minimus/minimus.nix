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
      "mechphyll"
      "pipedream"
      "reverse-ssh-hub"
      "swade"
      "ultimate-grapple"
    ];

    modules = [
      ./_hardware-configuration.nix
      ./_network.nix
      ./_server.nix
    ];
  };
}
