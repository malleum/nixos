{inputs, ...}: {
  flake.modules.homeManager.dev = {
    lib,
    nixosConfig,
    pkgs,
    ...
  }: let
    inherit (pkgs.stdenv.hostPlatform) system;

    # ago, domain, rask and weave are flake inputs with no binary cache behind
    # them, so a `dev` host only gets them if it also took `src`
    # (modules/meta/source-builds.nix). Every host with `dev` takes `src` today;
    # this is what keeps that true for the next minimal one.
    ownLanguages = [
      inputs.domain.packages.${system}.default
      inputs.rask.packages.${system}.default
      inputs.weave.packages.${system}.default
    ];
  in {
    home.packages =
      lib.optionals nixosConfig.local.buildFromSource ownLanguages
      ++ (with pkgs; [
        alejandra
        beamPackages.elixir
        clang-tools
        gcc
        gnumake
        go
        jdk
        lua
        nodejs
        python3
        typst
      ]);
  };
}
