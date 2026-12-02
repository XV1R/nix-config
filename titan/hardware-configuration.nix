# PLACEHOLDER — replaced on install day by the file nixos-generate-config
# writes on the T490s (scp it back into this path, then commit). Until then
# it only keeps the flake evaluating, so
#   nixos-rebuild build --flake ~/config#titan
# works from saturn. It mounts nothing: never switch a booted titan to a
# system built from this file.
#
# Provisioning runbook — saturn drives everything, the laptop only runs
# the installer. The login key (saturn's ~/.ssh/id_ed25519.pub) is already
# committed in titan/configuration.nix, authorized for both xavier and
# root, so every step below is key-based after the very first login.
#
#  1. Boot the NixOS 26.05 ISO on the T490s. The graphical ISO is easiest:
#     join Wi-Fi from the GNOME top-right menu, open a terminal, then
#       sudo systemctl start sshd.service
#       sudo passwd root             # one password login, to seed the key
#     From saturn (password from the step above):
#       ssh-copy-id -i ~/.ssh/id_ed25519.pub root@<lan-ip>
#     Note the laptop's LAN address (ip addr).
#
#  2. Partition (plain ext4, no swap — zram covers it; see
#     titan/configuration.nix), then generate the hardware scan:
#       sgdisk -n 1:0:+512M -t 1:ef00 -c 1:ESP /dev/nvme0n1
#       sgdisk -n 2:0:0   -t 2:8300 -c 2:root /dev/nvme0n1
#       mkfs.vfat  -n ESP  /dev/nvme0n1p1
#       mkfs.ext4  -L root /dev/nvme0n1p2
#       mount /dev/disk/by-label/root /mnt
#       mkdir -p /mnt/boot
#       mount /dev/disk/by-label/ESP  /mnt/boot
#       nixos-generate-config --root /mnt
#
#  3. Fetch the real hardware scan into the repo:
#       scp root@<lan-ip>:/mnt/etc/nixos/hardware-configuration.nix \
#         ~/config/titan/hardware-configuration.nix
#     and commit it (jj) so titan is fully declared from the first boot.
#
#  4. Build on saturn and install the closure on the laptop (the T490s
#     never builds anything itself):
#       path=$(nix build --print-out-paths \
#         ~/config#nixosConfigurations.titan.config.system.build.toplevel)
#       nix copy --to ssh://root@<lan-ip> "$path"
#       ssh root@<lan-ip> \
#         "nixos-install --system $path --root /mnt --no-root-passwd"
#
#  5. Reboot, then at the laptop console — a Wi-Fi-only box has no
#     network (and no SSH) until NetworkManager gets a profile, and the
#     initialPassword in titan/configuration.nix is what makes console
#     login possible:
#       passwd                                # your real password, for sudo
#       sudo nmcli device wifi connect "SSID" password "…"
#       ip addr                               # note the LAN IP
#     Then from saturn — key-based from here on:
#       ssh xavier@<lan-ip>
#       sudo tailscale up                     # enroll + approve in the
#                                             # admin console; delete the
#                                             # stale offline peer QWERTY
#                                             # there if it was this
#                                             # laptop's previous life
#       rex skill setup --agent opencode      # per modules/rex.nix
#
#  6. Adopt it everywhere via Rex (the host list lives in the Rex home,
#     so every device sees it):
#       rex hosts add titan titan.taildcacd.ts.net
#       rex -S titan new admin
#     On the Mac: "Add Remote Host…" → titan.taildcacd.ts.net.
#
#  7. Future changes: edit ~/config on saturn, then deploy with roll-back
#     protection (magic rollback reverts a switch that breaks SSH/boot):
#       nix run ~/config#deploy -- ~/config#titan
#     Fallback if deploy-rs is unavailable:
#       nixos-rebuild switch --flake ~/config#titan --target-host root@titan
{lib, ...}: {
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

  # Placeholder mounts mirroring the runbook's partition labels above, so
  # the flake builds before the first install. nixos-generate-config's
  # output (by-uuid) replaces this whole module on install day.
  fileSystems."/" = {
    device = "/dev/disk/by-label/root";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/ESP";
    fsType = "vfat";
    options = ["fmask=0077" "dmask=0077"];
  };
}
