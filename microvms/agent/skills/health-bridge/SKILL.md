---
name: health-bridge
description: Read synced Android Health Connect data and send or reconcile Todoist reminders.
version: 1.0.0
platforms: [linux]
metadata:
  hermes:
    tags: [health-connect, reminders, todoist]
---

# Health Bridge

Health data is pushed from Android Health Connect, including data that Oura and
other apps write there. Never poll the Oura API. Use the tailnet-only bridge on
titan and keep Todoist as the task store.

## Health data

```sh
health-bridge-cli summary --days 7
health-bridge-cli records --type sleep --since 2026-01-01 --limit 10
```

Check `last_sync` before interpreting the results and say when data is missing
or stale. Daily values group records by UTC start date and combine all sources;
overlapping records from different apps can overcount totals. Use filtered raw
records to check the source when it matters.

## Android reminders

For a Todoist task, pass its existing task ID. Do not create a parallel task
in the bridge. Reminders are separate from Discord chat and default to
persistent in the receiver; these pushes carry the `hermes-persistent` tag.
On Android, subscribe to `hermes-reminders` on
`https://titan.taildcacd.ts.net:8444` while connected to Tailscale. If using the
stock ntfy client, enable instant delivery to avoid delays. The stock client
does not make individual reminders ongoing based on the tag.

```sh
health-bridge-cli remind --title "Take a walk" --body "Around the block" --todoist-id "$task_id" --priority high
health-bridge-cli reminders --status pending
```

If `notification_sent` is false, the reminder was saved but push delivery
failed; do not silently create a duplicate. If the field is absent, ntfy is not
configured. A true value means ntfy accepted the push, not that Android showed it.

## Reconcile Done and Snooze actions

```sh
health-bridge-cli events --since "$last_processed_timestamp"
```

On the first run, omit `--since`. Process events in order using the Todoist MCP:
complete the linked task for `done`; reschedule it to `created_at` plus
`snooze_minutes` for `snooze`. A reminder without a Todoist ID does not have a
task to update. Save the last processed timestamp in persistent Hermes state
only after successful reconciliation and use the event ID to deduplicate retries.
An expired snoozed reminder returns to pending when reminders are listed; the
bridge does not send another push automatically.
