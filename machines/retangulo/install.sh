#!/usr/bin/env bash
# Interactive installer for retangulo. Run as root from the NixOS installer
# ISO (unstable), with this repo on a writable stick and a network cable
# in (the flake's inputs are downloaded):
#
#   sudo bash machines/retangulo/install.sh
#
# A Ventoy stick (before 1.1.18) keeps its data partition busy while the
# ISO runs from it, so it can't be mounted. Boot the "Copy ISO Files to
# RAM" entry (copytoram), then free the partition and mount it:
#   sudo dmsetup remove ventoy
#   sudo mkdir -p /media/ventoy && sudo mount /dev/disk/by-label/Ventoy /media/ventoy
#
# What it does: pick the disk and detect the wired NIC's driver
# (facts.nix), partition and encrypt it with disko, generate the SSH host
# keys (system and initrd) and its post-quantum age key, which sops-nix
# decrypts with -- all straight onto the encrypted disk --, add that key
# to secrets/senhas.yaml (the passwords every host shares) with `sops
# updatekeys` and the admin key from the stick (asks its passphrase),
# generate hardware-configuration.nix and run nixos-install. Generated files are
# copied back to the stick, to be committed from marvin.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=/tmp/nexos # RAM copy that nix builds from (the stick may be exFAT)
hostkey=/mnt/etc/ssh/ssh_host_ed25519_key
initrdkey=/mnt/etc/secrets/initrd/ssh_host_ed25519_key
agekey=/mnt/var/lib/sops-nix/key.txt # sops.age.keyFile, common.nix
export NIX_CONFIG="extra-experimental-features = nix-command flakes"

die() { echo "erro: $*" >&2; exit 1; }
ask() { local reply; read -rp "$1 " reply; printf '%s' "$reply"; }
step() { echo; echo ">> $*"; }
# Every tool comes from the revision flake.lock pins (rev + narHash), the
# same the system is built from: never a branch's latest, nor whatever
# nixpkgs the ISO's registry points at. They run as root, and disko wipes
# disks.
locked() { # flake input -> its pinned flake ref
  # shellcheck disable=SC2016 # the ${...} are Nix, not shell
  NEXOS_LOCK="$repo/flake.lock" NEXOS_INPUT="$1" nix eval --impure --raw --expr '
    let l = builtins.fromJSON (builtins.readFile (builtins.getEnv "NEXOS_LOCK"));
        n = l.nodes.${l.nodes.root.inputs.${builtins.getEnv "NEXOS_INPUT"}}.locked;
    in "github:${n.owner}/${n.repo}/${n.rev}?narHash=${n.narHash}"'
}
nixpkgs_ref=$(locked nixpkgs) || die "não consegui ler o nixpkgs do flake.lock"
disko_ref=$(locked disko) || die "não consegui ler o disko do flake.lock"
age_keygen() { nix shell "$nixpkgs_ref#age" -c age-keygen "$@"; }
sops() { nix run "$nixpkgs_ref#sops" -- "$@"; }
disko() { nix run "$disko_ref" -- "$@"; }
command -v git >/dev/null || git() { nix run "$nixpkgs_ref#git" -- "$@"; }
# Recipients sops lists in plain text in a file's metadata; nothing is
# decrypted to read them.
has_recipient() { grep -q "recipient: $2\$" "$1"; }

# --- preflight (nothing is touched until the disk confirmation) ---------------

(( EUID == 0 )) || die "rode como root (sudo)"
[[ -d /sys/firmware/efi ]] || die "não bootou em modo UEFI (o Limine com Secure Boot precisa de UEFI)"

admin=$(sed -n 's/^  - &admin \(age1[0-9a-z]*\).*/\1/p' "$repo/.sops.yaml")
[[ -n "$admin" ]] || die ".sops.yaml não tem a chave pública &admin"
# The passwords are in secrets/senhas.yaml, shared by every host: adding
# this one to it takes the admin key, in keys/ next to this repo (the
# stick's root).
adminkey=$(readlink -f "$repo/../keys/admin.age")
[[ -s "$adminkey" ]] || die "$adminkey não existe: a chave admin fica em ../keys, ao lado do repo"
[[ -s "$repo/secrets/senhas.yaml" ]] || die "secrets/senhas.yaml não existe: rode scripts/senhas.sh no marvin antes"

