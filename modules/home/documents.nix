{ pkgs, ... }:
{
  home.packages = [
    pkgs.onlyoffice-desktopeditors
  ];

  # Default zathura in nixpkgs ships the mupdf plugin (useMupdf = true),
  # which reads EPUB as well as PDF.
  programs.zathura.enable = true;

  xdg.mimeApps.defaultApplications."application/epub+zip" =
    "org.pwmt.zathura-pdf-mupdf.desktop";
}
