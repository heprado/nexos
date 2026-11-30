{ pkgs, lib, ... }:
# containerlab on the host: it needs root (netns, veth, bridges), so it
# can't run in a rootless dev container. Labs are deployed from a host
# terminal with `clab`, which elevates through run0 (root's password;
# henrique isn't in wheel) and uses root's podman (/run/podman/podman.sock),
# whose image store is separate from henrique's rootless one -- `clab-img`
# copies images across (e.g. after building an N9Kv with vrnetlab).
let
  clab = pkgs.writeShellApplication {
    name = "clab";
    text = ''
      exec /run/current-system/sw/bin/run0 --setenv=CLAB_RUNTIME=podman \
        ${lib.getExe pkgs.containerlab} "$@"
    '';
  };

  clabImg = pkgs.writeShellApplication {
    name = "clab-img";
    text = ''
      if [ "$#" -eq 0 ]; then
        echo "uso: clab-img <imagem> [imagem...]   (copia do podman rootless para o do root)" >&2
        exit 1
      fi
      podman=/run/current-system/sw/bin/podman
      for img in "$@"; do
        echo "clab-img: copiando $img para o store do root..." >&2
        "$podman" image save "$img" \
          | /run/current-system/sw/bin/run0 "$podman" image load
      done
    '';
  };
in
{
  home.packages = [ clab clabImg ];
}
