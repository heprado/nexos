{ pkgs, ... }:
{
  home.packages = [
    # Vector graphics, e.g. the boot menu's wallpaper.
    pkgs.osu-lazer
  ];
}
