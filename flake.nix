{
  description = "zephyr — one flake for the machine, the user, and the agents that live here";

  inputs = {
    # Same nixpkgs rev as the running system (/etc/nixos/flake.lock) so HM and
    # NixOS share store paths instead of pulling two worlds.
    nixpkgs.url = "github:NixOS/nixpkgs/e158d9ed9b51c98974c5e66e1ba1c9e0255fecaa";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Codex CLI tracks upstream faster than nixpkgs.
    codex-cli-nix.url = "github:sadjow/codex-cli-nix";

    # Pi coding agent (official upstream flake tracks releases faster than
    # nixpkgs; follow our pin so HM and NixOS keep sharing one nixpkgs).
    pi = {
      url = "github:earendil-works/pi/stable";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-darwin-x64.follows = "nixpkgs";
    };

    # herdr source, pinned to the same tag as the nixpkgs binary. Only used for
    # its agent skill, so the skill can never drift from the installed CLI.
    herdr-src = {
      url = "github:herdrdev/herdr/v0.9.1";
      flake = false;
    };

    # Host-private modules (guest users, AdGuard hash, sops secrets, tailnet hostname).
    zephyr-private = {
      url = "git+ssh://git@github.com/alt-glitch/zephyr-private.git";
    };
  };

  outputs = inputs@{ self, nixpkgs, home-manager, nixos-hardware, sops-nix, zephyr-private, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; config = {
          allowUnfree = true;
        };
      };
      tsHost = zephyr-private.meta.tailscaleHost;
    in
    {
      # ── user layer: agents can `home-manager switch` this without sudo ──
      homeConfigurations.sidbin = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = { inherit inputs tsHost; };
        modules = [
          ./home
          zephyr-private.homeManagerModules.default
        ];
      };

      # ── system layer: agents BUILD + diff this; a human runs the one sudo ──
      # Source of truth for the running system (nh's flake = ~/zephyr).
      nixosConfigurations.zephyr = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/zephyr/configuration.nix
          zephyr-private.nixosModules.default
          nixos-hardware.nixosModules.asus-zephyrus-gu603h
          sops-nix.nixosModules.sops
        ];
      };

      # `nix develop ~/zephyr` — tools for hacking on this repo itself
      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [ nh nvd nix-output-monitor nixfmt sops age ];
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
