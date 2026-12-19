{ config, lib, pkgs, ... }:

let
  bbctl = pkgs.buildGoModule rec {
    pname = "bbctl";
    version = "unstable";

    src = pkgs.fetchFromGitHub {
      owner = "beeper";
      repo = "bridge-manager";
      rev = "8ff78f238554b359e24eb196649eaea0179a700b";
      hash = "sha256-uz6EB3HMdU3jBSNELihfJSxE7oprOqr8k33slddzlUY=";
    };

    vendorHash = "sha256-GkK1+zXk2YSUzaK3XG3QQGFz2rHZblQdJlL3XKXgN7A=";
  };

  # Pinned nixpkgs ships gh 2.101.0. Track the upstream release here until the
  # system nixpkgs pin reaches it; drop this override once pkgs.gh >= this.
  gh = pkgs.gh.overrideAttrs (finalAttrs: previousAttrs: {
    version = "2.103.3";
    src = pkgs.fetchFromGitHub {
      owner = "cli";
      repo = "cli";
      tag = "v${finalAttrs.version}";
      hash = "sha256-Wg8m6G5DbDk//nw7IEbR+ZcVG9TTFSzJ5cYJkGjhHMw=";
    };
    vendorHash = "sha256-e9E2iTwF8kYNgW7Vs5upQBD2VT2lJ4dZcUDUk+igq/Y=";
  });
