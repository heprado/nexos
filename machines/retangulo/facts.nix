# Hardware facts only knowable on retangulo itself. Written by
# machines/retangulo/install.sh on 2026-12-04 -- rerun it rather than editing.
{
  # Disk disko formats (everything on it is wiped).
  disk = "/dev/disk/by-id/ata-LITEON_LCH-128V2S_SS0L68720L1BR6B10813";

  # Kernel modules of the wired NICs, loaded in the initrd so the disk can
  # be unlocked over SSH.
  nicModules = [ "e1000e" ];
}
