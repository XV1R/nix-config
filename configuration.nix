# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  pkgs,
  ...
}: {
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Use latest kernel.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  networking.hostName = "saturn"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # The RTL8125 2.5G NIC (enp42s0) flaps its link when Energy-Efficient
  # Ethernet is enabled (OS-independent: happens on Windows too). Disable EEE
  # on every activation: the PHY re-enables EEE during link init, so a udev
  # add rule fires too early and gets overwritten. The dispatcher runs after
  # NetworkManager has brought the connection up, and again after every
  # reconnect.
  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeText "r8169-eee-off" ''
        #!${pkgs.runtimeShell}
        if [ "$1" = enp42s0 ] && [ "$2" = up ]; then
          ${pkgs.ethtool}/bin/ethtool --set-eee "$1" eee off
        fi
      '';
      type = "basic";
    }
  ];

  # Set your time zone.
  time.timeZone = "America/New_York";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    # jack.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users."xavier" = {
    isNormalUser = true;
    description = "xavier";
    # gamemode: lets gamemoded apply the CPU governor switch while gaming
    # (without it, gamemoded logs "Governor was not set to performance" on
    # amd-pstate systems, see NixOS wiki GameMode known errors).
    extraGroups = ["networkmanager" "wheel" "video" "gamemode"];
    packages = with pkgs; [
      #  thunderbird
    ];
    # saturn's login key — the same one titan and the agent VM trust
    # (see titan/configuration.nix).
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMkIT98PkNRMQNRrkhlER5GZGmcdJGPoACj4BGEBFJjp xavier@saturn"
    ];
  };

  # Install firefox.
  programs.firefox.enable = true;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;
  nix.settings = {
    experimental-features = ["nix-command" "flakes"];
    # Deadlock mod manager's CI cache: avoids a long local Rust/WebKitGTK build
    extra-substituters = ["https://deadlock-mod-manager.cachix.org"];
    extra-trusted-public-keys = [
      "deadlock-mod-manager.cachix.org-1:wUjtzL6yN2i9zTq1YrXHBr0mx3LP7tBGsosk3N+/A/M="
    ];
  };

  # nh: rebuilds with a derivation diff and confirmation prompt, plus a
  # weekly garbage collection with retention. Agents keep using plain
  # nixos-rebuild per the machine rules in opencode/AGENTS.md.
  programs.nh = {
    enable = true;
    flake = "/home/xavier/config";
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep-since 4d --keep 5";
    };
  };

  # Licensed Berkeley Mono copy (zip is gitignored)
  fonts.packages = [(pkgs.callPackage ./packages/berkeley-mono.nix {})];

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  environment.systemPackages = with pkgs; [
    git
    vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    wget
    jujutsu
    fzf
    alejandra
    ripgrep
    ethtool
    sops
    age
    ssh-to-age
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # OpenSSH: saturn used to be the only machine in the fleet that was
  # ssh-unreachable (inbound access only via Tailscale Serve). Enabled as
  # part of the fleet: key-based admin, and titan's nixos-rebuild
  # --target-host fallback. Password login stays on only for the titan
  # adoption window; harden to key-only at the cutover commit.
  services.openssh.enable = true;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?
}
