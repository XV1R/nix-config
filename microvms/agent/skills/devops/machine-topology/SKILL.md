---
name: machine-topology
description: Map xavier's machines and permanent-change boundaries.
version: 1.0.0
platforms: [linux]
metadata:
  hermes:
    tags: [nixos, tailscale, microvm, minecraft]
    category: devops
---

# Machine Topology Skill

Use this skill to decide where xavier's machines, mutable state, and declarative
configuration live. It is topology knowledge, not proof that credentials or
connectivity exist.

## When to Use

Use this before changing Minecraft, saturn, titan, the agent VM, or any
permanent machine configuration. Also use it when a request is ambiguous about
whether it is a runtime action or a permanent system change.

## Prerequisites

None. Do not assume SSH, Rex, GitHub, or machine-local access works merely
because this document names a machine. Verify the actual tool or credential
before acting; if it is absent, report that blocker instead of improvising.

## How to Run

1. Classify the request as runtime operation, permanent configuration, or both.
2. Identify the machine that owns the state.
3. Choose the narrowest available control path.
4. Route permanent configuration through `devin-cloud-worker`.

## Quick Reference

| Machine | Role | Important state |
|---|---|---|
| `saturn` | xavier's NixOS desktop | runs the Minecraft MicroVM manually; Minecraft mutable data is `/home/xavier/minecraft` |
| `titan` | headless NixOS server | hosts the agent MicroVM; deployed through deploy-rs |
| `agent` | Hermes MicroVM on titan | ephemeral root filesystem; `/var/lib/hermes` is persistent agent state, including runtime-mutable Hermes config |
| `mac` | xavier's work Mac | nix-darwin plus Homebrew |
| `minecraft` | Minecraft MicroVM guest on saturn | declarative service config in `microvms/minecraft/default.nix` |

Tailnet names use MagicDNS, for example `saturn.taildcacd.ts.net` and
`titan.taildcacd.ts.net`. The canonical configuration repository is
`https://github.com/XV1R/nix-config`.

## Procedure

### Runtime operations

Runtime operations affect the current running service but are not meant to
survive as machine configuration: status checks, logs, restart, backup, or a
temporary in-game action.

- Prefer a narrow MCP/plugin/tool designed for that operation.
- If no controlled interface exists, do not substitute broad shell access.
- Read-only inspection is preferred; mutation requires explicit user intent.
- For Minecraft, durable data is on saturn at `/home/xavier/minecraft` and is
  bind-mounted into the guest at `/srv/minecraft`.

### Hermes self-configuration

Hermes on the agent VM is intentionally mutable-first. `HERMES_MANAGED=false`
is pinned through the root-owned `/etc/hermes` managed scope, so normal runtime
commands such as `hermes mcp add`, `hermes config set`, and plugin enablement
may write the persistent `/var/lib/hermes/.hermes/config.yaml`. Runtime-added
MCP servers and other keys that Nix does not declare survive VM rebuilds.

The same managed scope pins safety policy that the agent must not rewrite:
delegation limits, destructive/deploy command denial patterns, the MagicDNS
dashboard identity, and the Nix-provided external skills directory. Do not
edit `/etc/hermes`, hand-edit `.env`, or try to bypass those pins.

Use runtime mutation to experiment and evolve agent capabilities. Promote a
change into `nix-config` only when it becomes machine-facing or should be part
of the permanent baseline: packages, services, ports, VM resources, secrets
wiring, host networking, or an integration xavier wants reasserted on every
rebuild. Treat runtime additions to `.env` as temporary: activation rebuilds
that file from sops and module settings, so API keys must be promoted into
sops to survive a deploy.

### Permanent configuration

Permanent configuration includes packages, services, ports, VM resources,
server properties, mods/plugins, users, secrets wiring, and anything that must
survive a rebuild.

- Edit only the `nix-config` repository.
- Hand implementation to Devin Cloud.
- Require validation evidence and a pull request.
- Never apply the change with `nixos-rebuild switch` or deploy-rs as part of
  the agent task.

### Secrets

Secrets live in sops-encrypted files and host-specific secret rendering. Never
print secret values, copy them into chat, commit them, or move them into the
Nix store. If a workflow needs a new secret, stop and ask xavier to provide it
through the existing sops process.

## Pitfalls

- The agent VM root filesystem is disposable. Do not treat files outside
  `/var/lib/hermes` as persistent there.
- A GitHub repository clone is not authority to push or open PRs; credentials
  may be absent.
- A profile, workspace, or worktree is not a security sandbox.
- Do not claim a machine was changed when only a repository PR was opened.

## Verification

Before finishing, state:

- which machine owns the requested state;
- whether the result was runtime-only, a repository change, or a PR;
- what validation command actually ran;
- what remains for xavier to approve or apply.
