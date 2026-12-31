{
  hosts.malleum = {
    tags = [
      "ai"
      "amd"
      "cerbo-client"
      "cht"
      "dev"
      "efi"
      "gui"
      "lap"
      "moonlight"
      "prt"
      "src"
    ];

    modules = [./_hardware-configuration.nix];
  };
}
