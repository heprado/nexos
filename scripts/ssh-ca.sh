#!/usr/bin/env bash
# The nexos SSH certificate authority: one CA signs every key that may log
# in, and each host trusts the CA (modules/nixos/ssh.nix) instead of a list
# of keys. A certificate's principal says which account it opens:
#
#   ssh-ca init                       create the CA and the master key on the stick
#   ssh-ca mestra                     load the master key (+ certificate) into ssh-agent
#   ssh-ca reassinar-mestra           re-sign the master key (same key, new certificate)
#   ssh-ca assinar KEY.pub HOST USER  sign a key for account USER on HOST, for a year
#   ssh-ca revogar KEY.pub            revoke a key on every host (after a rebuild)
#
# Both private keys live on the stick (keys/ at its root, like admin.age),
# passphrase-protected, never on a host:
#   keys/ssh-ca       the CA. Only signs; never logs in anywhere.
#   keys/mestra       the master key, principal "henrique": henrique on
#                     every host, and no other account. No expiry (revoke
#                     it to cut it off).
# Every other key gets its own account: `assinar` signs it with principal
# USER@HOST and adds USER to ssh/guests/HOST, from which ssh.nix creates the
# account; commit and rebuild HOST for it to exist.
# The stick is exFAT, where every file shows up as 0755, and ssh refuses a
# private key anyone else could read; so each use copies it, 0600, into
# $XDG_RUNTIME_DIR (RAM) and deletes the copy right after.
#
# The stick's keys/ is found at /run/media/$USER/*/keys, or set NEXOS_KEYS.
set -euo pipefail

repo=${NEXOS_REPO:-$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}
capub=$repo/ssh/user-ca.pub
revoked=$repo/ssh/revoked_keys
validity=+52w
# What a certificate permits. The master: a terminal and port forwarding
# (henrique's own ssh -L), no agent forwarding, X11 or ~/.ssh/rc. A guest:
# a terminal only. The hosts enforce the same (modules/nixos/ssh.nix).
master_opts=(-O clear -O permit-pty -O permit-port-forwarding)
guest_opts=(-O clear -O permit-pty)

die() { echo "erro: $*" >&2; exit 1; }

