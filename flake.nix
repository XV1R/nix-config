{
  description = "Nix flake for saturn (NixOS) and the work Mac (nix-darwin)";

  inputs = {
    # NixOS official package source, using the nixos-26.05 branch here
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Darwin branch of the same release: better aarch64-darwin cache coverage
    nixpkgs-darwin.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";

    # For fast-moving tools whose 26.05 versions fall behind (see
    # modules/dev-tools.nix). nixpkgs-unstable, unlike nixos-unstable, is
    # gated on darwin builds too.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned to the release matching nixpkgs 26.05
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs-darwin";
    };

    # Installs and pins Homebrew itself on the Mac; what Homebrew installs
    # is declared with nix-darwin's homebrew.* options
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";

    nix-skills.url = "github:olafkfreund/nix-skills";

    # Prebuilt nix-index database: powers comma and command-not-found
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Oneshot agent (hax -p "…"): source pin for our package in packages/.
    # The repo has no flake.nix — it is a plain source pin.
    hax = {
      url = "github:OleksandrChekhovskyi/hax";
      flake = false;
    };

    # Rust and C/C++ build cache (not in nixpkgs). Keeps its own nixpkgs and
    # Rust toolchain pins; it has no binary cache, so updates build locally.
    kache.url = "github:kunobi-ninja/kache/stable";

    # Launcher: walker (frontend) + elephant (provider daemon). Imported for
    # their Home Manager modules; walker's package comes from nixpkgs, while
    # elephant uses the flake's elephant-with-providers (nixpkgs ships the
    # daemon without providers).
    elephant.url = "github:abenz1267/elephant";
    walker = {
      url = "github:abenz1267/walker";
      inputs.elephant.follows = "elephant";
    };

    # MicroVMs (see microvms/) and the Minecraft server stack for the guest
    microvm.url = "github:microvm-nix/microvm.nix";
    microvm.inputs.nixpkgs.follows = "nixpkgs";

    nix-minecraft.url = "github:Infinidoge/nix-minecraft";
    nix-minecraft.inputs.nixpkgs.follows = "nixpkgs";

    # Deadlock mod manager (GUI app only — mod selection is runtime state)
    deadlock-mod-manager.url = "github:deadlock-mod-manager/deadlock-mod-manager/b8d75988f37b8a455ab822962dd35799e6fbdd04";

    # Rex multiplexer server (prebuilt, proprietary). Preview channel: there is
    # no stable release yet. The lock pins the exact release;
    # `nix flake update rex` moves to the channel's newest. Following our
    # nixpkgs only changes which glibc/pam/patchelf the binary is patched with.
    rex.url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
    rex.inputs.nixpkgs.follows = "nixpkgs";

    # Remote NixOS deployments to titan (deploy output in hosts.nix). Keeps
    # its own nixpkgs pin for the activator toolchain, per deploy-rs' README
    # (hosts.nix swaps in our binary-cached nixpkgs CLI via the overlay).
    deploy-rs.url = "github:serokell/deploy-rs";

    # Declarative secrets encrypted in git with age (used on titan).
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The personal agent on the agent MicroVM (see microvms/agent/).
    # Keeps its own nixpkgs pin for the uv2nix toolchain; its NixOS
    # module brings its own package.
    hermes.url = "github:NousResearch/hermes-agent";

    flake-parts.url = "github:hercules-ci/flake-parts";
  };

  outputs = inputs @ {
    self,
    flake-parts,
    ...
  }:
    flake-parts.lib.mkFlake {inherit inputs;} (
      {config, ...}: {
        systems = [
          "x86_64-linux"
          "aarch64-darwin"
        ];

        imports = [./hosts.nix];

        perSystem = {pkgs, ...}: {
          # deploy-rs CLI from nixpkgs (binary-cached; the deploy-rs flake
          # input only pins the overlay/lib, see hosts.nix): deploy titan
          # with `nix run ~/config#deploy -- ~/config#titan`.
          apps = pkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
            deploy = {
              type = "app";
              program = "${pkgs.deploy-rs}/bin/deploy";
            };
          };

          # Tools for editing sops-nix secrets before rebuilding saturn.
          devShells = pkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
            default = pkgs.mkShellNoCC {
              packages = with pkgs; [sops age ssh-to-age];
            };
          };

          # `nix flake check` validates the deploy-rs schema and builds the
          # declared profiles (both advised by deploy-rs' README).
          checks = pkgs.lib.optionalAttrs pkgs.stdenv.isLinux (
            inputs.deploy-rs.lib.${pkgs.stdenv.hostPlatform.system}.deployChecks config.flake.deploy
          );

          # `nix fmt` runs alejandra over the tree. Bare `nix fmt` passes no
          # arguments, which would make alejandra read stdin, so default to `.`.
          formatter = pkgs.writeShellScriptBin "alejandra" ''
            if [[ "$#" -eq 0 ]]; then
              set -- .
            fi
            exec ${pkgs.alejandra}/bin/alejandra "$@"
          '';

          packages.default =
            if pkgs.stdenv.isLinux
            then config.flake.nixosConfigurations.saturn.config.system.build.toplevel
            else config.flake.darwinConfigurations.mac.system;
        };
      }
    );
}
