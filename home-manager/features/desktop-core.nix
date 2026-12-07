{ pkgs, ... }:

{
  home.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    noto-fonts-cjk-sans
    adw-gtk3
    bitwarden-desktop
  ];

  fonts.fontconfig.enable = true;
}