# Without the SSH CA nobody could log in, and the build refuses -- but only
# at nixos-install, after the disk is wiped.
[[ -s "$repo/ssh/user-ca.pub" ]] || die "ssh/user-ca.pub não existe: rode 'ssh-ca init' no marvin antes (README, seção SSH keys)"

# Wired NICs (a device behind them, not wireless) and their drivers, for the
# initrd: without one, the disk can only be unlocked at the console.
nics=() mods=()
for dev in /sys/class/net/*; do
  [[ -e $dev/device && ! -e $dev/wireless && ! -e $dev/phy80211 ]] || continue
  mod=$(basename "$(readlink -f "$dev/device/driver/module" 2>/dev/null)" 2>/dev/null) || continue
  [[ -n "$mod" && "$mod" != module ]] || continue
  nics+=("$(basename "$dev") ($mod)")
  [[ " ${mods[*]} " == *" $mod "* ]] || mods+=("$mod")
done
if (( ${#mods[@]} )); then
  echo "Placas de rede cabeadas: ${nics[*]}"
else
  echo "aviso: nenhuma placa de rede cabeada encontrada -- o disco só vai poder ser"
  echo "       destravado no console, não por SSH"
  [[ $(ask "Continuar mesmo assim? [s/N]") =~ ^[sS] ]] || exit 1
fi

step "copiando o repo para a RAM ($work)"
rm -rf "$work"
cp -r "$repo" "$work"
rm -rf "$work/keys"
# The index is only a cache, and a flaky stick (exFAT) can corrupt it:
# rebuild it from HEAD rather than trust the copy.
rm -f "$work/.git/index"
git -C "$work" config core.fileMode false
git -C "$work" reset -q
# Staged right away (generated files are added later), and everything runs
# from here: no nix command ever sees the stick's tree.
git -C "$work" add -A
cd "$work"
host=$work/machines/retangulo

# --- disk --------------------------------------------------------------------

# Leftovers from an interrupted run: the disk mounted at /mnt, LUKS open.
if mountpoint -q /mnt; then
  step "desmontando o /mnt que sobrou de uma execução anterior"
  swapoff -a 2>/dev/null || true
  umount -R /mnt
fi
[[ -e /dev/mapper/cryptroot ]] && cryptsetup close cryptroot

mapfile -t disks < <(lsblk -dpno NAME,TYPE | awk '$2 == "disk" { print $1 }')
(( ${#disks[@]} )) || die "nenhum disco encontrado"

echo
echo "Discos disponíveis:"
for i in "${!disks[@]}"; do
  d=${disks[$i]}
  info=$(lsblk -dno SIZE,TRAN,MODEL "$d" | tr -s ' ')
  fstypes=$(lsblk -nro FSTYPE "$d" | grep . | sort -u | paste -sd, - || true)
  notes=""
  [[ -n "$fstypes" ]] && notes+="  [contém: $fstypes]"
  lsblk -nro MOUNTPOINTS "$d" | grep -q . && notes+="  [em uso/montado: pendrive?]"
  printf '  %d) %-14s %s%s\n' "$((i + 1))" "$d" "$info" "$notes"
done

while :; do
  n=$(ask "Em qual disco instalar o retangulo? (número)")
  [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#disks[@]} )) && break
  echo "opção inválida"
done
disk=${disks[$((n - 1))]}
lsblk -nro MOUNTPOINTS "$disk" | grep -q . && die "$disk tem partições montadas (é o pendrive?)"

# A stable by-id path rather than /dev/sdX, which can change between boots.
target=$disk
for link in /dev/disk/by-id/*; do
  name=$(basename "$link")
  [[ "$name" == *-part* || "$name" == wwn-* || "$name" == *-eui.* ]] && continue
  if [[ $(readlink -f "$link") == "$disk" ]]; then target=$link; break; fi
done

echo
echo "ATENÇÃO: tudo em $disk ($target) será APAGADO."
confirm=$(ask "Digite '$(basename "$disk")' para confirmar:")
[[ "$confirm" == "$(basename "$disk")" ]] || die "confirmação não bate, abortando sem mexer em nada"

modlist=""
for m in "${mods[@]}"; do modlist+=" \"$m\""; done
cat > "$host/facts.nix" <<EOF
# Hardware facts only knowable on retangulo itself. Written by
# machines/retangulo/install.sh on $(date -I) -- rerun it rather than editing.
{
  # Disk disko formats (everything on it is wiped).
  disk = "$target";

  # Kernel modules of the wired NICs, loaded in the initrd so the disk can
  # be unlocked over SSH.
  nicModules = [${modlist} ];
}
EOF

# --- install -----------------------------------------------------------------

step "disko: particionando, criptografando e montando em /mnt (vai pedir a senha nova do LUKS)"
disko --mode destroy,format,mount --yes-wipe-all-disks "$host/disko-config.nix"

step "gerando as chaves de host SSH (sistema e initrd) direto no disco criptografado"
install -d -m 755 /mnt/etc/ssh
ssh-keygen -q -t ed25519 -N "" -C "root@retangulo" -f "$hostkey"
install -d -m 700 /mnt/etc/secrets/initrd
ssh-keygen -q -t ed25519 -N "" -C "root@retangulo-initrd" -f "$initrdkey"

step "gerando a chave age pós-quântica do retangulo (o sops-nix decifra com ela)"
install -d -m 700 /mnt/var/lib/sops-nix
(umask 077; age_keygen -pq -o "$agekey")
age=$(age_keygen -y "$agekey")
[[ "$age" == age1pq1* ]] || die "a chave age gerada não é pós-quântica"

step "acrescentando a chave do host ao secrets/senhas.yaml (vai pedir a senha da chave admin)"
sed -i "s|^\(  - &retangulo \)age1[0-9a-z]*|\1$age|" "$work/.sops.yaml"
grep -q "&retangulo $age" "$work/.sops.yaml" || die "não consegui atualizar o &retangulo no .sops.yaml"
(cd "$work" && SOPS_AGE_KEY_FILE="$adminkey" sops updatekeys --yes secrets/senhas.yaml)
has_recipient "$work/secrets/senhas.yaml" "$age" || die "secrets/senhas.yaml não ficou cifrado para a chave do host"
has_recipient "$work/secrets/senhas.yaml" "$admin" || die "secrets/senhas.yaml perdeu a chave admin"

step "gerando hardware-configuration.nix"
nixos-generate-config --no-filesystems --root /mnt --show-hardware-config \
  > "$host/hardware-configuration.nix"

# The flake only sees files git knows about (facts.nix etc. may be new).
git -C "$work" add -A

# Root's password comes from secrets/senhas.yaml like henrique's, so
# nixos-install isn't to ask for one: it would be overwritten.
step "nixos-install"
nixos-install --root /mnt --flake "$work#retangulo" --no-root-passwd

step "copiando o repo para /home/henrique/codigos/nexos no retangulo e os arquivos gerados para o pendrive"
mkdir -p /mnt/home/henrique/codigos
rm -rf /mnt/home/henrique/codigos/nexos
cp -a "$work" /mnt/home/henrique/codigos/nexos
nixos-enter --root /mnt -c 'chown -R henrique:users /home/henrique' 2>/dev/null \
  || chown -R 1000:100 /mnt/home/henrique
for f in .sops.yaml secrets/senhas.yaml machines/retangulo/facts.nix \
  machines/retangulo/hardware-configuration.nix; do
  cp "$work/$f" "$repo/$f"
done
cp "$hostkey.pub" "$repo/machines/retangulo/ssh_host_ed25519_key.pub"
cp "$initrdkey.pub" "$repo/machines/retangulo/initrd_ssh_host_ed25519_key.pub"

step "desmontando"
sync
swapoff -a 2>/dev/null || true
umount -R /mnt
cryptsetup close cryptroot

cat <<EOF

Pronto! Chaves de host do retangulo (confira na primeira conexão):
  sistema (porta 22):   $(ssh-keygen -lf "$hostkey.pub" 2>/dev/null || ssh-keygen -lf "$repo/machines/retangulo/ssh_host_ed25519_key.pub")
  initrd  (porta 2222): $(ssh-keygen -lf "$repo/machines/retangulo/initrd_ssh_host_ed25519_key.pub")

Pode dar reboot e tirar o pendrive. A senha do LUKS vai no console ou, de
outra máquina: ssh -p 2222 root@<ip-do-retangulo>
Depois, no marvin (os arquivos gerados estão no pendrive): commit de
.sops.yaml, secrets/senhas.yaml e machines/retangulo/{facts.nix,
hardware-configuration.nix,*.pub}.
EOF
