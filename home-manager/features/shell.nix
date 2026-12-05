{
  config,
  pkgs,
  inputs,
  ...
}:

{
  programs.bash = {
    enable = true;
    ### Old custom PS1 prompt — replaced by starship (commented out):
    #initExtra = ''
    #  case "$TERM" in
    #    xterm-color|*-256color) color_prompt=yes;;
    #  esac
    #
    #  if [ "$TERM" != "dumb" ] || [ -n "$INSIDE_EMACS" ]; then
    #    PROMPT_COLOR="1;31m"
    #    ((UID)) && PROMPT_COLOR="1;32m"
    #    if [ -n "$INSIDE_EMACS" ]; then
    #      PS1="\n\[\033[$PROMPT_COLOR\][\u@\h:\w]\\$\[\033[0m\] "
    #    else
    #      PS1="\n\[\033[$PROMPT_COLOR\][\[\e]0;\u@\h: \w\a\]\u@\h:\w]\\$\[\033[0m\] "
    #    fi
    #    if test "$TERM" = "xterm"; then
    #      PS1="\[\033]2;\h:\u:\w\007\]$PS1"
    #    fi
    #  fi
    #'';
  };

  ### Prompt: the theme itself lives in one shared file —
  ### configurations/configs/common/starship.nix — imported here *and* by
  ### the system-wide `programs.starship` (configurations/configs/common/
  ### system-opts/shell.nix), so the two copies cannot drift apart. It is
  ### written to ~/.config/starship.toml, starship's default location, so
  ### every shell reads it: zsh (init from /etc/zshrc) and bash (initExtra
  ### below, under the old commented PS1). The system copy is what gives
  ### root and the VM guests the same theme: the NixOS module exports
  ### STARSHIP_CONFIG pointing at the generated toml for any user who has
  ### no ~/.config/starship.toml of their own. It goes through
  ### `inputs.self` (not a relative `../..`) because features are imported
  ### as "${featPath}/shell.nix" (hm-profiles/users/entry.nix): featPath is
  ### copied to its own store path, so a relative path climbs out of the
  ### store tree — the same way development.nix reaches config-modules.
  programs.starship = {
    enable = true;
  }
  // (import (inputs.self + "/configurations/configs/common/starship.nix"));

  programs.htop = {
    enable = true;
    settings = {
      show_merged_command = true;
      show_cpu_frequency = true;
      show_cpu_temperature = true;
      show_thread_names = true;
      highlight_base_name = true;
      screen_tabs = true;
      fields = with config.lib.htop.fields; [
        PID
        USER
        PRIORITY
        NICE
        M_SIZE
        M_RESIDENT
        M_SHARE
        STATE
        PERCENT_CPU
        PERCENT_MEM
        TIME
        COMM
      ];
    }
    // (
      with config.lib.htop;
      leftMeters [
        (bar "AllCPUs")
        (bar "Memory")
        (bar "Swap")
      ]
    )
    // (
      with config.lib.htop;
      rightMeters [
        (text "System")
        (text "Tasks")
        (text "LoadAverage")
        (text "Uptime")
      ]
    );
  };

  programs.tmux = {
    enable = true;
    terminal = "screen-256color";
    clock24 = true;
    plugins = with pkgs; [ tmuxPlugins.nord ];
  };

  programs.nix-index.enable = true;
}
