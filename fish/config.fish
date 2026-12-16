# fish/config.fish

# ── Starship ─────────────────────────────────
if command -q starship
    starship init fish | source
end

# ── Variables ────────────────────────────────
set -gx EDITOR nvim
set -gx BROWSER firefox
set -gx TERMINAL kitty

# ── MPD : socket unix PAR USER (mpd.conf bind_to_address) ────────
# mpc / ncmpc pointent vers SON socket (pas de port TCP partagé).
# Le CC (cc/) lit MPD_SOCKET dans cc/config.py — même chemin.
set -gx MPD_HOST "$HOME/.local/share/mpd/socket"

# ── Path ─────────────────────────────────────
fish_add_path ~/.local/bin
fish_add_path ~/.npm-global/bin
fish_add_path ~/.cargo/bin

# ── Aliases ──────────────────────────────────
if command -q eza
    alias ls   'eza --icons --group-directories-first'
    alias ll   'eza -la --icons --group-directories-first'
    alias lt   'eza --tree --icons -L 2'
end
if command -q bat
    alias cat  'bat --style=plain'
end
alias grep 'grep --color=auto'
alias cp   'cp -iv'
alias mv   'mv -iv'
alias rm   'rm -Iv'
alias ..   'cd ..'
alias ...  'cd ../..'

# Yay
alias yays 'yay -Ss'
alias yayi 'yay -S'
alias yayu 'yay -Syu'
alias yayr 'yay -Rns'

# ── Fastfetch au démarrage ───────────────────
if status is-interactive; and command -q fastfetch
    fastfetch
end

# Added by LM Studio CLI (lms)
# $HOME (et non /home/momo) : le dotfile doit rester portable d'un compte à l'autre.
set -gx PATH $PATH $HOME/.lmstudio/bin
# End of LM Studio CLI section

