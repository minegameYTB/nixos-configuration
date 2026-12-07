{ pkgs, ... }:

{
  home.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    noto-fonts-cjk-sans
    adw-gtk3
    catppuccin-cursors.mochaDark
    bitwarden-desktop
  ];

  fonts.fontconfig.enable = true;
}
