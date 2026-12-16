{
  lib,
  fetchurl,
  appimageTools,
}: let
  pname = "epic-games-launcher";
  version = "0.129.0";
  buildRevision = "gd00e274";

  src = fetchurl {
    url = "https://content-download-egs.distro.on.epicgames.com/Builds/EGLv2/${version}%2B${buildRevision}/Linux/EpicGamesLauncher-x86_64.AppImage";
    hash = "sha256-GNbM//lMC7ZaT5/EJAAeZCNjii0IC41T+TkiknMdBYo=";
  };

  contents = appimageTools.extract {
    inherit pname version src;
  };
in
  appimageTools.wrapType2 {
    inherit pname version src;

    extraInstallCommands = ''
      install -m 444 -D ${contents}/usr/share/applications/epic-games-launcher.desktop \
        $out/share/applications/epic-games-launcher.desktop
      sed -i 's/^Exec=.*/Exec=epic-games-launcher %u/' \
        $out/share/applications/epic-games-launcher.desktop
      cp -r ${contents}/usr/share/icons $out/share/
    '';

    meta = {
      description = "Epic Games Launcher (native Linux preview)";
      homepage = "https://launcher.epicgames.com/";
      changelog = "https://launcher.epicgames.com/release-notes";
      license = lib.licenses.unfree;
      mainProgram = "epic-games-launcher";
      platforms = ["x86_64-linux"];
      sourceProvenance = with lib.sourceTypes; [binaryNativeCode];
    };
  }
