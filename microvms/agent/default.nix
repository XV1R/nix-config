# agent — the personal Hermes agent (NousResearch/hermes-agent), running
# inside a MicroVM on titan. Hermes runs as the gateway systemd service
# from hermes' own NixOS module: always-on, own `hermes` system user,
# state on the /var/lib/hermes volume (memory, skills, sessions, cron —
# the "grows with you" data), secrets from the read-only host share.
#
# Reached like every other machine here: it joins the tailnet with its own
# identity and runs the same Rex login server as saturn and titan, so
# `rex -S agent` opens terminals on it from any device — including a
# `hermes` TUI pane (addToSystemPackages shares HERMES_HOME with the
# gateway, so interactive sessions and the service share one brain).
#
# Persistence follows the microvm.nix model: / is a tmpfs, the guest is
# disposable. Hermes state and tailscaled state live on volumes; xavier's
# home is rebuilt from Home Manager on every boot (nothing precious in
# it — the agent's state is the volume).
#
# One-time enrollment: no auth key — bring the VM up, then run
#   ssh -p 2222 root@titan.taildcacd.ts.net 'tailscale up'
# (the 2222 forward below) and authenticate at the printed URL. The
# tailscale state volume keeps the login across VM rebuilds.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: {
  imports = [
    ../../vars.nix
    ../../modules/tailscale.nix
    inputs.rex.nixosModules.default
    ../../modules/rex.nix
    inputs.hermes.nixosModules.default
    inputs.home-manager.nixosModules.home-manager
  ];

  networking.hostName = "agent";

  microvm = {
    hypervisor = "qemu";
    vcpu = 2;
    mem = 3072;

    # User-mode networking: outbound-only NAT (the agent reaches the
    # internet; the tailnet reaches it through tailscaled, DERP-relayed).
    interfaces = [
      {
        type = "user";
        id = "agent";
        mac = "02:00:00:41:47:01";
      }
    ];

    # Emergency/management SSH from the tailnet:
    #   ssh -p 2222 xavier@titan.taildcacd.ts.net
    # (titan's firewall lets tailnet traffic through on any port).
    forwardPorts = [
      {
        proto = "tcp";
        from = "host";
        host.port = 2222;
        guest.port = 22;
      }
    ];

    volumes = [
      {
        image = "tailscale-state.img";
        mountPoint = "/var/lib/tailscale";
        size = 64;
      }
      {
        image = "hermes-state.img";
        mountPoint = "/var/lib/hermes";
        size = 8192;
      }
    ];

    shares = [
      {
        tag = "ro-store";
        proto = "virtiofs";
        source = "/nix/store";
        mountPoint = "/nix/.ro-store";
        readOnly = true;
      }
      {
        # Root-only host directory, shared read-only. uid 0 stays uid 0
        # under virtiofs, so only the activation script (root) reads it;
        # neither xavier nor the agent can.
        tag = "secrets";
        proto = "virtiofs";
        source = "/var/lib/microvm-secrets";
        mountPoint = "/run/microvm-secrets";
        readOnly = true;
      }
    ];
  };

  # Hermes configures its state during NixOS activation, before stage-2 mounts.
  fileSystems."/var/lib/hermes".neededForBoot = true;
  fileSystems."/run/microvm-secrets".neededForBoot = true;

  # Block symlink traversal by the root activation script, not by Hermes at runtime.
  system.activationScripts."hermes-agent-setup".text = lib.mkMerge [
    (lib.mkBefore ''
      ${lib.getExe' pkgs.util-linux "unshare"} --mount --propagation private \
        ${lib.getExe pkgs.bash} -ec '
          mount -o remount,bind,nosymfollow -- "$1"
          exec ${lib.getExe pkgs.bash} -e
        ' _ ${lib.escapeShellArg config.services.hermes-agent.stateDir} <<'HERMES_AGENT_SETUP'
    '')
    (lib.mkAfter ''
      HERMES_AGENT_SETUP
    '')
  ];

  # Hermes: the persistent agent. GLM via the z.ai provider — Hermes
  # auto-detects which z.ai endpoint (global / China / coding plan)
  # accepts the key. The key itself never enters the Nix store: it is
  # read from the secrets share at activation and written to
  # $HERMES_HOME/.env (on the state volume). Discord joins later by
  # adding DISCORD_BOT_TOKEN to the same file and restarting.
  services.hermes-agent = {
    enable = true;
    # "Always running": restart on any exit, boot with the VM.
    restart = "always";
    environmentFiles = ["/run/microvm-secrets/hermes-env"];
    # hermes CLI on PATH with HERMES_HOME shared with the service, so
    # `rex -S agent` TUI sessions and the gateway share state.
    addToSystemPackages = true;
    settings = {
      model = {
        provider = "zai";
        default = "glm-5.3";
      };
    };
  };

  # Emergency and enrollment SSH (see forwardPorts above). Key-only.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # uid 1000 aligns with nothing on the host (this guest's home is
  # disposable); the hermes group grants shared-state access for the
  # interactive CLI/TUI.
  users.users.xavier = {
    isNormalUser = true;
    uid = 1000;
    description = "xavier";
    extraGroups = ["wheel" "hermes"];
    openssh.authorizedKeys.keys = [config.var.loginKey];
  };

  users.users.root.openssh.authorizedKeys.keys = [config.var.loginKey];

  nixpkgs.config.allowUnfree = true;

  # hax comes from the base home.nix; build it from the locked input.
  nixpkgs.overlays = [
    (final: prev: {
      hax = final.callPackage ../../packages/hax.nix {src = inputs.hax;};
    })
  ];

  # Base Home Manager setup: the familiar shell + CLI toolbox for
  # interactive sessions inside the sandbox.
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = {inherit inputs;};
    users.xavier = {
      imports = [../../home.nix];
      home.username = "xavier";
      home.homeDirectory = "/home/xavier";
    };
  };

  system.stateVersion = "26.05";
}
