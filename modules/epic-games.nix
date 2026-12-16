# Epic Games Launcher — official native Linux preview, packaged from the
# pinned upstream AppImage in packages/epic-games-launcher.nix. Also enables
# binfmt integration so ad-hoc AppImages execute through appimage-run.
{pkgs, ...}: {
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  environment.systemPackages = [
    (pkgs.callPackage ../packages/epic-games-launcher.nix {})
  ];
}
