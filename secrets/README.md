# Secrets

This repo uses [sops-nix](https://github.com/Mic92/sops-nix) with `age`
encryption. Encrypted files (`secrets/<host>.yaml`) are safe to commit;
only the decrypted plaintext, and the private age keys that can decrypt
it, are sensitive.

## Recipients

Every file has two recipients (see `.sops.yaml`):

- **admin**: henrique's own age key, post-quantum (`age-keygen -pq`),
  passphrase-protected, kept on a USB stick (`keys/admin.age` there), never
  in this repo. It can open and re-encrypt every secrets file, so no
  machine's key is ever needed for that.
- **the host**: its own age key at `/var/lib/sops-nix/key.txt` (root-only,
  `chmod 600`), which sops-nix decrypts with at boot
  (`sops.age.keyFile`, `modules/nixos/common.nix`).

One file per host, `secrets/<host>.yaml` (marvin, retangulo), each holding
`henrique_password_hash` (henrique's console login).

## Editing a secret

With the stick mounted (asks for the admin passphrase):

```sh
SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops secrets/marvin.yaml
```

On the host itself, its own key works too:

```sh
sudo SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/marvin.yaml
```

Run sops from the repo root, so it finds `.sops.yaml`. Commit the
re-encrypted file, then rebuild the host.

## Adding a host

1. Generate its age key (anywhere; `keys/` is gitignored):

   ```sh
   age-keygen -o keys/<host>-key.txt
   ```

2. Add the public key it prints to `.sops.yaml` as `&<host>`, with a
   `creation_rules` entry for `secrets/<host>\.yaml$` listing `*admin` and
   `*<host>`.
3. Create the file (the admin key is enough, since it's a recipient):

   ```sh
   SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops secrets/<host>.yaml
   ```

   `henrique_password_hash` comes from `mkpasswd -m sha-512`.
4. At install time, put `keys/<host>-key.txt` at `/var/lib/sops-nix/key.txt`
   on the host before the first switch (see the Installing section of the
   top-level README), then delete the local copy.

## A host key changes (reinstall)

Put the new public key in `.sops.yaml`, then re-encrypt for it:

```sh
SOPS_AGE_KEY_FILE=/path/to/stick/keys/admin.age sops updatekeys secrets/<host>.yaml
```

`updatekeys` also brings a file in line after any other change to its
recipients in `.sops.yaml`.

## Losing the admin key

The hosts keep working (they decrypt with their own keys), and each host
can still re-encrypt its own file for a new admin key with `updatekeys`.
Keep a second copy of `admin.age` somewhere other than the stick anyway.
