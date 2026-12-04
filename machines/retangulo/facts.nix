# Hardware facts only knowable on retangulo itself. Placeholders until
# machines/retangulo/install.sh runs there and rewrites this file -- rerun
# it rather than editing.
{
  # Disk disko formats (everything on it is wiped).
  disk = "/dev/disk/by-id/PLACEHOLDER";

  # Kernel modules of the wired NICs, loaded in the initrd so the disk can
  # be unlocked over SSH.
  nicModules = [ ];
}
