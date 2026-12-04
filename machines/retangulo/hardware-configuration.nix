# PLACEHOLDER until machines/retangulo/install.sh replaces it with
# `nixos-generate-config --no-filesystems` output from retangulo itself.
# Only here so the flake evaluates and builds before the install.
{ lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [ "xhci_pci" "ahci" "nvme" "usb_storage" "usbhid" "sd_mod" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
