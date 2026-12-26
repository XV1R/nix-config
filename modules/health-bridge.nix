{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.health-bridge;
  tailscale = lib.getExe config.services.tailscale.package;
  loopback = port: "127.0.0.1:${toString port}";
  publicOrigin = lib.removeSuffix "/" cfg.publicUrl;
  publicOriginWithPort = builtins.match "(.+):[0-9]+" publicOrigin;
  ntfyOrigin =
    if publicOriginWithPort == null
    then publicOrigin
    else builtins.head publicOriginWithPort;
  waitForTailscale = pkgs.writeShellScript "health-bridge-wait-for-tailscale" ''
    set -o pipefail
    until ${tailscale} status --json | ${lib.getExe pkgs.jq} -e '.BackendState == "Running"' >/dev/null; do
      ${pkgs.coreutils}/bin/sleep 2
    done
  '';
  serveUnit = name: backend: localPort: httpsPort: {
    description = "${name} Tailscale Serve";
    after = ["tailscaled.service" backend];
    requires = ["tailscaled.service" backend];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = waitForTailscale;
      TimeoutStartSec = "60s";
      ExecStart = "${tailscale} serve --bg --https=${toString httpsPort} http://${loopback localPort}";
      ExecStop = "${tailscale} serve --https=${toString httpsPort} off";
    };
  };
in {
  options.services.health-bridge = {
    enable = lib.mkEnableOption "Health Connect receiver and Hermes reminders";
    port = lib.mkOption {
      type = lib.types.port;
      default = 8787;
      description = "Health Bridge loopback port.";
    };
    tailscaleServePort = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = "Tailnet HTTPS port for Health Bridge.";
    };
    ntfyEnable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Run a tailnet-only ntfy server for reminder notifications.";
    };
    ntfyPort = lib.mkOption {
      type = lib.types.port;
      default = 8788;
      description = "ntfy loopback port.";
    };
    ntfyTailscaleServePort = lib.mkOption {
      type = lib.types.port;
      default = 8444;
      description = "Tailnet HTTPS port for ntfy.";
    };
    ntfyTopic = lib.mkOption {
      type = lib.types.str;
      default = "hermes-reminders";
      description = "ntfy subscription topic for Hermes reminders.";
    };
    publicUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://titan.taildcacd.ts.net:8443";
      description = "Tailnet base URL used for reminder action callbacks.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services = {
      health-bridge = {
        description = "Health Connect receiver and Hermes reminders";
        wantedBy = ["multi-user.target"];
        after = ["network.target"] ++ lib.optional cfg.ntfyEnable "ntfy-sh.service";
        environment =
          {
            HEALTH_BRIDGE_PORT = toString cfg.port;
            PUBLIC_URL = cfg.publicUrl;
          }
          // lib.optionalAttrs cfg.ntfyEnable {
            NTFY_URL = "http://${loopback cfg.ntfyPort}";
            NTFY_TOPIC = cfg.ntfyTopic;
          };
        serviceConfig = {
          ExecStart = "${pkgs.python3}/bin/python3 ${../services/health-bridge/server.py}";
          Restart = "on-failure";
          DynamicUser = true;
          StateDirectory = "health-bridge";
          StateDirectoryMode = "0700";
          UMask = "0077";
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectHome = true;
          ProtectSystem = "strict";
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectKernelLogs = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          CapabilityBoundingSet = "";
        };
      };
      health-bridge-tailscale-serve =
        serveUnit "Health Bridge" "health-bridge.service" cfg.port cfg.tailscaleServePort;
      ntfy-tailscale-serve = lib.mkIf cfg.ntfyEnable (
        serveUnit "ntfy" "ntfy-sh.service" cfg.ntfyPort cfg.ntfyTailscaleServePort
      );
    };

    services.ntfy-sh = lib.mkIf cfg.ntfyEnable {
      enable = true;
      settings = {
        base-url = "${ntfyOrigin}:${toString cfg.ntfyTailscaleServePort}";
        listen-http = loopback cfg.ntfyPort;
      };
    };
  };
}
