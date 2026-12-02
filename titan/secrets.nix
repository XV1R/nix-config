# SOPS secrets for titan. Decrypts secrets/titan.yaml using titan's SSH
# host key (converted to age internally by sops-nix) and materializes
# /var/lib/microvm-secrets/hermes-env as a regular file for the agent VM.
{
  config,
  pkgs,
  ...
}: {
  sops = {
    defaultSopsFile = ../secrets/titan.yaml;
    age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];

    secrets.glm_api_key = {};

    # Rendered as an env file on the host; future keys (e.g. DISCORD_BOT_TOKEN)
    # join the same template.
    templates."hermes-env" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content = ''
        GLM_API_KEY=${config.sops.placeholder.glm_api_key}
      '';
      restartUnits = ["microvm-agent-secrets.service"];
    };
  };

  # Copy the rendered template into /var/lib/microvm-secrets/hermes-env as a
  # regular file instead of sharing /run/secrets over virtiofs: sops-nix
  # symlinks templates into /run/secrets.d/<gen>/ (dangling inside the guest)
  # and rotates generations on switch (which empties running virtiofs mounts,
  # microvm.nix#239). Only restarts the VM when the file content actually changes.
  systemd.services.microvm-agent-secrets = {
    description = "Sync sops-nix hermes-env into the agent microVM secrets share";
    before = ["microvm@agent.service"];
    requiredBy = ["microvm@agent.service"];
    wantedBy = ["multi-user.target"];
    path = [pkgs.coreutils pkgs.diffutils pkgs.systemd];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      src=${config.sops.templates."hermes-env".path}
      dst=/var/lib/microvm-secrets/hermes-env
      install -d -m 0700 -o root -g root /var/lib/microvm-secrets
      if [ ! -e "$dst" ] || ! cmp -s "$src" "$dst"; then
        tmp=$(mktemp /var/lib/microvm-secrets/.hermes-env.XXXXXX)
        trap 'rm -f "$tmp"' EXIT
        chmod 0400 "$tmp"
        cat "$src" > "$tmp"
        mv -f "$tmp" "$dst"
        trap - EXIT
        if systemctl is-active --quiet microvm@agent.service; then
          systemctl restart --no-block microvm@agent.service
        fi
      fi
    '';
  };
}
