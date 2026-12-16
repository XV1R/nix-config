# nix-config agent rules

This repository is the source of truth for xavier's machines. Persistent
system state must be changed here declaratively; do not mutate live machines
imperatively.

## Machines

- `saturn`: xavier's NixOS desktop. It currently runs the Minecraft MicroVM.
- `titan`: headless NixOS server and deploy-rs target. It runs the `agent`
  MicroVM.
- `agent`: Hermes MicroVM on titan. Its root filesystem is disposable;
  `/var/lib/hermes` is its persistent state.
- `mac`: xavier's work Mac, managed with nix-darwin and Homebrew.
- `minecraft`: Minecraft MicroVM guest configuration.

## Version control

xavier's local checkout uses Jujutsu (`jj`) and is intentionally cloned with
`jj git clone --no-colocate`. If a `.jj` directory is present, use jj for
every version-control operation; do not use direct git plumbing such as
`git add`, `git commit`, or `git push`.

Useful local commands:

```bash
jj status
jj diff
jj new main@origin -m "area: concise change"
jj describe -m "area: concise change"
jj bookmark create hermes/<task-slug> -r @
jj git push --bookmark hermes/<task-slug>
```

Cloud workers such as Devin normally receive a plain git clone with no `.jj`
directory. In that environment, use the ordinary git feature-branch workflow:
commit on a worker branch, push only that branch, and open a pull request. Do
not install jj merely to imitate xavier's local workflow, and do not rewrite
or push the default branch.

Never push or merge `main`/`master`. Agent-published work belongs on a
feature branch or `hermes/<task-slug>` bookmark and then in a pull request.

## Declarative boundary

Permanent configuration includes packages, services, ports, VM resources,
server properties, users, secrets wiring, mods/plugins, and anything expected
to survive a rebuild. Change those only in this repository.

One deliberate exception is Hermes' internal agent state inside the agent VM:
`/var/lib/hermes/.hermes/config.yaml`, skills, memories, sessions, and runtime
MCP registrations are allowed to evolve mutably. That state is not machine
configuration. The root-owned `/etc/hermes` managed scope and the Nix service
baseline remain repository-owned and must not be bypassed.

Do not:

- run `nixos-rebuild switch` or `sudo nixos-rebuild switch`;
- run deploy-rs or `nix run .#deploy`;
- edit `/etc` or live machine configuration imperatively;
- use `nix-env` or `nix profile install` for machine configuration;
- commit secrets or copy secret values into logs, pull requests, or chat.

A coding agent may build and open a pull request, but xavier reviews, merges,
switches, and deploys.

## Validation

Use the smallest validation set that covers the change, and report exactly
what ran:

```bash
nix fmt
statix check .
nix flake check
nixos-rebuild build --flake .#saturn
nixos-rebuild build --flake .#titan
```

Run the affected host build at minimum; run both when unsure. `statix check`
currently reports pre-existing warnings in unrelated files; do not add new
warnings or rewrite unrelated files merely to silence them. Do not hide or
reinterpret validation failures.

## Secrets

Secrets are sops-nix material. Never decrypt, print, or commit secret values.
If a workflow needs a new credential, stop and ask xavier to add it through
the existing sops process.
