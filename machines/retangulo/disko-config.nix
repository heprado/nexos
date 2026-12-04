{ ... }:
let
  facts = import ./facts.nix;
in
{
  # marvin's layout (LUKS + btrfs subvolumes), with a 1G ESP: marvin's
  # 512M only fits two generations.
  disko.devices = {
    disk.main = {
      type = "disk";
      # Picked interactively by install.sh and recorded in facts.nix.
      # Everything on this disk will be wiped.
      device = facts.disk;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "cryptroot";
              # allowDiscards stays off (cryptsetup default): TRIM on LUKS
              # would leak which blocks are in use to anyone with physical
              # access, weakening the encrypted volume.
              # No keyFile/passwordFile set: this prompts for a passphrase
              # interactively, when disko formats the disk and at every
              # boot (on the console, or over SSH on port 2222 -- see
              # configuration.nix).
              content = {
                type = "btrfs";
                extraArgs = [ "-f" ];
                subvolumes = {
                  "@" = {
                    mountpoint = "/";
                    mountOptions = [ "compress=zstd" "noatime" ];
                  };
                  "@home" = {
                    mountpoint = "/home";
                    mountOptions = [ "compress=zstd" "noatime" ];
                  };
                  "@nix" = {
                    mountpoint = "/nix";
                    mountOptions = [ "compress=zstd" "noatime" ];
                  };
                  "@swap" = {
                    mountpoint = "/.swapvol";
                    swap.swapfile.size = "8G";
                  };
                };
              };
            };
          };
        };
      };
    };
  };
}
