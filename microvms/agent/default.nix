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
  pkgs,
  ...
}: let
  inherit (config.services.hermes-agent) group stateDir user;

  skillsDir = ./skills;
  healthBridgeCli = pkgs.writeShellScriptBin "health-bridge-cli" ''
    exec ${pkgs.python3}/bin/python3 ${../../services/health-bridge/cli.py} "$@"
  '';

  # Hermes' managed scope is separate from its coarse package-manager write
  # lock: these root-owned files pin only policy keys while leaving the rest
  # of the agent's persistent config runtime-mutable. HERMES_MANAGED=false is
  # upstream's explicit opt-out from the write lock. The agent runs as the
  # unprivileged hermes user, so it cannot edit this /etc layer.
  managedHermesConfig = (pkgs.formats.yaml {}).generate "hermes-managed-config.yaml" {
    skills.external_dirs = ["${skillsDir}"];
    delegation = {
      max_iterations = 250;
      max_concurrent_children = 4;
      max_spawn_depth = 1;
      subagent_auto_approve = false;
    };
    approvals.deny = [
      "*nixos-rebuild*switch*"
      "*#deploy*"
      "*deploy-rs*"
      "*gh pr merge*"
      "*gh release*"
      "git push*"
    ];
    # Clients use the MagicDNS name even though the service binds the
    # tailscale0 address; declaring it lets that Host header through and
    # keeps the non-loopback authentication gate enabled.
    dashboard.public_url = "http://agent.taildcacd.ts.net:9119";
  };
in {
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
    vcpu = 4;
    mem = 6144;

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
        # under virtiofs, so only root-owned host service paths read it;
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

  environment.etc = {
    "hermes/config.yaml".source = managedHermesConfig;
    "hermes/.env".text = ''
      HERMES_MANAGED=false
    '';
  };

  # Hermes: the persistent agent. DeepSeek V4.1 Flash through OpenRouter.
  # The key itself never enters the Nix store: it is read from the
  # secrets share at activation and written to $HERMES_HOME/.env (on the
  # state volume). DISCORD_BOT_TOKEN reaches
  # the guest through the same secrets share; Discord behavior is tuned
  # in settings (or live in the persistent config.yaml for keys Nix
  # does not own).
  services.hermes-agent = {
    enable = true;
    # "Always running": restart on any exit, boot with the VM.
    restart = "always";
    environmentFiles = ["/run/microvm-secrets/hermes-env"];
    # xavier's Discord user ID — the gateway fails closed without an
    # allowlist. Not a secret, but it does land in the world-readable
    # Nix store, so keep it to bare numeric IDs.
    environment.DISCORD_ALLOWED_USERS = "189427906366275584";
    # hermes CLI on PATH with HERMES_HOME shared with the service, so
    # `rex -S agent` TUI sessions and the gateway share state.
    addToSystemPackages = true;
    extraPackages = with pkgs; [
      chromium
      gh
      healthBridgeCli
      python3
      uv
    ];

    # Todoist is a pinned baseline integration. Runtime-added MCP servers live
    # in the persistent config.yaml and survive rebuilds; this Nix-owned entry
    # is reasserted at activation so the OAuth registration cannot be lost.
    mcpServers.todoist = {
      url = "https://ai.todoist.net/mcp";
      auth = "oauth";
    };

    # Mutable-first baseline. Safety keys that must not be rewritten by the
    # agent live in the root-owned /etc/hermes managed scope above instead.
    settings = {
      model = {
        provider = "openrouter";
        default = "deepseek/deepseek-v4.1-flash-1214";
      };
    };

    # Hermes Desktop/backend API for clients on the tailnet. "serve" exposes
    # the API sockets without also exposing the browser admin dashboard. The
    # deployment token is required because tailnet addresses count as public
    # to Hermes' DNS-rebinding/auth boundary.
    backend = {
      mode = "serve";
      waitFor = "interface";
      interfaceName = "tailscale0";
      port = 9119;
      sessionTokenFile = "${config.services.hermes-agent.stateDir}/.secrets/backend-token";
    };
  };

  # The virtiofs secret is root-only inside the guest, while the backend runs
  # as the unprivileged hermes user. Copy it into the state volume as root
  # before the backend starts; the VM restarts when the host-side secret changes.
  systemd.services.hermes-backend-token = {
    description = "Install Hermes backend session token for the unprivileged service";
    before = ["hermes-backend.service"];
    requiredBy = ["hermes-backend.service"];
    path = [pkgs.coreutils];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      install -d -m 0700 \
        -o ${config.services.hermes-agent.user} \
        -g ${config.services.hermes-agent.group} \
        ${config.services.hermes-agent.stateDir}/.secrets
      install -m 0400 \
        -o ${config.services.hermes-agent.user} \
        -g ${config.services.hermes-agent.group} \
        /run/microvm-secrets/hermes-dashboard-token \
        ${config.services.hermes-agent.stateDir}/.secrets/backend-token
    '';
  };

  # The backend binds only tailscale0's address; open its port there alone.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [9119];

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
