{ config, lib, pkgs, ... }:
# zsh, owned by home-manager. Was a hand-managed ~/.zshrc (kept at
# ~/.zshrc.pre-hm after the switch).
#
# Startup was ~1.45 s because NixOS's /etc/zshrc loaded its own oh-my-zsh +
# compinit and then ~/.zshrc loaded both again. `no_global_rcs` skips
# /etc/zshrc (and /etc/zprofile, /etc/zlogin); /etc/zshenv still runs, so
# PATH, NIX_PROFILES and session variables are unchanged. The few useful
# things /etc/zshrc did (zinputrc keys, dircolors, rebuild/startde/stopde)
# are re-declared below.
let
  # Tool init scripts generated at build time instead of `eval "$(x init)"`
  # on every shell start (and no cache to go stale after a GC).
  initOf = name: cmd: pkgs.runCommand "${name}-zsh-init" { } "${cmd} > $out";
  mcflyInit = initOf "mcfly" "${pkgs.mcfly}/bin/mcfly init zsh";
  fzfInit = initOf "fzf" "${pkgs.fzf}/bin/fzf --zsh";
  zoxideInit = initOf "zoxide" "${pkgs.zoxide}/bin/zoxide init zsh";
  direnvInit = initOf "direnv" "${config.programs.direnv.package}/bin/direnv hook zsh";
