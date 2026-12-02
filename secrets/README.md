# Secrets (`sops-nix`)

Secrets for `titan` live encrypted in `secrets/titan.yaml` and are decrypted on
activation using `titan`'s SSH host key (`/etc/ssh/ssh_host_ed25519_key`).
`titan/secrets.nix` renders `hermes-env` and copies it as a regular file to
`/var/lib/microvm-secrets/hermes-env` before `microvm@agent.service` starts
(avoiding dangling symlinks and virtiofs generation rotation).

## One-time setup on `saturn`

1. Derive your local `age` private key from `saturn`'s SSH key so the `sops` CLI
   can decrypt and edit `secrets/titan.yaml`:

   ```sh
   mkdir -p ~/.config/sops/age
   nix run nixpkgs#ssh-to-age -- -private-key -i ~/.ssh/id_ed25519 > ~/.config/sops/age/keys.txt
   chmod 600 ~/.config/sops/age/keys.txt
   ```

2. Fetch `titan`'s host `age` public key over an authenticated SSH session:

   ```sh
   ssh root@titan.taildcacd.ts.net 'cat /etc/ssh/ssh_host_ed25519_key.pub' | nix run nixpkgs#ssh-to-age
   ```

3. Paste the `age1...` output into `.sops.yaml` (replacing the `&titan`
   placeholder and uncommenting both `&titan` and `*titan`).

4. Re-encrypt `secrets/titan.yaml` for `titan` and replace the placeholder
   `glm_api_key` with your real z.ai API key:

   ```sh
   nix develop --command sops updatekeys secrets/titan.yaml
   nix develop --command sops secrets/titan.yaml
   ```

5. Commit `.sops.yaml` and `secrets/titan.yaml`, then deploy with `deploy-rs`:

   ```sh
   nix run ~/config#deploy -- ~/config#titan
   ```

## Adding or rotating a secret

```sh
sops secrets/titan.yaml
nix run ~/config#deploy -- ~/config#titan
```

When the rendered `hermes-env` changes, `microvm-agent-secrets.service`
atomically replaces `/var/lib/microvm-secrets/hermes-env` and restarts
`microvm@agent.service`. Routine deploys that do not change secrets leave the
guest running.
