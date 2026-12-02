{ config, pkgs, ... }:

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

  ### Prompt: starship config written to ~/.config/starship.toml —
  ### starship's default location, so both shells read it: zsh (init from
  ### configurations/configs/common/system-opts/shell.nix) and bash
  ### (initExtra below, under the old commented PS1).
  programs.starship = {
    enable = true;
    presets = [ "tokyo-night" ];
    settings = {
      ### starship kills `git status` (and friends) after `command_timeout`
      ### ms — default a tight 500 ms, while a warm `git status` here takes
      ### 0.2–0.9 s and the cold first run in a big worktree 8–35 s. 10 s
      ### covers every warm case plus most cold starts; a genuinely hung git
      ### is still killed rather than freezing the prompt forever.
      command_timeout = 10000;
      ### Prompt layout: the tokyo-night preset's format, verbatim, plus
      ### `$cmd_duration` before `$time` (same #1d2230 powerline group) and
      ### `$shell` before `$character` on the second line. `\n` (not `\\n`):
      ### Nix turns it into the real newline the preset's value is.
      format = "[░▒▓](#a3aed2)$os[](bg:#769ff0 fg:#a3aed2)$directory[](fg:#769ff0 bg:#394260)$git_branch$git_status[](fg:#394260 bg:#212736)$nodejs$bun$rust$golang$php[](fg:#212736 bg:#1d2230)$cmd_duration$time[ ](fg:#1d2230)\n$shell$character";
      ### Which shell the prompt belongs to: a coloured `bash` tag before
      ### the chevron on bash's line, in the preset's band blue #769ff0
      ### (directory/git) so it reads as part of the theme; zsh gets an
      ### empty indicator, leaving its prompt unchanged. The module ships
      ### disabled, and its stock format's trailing space would leak a
      ### stray space into the zsh prompt — hence both overrides.
      shell = {
        disabled = false;
        format = "[$indicator]($style)";
        style = "fg:#769ff0";
        zsh_indicator = "";
        bash_indicator = "bash ";
      };
      ### Prompt chevron: the stock symbols are ANSI bold green / bold red,
      ### outside the theme — swap them for tokyo-night's own green (#9ece6a)
      ### and red (#f7768e), same on both shells. The vimcmd variants are
      ### left alone (zsh's emacs keymap never shows them).
      character = {
        success_symbol = "[❯](bold #9ece6a)";
        error_symbol = "[❯](bold #f7768e)";
      };
      ### How long the last command took, read from --cmd-duration (starship's
      ### zsh hooks time it). Hidden below 2 s (starship's default min_time)
      ### so everyday commands leave the prompt alone; same structure as the
      ### preset's [time] segment, cyan #7dcfff on #1d2230.
      cmd_duration = {
        min_time = 2000;
        style = "bg:#1d2230";
        format = "[[⏱ $duration ](fg:#7dcfff bg:#1d2230)]($style)";
      };
      ### Real Nerd Font NixOS logo (U+F313, as in starship's
      ### nerd-font-symbols preset) instead of the default ❄️ emoji:
      os.symbols.NixOS = builtins.fromJSON ''"\uf313 "'';
      ### Directory: stock tokyo-night's light grey (#e3e5e5) on bright blue
      ### (#769ff0) is only 2:1 contrast; dark text like [os] gives ~7.5:1.
      directory.style = "fg:#090c0c bg:#769ff0";
    };
  };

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
