# fish/config.fish

# ── Starship ─────────────────────────────────
if command -q starship
    starship init fish | source
end

# ── Variables ────────────────────────────────
# EDITOR seulement si nvim est là : sinon git & co échouent à ouvrir
# l'éditeur sur une install partielle (--no-packages).
if command -q nvim
    set -gx EDITOR nvim
end
# Même garde que EDITOR : install partielle sans firefox/kitty, un
# BROWSER/TERMINAL pointant dans le vide casse xdg-open et consorts.
if command -q firefox
    set -gx BROWSER firefox
end
if command -q kitty
    set -gx TERMINAL kitty
end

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

# Yay (optionnel et manuel, cf. install.sh : sans lui, pas d'alias morts)
if command -q yay
    alias yays 'yay -Ss'
    alias yayi 'yay -S'
    alias yayu 'yay -Syu'
    alias yayr 'yay -Rns'
end

# ── Fastfetch au démarrage ───────────────────
if status is-interactive; and command -q fastfetch
    fastfetch
end

# Added by LM Studio CLI (lms)
# $HOME (et non /home/momo) : le dotfile doit rester portable d'un compte à l'autre.
# contains : sans garde, chaque fish imbriqué ré-ajoutait l'entrée au PATH.
if not contains -- $HOME/.lmstudio/bin $PATH
    set -gx PATH $PATH $HOME/.lmstudio/bin
end
# End of LM Studio CLI section