in
{
  imports = [
    ./hardware-configuration.nix
    ./hardening.nix
    ./emudhra-distrust.nix
  ];

  # BOOT
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages;

  # NETWORKING
  networking.hostName = "zephyr";
  networking.networkmanager.enable = true;


  # Firewall configuration for Tailscale
  networking.firewall = {
    enable = true;
    # Trust the Tailscale interface
    trustedInterfaces = [ "tailscale0" ];
    # Allow Tailscale UDP port
    allowedUDPPorts = [ config.services.tailscale.port ];
    # Required for Tailscale exit node / subnet routing
    checkReversePath = "loose";
  };

  # Journal was at 3.9G. Cap it.
  services.journald.settings.Journal = {
    SystemMaxUse = "1G";
    MaxRetentionSec = "1month";
  };

  # Compressed RAM swap in front of the disk swap: VMs + nix builds + agents
  # burst memory; zram absorbs it without touching the NVMe.
  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  # TIMEZONE & LOCALE
  time.timeZone = "Asia/Kolkata";
  i18n.defaultLocale = "en_US.UTF-8";

  # NVIDIA + GRAPHICS (for Wayland)
  # The nixos-hardware module sets up PRIME, but we need these for Wayland
  services.xserver.videoDrivers = [ "nvidia" ];

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  hardware.nvidia = {
    modesetting.enable = true;
    powerManagement.enable = true;
    open = false;  # Use proprietary driver (more stable for your GPU)
    nvidiaSettings = true;
  };

  # Environment variables for NVIDIA + Wayland
  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";  # Hint Electron apps to use Wayland
    WLR_NO_HARDWARE_CURSORS = "1";  # Fix cursor issues on some setup
    LD_LIBRARY_PATH = "/run/opengl-driver/lib";  # fix cuda not being detected. not most nix way of doing it though. should be in flakes for each project + direnv
  };

  # ASUS ROG LAPTOP SUPPORT
  services.asusd = {
    enable = true;
  };

  services.supergfxd.enable = true;
  systemd.services.supergfxd.path = [ pkgs.pciutils ];

  # =============================================================================
  # DESKTOP: KDE PLASMA 6 (Wayland) - Starts on demand, not at boot
  # =============================================================================
  services.xserver.enable = true;

  services.desktopManager.plasma6.enable = true;

  services.displayManager = {
    sddm = {
      enable = true;
      wayland.enable = true;
    };
    defaultSession = "plasma";
  };

  # Boot to TTY, not graphical - start DE manually with `startde`
  systemd.services.display-manager.wantedBy = lib.mkForce [];
  systemd.defaultUnit = lib.mkForce "multi-user.target";

  # AUDIO
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # INPUT
  services.libinput.enable = true;
  hardware.openrazer = {
     enable = true;
     users = [ "sidbin" ];
  };

  # =============================================================================
  # DOCKER - Containerization
  # =============================================================================
  virtualisation.docker = {
    enable = true;
    enableOnBoot = true;  # Start daemon at boot (default behavior)
    # `-p 6379:6379` binds 127.0.0.1 unless a host IP is given. Docker's DNAT
    # rules bypass the NixOS firewall, so the old 0.0.0.0 default put every
    # test redis/postgres on the house LAN. Use `-p 0.0.0.0:P:P` to opt in.
    daemon.settings.ip = "127.0.0.1";
    # `ip` only covers the default bridge. Compose creates its own networks,
    # which ignore it, so a live-local stack still published postgres/redis on
    # 0.0.0.0. This makes every NEW bridge network bind published ports to
    # loopback too (existing networks keep their options until recreated).
    daemon.settings.default-network-opts.bridge."com.docker.network.bridge.host_binding_ipv4" = "127.0.0.1";
  };

  # =============================================================================
  # KVM/QEMU — Virtual Machine Support
  # =============================================================================
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      # UEFI boot support for VMs
      # Software TPM 2.0 for guests (Windows 11 requires it).
      swtpm.enable = true;
    };
    # Shut guests down cleanly on host shutdown instead of suspending them to
    # disk: the old default restored all 16G of guest RAM as resident pages.
    onShutdown = "shutdown";
  };

  # GUI manager — use via KDE when desktop is up (startde)
  programs.virt-manager.enable = true;

  # SPICE USB redirection (passthrough USB devices to VMs)
  virtualisation.spiceUSBRedirection.enable = true;

  # Nested virtualization (make it declarative)
  boot.extraModprobeConfig = "options kvm_intel nested=1";

  environment.etc."libvirt/libvirt.conf".text = ''
    uri_default = "qemu:///system"
  '';

  # =============================================================================
  # NIX-LD - Run dynamically linked executables (like Claude CLI)
  # =============================================================================
  programs.nix-ld.enable = true;

  # =============================================================================
  # SSH - Secure Shell Access
  # =============================================================================
  services.openssh = {
    enable = true;
    settings = {
      # Keys only. PasswordAuthentication alone isn't enough: with UsePAM, the
      # keyboard-interactive method still prompts for the PAM password.
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # Root over SSH is off; get root via sidbin + sudo.
      PermitRootLogin = "no";
      # Only real humans log in. Derived from users.users, so a new guest
      # module (hosts/zephyr/<name>.nix) is allowed automatically.
      AllowUsers = lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users);
    };
  };

  # Add your SSH public keys here for key-based auth
  users.users.sidbin.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILxCfFkn4kg9C+O7Av+zeL5F7270iFOg5lgQXOcHJFi8 balyan.sid@gmail.com"
    # Tern mobile app on Sid's phone (paired via the Mac's Connect from mobile)
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJKdP4s0J6fQ040eneCYGcfmTCg2yCRWpgHPkX5ohEBL tern-paired 2026-10-18"
    # Tern mobile app on Sid's iPad (paired via the Mac's Connect from mobile)
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN9nj5b4fDtUr4lnxRN67pz351eT9f4ABFqL3fLSIB6s tern-paired 2026-12-05"
  ];

  # ETERNAL-TERMINAL
  services.eternal-terminal = {
    enable = true;
    port = 2022;
  };

  # =============================================================================
  # TAILSCALE - Mesh VPN
  # =============================================================================
  services.tailscale = {
    enable = true;
    # Uncomment if you want to use this machine as an exit node or subnet router
    # useRoutingFeatures = "server";  # or "client" or "both"
  };

  # Eternal Terminal (2022) on LAN; tailscale0 is already trusted.
  networking.firewall.allowedTCPPorts = [ 2022 ];

  # Hermes Agent runs natively as a user service (~/.hermes, installed via install.sh),
  # not through the NixOS module. Sops configuration lives in the zephyr-private flake input.

  # =============================================================================
  # USER ACCOUNT
  # =============================================================================
  users.users.sidbin = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" "docker" "libvirtd" ];
    shell = pkgs.zsh;
    packages = with pkgs; [
      tree
    ];
  };

  # ZSH + OH MY ZSH
  programs.zsh = {
    enable = true;
    ohMyZsh = {
      enable = true;
      theme = "robbyrussell";
      plugins = [
        "git"
        "sudo"
        "docker"
        "kubectl"
        "history"
        "extract"
      ];
    };
  };

  # PROGRAMS & PACKAGES
  programs.firefox.enable = true;

  # STEAM: removed 2026-09-28 (sign-off steam-hf; ~/.local/share/Steam deleted)
  programs.steam.enable = false;
  programs.gamemode.enable = true;


  # Allow unfree packages (NVIDIA drivers, etc.)
  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = ["nix-command" "flakes"];
  # Hard-link dedupe on a weekly timer instead of on every build (auto-optimise
  # slows every realisation; the timer gets the same 12+ GiB savings).
  nix.optimise.automatic = true;
  # Agents run big builds in the background; keep the laptop responsive.
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  # ── Quality-of-life nix settings ────────────────────────────────────────
  nix.settings.warn-dirty = false;                  # stop nagging about dirty git trees
  nix.settings.trusted-users = [ "root" "@wheel" ]; # wheel users use caches/features without sudo friction
  nix.settings.keep-outputs = true;                 # keep build outputs -> nicer dev shells, fewer rebuilds
  nix.settings.keep-derivations = true;

  # nh: friendlier front-end to nixos-rebuild. Pretty generation diffs (nvd),
  # live build output (nom), a default flake so `nh os switch` needs no path,
  # and a scheduled garbage-collect of old generations.
  programs.nh = {
    enable = true;
    flake = "/home/sidbin/zephyr"; # unified flake: system + home + labs
    clean = {
      enable = true;
      extraArgs = "--keep-since 7d --keep 5";        # keep a week + at least 5 generations
    };
  };
  environment.systemPackages = [
    bbctl
    gh
  ] ++ (with pkgs; [
    # Editors
    vim
    neovim

    # CLI tools
    wget
    curl
    git
    htop
    btop
    nvitop
    tmux
    mcfly

    # System utilities
    pciutils
    usbutils
    lshw
    file

    # NVIDIA tools
    nvtopPackages.nvidia

    # ROG control
    asusctl
    supergfxctl

    # Razer
    polychromatic

    # Networking / VPN
    tailscale

    # My Utils
    uv

    # Claude CLI installer wrapper
    (pkgs.writeShellScriptBin "claude" ''
      set -euo pipefail

      # Ensure we never run the installer as root
      if [ "$(id -u)" -eq 0 ]; then
        echo "Error: Please run claude as a regular user, not root." >&2
        exit 1
      fi

      LOCAL_BIN="$HOME/.local/bin"
      CLAUDE_LINK="$LOCAL_BIN/claude"
      CLAUDE_DIR="$HOME/.claude/downloads"

      # Always find the latest binary and update symlink
      if [ -d "$CLAUDE_DIR" ]; then
        CLAUDE_BIN=$(find "$CLAUDE_DIR" -name "claude-*" -type f -executable 2>/dev/null | sort -V | tail -1)
        if [ -n "$CLAUDE_BIN" ] && [ -x "$CLAUDE_BIN" ]; then
          mkdir -p "$LOCAL_BIN"
          ln -sf "$CLAUDE_BIN" "$CLAUDE_LINK"
          exec "$CLAUDE_LINK" "$@"
        fi
      fi

      # Not installed yet, run the installer
      echo "Installing Claude CLI..."
      mkdir -p "$HOME/.claude" "$HOME/.config" "$HOME/.cache" "$LOCAL_BIN"

      curl -fsSL "https://claude.ai/install.sh" | bash

      # Link the installed binary to ~/.local/bin
      if [ -d "$CLAUDE_DIR" ]; then
        CLAUDE_BIN=$(find "$CLAUDE_DIR" -name "claude-*" -type f -executable 2>/dev/null | sort -V | tail -1)
        if [ -n "$CLAUDE_BIN" ] && [ -x "$CLAUDE_BIN" ]; then
          ln -sf "$CLAUDE_BIN" "$CLAUDE_LINK"
          echo "Installation complete! Linked to $CLAUDE_LINK"
          exec "$CLAUDE_LINK" "$@"
        fi
      fi

      echo "Error: Claude installation failed." >&2
      exit 1
    '')
  ]);

  # =============================================================================
  # CONVENIENCE ALIASES/SCRIPTS
  # =============================================================================
  environment.shellAliases = {
    # Start the graphical desktop
    startde = "sudo systemctl start display-manager";
    # Stop the graphical desktop (returns to TTY)
    stopde = "sudo systemctl stop display-manager";
    # Rebuild NixOS from flake
    rebuild = "nh os switch"; # builds ~/zephyr, shows nvd diff, asks before activating
  };

  # Add ~/.local/bin to PATH for user-installed binaries
  environment.shellInit = ''
    if [ -d "$HOME/.local/bin" ]; then
      export PATH="$HOME/.local/bin:$PATH"
    fi
  '';

  # SYSTEM
  system.stateVersion = "25.05";
}
