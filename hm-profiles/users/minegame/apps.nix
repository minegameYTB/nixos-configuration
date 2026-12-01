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
      ### 0.5 put the text at 50 % of the background's contrast: fine on a
      ### dark wallpaper, unreadable on a bright one. 0.75 keeps the depth
      ### (and the blur) while the text stays legible.
      background-opacity = 0.75;
      font-size = 10;
      background-blur = true;
      working-directory = "home";
      window-height = 35;
      window-width = 135;
      # alt+enter toggles fullscreen by default, which steals the key from
      # zsh (multiline insert). Unbind it.
      keybind = [ "alt+enter=unbind" ];
    };
  };

  xdg.configFile = {
    "fastfetch/config.jsonc".source = "${inputs.dotfiles-minegameYTB}/configs/fastfetch/config.jsonc";
    "opencode/opencode.jsonc".source = "${inputs.dotfiles-minegameYTB}/configs/opencode/opencode.jsonc";
  };
}
