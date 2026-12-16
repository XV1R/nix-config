# Hermes client for the desktop machine. The agent backend runs in the
# always-on MicroVM on titan; this module installs the CLI/Desktop client and
# pins the desktop launcher to that remote backend. The bearer token is read
# from sops at each launch, never copied into the Nix store.
{
  inputs,
  config,
  ...
}: {
  imports = [inputs.hermes.homeManagerModules.default];

  # Install the CLI. We don't enable services.hermes-agent here: Saturn is a
  # client, while the gateway/backend service lives on the agent MicroVM.
  programs.hermes-agent.enable = true;

  # The upstream Home Manager module can pin a desktop launcher to a backend
  # on the same machine, but not to a client-only remote backend. Override the
  # desktop package directly instead. HERMES_DESKTOP_REMOTE_URL tells the app
  # not to start a local backend; HERMES_DESKTOP_REMOTE_TOKEN is populated by
  # the --run fragment immediately before launch.
  home.packages = [
    (config.programs.hermes-agent.package.hermesDesktop.override {
      extraEnv = {
        HERMES_HOME = config.services.hermes-agent.hermesHome;
        HERMES_DESKTOP_REMOTE_URL = "http://agent.taildcacd.ts.net:9119";
      };
      extraRun = [
        ''
          _token_file=/run/secrets/hermes_dashboard_token
          if [ ! -r "$_token_file" ]; then
            echo "hermes-desktop: cannot read $_token_file; is the sops secret installed?" >&2
            exit 1
          fi
          HERMES_DESKTOP_REMOTE_TOKEN="$(tr -d '\r\n' < "$_token_file")"
          export HERMES_DESKTOP_REMOTE_TOKEN
        ''
      ];
    })
  ];
}
