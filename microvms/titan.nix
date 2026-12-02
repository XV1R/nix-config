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

  # Secrets for the guest (hermes-env; the tailscale enrollment uses the
  # URL flow over the 2222 port forward instead of an auth key). The
  # files are written by hand as one-time state; the directory is
  # declared so the read-only share always has its source.
  systemd.tmpfiles.rules = [
    "d /var/lib/microvm-secrets 0700 root root - -"
  ];
}
