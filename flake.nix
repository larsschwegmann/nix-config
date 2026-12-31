{
  nixConfig = {
    trusted-substituters = [
      "https://cachix.cachix.org"
      "https://nixpkgs.cachix.org"
      "https://nix-community.cachix.org"
      "https://nixos-raspberrypi.cachix.org"
    ];
    trusted-public-keys = [
      "cachix.cachix.org-1:eWNHQldwUO7G2VkjpnjDbWwy4KQ/HNxht7H4SSoMckM="
      "nixpkgs.cachix.org-1:q91R6hxbwFvDqTSDKwDAV4T5PxqXGxswD8vhONFMeOE="
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
    ];
  };
  inputs = {
    nixpkgs = {
      url = "github:nixos/nixpkgs/nixos-26.11";
    };
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    # Only for hosts that were off when the rest moved to 26.11: mustafar, inference-minion and
    # kamino-prusalink (no longer used). No updates since 2026-06-30 (end of life): move them to nixpkgs
    # (and home-manager below) before using them again.
    nixpkgs-2511.url = "github:nixos/nixpkgs/nixos-25.11";
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Home Manager is a tool for managing user environments in NixOS. Only mustafar uses it, so it stays on
    # that host's release.
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs-2511";
    };

    home-manager-unstable = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # Private repo: only kamino-hoard-sync uses it. Inputs are fetched lazily, so the other hosts
    # never touch it; the host and CI fetch it with the hoardapp deploy key (ops/hoard-sync-setup.md in the private hoardapp repo).
    hoard = {
      url = "git+ssh://git@github.com/larsschwegmann/hoardapp";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Private repo: only kamino-revo uses it (fetched lazily like hoard). The host fetches it with
    # the revo deploy key (secrets/revo-deploy-key.age), CI with the REVO_DEPLOY_KEY Actions secret.
    revo = {
      url = "git+ssh://git@github.com/larsschwegmann/revo-timetracking";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Private repo: only kamino-ganggang uses it (fetched lazily like hoard and revo). The host fetches
    # it with secrets/ganggang-deploy-key.age, CI with the GANGGANG_DEPLOY_KEY Actions secret.
    ganggang = {
      url = "git+ssh://git@github.com/larsschwegmann/ganggang-events";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Raspberry Pi vendor kernel, firmware and config.txt for the desk-display host. Keeps its own
    # nixpkgs (26.05) so the kernel comes from its binary cache instead of being built.
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi/main";
  };
  outputs = inputs@{ self, nixpkgs, home-manager, ... }: {
    # Add hosts to configure here. Its nixosConfigurations.<hostname> as defined in configuration.nix
    # actually might need unstable here, not sure how tho
    nixosConfigurations.cloudgw = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/cloudgw/configuration.nix
        inputs.agenix.nixosModules.default
      ];
    };
    nixosConfigurations.mustafar = inputs.nixpkgs-2511.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/mustafar/configuration.nix
        inputs.disko.nixosModules.disko
        inputs.home-manager.nixosModules.default
      ];
    };
    nixosConfigurations.kamino-immich = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-immich/configuration.nix
      ];
    };
    nixosConfigurations.kamino-prusalink = inputs.nixpkgs-2511.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-prusalink/configuration.nix
      ];
    };
    nixosConfigurations.kamino-http-ingress = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-http-ingress/configuration.nix
        inputs.agenix.nixosModules.default
      ];
    };
    nixosConfigurations.kamino-hoard-sync = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-hoard-sync/configuration.nix
        inputs.agenix.nixosModules.default
        inputs.hoard.nixosModules.hoard-sync
      ];
    };
    nixosConfigurations.kamino-revo = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-revo/configuration.nix
        inputs.agenix.nixosModules.default
        inputs.revo.nixosModules.default
      ];
    };
    # GangGang Events (Telegram bot, Mini App, iCal feed). Setup: docs/kamino-ganggang.md.
    nixosConfigurations.kamino-ganggang = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-ganggang/configuration.nix
        inputs.agenix.nixosModules.default
        inputs.ganggang.nixosModules.default
      ];
    };
    # Always-on Claude Code box (Remote Control, podman, Xvfb). Setup: docs/kamino-claude.md.
    nixosConfigurations.kamino-claude = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/kamino-claude/configuration.nix
      ];
    };
    # Raspberry Pi 4 desk display (aarch64). SD image: desk/README.md in revo-timetracking.
    nixosConfigurations.desk-display = inputs.nixos-raspberrypi.lib.nixosSystem {
      specialArgs = {
        inherit inputs;
        inherit (inputs) nixos-raspberrypi;
      };
      modules = [
        { nixpkgs.hostPlatform = "aarch64-linux"; }
        ./hosts/desk-display/configuration.nix
        inputs.revo.nixosModules.desk-display
      ];
    };
    nixosConfigurations.inference-minion = inputs.nixpkgs-2511.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/inference-minion/configuration.nix
      ];
    };

    packages.x86_64-linux.inference-minion-usb =
      self.nixosConfigurations.inference-minion.config.system.build.image;
  };
}
