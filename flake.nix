{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Kept on purpose even when nothing uses it: `pkgs.stable.<name>` (overlay
    # in modules/meta/nixpkgs.nix) is the quick way out when something breaks
    # on unstable. Not a cleanup candidate.
    stable.url = "github:NixOS/nixpkgs/nixos-26.05";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    import-tree.url = "github:vic/import-tree";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Defaults to its own pinned nixpkgs from 2023-04, which would be
    # evaluated and fetched in full alongside ours.
    fix-python = {
      url = "github:GuillaumeDesforges/fix-python";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:danth/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    waywall = {
      url = "github:malleum/waywall";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    malleusite = {
      url = "github:malleum/malleusite";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Private like malleusite: fetched with the GitHub token from modules/meta/nix.nix.
    swadesite = {
      url = "github:malleum/swadesite";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    hjem = {
      url = "github:malleum/hjem";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    iamb = {
      url = "github:malleum/iamb";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    cls = {
      url = "github:malleum/cls";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    ago = {
      url = "github:libertyluthermoffitt/ago/nunc";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    domain = {
      url = "github:rfuller25/domainlang";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rask = {
      url = "github:malleum/rask";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    weave = {
      url = "github:malleum/weave";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    jay = {
      url = "git+https://github.com/mahkoh/jay?submodules=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lerni = {
      url = "github:malleum/laering_norsk/esperanto-tool";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    termword = {
      url = "github:malleum/termword";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    teno = {
      url = "github:malleum/teno";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    mechphyll = {
      url = "github:LibertyLutherMoffitt/mechphyll/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ultimate-grapple = {
      url = "github:malleum/ultimategrapple/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    heartstone = {
      url = "github:malleum/heartstone";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pipedream = {
      url = "github:malleum/pipedream";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cerbo = {
      url = "github:malleum/cerbo";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # s-comm (FluffyChat fork). No `follows`: it pins the newer Flutter it
    # needs. `stable` only moves to release tags, so s-comm.ws42.top on
    # minimus serves releases; `s-comm-dev` follows every change, for the
    # desktop app via `src`.
    s-comm.url = "github:LibertyLutherMoffitt/s-comm/stable";
    s-comm-dev.url = "github:LibertyLutherMoffitt/s-comm/s-comm";
    mc = {
      url = "github:malleum/mc";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Both track upstream releases within hours, unlike nixpkgs. Bump just
    # these two with `claude-up` (modules/scripts/_claude-up.nix).
    claude-code = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-desktop = {
      url = "github:aaddrick/claude-desktop-debian";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = inputs:
    inputs.flake-parts.lib.mkFlake {inherit inputs;} (
      inputs.import-tree [
        ./hosts
        ./modules
      ]
    );
}
