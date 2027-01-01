{
  lib,
  pkgs,
  ...
}:

{
  ### Steam (already provide steam-run (unfree)) (x86_64 only)
  programs.steam = lib.mkIf pkgs.stdenvNoCC.hostPlatform.isx86_64 {
    enable = true;
    package = pkgs.steam.override {
      extraLibraries =
        # variable can be nammed with other name
        lib: with lib; [
          SDL2
        ];
    };
    extraCompatPackages = with pkgs; [
      pkgsUnstable.proton-ge-bin
    ];
    ### Explicit font list instead of the default `config.fonts.packages`:
    ### keeps the Steam FHS stable when unrelated modules append fallback
    ### fonts (kmscon adds hack-font, which would otherwise rebuild the
    ### FHS environment for every machine with Steam).
    fontPackages = with pkgs; [
      nerd-fonts.jetbrains-mono
      noto-fonts-cjk-sans
      noto-fonts-cjk-serif
      noto-fonts-color-emoji
      dejavu_fonts
      liberation_ttf
    ];
  };
}
