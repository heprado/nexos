# Secrets

This repo uses [sops-nix](https://github.com/Mic92/sops-nix) with `age`
encryption. Encrypted files (`secrets/*.yaml`) are safe to commit; only
the decrypted plaintext, and the private age keys that can decrypt it,
are sensitive.

The repo is public and these files stay in its git history for good, so
every recipient must be **post-quantum** (`age-keygen -pq`, a key starting
`age1pq1`: ML-KEM-768 + X25519). The values themselves are AES-256-GCM,
which holds up against quantum attacks; a classic X25519 recipient is the
part that wouldn't, since breaking it later recovers the file's key.

## Files and recipients

`secrets/senhas.yaml` is the one file every host reads
(`sops.defaultSopsFile`, `modules/nixos/common.nix`). It holds:

- `henrique_password_hash` and `root_password_hash`: yescrypt hashes of
  henrique's and root's passwords, which differ, and are the same on
  every host.

Its recipients (see `.sops.yaml`):

- **admin**: henrique's own age key, post-quantum, passphrase-protected,
  kept on a USB stick (`keys/admin.age` there), never in this repo. It can
  open and re-encrypt every secrets file, so no machine's key is ever
  needed for that.
- **every host**: each one's own post-quantum age key at
  `/var/lib/sops-nix/key.txt` (root-only, `chmod 600`), generated on the
  host and never copied out, which sops-nix decrypts with at activation
  (`sops.age.keyFile`, `modules/nixos/common.nix`).

A secret only one host needs would go in its own `secrets/<host>.yaml`,
with a creation rule listing `*admin` and `*<host>`, and `sopsFile` set on
that secret.

## Passwords

Users are immutable (`users.mutableUsers = false`): every switch writes
these hashes into `/etc/shadow`, and `passwd` changes nothing for good.
To change them, on every host at once:

```sh
bash scripts/senhas.sh
```

It asks for both passwords, refuses them if equal, and rewrites
`secrets/senhas.yaml` from scratch, encrypted for its recipients' public
keys: no private key is needed, and it refuses if any key in `.sops.yaml`
isn't post-quantum. Nothing is written to disk in the clear.

Then commit and switch each host. **If a host can't decrypt the file at
activation, henrique and root end up with no valid password**, so switch
with an undo scheduled first (as root, before `nrt`):

```sh
cp -a /etc/shadow /etc/shadow.antes-senhas
systemd-run --on-active=10min --unit=undo-senhas /run/current-system/sw/bin/sh -c \
  "/run/current-system/sw/bin/cp -a /etc/shadow.antes-senhas /etc/shadow; /nix/var/nix/profiles/system/bin/switch-to-configuration test"
```

Test both passwords (`su henrique -c true`, `run0 true`), then
`systemctl stop undo-senhas.timer` and remove the backup; `nrs` to keep it.

## Editing a secret

With the stick mounted (asks for the admin passphrase):

```sh
SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops secrets/senhas.yaml
```

On a host, its own key works too:

```sh
run0 env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/senhas.yaml
```

Run sops from the repo root, so it finds `.sops.yaml`. Commit the
re-encrypted file, then rebuild the hosts.

## Adding a host

No password is retyped: the host is added to the existing file.

1. On the host, as root, generate its key where sops-nix reads it:

   ```sh
   umask 077; mkdir -p /var/lib/sops-nix
   age-keygen -pq -o /var/lib/sops-nix/key.txt
   ```

2. Add the public key it prints (`age1pq1...`) to `.sops.yaml` as
   `&<host>`, and `*<host>` to the `secrets/senhas\.yaml$` rule.
3. Re-encrypt the file's key for the new recipient list, with the stick
   mounted (asks for the admin passphrase):

   ```sh
   SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops updatekeys secrets/senhas.yaml
   ```

`machines/retangulo/install.sh` does all three on its own.

## A host key changes (reinstall, or a new key)

Generate the new key on the host. To switch without a window where
nothing decrypts, put the new identity **first** in `key.txt` and keep the
old one after it; sops-nix tries them all:

```sh
cd /var/lib/sops-nix && umask 077
age-keygen -pq -o key-new.txt && cp -a key.txt key.txt.old
cat key-new.txt key.txt.old > key.txt.new && mv key.txt.new key.txt && rm key-new.txt
age-keygen -y key.txt    # public keys, the new one first
```

Put the new public key in `.sops.yaml` and run the `updatekeys` above.
Once every host switched to it, remove the old identity (the second one)
from `key.txt` and delete `key.txt.old`.

`updatekeys` also brings the file in line after any other change to its
recipients in `.sops.yaml`, such as removing a retired host.

## Losing the admin key

The hosts keep working (they decrypt with their own keys), and any host
can still re-encrypt the file for a new admin key with `updatekeys`.
Keep a second copy of `admin.age` somewhere other than the stick anyway.
