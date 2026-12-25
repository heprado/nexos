# nexos

Personal NixOS configuration, as a flake. Organized by **machine** first,
then by **user** — each machine gets its own directory under `machines/`,
and each user gets their own directory under `users/`, so adding a new
machine or a new user later doesn't require restructuring anything.

Two machines today:

- **marvin** (laptop, dual-booting Windows with Secure Boot on), which runs
  Umbriel with the [Noctalia](https://docs.noctalia.dev) shell for
  `henrique`;
- **retangulo** (headless PC), a small server for whatever needs hosting,
  reached over SSH.

## Folder structure

```
nexos/
  flake.nix / flake.lock      # inputs (nixpkgs, home-manager, sops-nix, disko, noctalia,
                              # noctalia-greeter, monitor-settings, helium)
                              # and outputs; hosts are built by mkHost
  .sops.yaml                  # sops-nix: which age key(s) can decrypt which secrets files
  .gitignore                  # keeps keys/ (private keys) out of git
  COMMANDS.md                 # nrb / nrt / nrs: what each rebuild command does

  machines/
    marvin/
      configuration.nix          # what's specific to this machine: Limine + Secure Boot, NVIDIA PRIME, gaming
      disko-config.nix           # declarative disk partitioning (see below)
      hardware-configuration.nix # hardware-specific bits (CPU, kernel modules) -- NOT filesystems, disko owns those
      facts.nix                  # disk + PRIME bus IDs, written by install.sh
      install.sh                 # interactive fresh install (see Installing)
    retangulo/
      configuration.nix          # Limine + Secure Boot, SSH unlock of the disk at boot
      disko-config.nix           # same layout as marvin's, with a 1G ESP
      hardware-configuration.nix # placeholder until install.sh generates it
      facts.nix                  # disk + wired NIC driver (for the initrd), written by install.sh
      install.sh                 # interactive fresh install: also generates the host keys and secrets file
      *.pub                      # host public keys (system, initrd), copied out by install.sh

  modules/
    nixos/                    # system-level (NixOS) modules, each one feature-scoped
      common.nix                 # what every host shares, terminal only (nix settings, nh, locale, kernel, boot console,
                                 # sops key, home-manager) + imports the modules every host uses
      desktop.nix       # marvin: Umbriel + Noctalia greeter (greetd), audio, bluetooth, GUI home config
      ssh.nix                    # retangulo: SSH by CA certificate only (henrique + guest accounts), post-quantum + fail2ban
      chrony.nix                 # NTP from NIC.br with NTS
      take-monitor.nix (+ .sh)   # switches shared DDC/CI monitors to whichever host boots
      session-stop-timeout.nix   # 10s (not 90s) for stuck login-session processes on shutdown
      gaming.nix                 # marvin: Steam, Lutris, MangoHud, PCSX2, AppImages via binfmt
    home/                     # home-manager modules (per-user environment, not system config)
      cli.nix                    # git, gh, glow, zoxide, the nrb/nrt/nrs commands (COMMANDS.md)
      chat.nix                   # Telegram, Vesktop (Discord), ZapFast (WhatsApp)
      design.nix                 # Inkscape
      ai.nix                     # Claude Code + its policy (CLAUDE.md)
      claude-voice.nix           # Claude Code's /voice skill: reads replies aloud, pt_BR piper voice
      helium.nix                 # Helium browser
      neovim.nix                 # declarative Neovim: LSP client, treesitter, telescope, etc.
      zed.nix                    # Zed editor (launched as `IDE`)
      bash.nix                   # bash, prompt, eza

  users/
    henrique/
      default.nix              # NixOS account: shell, groups, password hash
      home.nix                 # home-manager config for this user, terminal half (every host)
      home-desktop.nix         # GUI half (Umbriel, apps), imported by desktop.nix

  dotfiles/
    noctalia/<host>/settings.toml  # Noctalia control-center settings, synced on every rebuild (see below)

  secrets/
    senhas.yaml                # sops-encrypted, for every host: henrique's and root's password hashes
    README.md                  # how the secrets/sops workflow works, in detail

  ssh/
    user-ca.pub                # the SSH CA every SSH host trusts (see SSH keys)
    revoked_keys               # keys revoked with `ssh-ca revogar`
    guests/<host>              # one account per non-master key on that host, written by `ssh-ca assinar`

  scripts/
    ssh-ca.sh                  # the SSH CA: init, mestra, assinar, revogar (`ssh-ca` on marvin)
    senhas.sh                  # henrique's and root's passwords (yescrypt) into secrets/senhas.yaml (all hosts)

  keys/                       # git-ignored. Private keys live here locally: SSH keys, age keys,
                              # plaintext passwords. Never committed.
```

**The pattern for adding things:**
- New machine → new folder under `machines/` (its `configuration.nix` imports `modules/nixos/common.nix`), add `<name> = mkHost "<name>";` to `nixosConfigurations` in `flake.nix`.
- New user (on an existing machine) → new folder under `users/`, import it from that machine's `configuration.nix`.
- New system-wide feature → new file under `modules/nixos/`, imported by `common.nix` (every host) or by whichever machine(s) need it.
- New personal tool/dotfile → new file under `modules/home/`, imported by whichever user(s) want it.
- Unfree packages are allowed on every host (`nixpkgs.config.allowUnfree` in `modules/nixos/common.nix`).

## What's configured

Every host:

- **Disk** (declared with [disko](https://github.com/nix-community/disko)): LUKS-encrypted btrfs, subvolumes for `/`, `/home`, `/nix`, plus a btrfs-native swapfile. The passphrase is asked at boot: on marvin's Plymouth splash; on retangulo at the console or over SSH (below).
- **User**: `henrique` (not in wheel: no sudo; root via `su` or `run0`, asking root's password, which differs from henrique's). Both passwords live in the repo, the same on every host (`secrets/senhas.yaml`, set with `scripts/senhas.sh`) and every switch applies them: users are immutable, `passwd` changes nothing.
- **Secrets**: managed with [sops-nix](https://github.com/Mic92/sops-nix) + `age`; see `secrets/README.md` for the full secrets workflow (rotating keys, adding new secrets, etc).

**marvin** additionally:

- **Desktop**: Umbriel with the Noctalia shell (`modules/nixos/desktop.nix`), and the Noctalia greeter (on greetd) as the login screen. No SSH server.
- **Dual boot with Windows**, each on its own disk and ESP. **Limine** is the boot menu: NixOS's generations, plus Windows chainloaded from its own ESP.
- **Secure Boot** on, via [Limine](https://github.com/limine-bootloader/limine)'s NixOS module: Limine's EFI binary is signed with sbctl and carries the hash of its config, which carries the hash of every kernel and initrd (editor off). The keys live in `/var/lib/sbctl` (**back that directory up**: without it new generations can't be signed). They were enrolled with `sbctl enroll-keys --append --microsoft` on top of the firmware's existing db/KEK/dbx, so Windows (including its 2023 CA) and the NVIDIA option ROM stay trusted.
- **ESP is only 512M**. The initrd only carries i915 (NVIDIA loads in stage 2), so space is much less tight; `boot.loader.limine.maxGenerations` is still conservatively capped at 2. If a rebuild fails with `No space left on device`, consecutive kernel/driver updates filled it.
- **NVIDIA PRIME** offload (GTX 1650 + Intel iGPU); Umbriel renders on Intel, since it can't drive the Intel-wired panel otherwise; fullscreen games reach the NVIDIA-wired HDMI port through direct scanout.
- **Gaming**: Steam, Lutris, MangoHud, PCSX2. AppImages (e.g. game recomps) run directly, through `appimage-run` via binfmt.

**retangulo** additionally:

- **SSH** (`modules/nixos/ssh.nix`): henrique by the master key, plus one account per other key; certificates from the nexos SSH CA only, never `~/.ssh/authorized_keys` (see [SSH keys](#ssh-keys)), post-quantum key exchange only (OpenSSH >= 9.9), no agent forwarding, fail2ban after 3 failures. Guests get a shell only (no forwarding of any kind, no tunnels) and are firewalled off the LAN (private IPv4, any IPv6 but `::1`). sops-nix decrypts with its own post-quantum age key, like marvin.
- **Unlocking the disk remotely**: the initrd brings up the wired NIC by DHCP and runs an sshd on port 2222 with its own host key: `ssh -p 2222 root@retangulo` goes straight to the LUKS prompt and disconnects once the disk is open. Needs a cable: Wi-Fi isn't brought up in the initrd.
- **Secure Boot** via Limine, like marvin, so a tampered initrd (one that would record the LUKS passphrase typed over SSH) doesn't boot. Its sbctl keys are generated on install in `/var/lib/sbctl` (back it up); enrolling them is by hand, once: `run0 sbctl enroll-keys --microsoft` with the firmware in Setup Mode, then Secure Boot on and a firmware admin password. No TPM, so the initrd's SSH host key on the ESP stays readable to someone holding the disk.
- **No desktop, no containers**: just common.nix's terminal setup and a 1G ESP.

## SSH keys

The SSH hosts don't keep a list of keys: they trust one **CA**, and a key
gets in by carrying a certificate signed by it. The certificate's
principal says which account it opens:

- `henrique`: the **master key**, and only it. henrique on every host
  that imports `modules/nixos/ssh.nix`, and no other account. It's also
  the only key the initrd's sshd takes (unlocking the disk on port 2222).
- `<user>@<host>`: **every other key**, each with an account of its own:
  `<user>` on `<host>` only, valid for a year. The accounts are listed in
  `ssh/guests/<host>`, one per line, and ssh.nix creates them: no
  password, not in wheel, in only by SSH with that certificate.

Keys listed in `ssh/revoked_keys` are refused everywhere.

Both private keys live on the stick, in `keys/` (next to `admin.age`),
passphrase-protected:

| File | What it is |
|---|---|
| `keys/ssh-ca` | The CA. Only signs keys, never logs in. Its public half is `ssh/user-ca.pub` here. |
| `keys/mestra` (+ `-cert.pub`) | The master key: principal `henrique`, no expiry. |

On marvin, with the stick mounted, `ssh-ca` (`scripts/ssh-ca.sh`) does the rest:

| Command | What it does |
|---|---|
| `ssh-ca init` | Creates the CA and the master key on the stick, signs the master (a terminal and port forwarding only; guests get a terminal only), copies the CA's public key to `ssh/user-ca.pub`. Once. |
| `ssh-ca mestra` | Loads the master key and its certificate into ssh-agent for 12h (asks its passphrase). |
| `ssh-ca reassinar-mestra` | Re-signs the master key (same key) with the current certificate options: a terminal and port forwarding only. Copy the new `mestra-cert.pub` to `~/.ssh/` where ssh config points at it, and reload the agent. |
| `ssh-ca assinar KEY.pub HOST USER` | Signs another device's public key for account `USER` on `HOST`, valid for a year, and adds `USER` to `ssh/guests/HOST`. The certificate (`KEY-cert.pub`) goes next to that device's private key. |
| `ssh-ca revogar KEY.pub` | Adds the key to `ssh/revoked_keys`: commit and rebuild the hosts, and every certificate of it stops working. |

A new device: `ssh-keygen -t ed25519` on it, bring its `.pub` to marvin,
`ssh-ca assinar`, take the `-cert.pub` back, then commit and rebuild that
host so the account exists. From the device: `ssh USER@HOST`.
A new host: import `modules/nixos/ssh.nix`, and the master key already
gets in as henrique. Keep a copy of `keys/ssh-ca` and `keys/mestra` off
the stick: losing it means no new key can be signed.

Removing a line from `ssh/guests/<host>` removes the account from the
config (NixOS keeps its home directory); revoke the key too, or its
certificate would open the account again if the name came back.

The stick is exFAT, where every file shows up as 0755, and ssh refuses a
private key that others could read; `ssh-ca` copies each key, 0600, to
`$XDG_RUNTIME_DIR` (RAM) and deletes the copy right after.

## Day to day

| Command | What it does |
|---|---|
| `nrb` | `nh os build`: only build this host's config and show what would change — no sudo, nothing activated |
| `nrs` | `nh os switch`: build this host's config and switch to it (shows what changed) |
| `nrt` | `nh os test`: switch now, but don't make it the boot default — a reboot goes back |
| `nix flake update` then `nrs` | update every input (packages); commit `flake.lock` afterwards |
| `nix flake update nixpkgs` | update only nixpkgs |
| `sudo nixos-rebuild switch --rollback` | go back to the previous generation |

`nh` finds this flake via `programs.nh.flake` and the host by hostname, and asks for sudo itself — use `nrs`, not `sudo nrs`. See [COMMANDS.md](COMMANDS.md) for how `nrb`, `nrt` and `nrs` differ. `nh clean` also runs periodically, keeping generations from the last 4 days (at least 3).

## Theming

All colors are set in **one place**: `customPalettes.henrique` in `modules/nixos/desktop.nix` (Tama's colors, from Gintama; dark and light variants). Noctalia renders them into every other app through its templates:

- builtin: GTK3/GTK4, Qt (qt6ct for Qt6, qt5ct for Qt5), KDE color schemes, Umbriel (borders, tab bars, overview) and foot;
- community (fetched from `api.noctalia.dev`): Telegram, Helium (`ungoogled-chromium`) and Vesktop (`discord`).

The greeter runs before login and can't read that palette, so `modules/nixos/desktop.nix` converts it into the greeter's own `[appearance.palette]`.

The community templates only write a theme file; each app needs it loaded **once**:

- **Helium**: `chrome://extensions` → Developer mode → Load unpacked → `~/.cache/noctalia/ungoogled-chromium/theme` (restart Helium after palette changes).
- **Telegram**: Settings → Chat Settings → Choose from file → `~/.config/telegram-desktop/themes/noctalia.tdesktop-theme` (again after palette changes).
- **Vesktop**: Settings → Themes → enable one of the `noctalia` themes.

If a theme file is missing or stale, `noctalia msg templates-apply` re-renders every template without restarting anything.

### Noctalia control-center settings

What you change in Noctalia's control center is saved to `~/.local/state/noctalia/settings.toml`, layered over the config generated from Nix. Every rebuild syncs it with `dotfiles/noctalia/<host>/settings.toml` in this repo: the newer side wins, and a missing side (e.g. after a reinstall) is filled from the other. So: change things in the control center, rebuild, **commit** the file. Run `nrs` (and commit) before a `git pull` that touches it, or the pulled copy wins.

## Installing

Either path below ends with the same command (`<host>` is the machine's name, e.g. `marvin`):

```sh
sudo nixos-rebuild switch --flake .#<host>
```

The `nrb`/`nrt`/`nrs` commands only exist once this config has been applied, so use the full command the first time. The difference between the two paths is just how you get to that point.

### Option A — Fresh install from a NixOS ISO (using disko)

> **marvin:** `sudo ./machines/marvin/install.sh` does all of the steps
> below interactively. It picks the disk from an `lsblk` list, detects the
> PRIME bus IDs and records both in `machines/marvin/facts.nix`, so there's
> nothing to edit by hand. `--dry-run` shows what it would write without
> touching any disk. Commit the generated `facts.nix` and
> `hardware-configuration.nix` afterwards. Secure Boot (see
> [What's configured](#whats-configured)) needs its keys created and
> enrolled by hand afterwards, with Secure Boot off until then.
>
> **retangulo:** `sudo bash machines/retangulo/install.sh`, from the
> unstable ISO with this repo on a stick and a network cable in. Besides
> the disk and `facts.nix` (disk + the wired NIC's driver), it generates
> the SSH host keys (system and initrd) and its post-quantum age key on the
> encrypted disk, adds that key to `secrets/senhas.yaml` with `sops
> updatekeys` (asks for the admin key's passphrase, `keys/admin.age` on the
> stick: no password is retyped), then installs. The generated files are
> copied back to the stick: commit `.sops.yaml`, `secrets/senhas.yaml` and
> `machines/retangulo/{facts.nix,hardware-configuration.nix,*.pub}`.
> Before installing, run `ssh-ca init` once (see [SSH keys](#ssh-keys)) and
> commit `ssh/user-ca.pub`: without it nobody can log in, and the build refuses.

1. **Boot the [NixOS installer ISO](https://nixos.org/download)** on the target machine, get networking up (`ip a`, or `nmtui` if using the graphical ISO).

2. **Confirm the real disk device** with `lsblk`, e.g. `/dev/sda` or `/dev/nvme0n1`. Then edit `machines/<host>/disko-config.nix` and replace the placeholder `device = "/dev/sda";` with the real one. **This step matters — disko wipes whatever device you point it at.**

3. **Get this repo onto the installer environment** — easiest is cloning it if you have network access:
   ```sh
   nix-shell -p git --run "git clone <your-repo-url> /tmp/nexos"
   cd /tmp/nexos
   ```
   (Or copy it via a USB stick if you don't want to push it anywhere yet.)

4. **Place the host's age private key** at `/var/lib/sops-nix/key.txt` on the target disk *before* the config is ever activated — since it doesn't exist until you put it there. You'll do this right after disko formats the disk and mounts it at `/mnt` (next step), so the target path is actually `/mnt/var/lib/sops-nix/key.txt`:
   ```sh
   mkdir -p /mnt/var/lib/sops-nix
   cp /path/to/<host>-key.txt /mnt/var/lib/sops-nix/key.txt   # from your keys/ folder, transferred via USB/scp
   chmod 600 /mnt/var/lib/sops-nix/key.txt
   ```
   (Do this after step 5's `disko` run, since `/mnt` only exists once disko has partitioned and mounted things — the order here is: run disko, then copy the key in, then generate hardware config, then install.)

5. **Run disko** to partition, format, and mount everything declared in `disko-config.nix`:
   ```sh
   nix --extra-experimental-features "nix-command flakes" run github:nix-community/disko -- \
     --mode disko ./machines/<host>/disko-config.nix
   ```
   This prompts for the LUKS passphrase you want to set (interactive, no keyfile — see `disko-config.nix`).

6. **Copy in the age key** now that `/mnt` exists (see step 4's commands).

7. **Generate the real hardware config**, replacing the placeholder:
   ```sh
   nixos-generate-config --no-filesystems --root /mnt
   cp /mnt/etc/nixos/hardware-configuration.nix machines/<host>/hardware-configuration.nix
   ```
   `--no-filesystems` matters — disko already owns `fileSystems`/`swapDevices`; a generated file that redefines them will conflict. Bootloader config (`boot.loader.systemd-boot.enable`, etc.) intentionally lives in `configuration.nix`, not here — this file gets wholesale-replaced by the command above, so anything that mattered would be lost if it lived in this file instead.

8. **Install**:
   ```sh
   nixos-install --root /mnt --flake .#<host>
   ```
   You'll be prompted for the LUKS passphrase again during install.

9. **Reboot.** From here on, log in as henrique at the physical console (Umbriel on marvin). Clone this repo to `/home/henrique/codigos/nexos` — that's where `nh` (and the Noctalia settings sync) expects it.

10. **Finish the secrets setup** per `secrets/README.md` if you haven't already — the password hashes are already in `secrets/senhas.yaml`; what each new machine needs is its own age key (step 4/6) and `sops updatekeys` to add it to that file.

### Option B — Adopting this config on an already-running NixOS system

Use this if the machine already has *some* NixOS installation and you're switching it over to this flake, rather than doing a from-scratch install.

1. **Clone this repo** onto the machine, at `/home/henrique/codigos/nexos`.

2. **Decide on the disk layout.** If the existing install's partitioning already roughly matches what `disko-config.nix` describes (LUKS + btrfs + the right subvolumes), you can skip disko entirely and just delete/ignore `disko-config.nix`'s import in `flake.nix`, keeping the system's real `hardware-configuration.nix`/`fileSystems` as normal. If you want to actually adopt disko's exact layout, that means reformatting the disk — treat it like Option A instead (back up data first).

3. **Place the age key** at `/var/lib/sops-nix/key.txt` (root-owned, `chmod 600`) — no `/mnt` prefix needed this time, since the system is already booted:
   ```sh
   sudo mkdir -p /var/lib/sops-nix
   sudo cp /path/to/<host>-key.txt /var/lib/sops-nix/key.txt
   sudo chmod 600 /var/lib/sops-nix/key.txt
   ```

4. **Switch**:
   ```sh
   sudo nixos-rebuild switch --flake .#<host>
   ```

## Verifying before you trust it on real hardware

You don't need real hardware to sanity-check this flake — evaluate and build it anywhere with Nix (or via a `nixos/nix` Docker container if you don't have Nix installed locally):

```sh
nix flake check
nix build '.#nixosConfigurations.marvin.config.system.build.toplevel'
```

These should complete cleanly before you attempt an actual install or switch.
