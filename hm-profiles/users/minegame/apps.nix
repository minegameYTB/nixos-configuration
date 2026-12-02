{
  config,
  pkgs,
  inputs,
  ...
}:

{
  programs.ghostty = {
    enable = true;
    settings = {
      theme = "Molokai";
      ### 0.5 put the text at 50 % of the background's contrast — unreadable
      ### on a bright wallpaper. 0.85 keeps a hint of transparency (blur
      ### still applies) while the text stays legible on any background.
      background-opacity = 0.85;
      font-size = 10;
      background-blur = true;
      working-directory = "home";
      window-height = 35;
      window-width = 135;
      # alt+enter toggles fullscreen by default, stealing the key from
      # zsh's multiline insert — unbind it.
      keybind = [ "alt+enter=unbind" ];
    };
  };

  xdg.configFile = {
    "fastfetch/config.jsonc".source = "${inputs.dotfiles-minegameYTB}/configs/fastfetch/config.jsonc";
    "opencode/opencode.jsonc".source = "${inputs.dotfiles-minegameYTB}/configs/opencode/opencode.jsonc";
  };
}
