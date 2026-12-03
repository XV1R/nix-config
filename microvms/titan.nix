# Host side of the MicroVM setup (titan runs the VMs). saturn keeps
# ./host.nix (minecraft) until the service cutover moves that VM here.
# Guests live in ./<name>/ — currently the agent VM (hermes).
{inputs, ...}: {
  microvm.vms.agent = {
    specialArgs = {inherit inputs;};
    # null = instantiate the guest's own package set, so the guest's
    # nixpkgs.overlays (hax) apply. Same pattern as the minecraft VM.
    pkgs = null;
    config = import ./agent;
    # "Always running": boot with titan.
    autostart = true;
  };

  # "Always running": if the VM process dies, bring it back.
  systemd.services."microvm@agent" = {
    serviceConfig = {
      Restart = "always";
      RestartSec = "10s";
    };
  };

  # Secrets directory shared read-only into the agent guest. Populated as a
  # regular file by titan/secrets.nix (sops-nix + microvm-agent-secrets);
  # declared here so the virtiofs share always has its source directory.
  systemd.tmpfiles.rules = [
    "d /var/lib/microvm-secrets 0700 root root - -"
  ];
}
