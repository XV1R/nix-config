# Titan: Hermes and Rex

## First boot

The OpenRouter API key is managed declaratively with sops-nix; see
`../secrets/README.md`. Titan decrypts `secrets/titan.yaml` with its SSH host
key. `titan/secrets.nix` materializes
`/var/lib/microvm-secrets/hermes-env` and the shared Hermes Desktop backend
token before the agent VM starts. The guest reads these files through a read-only
mount; Hermes uses OpenRouter's `deepseek/deepseek-v4.1-flash-1214`.

Once Titan is on the tailnet and the configuration is deployed,
`microvm@agent.service` starts the guest automatically. From a tailnet device
with the configured SSH key, enroll the guest separately:

```sh
ssh -p 2222 root@titan.taildcacd.ts.net 'tailscale up'
```

Open the URL printed by Tailscale and sign in. Make sure MagicDNS and HTTPS
certificates are enabled in the tailnet's DNS settings. The guest retains its
Tailscale login and Hermes state across VM rebuilds. To check Hermes after
enrollment, run:

```sh
ssh -p 2222 root@titan.taildcacd.ts.net 'systemctl is-active hermes-agent'
```

## Miniflux

Titan can host the tailnet-only Miniflux reader at
`https://titan.taildcacd.ts.net`. The service stays disabled until
`miniflux_admin_password` exists in `../secrets/titan.yaml`; add it with
`nix develop --command sops secrets/titan.yaml`, commit the encrypted file,
and deploy Titan. On first start Miniflux creates the `xavier` admin account
from that bootstrap password. Later password changes happen in Miniflux and
live in its PostgreSQL database, not in sops.

## Power and local console

Titan normally runs headless. Suspend/hibernate targets are masked, and lid,
power, sleep, hibernate, and idle actions are ignored, so the server keeps
running with the lid closed. The physical screen may still blank; that does
not mean the machine is asleep.

A KDE console desktop remains available for installation, recovery, or
browser-based sign-in flows. Temporarily set `consoleDesktop.enable = true`
in `configuration.nix`, deploy Titan, and set it back to `false` afterwards.

## Connect with Hermes Desktop

The agent VM runs a headless Hermes backend (`hermes serve`) for Hermes
Desktop. It binds only to the guest's Tailscale address:

```text
http://agent.taildcacd.ts.net:9119
```

The backend requires the shared bearer token from
`../secrets/hermes-dashboard.yaml`; unauthenticated API routes return 401
(`/api/status` is intentionally public health/status output). Saturn installs
Hermes Desktop with this remote URL preconfigured and reads the token from
`/run/secrets/hermes_dashboard_token` at launch. Run `hermes-desktop` or open
the Hermes Desktop launcher on Saturn. Saturn is a client only: it does not
run a local Hermes gateway or backend.

The headless backend exposes the API used by Desktop, not the browser admin
UI. Rex remains useful for direct terminal access.

## Connect with Rex

Rex on the work Mac is managed separately.

From a Rex client on the same tailnet, use these addresses:

| Machine | Rex address |
| --- | --- |
| Agent VM | `https://agent.taildcacd.ts.net:7297` |
| Titan | `https://titan.taildcacd.ts.net:7297` |
| Saturn | `https://saturn.taildcacd.ts.net:7297` |

For example, run `rex -S https://agent.taildcacd.ts.net:7297 ls` to list the
guest's sessions. Open a terminal on the guest and run `hermes` to try a prompt.
To verify reconnect, run `echo rex-reconnect-check; sleep 120; date` in a
remote terminal, disconnect the client without closing that terminal, then
reconnect to the same session. Confirm the marker is still in the
scrollback and the command completes in the original pane. This checks a
client disconnect, not survival after a Rex server restart or host reboot.

## Hermes mutability

Hermes uses the upstream NixOS module inside the agent MicroVM, not the Home
Manager module. Moving it to Home Manager would not make runtime mutation
easier: both modules use the same managed-install write lock. Instead, the VM
uses Hermes' separate managed-scope mechanism:

- `/etc/hermes/.env` pins `HERMES_MANAGED=false`, upstream's explicit opt-out
  from the coarse write lock.
- `/etc/hermes/config.yaml` is root-owned and pins only safety/policy keys:
  delegation limits, deploy/destructive-command denial patterns, the dashboard
  MagicDNS identity, and the Nix-provided external skills directory.
- The rest of `/var/lib/hermes/.hermes/config.yaml` is runtime-mutable and
  persistent. Normal commands such as `hermes mcp add` and
  `hermes config set` are allowed.

This is intentionally mutable-first: Hermes can adopt MCP servers, plugins,
and skills as it evolves. Activation still deep-merges the small Nix-owned
baseline into `config.yaml`; runtime keys Nix does not declare survive
rebuilds. Promote something back into this repository when it becomes
machine-facing or should be reasserted as part of the permanent baseline.
The guest `.env` is different: activation rebuilds it from sops and module
settings, so runtime-added API keys must be promoted into sops to survive a
deploy.

## Agent integrations

Todoist is declared as a remote OAuth MCP server in
`../microvms/agent/default.nix` so that baseline integration is repaired if
runtime config is damaged or removed. No Todoist credential belongs in sops:
OAuth tokens and client-registration metadata are runtime state under the
guest's persistent `/var/lib/hermes/.hermes/mcp-tokens/`.

YNAB API access is optional. Create a Personal Access Token in YNAB's
developer settings, then add it as top-level `ynab_pat` in
`../secrets/titan.yaml` with:

```sh
cd ~/config
nix develop --command sops secrets/titan.yaml
```

`../titan/secrets.nix` detects that key and renders it as `YNAB_PAT` in
`hermes-env` on the next Titan deploy. Do not paste the token into chat,
commits, or documentation.

## Devin Cloud coding worker

Hermes can delegate permanent `nix-config` changes to Devin Cloud through the
`devin-cloud-worker` skill. This is optional and inactive until a short-lived
Devin Personal Access Token is added as `devin_api_key` in
`../secrets/titan.yaml`. The token acts as xavier, so keep it short-lived,
use low per-session ACU limits, and revoke it when the experiment ends. The
helper discovers the Devin Sessions organization from the API; no separate
org ID secret is normally needed.

Devin opens pull requests only. It must not merge, deploy, run
`nixos-rebuild switch`, or mutate live machines.

## Discord

The agent VM runs a Discord bot through the Hermes messaging gateway. The
bot token is encrypted as `discord_bot_token` in `../secrets/titan.yaml`,
rendered into `hermes-env` by `titan/secrets.nix`, and written to the
guest's `.env` at activation — never edit the guest's `.env` by hand, since
activation rebuilds it. `DISCORD_ALLOWED_USERS` in
`../microvms/agent/default.nix` allowlists xavier's numeric Discord user ID;
the gateway fails closed without it.

Non-secret Discord behavior (mentions, threading, reactions) uses Hermes'
defaults. Tune it either declaratively in `services.hermes-agent.settings`
or live in the guest's persistent `config.yaml` — Nix-owned keys win on the
next activation, other keys survive.

Portal-side prerequisites live in the Discord Developer Portal, not in Nix:
enabling the Message Content and Server Members intents and inviting the
bot. The Opus codec warning in the gateway log only affects voice playback.
