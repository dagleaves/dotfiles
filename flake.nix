{
  description = "Daniel's dotfiles - one flake for NixOS (desktop/laptop) and WSL (standalone home-manager)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Determinate Nix on NixOS, so the Nix daemon behaves the same as the
    # Determinate installer used on WSL / other distros.
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";

    treehouse = {
      url = "github:kunchenguid/treehouse";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # terminal multiplexer - not in nixpkgs, packaged by its own flake
    herdr = {
      url = "github:ogulcancelik/herdr/v0.7.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # environment engine for agent worktrees - not in nixpkgs, packaged by its own flake
    workz = {
      url = "github:dagleaves/workz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secure Boot for NixOS - signs UKIs with the sbctl keys (desktop only)
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{ self, nixpkgs, nixpkgs-unstable, home-manager, determinate, treehouse, herdr, workz, lanzaboote }:
    let
      system = "x86_64-linux";

      # Exposes bleeding-edge packages as pkgs.unstable.* (used for some CUDA libs).
      unstableOverlay = final: prev: {
        unstable = import nixpkgs-unstable {
          system = prev.stdenv.hostPlatform.system;
          config.allowUnfree = true;
        };
      };

      # Packages this repo builds itself (see pkgs/). They replace the nixpkgs
      # attribute of the same name.
      localOverlay = final: prev: {
        codex = final.callPackage ./pkgs/codex { };
      };

      mkNixos = { hostModule, username }: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          { nixpkgs.overlays = [ unstableOverlay localOverlay ]; }
          determinate.nixosModules.default
          hostModule
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.extraSpecialArgs = { inherit inputs; };
            home-manager.users.${username} = import ./home/home.nix;
          }
        ];
      };
    in
    {
      # Exposed so update scripts and CI can build them on their own,
      # e.g. `nix build .#codex`.
      packages.${system}.codex = nixpkgs.legacyPackages.${system}.callPackage ./pkgs/codex { };

      # NixOS desktop with nvidia / cuda (hostname: internal-dev-daniel)
      nixosConfigurations.desktop = mkNixos {
        hostModule = ./hosts/desktop;
        username = "danielg";
      };

      # NixOS laptop - no GPU, so no nvidia/cuda module
      nixosConfigurations.laptop = mkNixos {
        hostModule = ./hosts/laptop;
        username = "danielg";
      };

      # WSL (Ubuntu + Determinate Nix) - home-manager only, no NixOS.
      # CUDA comes from the Windows driver on WSL, so nothing GPU-related here.
      homeConfigurations."dgleaves@wsl" = home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ unstableOverlay localOverlay ];
        };
        extraSpecialArgs = { inherit inputs; };
        modules = [
          ./home/home.nix
          {
            home.username = "dgleaves";
            home.homeDirectory = "/home/dgleaves";
          }
        ];
      };
    };
}
