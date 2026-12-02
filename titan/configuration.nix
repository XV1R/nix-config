# titan — the ThinkPad T490s, repurposed as a headless tailnet server.
# A sibling of saturn: same tailnet (modules/tailscale.nix, appended in
# hosts.nix), same Rex login server (modules/rex.nix), same base Home
# Manager setup (home.nix) — minus the desktop modules.
# Deployed from saturn over the tailnet with deploy-rs (flake.deploy in
# hosts.nix); magic rollback reverts a switch that breaks SSH or boot:
#   nix run ~/config#deploy -- ~/config#titan
# Provisioning runbook: titan/hardware-configuration.nix (the placeholder
# in that file is replaced by nixos-generate-config output on install day).
{pkgs, ...}: let
  # saturn's login key (~/.ssh/id_ed25519.pub). Public half only; the
  # private key never leaves saturn. Authorized for xavier (interactive
  # logins) and root (deploy-rs activation — root's password stays locked,
  # so SSH is its only way in).
  loginKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMkIT98PkNRMQNRrkhlER5GZGmcdJGPoACj4BGEBFJjp xavier@saturn";
in {
  imports = [
    # Replaced by the real hardware scan on install day.
    ./hardware-configuration.nix
  ];

  # UEFI boot, like saturn.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages_latest;

  networking.hostName = "titan";

  # A T490s has no built-in ethernet, so the server lives on Wi-Fi.
  # Join the network once with
  #   nmcli device wifi connect "SSID" password "…"
  # and NetworkManager keeps the profile as state under /etc, the same
  # way tailscaled keeps its login under /var/lib.
  networking.networkmanager.enable = true;

  # SSH: provisioning, deploys, and a LAN fallback when the tailnet is
  # unreachable. Key auth only — tailnet traffic reaches port 22 through
  # tailscaled's own input chain regardless of the firewall.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  networking.firewall.allowedTCPPorts = [22];

  # Laptop-as-server: keep running with the lid closed (AC or battery).
  # 26.05 renamed logind's lidSwitch* options into settings.Login.*.
  services.logind.settings.Login.HandleLidSwitch = "ignore";
  services.logind.settings.Login.HandleLidSwitchExternalPower = "ignore";
  # Passive thermal management for a headless machine with no desktop
  # power daemon, plus SSD trim and zram instead of a swap partition.
  services.thermald.enable = true;
  services.fstrim.enable = true;
  zramSwap.enable = true;

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # Root carries the same key for deploy-rs (which activates as root) and
  # emergencies; its password stays locked.
  #
  # Wi-Fi-only bootstrap: at first boot titan has no network yet (the live
  # ISO's Wi-Fi profile does not persist into the installed system), and
  # key-only SSH can't help without network — so the console needs a
  # one-time password to get NetworkManager a profile. initialPassword
  # applies only when the account is created (first activation): log in
  # once at the console, set the real password with `passwd`, and drop
  # this line from the config once titan is on the tailnet (the password
  # persists in /etc/shadow, and this line never re-applies).
  users.users.xavier = {
    isNormalUser = true;
    description = "xavier";
    extraGroups = ["wheel"];
    initialPassword = "titan-first-boot";
    openssh.authorizedKeys.keys = [loginKey];
  };

  users.users.root.openssh.authorizedKeys.keys = [loginKey];

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = ["nix-command" "flakes"];
  # iwlwifi firmware for the built-in Wi-Fi card.
  hardware.enableRedistributableFirmware = true;

  environment.systemPackages = with pkgs; [
    git
    vim
    wget
    jq
    btop
    # opencode's Nix formatter hook (modules/opencode) expects it on PATH.
    alejandra
  ];

  # First install: NixOS 26.05 on the T490s.
  system.stateVersion = "26.05";
}
