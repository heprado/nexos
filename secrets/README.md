# Secrets

This repo uses [sops-nix](https://github.com/Mic92/sops-nix) with `age`
encryption. Encrypted files (`secrets/<host>.yaml`) are safe to commit;
only the decrypted plaintext, and the private age keys that can decrypt
it, are sensitive.

The repo is public and these files stay in its git history for good, so
every recipient must be **post-quantum** (`age-keygen -pq`, a key starting
`age1pq1`: ML-KEM-768 + X25519). The values themselves are AES-256-GCM,
which holds up against quantum attacks; a classic X25519 recipient is the
part that wouldn't, since breaking it later recovers the file's key.

## Recipients

Every file has two recipients (see `.sops.yaml`):

- **admin**: henrique's own age key, post-quantum, passphrase-protected,
  kept on a USB stick (`keys/admin.age` there), never in this repo. It can
  open and re-encrypt every secrets file, so no machine's key is ever
  needed for that.
- **the host**: its own post-quantum age key at `/var/lib/sops-nix/key.txt`
  (root-only, `chmod 600`), generated on the host and never copied out,
  which sops-nix decrypts with at activation (`sops.age.keyFile`,
  `modules/nixos/common.nix`).

One file per host, `secrets/<host>.yaml`, each holding:

- `henrique_password_hash` and `root_password_hash`: yescrypt hashes of
  henrique's and root's passwords, which differ.

## Passwords

Users are immutable (`users.mutableUsers = false`): every switch writes
these hashes into `/etc/shadow`, and `passwd` changes nothing for good.
To change them, for one host or several at once (same passwords, a fresh
salt per host):

```sh
bash scripts/senhas.sh marvin retangulo
```

It asks for both passwords, refuses them if equal, and rewrites each file
from scratch, encrypted for its recipients' public keys: no private key is
needed, and it refuses a host whose recipient isn't post-quantum. Nothing
is written to disk in the clear.

Then commit and switch each host. **If a host can't decrypt its file at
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
SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops secrets/marvin.yaml
```

On the host itself, its own key works too:

```sh
run0 env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/marvin.yaml
```

Run sops from the repo root, so it finds `.sops.yaml`. Commit the
re-encrypted file, then rebuild the host.

## Adding a host

1. On the host, as root, generate its key where sops-nix reads it:

   ```sh
   umask 077; mkdir -p /var/lib/sops-nix
   age-keygen -pq -o /var/lib/sops-nix/key.txt
   ```

2. Add the public key it prints (`age1pq1...`) to `.sops.yaml` as
   `&<host>`, with a `creation_rules` entry for `secrets/<host>\.yaml$`
   listing `*admin` and `*<host>`.
3. Create the file: `bash scripts/senhas.sh <host>`.

## A host key changes (reinstall, or moving to a post-quantum key)

Generate the new key on the host. To switch without a window where
nothing decrypts, put the new identity **first** in `key.txt` and keep the
old one after it; sops-nix tries them all:

```sh
cd /var/lib/sops-nix && umask 077
age-keygen -pq -o key-pq.txt && cp -a key.txt key.txt.old
cat key-pq.txt key.txt.old > key.txt.new && mv key.txt.new key.txt && rm key-pq.txt
age-keygen -y key.txt    # public keys, the new one first
```

Put the new public key in `.sops.yaml`, then either re-encrypt the
existing file for it:

```sh
SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops updatekeys secrets/<host>.yaml
```

or, for the passwords file, rewrite it with `scripts/senhas.sh`. Once the
host switched to it, remove the old identity (the second one) from
`key.txt` and delete `key.txt.old`.

`updatekeys` also brings a file in line after any other change to its
recipients in `.sops.yaml`.

## Losing the admin key

The hosts keep working (they decrypt with their own keys), and each host
can still re-encrypt its own file for a new admin key with `updatekeys`.
Keep a second copy of `admin.age` somewhere other than the stick anyway.
