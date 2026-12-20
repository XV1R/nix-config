# Secrets (`sops-nix`)

Encrypted files:

- `secrets/titan.yaml` contains Titan-only secrets. `openrouter_api_key` and
  the Discord bot token are rendered into `hermes-env` for the agent MicroVM.
  If present, optional `devin_api_key` is also rendered there for Devin Cloud
  coding handoffs, and optional `ynab_pat` is rendered as `YNAB_PAT` for
  YNAB API access. Optional `miniflux_admin_password` enables Titan's Miniflux
  service and bootstraps its initial `xavier` admin account.
- `secrets/hermes-dashboard.yaml` contains `dashboard_token`, the shared bearer
  token for the Hermes backend on the agent MicroVM. Titan decrypts it for the
  backend; Saturn decrypts the same file for the Hermes Desktop client.

Titan renders `hermes-env` and `hermes-dashboard-token`, then copies them as
regular files to `/var/lib/microvm-secrets/` before `microvm@agent.service`
starts (avoiding dangling symlinks and virtiofs generation rotation). Saturn
decrypts the token to `/run/secrets/hermes_dashboard_token`, owned by `xavier`
with mode `0400`; the desktop launcher reads it at launch and never stores it
in the Nix store.

## Editing or rotating a secret

Use the flake dev shell so `sops` and the age tools agree with the pinned
versions:

```sh
nix develop --command sops secrets/titan.yaml
nix develop --command sops secrets/hermes-dashboard.yaml
```

After editing Titan-only secrets, deploy Titan:

```sh
nix run ~/config#deploy -- ~/config#titan
```

After rotating the shared dashboard token, deploy Titan and switch Saturn:

```sh
nix run ~/config#deploy -- ~/config#titan
sudo nixos-rebuild switch --flake ~/config#saturn
```

When the rendered MicroVM files change, `microvm-agent-secrets.service`
atomically replaces them and restarts `microvm@agent.service`. Routine deploys
that do not change secrets leave the guest running.

## Recipients and key setup

`.sops.yaml` uses only hybrid ML-KEM/X25519 `age1pq1` recipients. During the
migration, a temporary overlap with the original SSH-derived age recipients
kept rollback and the not-yet-cut-over hosts working. That overlap was removed
only after the PQ cutover was deployed; pre-cutover rollback generations can no
longer decrypt the current secret files.

The PQ private keys are never stored in this repository. Admin/editing keys
should ideally live in a password manager and be exposed only through
`SOPS_AGE_KEY_FILE` or `SOPS_AGE_KEY_CMD` while editing. Each host that
decrypts secrets gets its own PQ identity at `/var/lib/sops-nix/age_key`,
generated on that host with `age-keygen -pq` and installed root-only.

Update `.sops.yaml`, then re-encrypt existing files for the new recipient set:

```sh
nix develop --command sops updatekeys secrets/titan.yaml
nix develop --command sops updatekeys secrets/hermes-dashboard.yaml
```

Use the PQ admin key explicitly for interactive editing, for example:

```sh
export SOPS_AGE_KEY_FILE=~/.config/sops/age/pq-admin-key.txt
nix develop --command sops secrets/titan.yaml
```

Do not copy a host private key to another machine except as a tightly scoped
migration step. Do not deploy the admin key to any host.

## Post-quantum cutover runbook

The migration is deliberately split across repository commits and machine
deployments:

1. Add the `age1pq1` recipients while keeping the classical recipients (the
   overlap commit). This is safe to build before any host is cut over.
2. Provision each host's private PQ identity at `/var/lib/sops-nix/age_key`,
   root-owned and mode `0400`. Generate it on the host whenever possible:

   ```sh
   sudo install -d -m 0700 /var/lib/sops-nix
   sudo nix --extra-experimental-features 'nix-command flakes' \
     shell nixpkgs#age -c age-keygen -pq -o /var/lib/sops-nix/age_key
   sudo chmod 0400 /var/lib/sops-nix/age_key
   ```

3. Deploy the cutover commit. Titan first, then Saturn:

   ```sh
   nix run ~/config#deploy -- ~/config#titan
   sudo nixos-rebuild switch --flake ~/config#saturn
   ```

4. Verify secret installation without printing secret values. This
   configuration uses NixOS activation scripts rather than a long-lived
   `sops-install-secrets.service` unit, so a successful deploy/switch plus the
   expected files is the verification:

   ```sh
   ssh root@titan.taildcacd.ts.net 'test -s /run/secrets/openrouter_api_key && test -s /run/secrets/hermes_dashboard_token'
   test -s /run/secrets/hermes_dashboard_token
   ```

   For a stronger local check on Saturn, confirm that the root-owned PQ key can
   decrypt the current encrypted file without printing the plaintext:

   ```sh
   sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/age_key \
     sops decrypt ~/config/secrets/hermes-dashboard.yaml >/dev/null
   ```

5. Only after both hosts verify, remove the classical recipients from
   `.sops.yaml` and run `sops updatekeys` with the PQ admin key. Do not remove
   them earlier: rollback generations still use the SSH-derived keys.
6. Rotate or retire every secret value whose classical ciphertext may have
   left the machine. In this migration, `dashboard_token` was rotated and
   `glm_api_key` was retired because its ciphertext was already pushed. The
   remaining classical ciphertexts were local-only and were removed with jj
   operation history before pushing.

Squashing or rewriting Git history can remove the ciphertexts from the visible
branch, but it is not a substitute for rotation: existing clones, forks, GitHub
caches, backups, and jj operation history may retain the classical ciphertexts.
Rotation is what makes those recorded ciphertexts useless.
