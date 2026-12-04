{
  description = "NixOS configurations, split by machine and by user";

  inputs = {
    # nixos-unstable, not master: the branch only moves once Hydra has built
    # and tested a set of packages, so an update finds them in the binary
    # cache. master is a day or three ahead, but its updates kept needing
    # packages built here first (electron, openjdk, ...).
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia = {
      # Track the latest commit already published to Noctalia's binary cache.
      # Do not follow the root nixpkgs input: that changes package hashes and
      # prevents Cachix hits (see Noctalia's NixOS installation docs).
      url = "github:noctalia-dev/noctalia/cachix";
    };

    noctalia-greeter = {
      url = "github:noctalia-dev/noctalia-greeter";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Display arrangement + DDC/CI monitor controls (Quickshell app), with
    # a home-manager module that also installs its Noctalia plugin.
    monitor-settings = {
      url = "github:heprado/noctalia-monitor-settings";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Noctalia bar widget for the Lenovo IdeaPad firmware fan mode (marvin),
    # plus the NixOS module that makes fan_mode writable without root.
    noctalia-ideapad-fan = {
      url = "github:heprado/noctalia-ideapad-fan";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rex (superlogical.com/rex), the terminal multiplexer retangulo serves.
    # Proprietary: this flake packages the released binary, and allows
    # that one unfree package in its own nixpkgs import, so nothing goes
    # in nexos.unfree. Each channel URL locks to a fixed release URL;
    # `nix flake update rex` moves to the newest stable one.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    helium-flake = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, sops-nix, disko, noctalia-greeter, ... }@inputs: {
    # Dev containers for henrique's project repos (not this one): `nix
    # flake init -t nexos#<name>` drops in a .devcontainer/devcontainer.json
    # whose image is built here (devcontainers/images.nix) and loaded into
    # rootless Podman on demand by devc-load (modules/home/devcontainers.nix).
    # Zed opens the project inside it; toolchains and language servers
    # live in the container, never on the host.
    templates = {
      base = {
        path = ./templates/base;
        description = "Dev container: shell, git and coreutils only";
      };
      rust = {
        path = ./templates/rust;
        description = "Dev container: rustc, cargo, rust-analyzer, clippy, rustfmt";
      };
      python = {
        path = ./templates/python;
        description = "Dev container: python3, uv, basedpyright, ruff";
      };
      c = {
        path = ./templates/c;
        description = "Dev container: gcc, make, cmake, gdb (Zed fetches clangd itself)";
      };
      sql = {
        path = ./templates/sql;
        description = "Dev container: Postgres (in the container) and sqls";
      };
      netauto = {
        path = ./templates/netauto;
        description = "Dev container: network automation (gnmic, ansible, terraform, pyang) + Claude Code";
      };
      web = {
        path = ./templates/web;
        description = "Dev container: node, typescript, typescript-language-server, eslint, prettier";
      };
    };

    # The images, built by `devc-load <name>` (each is a script that
    # streams the image into `podman load`). Their own pkgs, to allow the
    # unfree packages an image carries (terraform and claude-code, in
    # netauto) without touching the systems' nixpkgs.
    packages.x86_64-linux = nixpkgs.lib.mapAttrs' (name: img:
      nixpkgs.lib.nameValuePair "devcontainer-${name}" img)
      (import ./devcontainers/images.nix {
        pkgs = import nixpkgs {
          system = "x86_64-linux";
          config.allowUnfreePredicate = pkg:
            builtins.elem (nixpkgs.lib.getName pkg) [ "terraform" "claude-code" ];
        };
      });

    nixosConfigurations =
      let
        # Each host is machines/<name>/{configuration,disko-config}.nix
        # plus the modules every host shares. Host-only flake modules (e.g.
        # marvin's noctalia-ideapad-fan) are imported from that host's
        # configuration.nix via `inputs`.
        mkHost = name: nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          # `self` is passed alongside `inputs` (it isn't included in the
          # @inputs capture above, since it's bound explicitly) so
          # modules/nixos/common.nix can register this flake's own path in
          # the Nix registry -- see nix.registry.nexos there.
          specialArgs = { inherit inputs self; };
          modules = [
            ./machines/${name}/configuration.nix
            ./machines/${name}/disko-config.nix
            home-manager.nixosModules.home-manager
            sops-nix.nixosModules.sops
            disko.nixosModules.disko
            noctalia-greeter.nixosModules.default
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = { inherit inputs; };
            }
          ];
        };
      in
      {
        marvin = mkHost "marvin";
        retangulo = mkHost "retangulo";
      };

    # `nix run .#update-machines`: switches every host in
    # nixosConfigurations to this checkout (uncommitted changes included),
    # all built here so the others don't need their own up-to-date clone.
    # Other hosts are reached over SSH by their hostname, so they need to
    # resolve (/etc/hosts or ~/.ssh/config). Building and copying -- the
    # slow part -- runs for every host at once, each logging to
    # $XDG_RUNTIME_DIR/update-machines/<host>.log; activating runs one host
    # after another afterwards, since it's quick and sudo may ask for a
    # password on each. A host that fails doesn't stop the rest.
    apps.x86_64-linux.update-machines =
      let
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        hosts = builtins.attrNames self.nixosConfigurations;
        script = pkgs.writeShellApplication {
          name = "update-machines";
          runtimeInputs = [ pkgs.openssh pkgs.hostname pkgs.coreutils ];
          text = ''
            flake=${self}
            here=$(hostname)
            logs=''${XDG_RUNTIME_DIR:-/tmp}/update-machines
            mkdir -p "$logs"
            failed=()

            # Every remote host takes several SSH connections (reachability,
            # copy, activate); load the key into an agent once so its
            # passphrase is asked here, not on every connection. Uses the
            # running agent if there is one, else a temporary one.
            # ssh-add -l: 0 = keys loaded, 1 = agent but no keys, 2 = no agent.
            agent=0
            ssh-add -l >/dev/null 2>&1 || agent=$?
            if [ "$agent" = 2 ]; then
              eval "$(ssh-agent -s)" >/dev/null
              trap 'ssh-agent -k >/dev/null' EXIT
            fi
            if [ "$agent" != 0 ]; then
              ssh-add
            fi

            hosts=()
            for host in ${builtins.concatStringsSep " " hosts}; do
              if [ "$host" = "$here" ] || ssh -o ConnectTimeout=5 -o BatchMode=yes "$host" true; then
                hosts+=("$host")
              else
                echo "$host: unreachable over SSH, skipped" >&2
                failed+=("$host")
              fi
            done

            # Build (and, for other hosts, copy) in parallel. Each job
            # leaves the built system's store path in $logs/<host>.out.
            declare -A jobs
            for host in "''${hosts[@]}"; do
              rm -f "$logs/$host.out"
              (
                out=$(nix build --no-link --print-out-paths -L \
                  "$flake#nixosConfigurations.$host.config.system.build.toplevel")
                if [ "$host" != "$here" ]; then
                  nix copy --to "ssh-ng://$host" "$out"
                fi
                echo "$out" > "$logs/$host.out"
              ) > "$logs/$host.log" 2>&1 &
              jobs[$host]=$!
              echo "$host: building (log: $logs/$host.log)"
            done

            ready=()
            for host in "''${hosts[@]}"; do
              if wait "''${jobs[$host]}"; then
                echo "$host: built"
                ready+=("$host")
              else
                echo "$host: build/copy failed, last lines of $logs/$host.log:" >&2
                tail -n 15 "$logs/$host.log" >&2
                failed+=("$host")
              fi
            done

            # Activate one by one: point the system profile at the new
            # generation (so it's the boot default) and switch to it.
            for host in "''${ready[@]}"; do
              out=$(cat "$logs/$host.out")
              activate="nix-env -p /nix/var/nix/profiles/system --set $out && $out/bin/switch-to-configuration switch"
              echo "==> $host: activating $out"
              if [ "$host" = "$here" ]; then
                run0 sh -c "$activate" || failed+=("$host")
              else
                ssh -t "$host" run0 sh -c "'$activate'" || failed+=("$host")
              fi
            done

            if [ ''${#failed[@]} -gt 0 ]; then
              echo "failed: ''${failed[*]}" >&2
              exit 1
            fi
          '';
        };
      in
      {
        type = "app";
        program = "${script}/bin/update-machines";
      };
  };
}
