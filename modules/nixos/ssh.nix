{ config, lib, ... }:
let
  host = config.networking.hostName;

  # No list of keys: a key gets in by carrying a certificate from the nexos
  # SSH CA (scripts/ssh-ca.sh), and the certificate's principal says which
  # account it opens:
  #   "henrique"        the master key: henrique, on every host, and
  #                     nothing else.
  #   "<user>@<host>"   any other key: its own account <user>, on <host>
  #                     only. Valid for a year.
  ca = ../../ssh/user-ca.pub;

  # Those other accounts, one per key, listed in ssh/guests/<host> (one name
  # per line) by `ssh-ca assinar`. Each is a plain account: no password,
  # not in wheel, reachable only over SSH with its certificate.
  guestsFile = ../../ssh/guests + "/${host}";
  guests = lib.optionals (builtins.pathExists guestsFile)
    (lib.filter (u: u != "") (lib.splitString "\n" (builtins.readFile guestsFile)));

  # Keys revoked with `ssh-ca revogar`: every certificate of theirs stops
  # working once a host is rebuilt. An empty file revokes nothing.
  revoked = ../../ssh/revoked_keys;
in
{
  assertions = [
    {
      assertion = builtins.pathExists ca;
      message = "ssh/user-ca.pub doesn't exist: create the CA with `scripts/ssh-ca.sh init` first.";
    }
    {
      assertion = lib.all (u: builtins.match "[a-z_][a-z0-9_-]*" u != null
        && !(lib.elem u [ "henrique" "root" ])) guests;
      message = "ssh/guests/${host} lists an invalid or reserved account name: ${toString guests}";
    }
  ];

  # The way into a host with no desktop. Only hosts that need to accept SSH
  # import this (marvin doesn't). Which principals each account takes is in
  # /etc/ssh/principals/<account>; an account without that file takes no
  # certificate at all (root included). They're copies (mode), not the
  # usual symlinks into /nix/store: sshd refuses a principals file under a
  # group-writable directory, and /nix/store is one (1775, nixbld) -- every
  # certificate would be turned down. nixpkgs does the same for
  # authorized_keys.d.
  environment.etc = {
    "ssh/user-ca.pub".source = ca;
    "ssh/principals/henrique" = { text = "henrique\n"; mode = "0444"; };
    "ssh/revoked_keys".source = revoked;
  } // lib.listToAttrs (map (u:
    lib.nameValuePair "ssh/principals/${u}" { text = "${u}@${host}\n"; mode = "0444"; }) guests);

  users.users = lib.genAttrs guests (u: {
    isNormalUser = true;
    description = "SSH guest (ssh/guests/${host})";
  });

  # The initrd's sshd, to unlock the disk at boot (as root, whose shell
  # there is the password prompt; see machines/retangulo/configuration.nix):
  # the master key only, never a guest.
  boot.initrd.network.ssh.authorizedKeys = lib.optional (builtins.pathExists ca)
    ''cert-authority,principals="henrique" ${lib.fileContents ca}'';
  boot.initrd.systemd.contents."/etc/ssh/revoked_keys".source = revoked;
  boot.initrd.network.ssh.extraConfig = ''
    RevokedKeys /etc/ssh/revoked_keys
  '';

  services.openssh = {
    enable = true;
    # Ed25519 only: no RSA host key is generated or offered. The host's
    # install.sh generates this key before nixos-install, so its
    # fingerprint is known (and committed) before the first connection.
    hostKeys = [
      { type = "ed25519"; path = "/etc/ssh/ssh_host_ed25519_key"; }
    ];
    settings = {
      # Keys only: no password, no keyboard-interactive, nothing else.
      AuthenticationMethods = "publickey";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "henrique" ] ++ guests;
      # Certificates from the CA, matched to accounts by principal (above).
      TrustedUserCAKeys = "/etc/ssh/user-ca.pub";
      AuthorizedPrincipalsFile = "/etc/ssh/principals/%u";
      # A connection is dropped after 3 rejected keys. A client offering
      # every key in its agent can hit this before the right one; point it
      # at the right key (IdentitiesOnly + IdentityFile) if so.
      MaxAuthTries = 3;
      # Time to finish authenticating. ssh asks for the key's passphrase
      # only after connecting, so this includes typing it.
      LoginGraceTime = 60;
      # Logs the fingerprint and certificate ID of the key that logged in.
      LogLevel = "VERBOSE";
      RevokedKeys = "/etc/ssh/revoked_keys";
      # Post-quantum key exchange only: ML-KEM-768 + X25519 hybrid. A
      # connection recorded today can't be decrypted later by a quantum
      # computer, and X25519 still holds if ML-KEM falls. Clients need
      # OpenSSH >= 9.9; anything older can't connect at all.
      KexAlgorithms = [ "mlkem768x25519-sha256" ];
      # Ciphers/Macs stay NixOS' defaults: AEAD/ETM only.
    };
  };

  # 3 failed attempts and the source IP is banned from every port, for an
  # hour, doubling on each repeat (up to a week). "aggressive" also counts
  # rejected keys and connections dropped before authenticating, not just
  # wrong passwords (there are none to get wrong here).
  services.fail2ban = {
    enable = true;
    maxretry = 3;
    bantime = "1h";
    bantime-increment = {
      enable = true;
      maxtime = "168h";
    };
    jails.sshd.settings.mode = "aggressive";
  };
}
