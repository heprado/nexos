{ lib, pkgs, inputs, ... }:
let
  facts = import ./facts.nix;
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/common.nix
    ../../modules/nixos/ssh.nix
  ];

  networking.hostName = "retangulo";

  # A headless box for one thing: Rex (superlogical.com/rex), reached from
  # other machines over SSH (`rex -S ssh://henrique@retangulo`, or
  # `rex hosts add retangulo ssh://henrique@retangulo`). No desktop, no
  # containers: common.nix's terminal setup, SSH and Rex.
  #
  # Rex's personal server, as henrique, rather than the NixOS module's
  # shared one: the shared server runs everything as a separate `rex`
  # account, and what's wanted here is henrique's own sessions, which is
  # the server `rex -S ssh://henrique@...` lands on. It's a systemd user
  # service, kept running without a login by henrique's linger (set in
  # users/henrique/default.nix). Unix socket only: no TCP port is opened,
  # SSH is the way in. Logs: `journalctl --user -u rex`.
  home-manager.users.henrique = {
    imports = [ inputs.rex.homeManagerModules.default ];
    services.rex.enable = true;
    # Rex's ssh guard keeps TERM=xterm-rex from reaching hosts that don't
    # know it when ssh is run inside a Rex terminal; home-manager only
    # writes ~/.ssh/config (where the guard goes) with programs.ssh on.
    programs.ssh = {
      enable = true;
      # Just the guard: no home-manager defaults for every host.
      enableDefaultConfig = false;
    };
  };

  # The SSH guests (ssh/guests/retangulo, one account per key; see
  # modules/nixos/ssh.nix) reach Rex the same way, `rex -S
  # ssh://<user>@retangulo`, which runs `rex` on this side: so it's on
  # every account's PATH, not only henrique's. Each guest's first `rex`
  # starts that account's own server, which exits a while after its last
  # session closes (no linger, unlike henrique's).
  # sbctl, for the Secure Boot keys (see boot.loader.limine below).
  environment.systemPackages = [
    inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex
    pkgs.sbctl
  ];

  # Lives here (not hardware-configuration.nix) since that file gets
  # wholesale-replaced by `nixos-generate-config` output during install.
  #
  # Limine with Secure Boot, like marvin, against tampering with what sits
  # unencrypted on the ESP: Limine's EFI binary is signed with this host's
  # own sbctl keys, and the config enrolled into it carries the BLAKE2b
  # hash of every kernel and initrd. So an initrd swapped for one that
  # records the LUKS passphrase (typed remotely, with no one watching the
  # console) doesn't boot. The module asserts the settings that matter.
  #
  # The keys are generated on the first install (autoGenerateKeys) in
  # /var/lib/sbctl, on the encrypted disk. Enrolling them into the
  # firmware is done by hand, once, with it in Setup Mode:
  # `run0 sbctl enroll-keys --microsoft` (Microsoft's keys keep option ROMs
  # trusted), then Secure Boot on and an admin password in the firmware
  # setup -- without that password, anyone at the console just turns
  # Secure Boot off.
  #
  # What it doesn't cover: the initrd's SSH host key can still be read off
  # the ESP, so someone who copied it could pose as the unlock prompt to a
  # client on the same network. There's no TPM here to tie the unlock to
  # an untampered boot.
  boot.loader.systemd-boot.enable = false;
  boot.loader.limine = {
    enable = true;
    efiSupport = true;
    secureBoot = {
      enable = true;
      autoGenerateKeys = true;
    };
    panicOnChecksumMismatch = true;
    enableEditor = false;
    # Installed at the fallback path, \EFI\BOOT\BOOTX64.EFI: this AMI
    # firmware puts its own entry for that path first on every boot, over
    # whatever BootOrder says, so a "Limine" entry elsewhere only boots from
    # the one-off boot menu.
    efiInstallAsRemovable = true;
    # The ESP is 1G (disko-config.nix) and this initrd is small: 10
    # generations fit comfortably.
    maxGenerations = 10;
  };

  # Unlocking the disk over the network. The initrd brings up the wired
  # NIC by DHCP and runs an sshd on port 2222 that only takes the master
  # key (modules/nixos/ssh.nix), with root's shell being the password
  # agent: `ssh -p 2222 root@retangulo` goes straight to the LUKS prompt,
  # and the connection ends once the disk is open. The console asks for
  # the same passphrase too, whichever answers first.
  #
  # Its own host key, not the system's: the initrd sits unencrypted on
  # the ESP, so this key is readable by anyone holding the disk, and must
  # not be the one sops-nix decrypts with. install.sh generates it; a
  # different port keeps the two keys apart in known_hosts.
  boot.initrd.network = {
    enable = true;
    # NetworkManager starts from a clean slate in stage 2.
    flushBeforeStage2 = true;
    ssh = {
      enable = true;
      port = 2222;
      hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
    };
  };
  boot.initrd.systemd.users.root.shell = "/bin/systemd-tty-ask-password-agent";
  boot.initrd.systemd.network.networks."10-wired" = {
    matchConfig.Name = "en* eth*";
    networkConfig.DHCP = "yes";
  };
  # The NIC's driver, detected by install.sh: hardware-configuration.nix
  # only lists the storage drivers the initrd needs, not the network.
  boot.initrd.availableKernelModules = facts.nicModules;

  # Decrypts with its own post-quantum age key, sops.age.keyFile from
  # common.nix, like marvin. Not the SSH host key: sops-nix would pick it up
  # by default (openssh is on here), and as an X25519 recipient it could be
  # broken later to read this public repo's history.
  sops.age.sshKeyPaths = [ ];

  # Bump to whatever release you actually install; do not change on upgrades.
  system.stateVersion = "27.05";
}
