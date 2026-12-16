# Optional local console desktop for machines that are normally headless
# servers. Import the module and set `consoleDesktop.enable = true` when a
# graphical console is needed for installation, recovery, or browser-based
# sign-in flows; leave it false during normal server operation.
{
  config,
  lib,
  pkgs,
  ...
}: {
  options.consoleDesktop.enable = lib.mkEnableOption "a local KDE console desktop";

  config = lib.mkIf config.consoleDesktop.enable {
    services.xserver.enable = true;
    services.displayManager.sddm.enable = true;
    services.desktopManager.plasma6.enable = true;
    services.xserver.xkb = {
      layout = "us";
      variant = "";
    };

    # Sound for the desktop session.
    services.pulseaudio.enable = false;
    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };

    # A browser on the console is useful for Tailscale authentication and
    # admin pages; Kate covers local emergency editing.
    programs.firefox.enable = true;
    users.users.xavier.packages = with pkgs; [kdePackages.kate];
  };
}
