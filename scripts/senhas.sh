#!/usr/bin/env bash
# Sets henrique's and root's passwords, the same on every host: asks for
# both (they must differ), hashes them with yescrypt and writes
# secrets/senhas.yaml, encrypted for its recipients in .sops.yaml (the admin
# key and every host's). Encrypting needs only those public keys, so no
# private key is involved, and the previous contents are replaced, not read.
#
#   bash scripts/senhas.sh
#
# Every key in .sops.yaml must be post-quantum (age1pq1...): these files
# stay in this public repo's history for good, and a classic X25519
# recipient could be broken later to read the hashes.
#
# Users are immutable (users.mutableUsers = false, modules/nixos/common.nix):
# the new passwords take effect on each host's next switch, and `passwd` no
# longer changes anything for good. Commit the file, then rebuild the hosts.
# A new host doesn't need this: `sops updatekeys` adds it to the file as it
# is (secrets/README.md).
#
# Nothing is written to disk in the clear: the hashes only ever exist in
# $XDG_RUNTIME_DIR (RAM), in a directory removed on exit.
set -euo pipefail

repo=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
file=secrets/senhas.yaml
die() { echo "erro: $*" >&2; exit 1; }

(( $# == 0 )) || die "uso: bash scripts/senhas.sh (sem argumentos: o arquivo vale para todos os hosts)"
grep -q 'secrets/senhas\\\.yaml' "$repo/.sops.yaml" || die ".sops.yaml não tem regra para $file"
while read -r name key; do
  [[ "$key" == age1pq1* ]] || die "a chave $name no .sops.yaml não é pós-quântica (${key:0:12}…): troque-a por uma de 'age-keygen -pq' antes (secrets/README.md)"
done < <(sed -n 's/^  - &\([a-z0-9_-]*\) \(.*\)/\1 \2/p' "$repo/.sops.yaml")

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

henrique=$(ask_password henrique)
root=$(ask_password root)
[[ "$henrique" != "$root" ]] || die "as senhas do henrique e do root precisam ser diferentes"

tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/senhas.XXXXXX")
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT

{
  printf 'henrique_password_hash: %s\n' "$(printf '%s' "$henrique" | run mkpasswd -m yescrypt --stdin)"
  printf 'root_password_hash: %s\n' "$(printf '%s' "$root" | run mkpasswd -m yescrypt --stdin)"
} > "$tmp/plain"
unset henrique root
# shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
grep -c '^[a-z_]*_password_hash: \$y\$' "$tmp/plain" | grep -qx 2 || die "não consegui gerar os dois hashes yescrypt"

# --filename-override picks the creation rule for secrets/senhas.yaml from
# .sops.yaml, while the plaintext stays in RAM.
(cd "$repo" && run sops --encrypt --filename-override "$file" "$tmp/plain" > "$tmp/enc")
rm "$tmp/plain"
grep -q 'ENC\[' "$tmp/enc" || die "o sops não cifrou o arquivo"

install -m 644 "$tmp/enc" "$repo/$file"
echo "$file reescrito (yescrypt), destinatários:"
grep 'recipient:' "$repo/$file" | sed 's/^ *recipient: \(.\{24\}\).*/  \1…/'
echo "Commit e rebuild de cada host para as senhas novas valerem."
