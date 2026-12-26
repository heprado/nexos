{ config, lib, pkgs, inputs, ... }:
let
  facts = import ./facts.nix;
  # ExecCondition for NVIDIA userspace services: true only while the loaded
  # kernel module is this config's driver (false between a driver update and
  # the reboot that loads the new module).
  nvidiaModuleMatches = "${pkgs.gnugrep}/bin/grep -qwF ${config.hardware.nvidia.package.version} /proc/driver/nvidia/version";
  # nixpkgs' nvidia-offload (prime.offload.enableOffloadCmd), plus
  # VK_ICD_FILENAMES. __VK_LAYER_NV_optimus only puts the NVIDIA GPU first
  # in the Vulkan device list; Darling (darling-lol) still got the Intel GPU
  # under it while presenting through NVIDIA's EGL, a black screen. Listing
  # only NVIDIA's ICD hides the Intel GPU. A value already set wins.
  nvidiaOffload = pkgs.writeShellScriptBin "nvidia-offload" ''
    export __NV_PRIME_RENDER_OFFLOAD=1
    export __NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
    export __GLX_VENDOR_LIBRARY_NAME=nvidia
    export __VK_LAYER_NV_optimus=NVIDIA_only
    export VK_ICD_FILENAMES="''${VK_ICD_FILENAMES:-/run/opengl-driver/share/vulkan/icd.d/nvidia_icd.json}"
    exec "$@"
  '';
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/common.nix
    # No SSH server: marvin is a laptop roaming arbitrary Wi-Fi networks
    # and never needs to accept SSH.
    ../../modules/nixos/desktop.nix
    ../../modules/nixos/gaming.nix
    ../../modules/nixos/home-network.nix
    ../../modules/nixos/plymouth-tama
    inputs.noctalia-ideapad-fan.nixosModules.default
  ];

  networking.hostName = "marvin";

  # Nothing on this laptop needs network-online.target at boot (no SSH, no
  # Docker daemon), so don't hold up the desktop waiting for a connection.
  # NetworkManager itself still starts normally.
  systemd.services.NetworkManager-wait-online.enable = false;

  # BBR helps large downloads/Remote Play over Wi-Fi, and disabling Wi-Fi
  # power save lowers latency (at some battery cost).
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
  };
  networking.networkmanager.wifi.powersave = false;

  # zram as the first swap device (priority 5, above the 8 GiB swapfile's
  # -1), so the laptop swaps into compressed RAM and only falls back to the
  # disk file when that fills. NixOS defaults: one zstd device at 50% of RAM.
  zramSwap.enable = true;

  # Prefer the zram over the disk swap and don't read several pages ahead
  # from compressed swap (page-cluster=0). Bound dirty pages so large
  # copies/builds don't stall on the SATA SSD behind LUKS+btrfs
  # (dirty_ratio=20% would allow ~6.4 GiB dirty on this 32 GiB machine).
  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
    "vm.dirty_background_bytes" = 67108864; # 64 MiB
    "vm.dirty_bytes" = 268435456; # 256 MiB
  };

  # Quiet / normal / auto / game presets in a Noctalia bar widget, each setting the
  # firmware fan mode together with the power profile. The firmware's
  # default fan mode barely spins the fan up under load, and CPU and GPU
  # share one heatpipe, so games throttled; max cooling (fan_mode 4, the
  # game preset) fixed it. The module makes fan_mode writable by henrique
  # (after a re-login); the widget saves and restores the preset. Even
  # fan_mode 4 kept switching the fan on and off every few seconds, so the
  # game preset also pins both fans at full speed (~6000/5000 RPM) through
  # the GameZone WMI method SetFanCooling. Auto picks the fan level and the
  # power profile from the CPU temperature, up to full speed past 85 °C.
  hardware.ideapad-fan = {
    enable = true;
    users = [ "henrique" ];
    fullSpeed.enable = true;
  };
  home-manager.users.henrique.imports = [
    inputs.noctalia-ideapad-fan.homeManagerModules.default
  ];
  home-manager.users.henrique.programs.noctalia-ideapad-fan.enable = true;

  # unar: free RAR (incl. RAR5) extractor, unlike unfree unrar.
  # sbctl: manages marvin's Secure Boot keys (see boot.loader.limine below).
  # nvtop: live GPU temperature/usage monitor (every GPU family).
  # nvidiaOffload: see the let block above.
  environment.systemPackages = [ pkgs.unzip pkgs.unar pkgs.sbctl pkgs.nvtop pkgs.bubblewrap pkgs.socat nvidiaOffload ];

  # Lives here (not hardware-configuration.nix) since that file gets
  # wholesale-replaced by `nixos-generate-config` output during install,
  # which would silently drop bootloader config if it lived there.
  #
  # Limine: the boot menu (NixOS generations + Windows) and Secure Boot.
  # The installer signs Limine's EFI binary with the sbctl keys in
  # /var/lib/sbctl and enrolls the config's BLAKE2b hash into it; the
  # config carries the hash of every kernel and initrd it boots. So under
  # Secure Boot nothing unsigned or changed on the ESP gets booted, and the
  # editor is off (no `init=/bin/sh`). The module asserts all of that.
  # Keys were created and enrolled by hand (`sbctl create-keys`, then
  # `sbctl enroll-keys --append --microsoft` with the firmware in Setup
  # Mode): appending keeps the db/KEK/dbx Windows Update had installed,
  # Microsoft's keys keep Windows' boot manager and the NVIDIA GOP option
  # ROM trusted.
  boot.loader.systemd-boot.enable = false;
  boot.loader.timeout = 3;
  boot.loader.limine = {
    enable = true;
    efiSupport = true;
    secureBoot.enable = true;
    panicOnChecksumMismatch = true;
    enableEditor = false;
    # The ESP is only 512M. Two generations is a conservative cap now that
    # the initrd no longer carries the NVIDIA driver (see
    # boot.initrd.kernelModules below), so more would fit if wanted.
    maxGenerations = 2;
    # Windows, on the NVMe with its own ESP (~/codigos/win-install).
    # guid() is that ESP's PARTUUID (FAT has no filesystem GUID). Under
    # Secure Boot the firmware checks bootmgfw.efi's Microsoft signature.
    extraEntries = ''
      /Windows
        protocol: efi
        path: guid(99d51625-680e-4ef5-8b28-cb9f99e2cf6d):/EFI/Microsoft/Boot/bootmgfw.efi
    '';
    style = {
      # users/henrique/tama, the original, at 1920x1080 and opaque.
      wallpapers = [ ../../users/henrique/tama-wallpaper.png ];
      # The laptop panel's native mode -- the firmware only lights that one up.
      interface.resolution = "1920x1080";
    };
  };

  # Boot splash: the firmware's own logo (BGRT, Lenovo's) with a spinning
  # NixOS snowflake under it on the laptop panel. The firmware only lights
  # that panel, and only i915 is loaded in the initrd to keep it small;
  # HDMI is wired to NVIDIA, whose driver loads in stage 2, so the splash
  # stays off that output. The Tama theme itself is
  # modules/nixos/plymouth-tama (imported above).
  boot.initrd.kernelModules = [ "i915" ];

  # GPU: NVIDIA GTX 1650 (Turing/TU117) + Intel UHD (Comet Lake-H) hybrid
  # graphics, PRIME offload -- Intel iGPU stays the default renderer
  # (battery-friendly), NVIDIA is available on demand for games.
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # required for Steam/Proton
  };

  hardware.nvidia = {
    modesetting.enable = true;
    # Turing (GTX 1650) is supported by the open kernel modules. They still
    # require the GSP firmware, which stays enabled.
    open = true;
    gsp.enable = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;
    prime = {
      offload.enable = true;
      # `nvidia-offload`, for running a program on the NVIDIA GPU (e.g.
      # Steam launch options: `nvidia-offload %command%`), comes from
      # nvidiaOffload in the let block instead, which also sets
      # VK_ICD_FILENAMES.
      offload.enableOffloadCmd = false;
      # Detected by install.sh and recorded in facts.nix.
      inherit (facts) intelBusId nvidiaBusId;
    };
  };

  services.xserver.videoDrivers = [ "nvidia" ];

  # The GTX 1650's cooler can't shed a game's heat: at full clocks it climbs
  # past 87 C within a minute and throttles, and at ~90 C the firmware latches
  # the GPU in P8 (300 MHz, "SW Power Cap" + "SW Thermal Slowdown") under full
  # load. It stays there even back at 50 C, so the game stutters, and nothing
  # short of a reboot cleared it (tried on 2026-11-14: `nvidia-smi -rgc/-lgc`
  # with several floors and ceilings, GPU idle or busy; `-pl` is unsupported
  # on this GPU). So the fix is to never get that hot: cap the clock below the
  # throttle point from boot. Measured in WoW: uncapped it peaked at 89 C and
  # latched; capped at 1150 MHz it held ~1140 MHz and plateaued at 82 C there.
  # In a 10-minute Dota 2 session (2026-12-25, open modules) it stayed at
  # 1140 MHz and the 50 W limit never dropped, but the GPU reached 85.2 C
  # against the 87 C target while the CPU package hit 99 C, leaving only ~2 C
  # of margin. A later Dota 2 session without the cap (2026-12-26, open
  # modules) latched the GPU again at 5 W, so the cap is needed. 1050 MHz
  # gives more thermal headroom; lower it again if needed.
  #
  # nvidia-persistenced keeps the driver (and so the clock lock) alive when no
  # program has the GPU open; the cap was only verified with it enabled.
  hardware.nvidia.nvidiaPersistenced = true;
  # Same driver-update trap as nvidia-clock-cap below: the new daemon can't
  # talk to the old kernel module (2026-12-11, 620.73.04 -> 620.85.02), so
  # restarting it on a switch fails the switch. Keep the old daemon running
  # until the reboot, and skip -- not fail -- a start against the old module.
  systemd.services.nvidia-persistenced = {
    restartIfChanged = false;
    serviceConfig.ExecCondition = nvidiaModuleMatches;
  };
  systemd.services.nvidia-clock-cap =
    let
      smi = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
      capMhz = 1050;
    in
    {
      description = "Cap the NVIDIA GPU clock below its thermal throttle point";
      wantedBy = [ "multi-user.target" ];
      after = [ "nvidia-persistenced.service" ];
      wants = [ "nvidia-persistenced.service" ];
      # A driver update changes this unit (new nvidia-smi path), but the
      # running kernel module stays the old one until a reboot, so the new
      # nvidia-smi fails with "Driver/library version mismatch" and the
      # switch fails with it. Leave the cap that's already set alone on a
      # switch; the next boot applies the new unit.
      restartIfChanged = false;
      serviceConfig = {
        # If the unit gets started anyway (it was stopped or failed), skip
        # it -- not fail -- while the loaded module isn't this driver.
        ExecCondition = nvidiaModuleMatches;
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${smi} -lgc 300,${toString capMhz}";
        # Stopping the service (rebuild, switch) leaves the GPU unlocked.
        ExecStop = "-${smi} -rgc";
      };
    };

  # The firmware ships the i7-10750H (45 W design power) with PL1 = 60 W and
  # PL2 = 90 W, far more than this laptop's single heatpipe, shared with the
  # GPU, can shed (CPU package 90-95 C in WoW). PL1 45 W / PL2 55 W still let
  # the CPU package hit 99 C in a 10-minute Dota 2 session with the fans at
  # full speed, so they are lowered to 40/50 W for thermal headroom. Not in
  # sysfs until the RAPL module loads, hence a service instead of tmpfiles.
  # The firmware may rewrite these when the power profile changes; check
  # after switching preset.
  systemd.services.cpu-power-limit = {
    description = "Cap the CPU power limits (RAPL PL1/PL2)";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      rapl=/sys/class/powercap/intel-rapl:0
      echo 40000000 > $rapl/constraint_0_power_limit_uw
      echo 50000000 > $rapl/constraint_1_power_limit_uw
    '';
  };

  # Keep the Steam client itself on the Intel GPU, but let games launched
  # by it use NVIDIA. The Vulkan offload (__NV_PRIME_RENDER_OFFLOAD +
  # __VK_LAYER_NV_optimus) covers Proton's DXVK/VKD3D games without
  # forcing Steam's GLX client onto the dGPU; __GLX_VENDOR_LIBRARY_NAME is
  # intentionally absent. Native OpenGL games can still use
  # `nvidia-offload %command%` in their per-game launch options.
  programs.steam.package = pkgs.steam.override {
    extraEnv = {
      __NV_PRIME_RENDER_OFFLOAD = "1";
      __NV_PRIME_RENDER_OFFLOAD_PROVIDER = "NVIDIA-G0";
      __VK_LAYER_NV_optimus = "NVIDIA_only";
      # Let Proton use Wine's native Wayland driver. If a title has
      # keyboard/input problems, set PROTON_ENABLE_WAYLAND=0 in its launch
      # options; XWayland remains available for it.
      PROTON_ENABLE_WAYLAND = "1";
    };
  };

  # Steam's Vulkan shader pre-caching (fossilize_replay) uses only a few
  # threads by default, so e.g. Deadlock's recompile after every NVIDIA
  # driver update took ages. Give it all 12 of the i7-10750H's threads.
  home-manager.users.henrique.xdg.dataFile."Steam/steam_dev.cfg".text = ''
    unShaderBackgroundProcessingThreads 12
  '';

  # Umbriel renders on the Intel GPU, which is listed first in WLR_DRM_DEVICES:
  # with NVIDIA first, wlroots found no buffer format for the Intel-wired eDP-1
  # ("Failed to pick primary buffer format"), which stayed dark while it retried
  # nonstop. HDMI is wired to NVIDIA, so its frames get copied across GPUs, except
  # for fullscreen games, which reach it through direct scanout. The cardN numbers
  # aren't stable across boots, and by-path names contain ':' (the variable's
  # separator), so udev gives each GPU a fixed symlink keyed on its PCI address
  # from facts.nix. ID_PATH is matched exactly so the early-boot
  # simple-framebuffer card (which also sits under the Intel PCI device) doesn't
  # claim the Intel name.
  services.udev.extraRules =
    let
      # "PCI:1:0:0" (decimal, NixOS format) -> "pci-0000:01:00.0" (hex, udev ID_PATH).
      idPath = busId:
        let
          hex2 = n: lib.toLower (lib.fixedWidthString 2 "0" (lib.toHexString (lib.toInt n)));
          parts = lib.splitString ":" busId;
        in
        "pci-0000:${hex2 (lib.elemAt parts 1)}:${hex2 (lib.elemAt parts 2)}.${lib.elemAt parts 3}";
    in
    ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ENV{ID_PATH}=="${idPath facts.nvidiaBusId}", SYMLINK+="dri/nvidia-dgpu"
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ENV{ID_PATH}=="${idPath facts.intelBusId}", SYMLINK+="dri/intel-igpu"
    '';
  environment.sessionVariables.WLR_DRM_DEVICES = "/dev/dri/intel-igpu:/dev/dri/nvidia-dgpu";

  # Streaming and discovery ports, only on the home Wi-Fi ("Tricks") and on
  # a cable: marvin is a laptop, and on anyone else's Wi-Fi these stay
  # closed. The wired profile isn't tied to one network -- it's what any
  # cable in enp12s0 gets -- so a cable plugged in elsewhere opens them too.
  # The modules that would open them everywhere are told not to.
  nexos.homeNetwork = {
    connections = [
      "b0efb593-69d3-47e9-915d-a293249fad3d" # Tricks (Wi-Fi)
      "e4fb6299-a298-307e-b057-3b7137dec3fb" # Conexão cabeada 1 (enp12s0)
    ];
    allowedTCPPorts = [
      # Steam Remote Play.
      27036 27037
    ];
    allowedUDPPorts = [
      # Steam: peer discovery, Remote Play.
      27036 10400 10401
    ];
    # Steam Remote Play.
    allowedUDPPortRanges = [ { from = 27031; to = 27035; } ];
  };
  programs.steam.remotePlay.openFirewall = lib.mkForce false;

  # Builds aarch64 NixOS systems (~/codigos/nixos-switch, the Switch Lite)
  # through QEMU user emulation, so their packages come from the binary
  # cache instead of being cross-compiled from source; also registers
  # aarch64-linux as an extra platform for the nix daemon.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];


  home-manager.users.henrique.home.packages = [
    # Quickshell's own CLI (`qs`), for running shell configs by hand.
    # Noctalia bundles Quickshell but doesn't put it on PATH.
    pkgs.quickshell
    # Torrent client (Qt GUI).
    pkgs.qbittorrent
    # The nexos SSH CA (scripts/ssh-ca.sh): signs, loads and revokes the
    # keys the SSH hosts (modules/nixos/ssh.nix) let in. Run from marvin,
    # where the stick with the CA gets plugged in; it writes into the
    # checkout nh uses, not the store copy.
    (pkgs.writeShellApplication {
      name = "ssh-ca";
      runtimeInputs = [ pkgs.openssh pkgs.coreutils pkgs.gnugrep pkgs.gnused ];
      text = ''
        export NEXOS_REPO=''${NEXOS_REPO:-${config.programs.nh.flake}}
        exec bash ${../../scripts/ssh-ca.sh} "$@"
      '';
    })
    (pkgs.writeShellApplication {
      name = "patch_switch";
      runtimeInputs = [ pkgs.python3 pkgs.util-linux pkgs.udisks pkgs.coreutils ];
      text = ''
        exec python3 -I ${../../scripts/nintendo-switch-package3-splash.py} "$@"
      '';
    })
  ];

  # Bump to whatever release you actually install; do not change on upgrades.
  system.stateVersion = "24.05";
}
