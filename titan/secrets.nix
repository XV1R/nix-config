# SOPS secrets for titan. Decrypts secrets/titan.yaml using titan's
# post-quantum age identity (provisioned outside the Nix store) and
# materializes regular files under /var/lib/microvm-secrets for the agent VM.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # Key names remain visible in encrypted sops YAML even though values do not.
  # Detecting optional keys keeps titan deployable before those PATs exist.
  hasDevinApiKey = lib.hasInfix "devin_api_key:" (builtins.readFile ../secrets/titan.yaml);
  hasYnabPat = lib.hasInfix "ynab_pat:" (builtins.readFile ../secrets/titan.yaml);
in {
  sops = {
    defaultSopsFile = ../secrets/titan.yaml;
    age = {
      keyFile = "/var/lib/sops-nix/age_key";
      sshKeyPaths = [];
    };

    secrets =
      {
        openrouter_api_key = {};
        discord_bot_token = {};
        hermes_dashboard_token = {
          sopsFile = ../secrets/hermes-dashboard.yaml;
          key = "dashboard_token";
        };
      }
      // lib.optionalAttrs hasDevinApiKey {
        devin_api_key = {};
      }
      // lib.optionalAttrs hasYnabPat {
        ynab_pat = {};
      };

    # Rendered as env/config files on the host; future keys join hermes-env.
    templates."hermes-env" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content =
        ''
          OPENROUTER_API_KEY=${config.sops.placeholder.openrouter_api_key}
          DISCORD_BOT_TOKEN=${config.sops.placeholder.discord_bot_token}
        ''
        + (
          if hasDevinApiKey
          then ''
            DEVIN_API_KEY=${config.sops.placeholder.devin_api_key}
          ''
          else ""
        )
        + (
          if hasYnabPat
          then ''
            YNAB_PAT=${config.sops.placeholder.ynab_pat}
          ''
          else ""
        );
      restartUnits = ["microvm-agent-secrets.service"];
    };

    templates."hermes-dashboard-token" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content = ''
        ${config.sops.placeholder.hermes_dashboard_token}
      '';
      restartUnits = ["microvm-agent-secrets.service"];
    };
  };

  # The post-quantum identity is secret key material, so it is provisioned
  # outside the Nix store. Keep its directory and permissions tight.
  systemd.tmpfiles.rules = [
    "d /var/lib/sops-nix 0700 root root - -"
    "z /var/lib/sops-nix/age_key 0400 root root - -"
  ];

  # Copy the rendered templates into /var/lib/microvm-secrets as regular
  # files instead of sharing /run/secrets over virtiofs: sops-nix symlinks
  # templates into /run/secrets.d/<gen>/ (dangling inside the guest) and
  # rotates generations on switch (which empties running virtiofs mounts,
  # microvm.nix#239). Only restarts the VM when a file content actually changes.
  systemd.services.microvm-agent-secrets = {
    description = "Sync sops-nix agent secrets into the microVM secrets share";
    before = ["microvm@agent.service"];
    requiredBy = ["microvm@agent.service"];
    wantedBy = ["multi-user.target"];
    path = [pkgs.coreutils pkgs.diffutils pkgs.systemd];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      changed=0

      sync_one() {
        src=$1
        dst=$2
        if [ ! -e "$dst" ] || ! cmp -s "$src" "$dst"; then
          tmp=$(mktemp /var/lib/microvm-secrets/.sync.XXXXXX)
          chmod 0400 "$tmp"
          cat "$src" > "$tmp"
          mv -f "$tmp" "$dst"
          changed=1
        fi
      }

      install -d -m 0700 -o root -g root /var/lib/microvm-secrets
      sync_one ${config.sops.templates."hermes-env".path} /var/lib/microvm-secrets/hermes-env
      sync_one ${config.sops.templates."hermes-dashboard-token".path} /var/lib/microvm-secrets/hermes-dashboard-token

      if [ "$changed" = 1 ] && systemctl is-active --quiet microvm@agent.service; then
        systemctl restart --no-block microvm@agent.service
      fi
    '';
  };
}
