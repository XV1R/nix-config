{
  config,
  lib,
  ...
}: let
  # Key names remain visible in encrypted sops YAML even though values do not.
  hasMinifluxAdminPassword = lib.hasInfix "miniflux_admin_password:" (builtins.readFile ../secrets/titan.yaml);
in {
  services.miniflux = {
    enable = hasMinifluxAdminPassword;
    adminCredentialsFile =
      if hasMinifluxAdminPassword
      then config.sops.templates."miniflux-admin-credentials".path
      else null;
    config.BASE_URL = "https://titan.taildcacd.ts.net";
  };

  sops.secrets = lib.optionalAttrs hasMinifluxAdminPassword {
    miniflux_admin_password = {};
  };

  sops.templates = lib.optionalAttrs hasMinifluxAdminPassword {
    "miniflux-admin-credentials" = {
      owner = "root";
      group = "root";
      mode = "0400";
      content = ''
        ADMIN_USERNAME=xavier
        ADMIN_PASSWORD=${config.sops.placeholder.miniflux_admin_password}
      '';
      restartUnits = ["miniflux.service"];
    };
  };
}
