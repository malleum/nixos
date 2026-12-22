{
  flake.modules.nixos.base = {
    hostConfig,
    pkgs,
    ...
  }: {
    environment.systemPackages = [pkgs.dix];

    environment.variables = {
      NH_NO_CHECKS = 1;
      # Every host gives wheel NOPASSWD sudo (modules/system/security.nix), so
      # don't ask for a password. With the default ("auto"), `--target-host`
      # prompts and hands the answer to the remote sudo, which ignores it --
      # any password "worked".
      NH_ELEVATION_STRATEGY = "passwordless";
    };

    programs = {
      nh = {
        enable = true;
        clean = {
          enable = true;
          extraArgs = "--keep 2 --keep-since 3d";
        };
        flake = hostConfig.flakePath;
      };
    };
  };
}
