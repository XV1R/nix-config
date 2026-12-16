# SOPS secrets for saturn. The dashboard token is shared with the agent VM:
# titan decrypts the same encrypted file for the backend, while saturn's
# desktop client uses it as its bearer credential.
{...}: {
  sops = {
    age = {
      keyFile = "/var/lib/sops-nix/age_key";
      sshKeyPaths = [];
    };

    secrets.hermes_dashboard_token = {
      sopsFile = ../secrets/hermes-dashboard.yaml;
      key = "dashboard_token";
      owner = "xavier";
      group = "users";
      mode = "0400";
    };
  };

  # The post-quantum identity is secret key material, so it is provisioned
  # outside the Nix store. Keep its directory and permissions tight.
  systemd.tmpfiles.rules = [
    "d /var/lib/sops-nix 0700 root root - -"
    "z /var/lib/sops-nix/age_key 0400 root root - -"
  ];
}