in
{
  home.packages = [ pkgs.lsof ]; # mcfly/fzf/zoxide come from cli.nix

  programs.dircolors.enable = true; # LS_COLORS for completion list-colors

  programs.zsh = {
    enable = true;
    envExtra = ''
      # Skip NixOS's /etc/zshrc: it loads a second oh-my-zsh + compinit.
      setopt no_global_rcs
    '';

    history = {
      path = "${config.home.homeDirectory}/.zsh_history";
      size = 50000;
      save = 50000;
      ignoreAllDups = true;
      findNoDups = true;
      saveNoDups = true;
      share = true;
      extended = true;
      append = true; # zsh default; HM would otherwise unset it
      expireDuplicatesFirst = true; # was on via OMZ's lib/history.zsh
    };
    # INC_APPEND_HISTORY is set in initContent; HM's `share` covers SHARE_HISTORY.

    # Cached compinit: rebuild the dump at most once a day.
    completionInit = ''
      autoload -Uz compinit
      if [[ -n ''${ZDOTDIR:-$HOME}/.zcompdump(#qN.mh+24) ]]; then compinit; else compinit -C; fi
    '';

    oh-my-zsh = {
      enable = true;
      # Same set that was live before (the system OMZ loaded docker/kubectl/
      # history/extract, ~/.zshrc added git/sudo). Theme is p10k, loaded below.
      plugins = [ "git" "sudo" "docker" "kubectl" "history" "extract" ];
      theme = "";
      extraConfig = ''
        ZSH_DISABLE_COMPFIX=true
      '';
    };

    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    shellAliases = {
      lg = "lazygit";

      # git extras (beyond the OMZ git plugin)
      gpm = "git pull origin main";
      gcm = "git checkout main";
      grm = "git rebase main";
      gcp = "git cherry-pick";
      gwip = ''git add -A && git commit -m "WIP"'';
      gunwip = ''git log -n 1 | grep -q -c "WIP" && git reset HEAD~1'';

      # uv
      uve = "uv venv";
      uvp = "uv pip";
      uvr = "uv run";
      uvs = "uv sync";
      uvsa = "uv sync --all-packages --all-extras";
      uvi = "uv pip install -e .";
      sv = "source .venv/bin/activate";
      da = "deactivate";

      # docker compose
      dco = "docker compose";
      dcb = "docker compose build";
      dce = "docker compose exec";
      dcps = "docker compose ps";
      dcrestart = "docker compose restart";
      dcrm = "docker compose rm";
      dcr = "docker compose run";
      dcstop = "docker compose stop";
      dcup = "docker compose up";
      dcupd = "docker compose up -d";
      dcl = "docker compose logs";
      dclf = "docker compose logs -f";
      dcdown = "docker compose down";
      dcprune = "docker system prune -af";

      # navigation
      ".." = "cd ..";
      "..." = "cd ../..";
      "...." = "cd ../../..";
      c = "clear";

      # this config lives in ~/zephyr now
      zshrc = "\${EDITOR:-vim} ~/zephyr/home/shell.nix";
      p10k-config = "\${EDITOR:-vim} ~/zephyr/home/zsh/p10k.zsh";
      reload = "exec zsh";
      hms = "home-manager switch --flake ~/zephyr";

      # nix (packages go in ~/zephyr/home/*.nix, not `nix profile`)
      nix-search = "nix search nixpkgs";
      nix-gc = "nix-collect-garbage -d";
      nixos-config = "\${EDITOR:-vim} ~/zephyr/hosts/zephyr/configuration.nix";

      # from NixOS environment.shellAliases (lived in the skipped /etc/zshrc)
      rebuild = "nh os switch";
      startde = "sudo systemctl start display-manager";
      stopde = "sudo systemctl stop display-manager";

      clauded = "CLAUDE_CODE_NO_FLICKER=1 claude --dangerously-skip-permissions";
    };

    initContent = lib.mkMerge [
      # ── before compinit/OMZ ─────────────────────────────────────────────
      # Keys from NixOS's zinputrc (Home/End/Delete/...), formerly via
      # /etc/zshrc. Must come before OMZ, which rebinds the arrows to
      # prefix search (up-line-or-beginning-search).
      (lib.mkOrder 510 ''
        # emacs keymap BEFORE compinit: EDITOR=vim (from .zshenv) makes zsh
        # start in viins, and compinit binds its ^X helpers into whatever
        # keymap is main at that moment.
        bindkey -e
        [[ -r /etc/zinputrc ]] && source /etc/zinputrc
      '')
      (lib.mkOrder 500 ''
        # A real terminal gets the full prompt; agent shells (no tty: hermes
        # terminal tool, scripts) get a plain one and skip p10k/gitstatus,
        # which can't start without a tty and spam errors.
        if [[ -t 0 && -t 1 && $TERM != dumb ]]; then
          typeset -g _ZEPHYR_TTY=1
          if [[ -r "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh" ]]; then
            source "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh"
          fi
        fi
      '')

      # ── main ────────────────────────────────────────────────────────────
      ''
        setopt INC_APPEND_HISTORY autocd extendedglob nomatch

        zstyle ':completion:*' menu select
        zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
        zstyle ':completion:*' list-colors "''${(s.:.)LS_COLORS}"

        # Light/dark from the terminal's background (OSC 11). Works over SSH:
        # the query reaches the local terminal (Ghostty).
        _detect_term_theme() {
          [[ ! -t 0 || ! -t 1 ]] && { echo dark; return; }
          local saved_stty=$(command stty -g 2>/dev/null)
          command stty raw -echo min 0 time 3 2>/dev/null
          printf '\e]11;?\a' > /dev/tty
          local ans="" c
          while read -r -t 0.3 -k 1 c 2>/dev/null < /dev/tty; do
            ans+="$c"
            [[ "$c" == $'\a' || "$ans" == *$'\e\\' ]] && break
          done
          command stty "$saved_stty" 2>/dev/null
          if [[ "$ans" =~ 'rgb:([0-9a-fA-F]+)/([0-9a-fA-F]+)/([0-9a-fA-F]+)' ]]; then
            local r=$((16#''${match[1]:0:2})) g=$((16#''${match[2]:0:2})) b=$((16#''${match[3]:0:2}))
            (( (r * 299 + g * 587 + b * 114) / 1000 > 128 )) && echo light || echo dark
          else
            echo dark
          fi
        }
        export TERM_THEME=$(_detect_term_theme)
        if [[ $TERM_THEME == light ]]; then
          ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=245'; export BAT_THEME=ansi DELTA_FEATURES=+light
        else
          ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=244'; export BAT_THEME='Monokai Extended' DELTA_FEATURES=+dark
        fi

        # Order matters: fzf after mcfly, so fzf owns Ctrl-R (as before).
        source ${mcflyInit}
        source ${fzfInit}
        export FZF_DEFAULT_OPTS="--height 40% --layout=reverse --border --color=$TERM_THEME"
        export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
        export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
        export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'

        # Lazy completions for big CLIs.
        _zsh_cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}/zsh"; mkdir -p "$_zsh_cache_dir"
        _cache_eval() {
          local name=$1 cmd=$2 cache="$_zsh_cache_dir/$1.zsh" bin=''${commands[''${2%% *}]:A}
          if [[ ! -s $cache || ! -f $cache.bin || "$(<$cache.bin)" != "$bin" ]]; then
            eval "$cmd" > "$cache" 2>/dev/null && print -r -- "$bin" > "$cache.bin"
          fi
          [[ -f $cache ]] && source "$cache"
        }
        (( $+commands[docker] )) && docker() { unfunction docker; _cache_eval docker "docker completion zsh"; command docker "$@" }
        (( $+commands[kubectl] )) && kubectl() { unfunction kubectl; _cache_eval kubectl "kubectl completion zsh"; command kubectl "$@" }

        mkcd() { mkdir -p "$1" && cd "$1"; }
        port() { lsof -i :"$1"; }
        killport() { lsof -ti :"$1" | xargs kill -9 2>/dev/null; }
        weather() { curl -s "wttr.in/''${1:-}?format=3"; }
        gclone() { git clone "$1" && cd "$(basename "$1" .git)"; }
        pskill() { ps aux | command grep -i "$1" | command grep -v grep | awk '{print $2}' | xargs kill -9 2>/dev/null; }
        uvsetup() { uv sync --all-packages --all-extras && sv; }
        extract() {
          [[ -f $1 ]] || { echo "'$1' is not a valid file"; return 1; }
          case $1 in
            *.tar.bz2|*.tbz2) tar xjf "$1" ;;
            *.tar.gz|*.tgz)   tar xzf "$1" ;;
            *.tar)            tar xf "$1" ;;
            *.bz2)            bunzip2 "$1" ;;
            *.gz)             gunzip "$1" ;;
            *.rar)            unrar x "$1" ;;
            *.zip)            unzip "$1" ;;
            *.Z)              uncompress "$1" ;;
            *.7z)             7z x "$1" ;;
            *)                echo "'$1' cannot be extracted via extract()" ;;
          esac
        }
        man() {
          LESS_TERMCAP_md=$'\e[01;31m' LESS_TERMCAP_me=$'\e[0m' LESS_TERMCAP_se=$'\e[0m' \
          LESS_TERMCAP_so=$'\e[01;44;33m' LESS_TERMCAP_ue=$'\e[0m' LESS_TERMCAP_us=$'\e[01;32m' \
          command man "$@"
        }
        ask() { uvx --with llm-anthropic llm -m claude-sonnet-4-5-20250929 "Query: $*. Be concise."; }

        # ~/.local/bin first (claude, hermes). The hermes installer greps for
        # this exact shape before appending to ~/.zshrc, so keep it literal.
        export PATH="$HOME/.local/bin:$PATH"

        # direnv: entering a worktree loads its flake devShell (nix-direnv cache).
        source ${direnvInit}

        # zoxide last (it wraps cd/prompt hooks).
        source ${zoxideInit}

        if (( ''${+_ZEPHYR_TTY} )); then
          # Tool swaps for humans only. Agent shells (no tty) keep POSIX
          # grep/find/cat/cd: scripts written for grep -E must not hit rg.
          alias ls='eza --icons' l='eza -la --icons' ll='eza -lah --icons' lt='eza --tree --icons' la='eza -a --icons'
          alias cat='bat --paging=never' less=bat find=fd grep=rg cd=z
          source ${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme
          source ${./zsh/p10k.zsh}
        else
          PS1='%n@%m:%~%# '
        fi
      ''
    ];
  };

  home.sessionVariables = {
    EDITOR = "vim";
    VISUAL = "vim";
    PAGER = "less";
    COLORTERM = "truecolor";
    GIT_PAGER = "delta";
  };
}
