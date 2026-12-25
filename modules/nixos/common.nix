{ config, lib, pkgs, self, ... }:
{
  # What every host shares -- terminal only. The graphical desktop
  # (desktop.nix) is imported by the hosts that want it. machines/<name>/configuration.nix
  # only keeps what's specific to that machine.
  imports = [
    ./chrony.nix
    ./ad-block.nix
    ./dns.nix
    ./session-stop-timeout.nix
    ./rules/no-php.nix
    ./rules/ca-trust.nix
    ../../users/henrique
  ];

  nix.settings = {
    # So `nix flake ...`/`nix build ...` etc. work without having to pass
    # --extra-experimental-features "nix-command flakes" every time.
    experimental-features = [ "nix-command" "flakes" ];
    # Lets `nix run .#update-machines` (flake.nix) copy closures built on
    # another host into this store over SSH: unsigned paths are only
    # accepted from trusted users. Nobody is in wheel here (henrique
    # deliberately isn't), so this is root only; don't add @wheel back
    # without also deciding that wheel members should be able to inject
    # unsigned store paths.
    trusted-users = [ "root" ];
  };

  # Short alias for this flake itself (`nexos#...` instead of the full repo
  # path).
  nix.registry.nexos.flake = self;

  nixpkgs.config.allowUnfree = true;

  # nixpkgs' gnustep-base 1.29.0 configure test fails with clang 23
  # ("does not appear to implement the -fconstant-string-class option"),
  # which breaks unar. This is the upstream workaround from
  # <https://github.com/gnustep/libs-base/issues/589>; drop the overlay
  # once nixpkgs carries it.
  nixpkgs.overlays = [
    (final: prev: {
      gnustep-base = prev.gnustep-base.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../../patches/gnustep-base-clang-23.patch
          ../../patches/gnustep-base-clang-23-block.patch
        ];
        # clang 23's DFA jump threading miscompiles GSPrivateFormat
        # (llvm/llvm-project#231864); upstream passes this flag only to
        # GSFormat.m, but applying it to the whole build is harmless.
        NIX_CFLAGS_COMPILE = (old.NIX_CFLAGS_COMPILE or "")
          + " -mllvm -enable-dfa-jump-thread=false";
      });
    })
  ];

  # Hex dumps (`xxd file`, `xxd -r` to patch back), on every host and for
  # root too.
  environment.systemPackages = [ pkgs.xxd ];

  # eMudhra's emSign PKI is compromised (Oct 2026): eight intermediate keys
  # were recoverable from their public certs. Six are TLS intermediates
  # under "emSign ECC Root CA - G3", and Sectigo cross-signed them under
  # "Comodo AAA Services root". Browsers block them via CT/OneCRL, but
  # curl/Electron/embedded clients that only check the trust anchor don't,
  # so distrust the roots those chains terminate at:
  #   - "Comodo AAA Services root": the Sectigo root the compromised
  #     intermediates were cross-signed under (blunt: distrusts all Sectigo
  #     certs, not just eMudhra's).
  #   - "emSign Root CA - G1": eMudhra is phasing out the whole G1
  #     hierarchy after the incident.
  # The emSign roots Mozilla already removed (emSign ECC Root CA - G3,
  # emSign Root CA - C1, emSign ECC Root CA - C3; nss 3.131/3.131.1) are
  # NOT listed: nss-cacert fails to build when a blacklisted name is no
  # longer in its store.
  security.pki.caCertificateBlacklist = [
    "Comodo AAA Services root"
    "emSign Root CA - G1"
  ];

  # `nh clean` runs as a periodic systemd service, and `nh os switch`/etc.
  # (see the `nrs`-style commands in modules/home/cli.nix) know which flake
  # to build via NH_OS_FLAKE, set from `flake` below.
  programs.nh = {
    enable = true;
    clean.enable = true;
    clean.extraArgs = "--keep-since 4d --keep 3";
    flake = "/home/henrique/codigos/nexos";
  };

  i18n.defaultLocale = "pt_BR.UTF-8";
  time.timeZone = "America/Sao_Paulo";

  # ABNT2 keyboard (has ç, /, dead keys, and a numpad) on the text console.
  # The graphical session's layout is set in desktop.nix.
  console.keyMap = "br-abnt2";

  # nmcli/nmtui on both hosts, GUI or not (Noctalia's network widget on
  # marvin talks to it too).
  networking.networkmanager.enable = true;

  # Which boot loader gets installed is up to each host (marvin: Limine);
  # these apply to all of them. consoleMode only matters to systemd-boot.
  #
  # The default console mode ("keep") reuses whatever the firmware left set
  # up, which can be just one of the connected monitors (on marvin, the
  # laptop panel only). Asking for a mode explicitly is an attempt to get
  # the firmware to set it on every console it knows about.
  boot.loader.systemd-boot.consoleMode = "auto";
  boot.loader.efi.canTouchEfiVariables = true;

  # ZFS must use a kernel supported by its out-of-tree module. Keep the
  # ZFS-root host on 7.2; Btrfs hosts continue following the latest kernel.
  boot.kernelPackages =
    if config.fileSystems."/".fsType == "zfs"
    then pkgs.linuxPackages_7_2
    else pkgs.linuxPackages_latest;

  # Terminal-only home config; desktop.nix adds the GUI half.
  home-manager.users.henrique.imports = [ ../../users/henrique/home.nix ];

  # Generate on each host with `age-keygen -pq` (post-quantum: the secrets
  # files stay in this public repo's history for good), then record the
  # public key in .sops.yaml at the repo root as that host's recipient. See
  # secrets/README.md.
  sops.age.keyFile = "/var/lib/sops-nix/key.txt";

  # One secrets file for every host: the passwords are the same everywhere.
  # A secret only one host needs can go in its own secrets/<host>.yaml, with
  # sopsFile set on it (and a creation rule in .sops.yaml).
  sops.defaultSopsFile = ../../secrets/senhas.yaml;

  # Passwords come from the repo only: henrique's and root's (they differ)
  # are yescrypt hashes in secrets/senhas.yaml, set with
  # `bash scripts/senhas.sh`, and every switch writes them back to
  # /etc/shadow. `passwd` changes nothing for good. If the secrets can't be
  # decrypted at activation, both accounts end up locked; secrets/README.md
  # has how to change them safely.
  users.mutableUsers = false;
  sops.secrets.root_password_hash.neededForUsers = true;
  users.users.root.hashedPasswordFile = config.sops.secrets.root_password_hash.path;
}
