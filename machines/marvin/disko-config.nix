{ ... }:
let
  facts = import ./facts.nix;
in
{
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
            size = "512M";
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
              # Let TRIM through to the SSD. Without it the WD Green loses
              # sustained write performance and wears faster. The tradeoff:
              # discards reveal which blocks are in use (not their contents)
              # to anyone with physical access.
              settings.allowDiscards = true;
              # No keyFile/passwordFile set: this prompts for a passphrase
              # interactively, both when disko formats the disk and at every
              # subsequent boot.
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
