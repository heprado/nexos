#!/usr/bin/env bash
# Sets henrique's and root's passwords for one or more hosts: asks for both
# once (they must differ), hashes them with yescrypt -- a fresh salt per
# host -- and writes each secrets/<host>.yaml, encrypted for that file's
# recipients in .sops.yaml (the admin key and the host's). Encrypting needs
# only those public keys, so no private key is involved, and the previous
# contents are replaced, not read.
#
#   bash scripts/senhas.sh HOST...
#
# A host whose key in .sops.yaml isn't post-quantum (age1pq1...) is refused:
# these files stay in this public repo's history for good, and a classic
# X25519 recipient could be broken later to read the hashes.
#
# Users are immutable (users.mutableUsers = false, modules/nixos/common.nix):
# the new passwords take effect on each host's next switch, and `passwd` no
# longer changes anything for good. Commit the files, then rebuild the hosts.
#
# Nothing is written to disk in the clear: the hashes only ever exist in
# $XDG_RUNTIME_DIR (RAM), in a directory removed on exit.
set -euo pipefail

repo=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
die() { echo "erro: $*" >&2; exit 1; }

(( $# >= 1 )) || die "uso: bash scripts/senhas.sh HOST..."
for host in "$@"; do
  [[ -d "$repo/machines/$host" ]] || die "host desconhecido: $host"
  grep -q "secrets/${host}\\\\.yaml" "$repo/.sops.yaml" || die ".sops.yaml não tem regra para secrets/$host.yaml"
  key=$(sed -n "s/^  - &$host //p" "$repo/.sops.yaml")
  [[ "$key" == age1pq1* ]] || die "a chave do $host no .sops.yaml não é pós-quântica (${key:0:12}…): troque-a por uma de 'age-keygen -pq' antes (secrets/README.md)"
done

run() { local p=$1; shift; nix run "nixpkgs#$p" -- "$@"; }

ask_password() { # label -> prints the password
  local a b
  while :; do
    read -rsp "Senha nova do $1: " a; echo >&2
    read -rsp "De novo: " b; echo >&2
    [[ -n "$a" && "$a" == "$b" ]] && break
    echo "não batem (ou vazia), de novo" >&2
  done
  printf '%s' "$a"
}

echo "Senhas para: $*"
henrique=$(ask_password henrique)
root=$(ask_password root)
[[ "$henrique" != "$root" ]] || die "as senhas do henrique e do root precisam ser diferentes"

tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/senhas.XXXXXX")
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT

for host in "$@"; do
  {
    printf 'henrique_password_hash: %s\n' "$(printf '%s' "$henrique" | run mkpasswd -m yescrypt --stdin)"
    printf 'root_password_hash: %s\n' "$(printf '%s' "$root" | run mkpasswd -m yescrypt --stdin)"
  } > "$tmp/$host.plain"
  # shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
  grep -c '^[a-z_]*_password_hash: \$y\$' "$tmp/$host.plain" | grep -qx 2 || die "não consegui gerar os dois hashes yescrypt para $host"

  # --filename-override picks the creation rule for secrets/<host>.yaml from
  # .sops.yaml, while the plaintext stays in RAM.
  (cd "$repo" && run sops --encrypt --filename-override "secrets/$host.yaml" "$tmp/$host.plain" > "$tmp/$host.enc")
  grep -q 'ENC\[' "$tmp/$host.enc" || die "o sops não cifrou o $host"
  rm "$tmp/$host.plain"
done
unset henrique root

# Only once every host succeeded, so a failure leaves all files as they were.
for host in "$@"; do
  install -m 644 "$tmp/$host.enc" "$repo/secrets/$host.yaml"
  echo "secrets/$host.yaml reescrito (yescrypt), destinatários:"
  grep 'recipient:' "$repo/secrets/$host.yaml" | sed 's/^ *recipient: \(.\{24\}\).*/  \1…/'
done
echo "Commit e rebuild de cada host para as senhas novas valerem."
