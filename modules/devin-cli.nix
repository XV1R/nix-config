# Devin AI CLI (devin), saturn-only: prebuilt static binary packaged in
# packages/devin-cli.nix. Replaces the curl|bash installer, which we never
# run imperatively.
{pkgs, ...}: {
  home.packages = [(pkgs.callPackage ../packages/devin-cli.nix {})];
}
