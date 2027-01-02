### Starship prompt theme — tokyo-night preset + NixOS logo + prompt layout.
###
### This is a plain attrset, *not* a module. It is imported by:
###   * home-manager/features/shell.nix, which writes it to
###     ~/.config/starship.toml (starship's default location, read
###     identically by every shell — zsh and bash);
###   * configurations/configs/common/system-opts/shell.nix, which feeds
###     it to the system-wide `programs.starship`. The NixOS module then
###     exports STARSHIP_CONFIG pointing at that file for every user
###     *without* ~/.config/starship.toml — root, VM guests, fresh
###     users — instead of the empty toml it would otherwise generate
###     (see the STARSHIP_CONFIG block in /etc/zshrc).
### One file, so the two copies cannot drift apart.
{
  presets = [ "tokyo-night" ];
  settings = {
    ### starship kills `git status` (and friends) after `command_timeout`
    ### ms — default a tight 500 ms, while a warm `git status` here takes
    ### 0.2–0.9 s and the cold first run in a big worktree 8–35 s. 15 s
    ### covers every warm case plus most cold starts; a genuinely hung git
    ### is still killed rather than freezing the prompt forever.
    command_timeout = 15000;
    ### Prompt layout: the tokyo-night preset's format, verbatim, plus
    ### `$cmd_duration` before `$time` (same #1d2230 powerline group) and
    ### `$shell`, the privilege marker and `$character` on the second line.
    ### Indented string, because the two custom-module references need
    ### `${…}`, which Nix would read as interpolation: they are escaped
    ### `''${…}`. The break between the two prompt lines is a real newline
    ### of this indented string, never a `\n`: starship's parser rejects a
    ### literal backslash-n ("expected escaped_char").
    format = ''
      [░▒▓](#a3aed2)$os[](bg:#769ff0 fg:#a3aed2)$directory[](fg:#769ff0 bg:#394260)$git_branch$git_status[](fg:#394260 bg:#212736)$nodejs$bun$rust$golang$php[](fg:#212736 bg:#1d2230)$cmd_duration$time[ ](fg:#1d2230)
      $shell''${custom.root}''${custom.user}$character'';
    ### Privilege marker, right before the chevron: `$` for a normal
    ### session, `#` for root — the old bash PS1's `\$`, on zsh and bash
    ### alike. starship has no built-in for it (`sudo` only reports cached
    ### credentials), hence custom modules. Two of them, not one: `when`
    ### makes exactly one render, and the split lets root be red while the
    ### normal marker keeps the chevron's green. Both the condition and the
    ### command are shell builtins fed to starship's `sh` on stdin (bash on
    ### NixOS, where `$UID` exists), so no external binary runs per prompt.
    custom.root = {
      when = ''[ "$UID" = 0 ]'';
      command = "echo '#'";
      style = "bold #f7768e";
      ### Trailing space, *outside* the styled group: the marker reads
      ### `# ❯`, and since the space lives in the module's own format it
      ### vanishes with the module instead of leaving an orphan gap.
      format = "[$output]($style) ";
    };
    custom.user = {
      when = ''[ "$UID" != 0 ]'';
      command = "echo '$'";
      style = "bold #9ece6a";
      format = "[$output]($style) ";
    };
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
      ### Nerd Font clock glyph (same as [time]), not ⏱ U+23F1: neither
      ### JetBrainsMono Nerd Font Mono nor Adwaita Mono Regular has it, so
      ### kmscon falls back to Unifont and the stopwatch renders
      ### tiny/misaligned on the console.
      format = "[[ $duration ](fg:#7dcfff bg:#1d2230)]($style)";
    };
    ### Real Nerd Font NixOS logo (U+F313, as in starship's
    ### nerd-font-symbols preset) instead of the default ❄️ emoji:
    os.symbols.NixOS = builtins.fromJSON ''"\uf313 "'';
    ### Directory: stock tokyo-night's light grey (#e3e5e5) on bright blue
    ### (#769ff0) is only 2:1 contrast; dark text like [os] gives ~7.5:1.
    directory.style = "fg:#090c0c bg:#769ff0";
  };
}
