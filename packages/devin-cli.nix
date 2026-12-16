{
  lib,
  stdenv,
  fetchurl,
}: let
  version = "3000.16.11";
in
  stdenv.mkDerivation {
    pname = "devin-cli";
    inherit version;

    # Prebuilt static binary, pinned to the same versioned tarball the
    # official installer (curl -fsSL https://cli.devin.ai/install.sh)
    # downloads: it reads the version and per-platform url+sha256 from
    # https://static.devin.ai/cli/current/manifest.json. To update, bump
    # the version below and refresh the sha256 (nix prints the expected
    # hash on mismatch).
    src = fetchurl {
      url = "https://static.devin.ai/cli/${version}/devin-${version}-x86_64-unknown-linux.tar.gz";
      sha256 = "b63cb5a5f6e9fbd9405c97c5b3064c47fe6c86e5d3cab3e84b21538a36e893e8";
    };

    # The tarball extracts bin/, libexec/ and share/ at its root instead of
    # a single top-level directory; point the unpacker at the tree as-is.
    sourceRoot = ".";

    # Static binary: no interpreter or shared libraries to patch.
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      # Keep the tarball's layout: bin/devin resolves libexec/ (telemetry
      # helper) and share/devin/docs relative to its own prefix.
      mkdir -p $out
      cp -r bin libexec share $out/
      runHook postInstall
    '';

    meta = {
      description = "Devin AI CLI — terminal client for Devin";
      homepage = "https://devin.ai";
      license = lib.licenses.unfree;
      mainProgram = "devin";
      platforms = lib.platforms.linux;
    };
  }