keys_dir() {
  if [[ -n "${NEXOS_KEYS:-}" ]]; then
    [[ -d "$NEXOS_KEYS" ]] || die "NEXOS_KEYS=$NEXOS_KEYS não é um diretório"
    printf '%s' "$NEXOS_KEYS"; return
  fi
  local d found=()
  for d in /run/media/"$USER"/*/keys; do [[ -d "$d" ]] && found+=("$d"); done
  (( ${#found[@]} == 1 )) || die "não achei um (e só um) pendrive com keys/ em /run/media/$USER (achei ${#found[@]}); monte-o ou use NEXOS_KEYS=/caminho/keys"
  printf '%s' "${found[0]}"
}

# 0600 copies of private keys in RAM, removed on exit. Created here, in
# the main shell: private_copy runs inside $(...), a subshell, so a
# directory made there would be unknown to this trap.
tmp=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/ssh-ca.XXXXXX")
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT
private_copy() { # file -> prints the copy's path
  [[ -f "$1" ]] || die "$1 não existe"
  install -m 600 "$1" "$tmp/$(basename "$1")"
  printf '%s' "$tmp/$(basename "$1")"
}

hosts() { ls "$repo/machines"; }

cmd_init() {
  local k; k=$(keys_dir)
  [[ -e "$k/ssh-ca" || -e "$k/mestra" ]] && die "$k já tem ssh-ca ou mestra; não vou sobrescrever"
  echo ">> criando a CA em $k/ssh-ca (escolha uma senha forte; ela só assina chaves)"
  ssh-keygen -q -t ed25519 -C "nexos-ssh-ca" -f "$k/ssh-ca"
  echo ">> criando a chave mestra em $k/mestra (outra senha: essa é a que você vai digitar no dia a dia)"
  ssh-keygen -q -t ed25519 -C "henrique-mestra" -f "$k/mestra"
  echo ">> assinando a mestra (principal \"henrique\", sem validade) -- pede a senha da CA"
  local ca; ca=$(private_copy "$k/ssh-ca")
  cp "$k/mestra.pub" "$tmp/mestra.pub"
  ssh-keygen -q -s "$ca" -I mestra -n henrique -z "$(date +%s)" "${master_opts[@]}" "$tmp/mestra.pub"
  cp "$tmp/mestra-cert.pub" "$k/mestra-cert.pub"
  mkdir -p "$repo/ssh"
  cp "$k/ssh-ca.pub" "$capub"
  echo
  echo "Pronto. CA: $(ssh-keygen -lf "$capub")"
  echo "Commit de ssh/user-ca.pub, rebuild dos hosts, e 'ssh-ca mestra' para usar a mestra."
  echo "Faça uma cópia de $k/ssh-ca e $k/mestra fora do pendrive: perdendo o pendrive,"
  echo "nenhuma chave nova pode ser assinada."
}

cmd_mestra() {
  local k key; k=$(keys_dir)
  [[ -f "$k/mestra-cert.pub" ]] || die "$k/mestra-cert.pub não existe (rode 'ssh-ca init')"
  key=$(private_copy "$k/mestra")
  cp "$k/mestra-cert.pub" "$key-cert.pub"
  # 12h: the agent forgets it by the end of the day even if the stick stays in.
  ssh-add -t 12h "$key"
}

cmd_reassinar_mestra() {
  local k ca; k=$(keys_dir)
  [[ -f "$k/mestra.pub" ]] || die "$k/mestra.pub não existe (rode 'ssh-ca init')"
  echo ">> reassinando a mestra (principal \"henrique\", sem validade) -- pede a senha da CA"
  ca=$(private_copy "$k/ssh-ca")
  cp "$k/mestra.pub" "$tmp/mestra.pub"
  ssh-keygen -q -s "$ca" -I mestra -n henrique -z "$(date +%s)" "${master_opts[@]}" "$tmp/mestra.pub"
  cp "$tmp/mestra-cert.pub" "$k/mestra-cert.pub"
  ssh-keygen -Lf "$k/mestra-cert.pub" | sed -n '/Serial\|Valid\|Extensions/,$p'
  echo "Certificado novo em $k/mestra-cert.pub. Recarregue: ssh-add -D; ssh-ca mestra"
}

cmd_assinar() {
  (( $# == 3 )) || die "uso: ssh-ca assinar CHAVE.pub HOST USUARIO   (HOST: $(hosts | paste -sd' '))"
  local pub=$1 host=$2 user=$3 k ca out guests
  [[ -f "$pub" && "$pub" == *.pub ]] || die "$pub não é um arquivo .pub"
  grep -q -- '-cert-v01@openssh.com' "$pub" && die "$pub já é um certificado; passe a chave pública (.pub sem -cert)"
  hosts | grep -qxF "$host" || die "host desconhecido: $host (conhecidos: $(hosts | paste -sd' '))"
  [[ "$user" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "nome de usuário inválido: $user (minúsculas, dígitos, _ e -)"
  [[ "$user" == henrique ]] && die "a conta henrique é só da chave mestra; dê a esta chave uma conta própria"
  [[ "$user" == root ]] && die "root não entra por SSH"
  k=$(keys_dir)
  ca=$(private_copy "$k/ssh-ca")
  ssh-keygen -q -s "$ca" -I "$user@$host" -n "$user@$host" -V "$validity" -z "$(date +%s)" "${guest_opts[@]}" "$pub"
  out=${pub%.pub}-cert.pub
  ssh-keygen -Lf "$out" | sed -n 's/^ *\(Key ID\|Valid\|Principals\):* */  \1: /p; /Principals/{n;s/^ */    /p}'
  echo "Certificado: $out -- vai junto da chave privada no dispositivo (mesmo nome, -cert.pub)."
  guests=$repo/ssh/guests/$host
  if grep -qxF "$user" "$guests" 2>/dev/null; then
    echo "A conta $user já está em ssh/guests/$host."
  else
    mkdir -p "$repo/ssh/guests"
    echo "$user" >> "$guests"
    echo "Conta $user adicionada em ssh/guests/$host: commit + rebuild do $host para ela existir."
  fi
  echo "Do dispositivo: ssh $user@$host"
}

cmd_revogar() {
  (( $# == 1 )) || die "uso: ssh-ca revogar CHAVE.pub"
  local pub=$1
  [[ -f "$pub" ]] || die "$pub não existe"
  grep -q -- '-cert-v01@openssh.com' "$pub" && die "passe a chave pública (.pub), não o certificado: revogar a chave derruba todos os certificados dela"
  ssh-keygen -lf "$pub" >/dev/null || die "$pub não é uma chave pública"
  grep -qxF "$(cat "$pub")" "$revoked" 2>/dev/null && { echo "já estava revogada"; return; }
  cat "$pub" >> "$revoked"
  echo "Revogada em ssh/revoked_keys: $(ssh-keygen -lf "$pub")"
  echo "Vale depois do commit + rebuild de cada host (a porta 2222 do initrd, no próximo boot)."
}

case "${1:-}" in
  init) shift; cmd_init "$@" ;;
  mestra) shift; cmd_mestra "$@" ;;
  reassinar-mestra) shift; cmd_reassinar_mestra "$@" ;;
  assinar) shift; cmd_assinar "$@" ;;
  revogar) shift; cmd_revogar "$@" ;;
  *) awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 1 ;;
esac
