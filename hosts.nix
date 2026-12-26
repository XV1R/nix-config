# Host definitions. Features in modules/ are appended per host: a module
# imported here exists on that machine, one not imported doesn't. Base Home
# Manager config (home.nix + shared modules) applies to every host.
{
  config,
  inputs,
  ...
}: let
  # hax isn't in nixpkgs yet; build it from the locked flake input.
  haxOverlay = final: prev: {
    hax = final.callPackage ./packages/hax.nix {src = inputs.hax;};
  };

  # deploy-rs' overlay builds its CLI from deploy-rs' own nixpkgs pin, which
  # has no binary cache. This README recipe keeps the overlay's lib (the
  # activate.* helpers) but swaps in our nixpkgs' binary-cached CLI, so
  # neither the activator closure nor `nix run #deploy` compiles Rust.
  deployPkgs = import inputs.nixpkgs {
    system = "x86_64-linux";
    overlays = [
      inputs.deploy-rs.overlays.default
      (final: prev: {
        deploy-rs = {
          deploy-rs = (import inputs.nixpkgs {system = "x86_64-linux";}).deploy-rs;
          lib = prev.deploy-rs.lib;
        };
      })
    ];
  };

  # Shared Home Manager wiring: one definition for every host. home.nix is
  # the shared feature set (every host); extraModules is where a host
  # appends its own.
  hmFor = user: home: extraModules: {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = {inherit inputs;};
    sharedModules = extraModules;
    users.${user} = {
      imports = [./home.nix];
      home.username = user;
      home.homeDirectory = home;
    };
  };

  # host: scutil --get LocalHostName (darwin-rebuild's default attribute)
  # user: whoami
  macHost = "Profound-xavier";
  macUser = "xavier-profound";

  mac = inputs.nix-darwin.lib.darwinSystem {
    system = "aarch64-darwin";
    specialArgs = {inherit macUser inputs;};
    modules = [
      ./darwin/configuration.nix
      ./darwin/shell.nix
      ./darwin/homebrew.nix
      inputs.nix-homebrew.darwinModules.nix-homebrew
      inputs.home-manager.darwinModules.home-manager
      {
        home-manager = hmFor macUser "/Users/${macUser}" [
          ./darwin/home.nix
          ./modules/ghostty.nix
          ./modules/starship.nix
          ./modules/dev-tools.nix
          ./modules/kache.nix
          ./modules/work.nix
        ];
        nixpkgs.overlays = [haxOverlay];
      }
    ];
  };
in {
  flake.nixosConfigurations.saturn = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    # Modules may declare {inputs, ...} to reach flake inputs
    specialArgs = {inherit inputs;};
    modules = [
      ./configuration.nix
      # Appended features (system-level):
      ./modules/steam.nix
      ./modules/epic-games.nix
      ./modules/tailscale.nix
      inputs.rex.nixosModules.default
      ./modules/rex.nix
      ./modules/miniflux.nix
      inputs.sops-nix.nixosModules.sops
      ./saturn/secrets.nix
      inputs.microvm.nixosModules.host
      ./microvms/host.nix
      inputs.home-manager.nixosModules.home-manager
      {
        # Host appends: system-level features go in modules; user-level
        # features (walker, gnome, machine-report, discord, …) go in the
        # Home Manager extra list.
        home-manager = hmFor "xavier" "/home/xavier" [
          inputs.walker.homeManagerModules.default
          ./modules/walker
          ./modules/gnome.nix
          ./modules/mangohud.nix
          ./modules/machine-report
          ./modules/bitwarden.nix
          ./modules/discord.nix
          ./modules/prismlauncher.nix
          ./modules/ghostty.nix
          ./modules/deadlock-mod-manager.nix
          ./modules/devin-cli.nix
          ./modules/hermes-client.nix
        ];
        nixpkgs.overlays = [haxOverlay];
        # Bare `nixpkgs#` references (incl. comma) resolve to the exact
        # locked rev this system was built from.
        nix.registry.nixpkgs.flake = inputs.nixpkgs;
      }
    ];
  };

  # ThinkPad T490s, repurposed as a headless tailnet server. Same shared
  # features as saturn (tailscale, Rex login server, base Home Manager),
  # minus everything desktop: the extra-module list stays empty. The
  # hardware scan is generated on the machine at install (runbook in
  # titan/hardware-configuration.nix).
  flake.nixosConfigurations.titan = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    # Modules may declare {inputs, ...} to reach flake inputs
    specialArgs = {inherit inputs;};
    modules = [
      ./titan/configuration.nix
      ./vars.nix
      inputs.sops-nix.nixosModules.sops
      ./titan/secrets.nix
      # Appended features (system-level):
      ./modules/tailscale.nix
      inputs.rex.nixosModules.default
      ./modules/rex.nix
      ./modules/miniflux.nix
      ./titan/miniflux.nix
      ./modules/health-bridge.nix
      # The agent MicroVM (see microvms/titan.nix).
      inputs.microvm.nixosModules.host
      ./microvms/titan.nix
      inputs.home-manager.nixosModules.home-manager
      {
        services.health-bridge.enable = true;
        # Server baseline: base home.nix only — no walker, gnome,
        # discord, … appended.
        home-manager = hmFor "xavier" "/home/xavier" [];
        nixpkgs.overlays = [haxOverlay];
        # Bare `nixpkgs#` references (incl. comma) resolve to the exact
        # locked rev this system was built from.
        nix.registry.nixpkgs.flake = inputs.nixpkgs;
      }
    ];
  };

  # deploy-rs: remote deployments to titan, from any device holding the
  # flake and saturn's SSH key:
  #   nix run ~/config#deploy -- ~/config#titan
  # Connects as root over the tailnet (root SSH is key-only — see
  # titan/configuration.nix), so activation never goes through sudo. Magic
  # rollback reverts a switch that cannot be confirmed afterwards;
  # activate.nixos special-cases systemd-boot for that.
  flake.deploy = {
    sshUser = "root";
    nodes.titan = {
      # MagicDNS name on the tailnet (the tailscale IP works too).
      hostname = "titan.taildcacd.ts.net";
      profiles.system = {
        user = "root";
        # Saturn pushes the closure it already built over the tailnet
        # instead of titan substituting from cache.nixos.org.
        fastConnection = true;
        path = deployPkgs.deploy-rs.lib.activate.nixos config.flake.nixosConfigurations.titan;
      };
    };
  };

  flake.darwinConfigurations.${macHost} = mac;

  # Alias so the Mac can be built before the real hostname is known.
  flake.darwinConfigurations.mac = mac;
}
