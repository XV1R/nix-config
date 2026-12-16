---
name: devin-cloud-worker
description: Delegate permanent repository changes to Devin Cloud.
version: 1.0.0
author: xavier
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [devin, coding-agent, nixos, pull-request]
    category: software-development
---

# Devin Cloud Worker Skill

Use this skill to hand permanent coding work to Devin Cloud. Hermes remains the
personal agent and control plane; Devin is only a replaceable implementation
worker. This skill does not perform runtime machine administration.

## When to Use

Use this for durable changes to `XV1R/nix-config`: packages, services, MicroVMs,
Minecraft configuration, secret wiring, validation, or documentation. Do not use
it for ordinary conversation, read-only questions Hermes can answer directly, or
temporary runtime operations.

## Prerequisites

- `DEVIN_API_KEY` must be present in Hermes' environment. The helper discovers
  the Devin Sessions organization with the API; `DEVIN_ORG_ID` is only an
  optional override.
- Use `terminal` to run the skill-relative helper `scripts/devin_cloud.py`.
- Load `machine-topology` when ownership or the runtime/permanent boundary is
  unclear.
- Do not create a session until xavier's intent is specific enough to write a
  bounded task contract.

## How to Run

Write a task contract to a temporary file, create one Devin Cloud session,
report its URL, and later poll its status. Devin owns the cloud workspace and
git branch; Hermes owns user communication and evidence collection.

## Quick Reference

```bash
python3 <skill-dir>/scripts/devin_cloud.py self
python3 <skill-dir>/scripts/devin_cloud.py create \
  --prompt-file /tmp/devin-task.md \
  --mode lite \
  --max-acu-limit 5 \
  --title "concise task title"
python3 <skill-dir>/scripts/devin_cloud.py status devin-...
python3 <skill-dir>/scripts/devin_cloud.py message devin-... \
  --message-file /tmp/devin-followup.md
```

Use `lite` plus a low ACU cap for small configuration changes. Use `normal`
only when the task is clearly too large for Lite. Never omit the ACU cap.

## Procedure

1. **Classify.** If the request is runtime-only, do not hand it to Devin. If it
   is permanent machine state, it belongs in `XV1R/nix-config`.

2. **Write a bounded contract.** Include the user goal, allowed files or
   subsystem, forbidden actions, validation expectations, and the requirement
   to open a pull request. Keep it under the API's 30,000-character prompt cap.
   Use this shape:

   ```markdown
   Repository: XV1R/nix-config

   Task:
   <specific user goal>

   Scope:
   - <allowed area/files>
   - Make the smallest declarative change that satisfies the request.

   Required behavior:
   - Read AGENTS.md and follow it. This is a plain git cloud clone, not
     xavier's local jj checkout.
   - Create a feature branch and open a pull request.
   - Run the narrowest meaningful validation, normally `nix fmt`,
     `nix flake check`, and the affected `nixos-rebuild build` command.
   - Report exact commands and outcomes in the structured output.

   Forbidden:
   - Do not merge the pull request.
   - Do not push or rewrite `main`/`master`.
   - Do not run deploy-rs, `nixos-rebuild switch`, or any live-machine mutation.
   - Do not decrypt, print, commit, or invent secrets.
   - Do not broaden scope to unrelated refactors.

   If blocked:
   - Stop rather than guessing.
   - Put the exact blocker and remaining human action in structured output.
   ```

3. **Create the session.** Prefer `--mode lite --max-acu-limit 5` for small
   changes. The helper disables Devin memory and organization secrets by
   default so tasks stay isolated. It scopes the session to `XV1R/nix-config`.

4. **Report immediately.** Give xavier the session URL and state that Devin is
   working. Do not pretend the task is finished merely because the session was
   created.

5. **Poll deliberately.** Use `status` when xavier asks, when a substantial
   amount of time has passed, or when Hermes is already following up. Terminal
   states are `exit`, `error`, and `suspended`; `suspended` can mean Devin is
   waiting for input or approval.

6. **Inspect evidence.** Prefer `structured_output`, `pull_requests`, status,
   and the PR itself. If a PR URL exists, use `gh pr view` or GitHub read-only
   inspection where credentials permit. Do not trust a bare success claim.

7. **Follow up narrowly.** If Devin is blocked or needs a correction, send one
   concise message through `message`. Do not create duplicate sessions for the
   same task unless the old session is terminal or clearly abandoned.

8. **Preserve human authority.** Final responses must distinguish “PR opened”
   from “machine changed.” xavier reviews, merges, deploys, and switches.

## Pitfalls

- Creating a session consumes Devin usage; confirm ambiguous or broad tasks
  before spending credits.
- A PAT acts as xavier. Never print `DEVIN_API_KEY`, place it in a prompt, or
  send it to another service.
- The helper passes `secret_ids: []`; if Devin reports missing repository or
  service credentials, stop and ask xavier instead of broadening secret access.
- Devin memory is disabled by default because Hermes owns personal memory and
  worker context should not silently persist across tasks.
- Devin Cloud uses ordinary git branches in its plain clone. That is expected;
  do not force jj into the cloud worker merely because xavier uses jj locally.
- Do not run concurrent Devin sessions for overlapping edits unless xavier
  explicitly asks; parallel writers can conflict at merge time.

## Verification

Before reporting completion, confirm:

- the session ID and URL are real values returned by the API;
- the final status is explicit, not inferred;
- structured output or PR evidence names validation that actually ran;
- any PR URL was returned by Devin or verified read-only;
- no merge, deploy, switch, default-branch push, or secret disclosure occurred;
- the remaining human step is stated plainly.
