# Titan: Hermes and Rex

## First boot

On Titan, put the z.ai API key in a root-only file before deploying the
configuration:

```sh
sudo install -d -m 0700 /var/lib/microvm-secrets
sudo touch /var/lib/microvm-secrets/hermes-env
sudo chmod 0600 /var/lib/microvm-secrets/hermes-env
sudoedit /var/lib/microvm-secrets/hermes-env
```

Add one line, `GLM_API_KEY=your_z_ai_api_key`, replacing the placeholder.
Don't commit the key or paste it into a shell command. The guest reads this
file through a read-only mount; Hermes uses z.ai's `glm-5.3`.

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

## Connect with Rex

The Mac's nix-darwin profile installs the Rex CLI. For the GUI, [download Rex
for macOS](https://www.superlogical.com/rex/docs/installation) separately:
join the beta if needed, then sign in with Discord and install Rex Beta.app.
Connect the Mac to the same tailnet as the Linux hosts.

In the Mac app, use **Add Remote Host…** for each host you want. The same
addresses work with the CLI on Mac or Linux:

| Machine | Rex address |
| --- | --- |
| Agent VM | `https://agent.taildcacd.ts.net:7297` |
| Titan | `https://titan.taildcacd.ts.net:7297` |
| Saturn | `https://saturn.taildcacd.ts.net:7297` |

For example, run `rex -S https://agent.taildcacd.ts.net:7297 ls` to list the
guest's sessions. Open a terminal on the guest and run `hermes` to try a prompt.
To verify reconnect, run `echo rex-reconnect-check; sleep 120; date` in a
remote terminal, quit the Mac app without closing that terminal, then reopen
the app and reconnect to the same session. Confirm the marker is still in the
scrollback and the command completes in the original pane. This checks a
client disconnect, not survival after a Rex server restart or host reboot.
