{
  lib,
  pkgs,
  ...
}:

{
  ### Active shell
  users.defaultUserShell = pkgs.zsh;

  ### Prompt plumbing: starship init for zsh (system-managed — ~/.zshrc is
  ### only a home-manager stub). The theme itself is the shared attrset in
  ### configurations/configs/common/starship.nix (tokyo-night preset +
  ### NixOS logo + prompt layout), imported here *and* by home-manager
  ### (home-manager/features/shell.nix, which writes it to
  ### ~/.config/starship.toml — starship's default location, read
  ### identically by every shell). Feeding it to the system module too is
  ### what gives root and the VM guests the same theme: the module exports
  ### STARSHIP_CONFIG pointing at the generated toml for every user who
  ### has no ~/.config/starship.toml of their own (see the STARSHIP_CONFIG
  ### block in /etc/zshrc) — without it they would fall back to the empty
  ### toml the module ships by default. Replaces oh-my-zsh "agnoster"
  ### (commented out below), the nix_shell RPROMPT and the old custom bash
  ### PS1 (in HM).
  programs.starship = lib.mkMerge [
    {
      enable = true;
      ### bash is initialised from home-manager (its ~/.bashrc does not read
      ### /etc/bashrc):
      enableBashIntegration = false;
    }
    (import ../starship.nix)
  ];

  ### Configurations
  programs.zsh = {
    enable = true;
    enableBashCompletion = true;
    vteIntegration = true;
    ### zsh links `main` to `viins` (not `emacs`) when $EDITOR/$VISUAL
    ### contains "vi" — and EDITOR is nvim. In vi insert mode every Alt+
    ### combo is read as vi input: alt+backspace enters command mode and
    ### later keystrokes run as vi commands, alt+return/`^[^M` (unbound)
    ### accepts the line instead of the multiline insert documented in
    ### hm-profiles/users/minegame/apps.nix — the "zsh bugs out on
    ### alt+return" symptom. `bindkey -e` re-links main → emacs; it stays
    ### in shellInit (/etc/zshenv) so it runs before /etc/zinputrc binds
    ### the terminfo keys (Home/End/Delete/…) into `main` — binding emacs
    ### in interactiveShellInit would silently drop them.
    shellInit = ''
      bindkey -e
    '';
    interactiveShellInit = ''
      #VM_OPTS="$(echo '-smp 2 -m 4096 -spice port=3001,disable-ticketing=on -device virtio-vga -display gtk')"

      ### <Tab> → interactive choice list: `menu select` turns an ambiguous
      ### completion into a selection — candidates listed, current one in
      ### standout, ↑/↓ (Tab/Shift-Tab) move, Enter inserts, Ctrl-G
      ### restores the line. compinit already ran in /etc/zshrc.
      zstyle ':completion:*' menu select
      ### ^I stays on the stock expand-or-complete: menu-complete made the
      ### first Tab commit the alphabetically first candidate — `cd config`
      ### pre-filled `config-modules/` without offering `configs`. The stock
      ### widget keeps the first Tab neutral (line untouched, candidates
      ### listed); the second Tab or the arrows enter the selection.
      bindkey '^I' expand-or-complete
      ### Shift-Tab is `undefined-key` in menuselect → map it in main,
      ### where an unbound menuselect key falls back to.
      bindkey '^[[Z' reverse-menu-complete
      ### ↑/↓ → history prefix search instead of the stock
      ### up/down-line-or-history walk: the autosuggestion is always a
      ### history line starting with the typed text, so ↑/↓ cycle that
      ### family (`git ` → all `git …`, cursor stays on the prefix, no
      ### match beeps). Terminfo key (application mode — what zinputrc
      ### binds to up-line-or-history) + CSI form, emitted after
      ### `. /etc/zinputrc`.
      ###
      ### The exception is a line the user has not touched: an empty line,
      ### or the very line ↑/↓ just fetched with the cursor still at its
      ### end. That case walks the history with the cursor parked at the
      ### END of the recalled line instead of at its beginning — before,
      ### ↑ on an empty line left CURSOR at 0, so the next characters were
      ### typed in front of the command instead of after it. The line is
      ### remembered in `_hist_walk_line` so repeated ↑/↓ keep walking:
      ### as soon as the buffer or the cursor moves, the prefix search
      ### above takes over again. The memory is dropped on every new line
      ### via the `zle-line-init` hook — zinputrc already owns that widget,
      ### add-zle-hook-widget keeps it as the first hook — otherwise a
      ### later line repeating a previously recalled command would keep
      ### walking instead of searching its prefix.
      typeset -g _hist_walk_line=
      _hist_line_init() {
        _hist_walk_line=
      }
      autoload -Uz add-zle-hook-widget
      add-zle-hook-widget zle-line-init _hist_line_init
      _hist_search_backward() {
        if [[ -z $BUFFER || ( -n $_hist_walk_line && $BUFFER == $_hist_walk_line && $CURSOR == ''${#BUFFER} ) ]]; then
          ### empty search prefix, so ↑ cycles through the whole history
          ### whatever the recalled line is, then park the cursor at its end
          CURSOR=0
          zle history-beginning-search-backward
          _hist_walk_line=$BUFFER
          CURSOR=''${#BUFFER}
        else
          _hist_walk_line=
          zle history-beginning-search-backward
        fi
      }
      zle -N _hist_search_backward
      _hist_search_forward() {
        if [[ -z $BUFFER || ( -n $_hist_walk_line && $BUFFER == $_hist_walk_line && $CURSOR == ''${#BUFFER} ) ]]; then
          CURSOR=0
          zle history-beginning-search-forward
          _hist_walk_line=$BUFFER
          CURSOR=''${#BUFFER}
        else
          _hist_walk_line=
          zle history-beginning-search-forward
        fi
      }
      zle -N _hist_search_forward
      [[ -n ''${terminfo[kcuu1]} ]] && bindkey "''${terminfo[kcuu1]}" _hist_search_backward
      [[ -n ''${terminfo[kcud1]} ]] && bindkey "''${terminfo[kcud1]}" _hist_search_forward
      bindkey '^[[A' _hist_search_backward
      bindkey '^[[B' _hist_search_forward
      ### Colour the listed candidates like `ls` — the snippet is the one
      ### from zshcompsys(1) under `list-colors`. LS_COLORS only exists
      ### after the `dircolors` line in /etc/zshrc, hence the guard.
      if [[ -z $LS_COLORS ]]; then eval "$(dircolors -b)"; fi
      zstyle ':completion:*:default' list-colors "''${(s.:.)LS_COLORS}"
      ### Underline the part of each candidate beyond what is already typed.
      zstyle ':completion:*' show-ambiguity true
      ### Case-insensitive matching: `cd A` completes to alpha/… instead of
      ### ringing the bell (case folded on both sides, always on).
      zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
      ### Exclude `/`, `*` and `#` from WORDCHARS so Alt+Backspace
      ### (backward-kill-word) stops at path separators, globs and `#`
      ### (e.g. flake refs) instead of deleting the whole token.
      WORDCHARS="''${WORDCHARS//\/}"
      WORDCHARS="''${WORDCHARS//\*}"
      WORDCHARS="''${WORDCHARS//\#}"
      WORDCHARS="''${WORDCHARS//\-}"
      ### Alt+← / Alt+→ → word-wise movement (backward-word/forward-word).
      ### Ghostty encodes alt+arrow with the xterm PC-style function key
      ### CSI `ESC [ 1 ; 3 C|D` (its function_keys table: pcStyle
      ### "\x1b[1;{}D"), and the stock zsh keymap binds NO modified key at
      ### all — `bindkey -M main '^[[1;3D'` answers `undefined-key`. An
      ### unbound CSI sequence beeps and leaves its trailing bytes in the
      ### edit buffer: Alt+← typed a literal `;3D`, which became
      ### `;3D: command not found` on Enter — the "weird characters"
      ### report. Plain Alt+Backspace and Alt+Return were unaffected
      ### because they are ESC-prefixed keys, not CSI-parameter keys, so
      ### only the modified arrows misbehaved. WORDCHARS above drops `/`,
      ### `*` and `#`, so these two move over one segment at a time,
      ### matching what Alt+Backspace deletes.
      bindkey '^[[1;3D' backward-word
      bindkey '^[[1;3C' forward-word
      ### Alt+Return inserts a real newline so several commands can be
      ### edited as one block (see apps.nix). menuselect has no binding for
      ### ^[^M and falls back to the main keymap, where self-insert-unmeta
      ### exits the menu and drops the candidate's trailing `/` — appending
      ### at the cursor keeps it (and matches self-insert-unmeta on a plain
      ### line). Note: alt+return is '^['^M' (ESC CR); '^[[^M' is not.
      _multiline-newline() {
        LBUFFER+=$'\n'
      }
      zle -N _multiline-newline
      bindkey '^[^M' _multiline-newline
    '';
    syntaxHighlighting = {
      enable = true;
      highlighters = [
        "main"
      ];
      styles = {
        "comment" = "fg=red,bold";
        "unknown-token" = "fg=red";
      };
    };
    autosuggestions = {
      enable = true;
      strategy = [ "match_prev_cmd" ];
    };
    ### Old prompt theme — replaced by starship (commented out):
    #ohMyZsh = {
    #  enable = true;
    #  theme = "agnoster";
    #};
  };
}
