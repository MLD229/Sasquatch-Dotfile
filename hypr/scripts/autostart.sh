#!/bin/bash
# autostart.sh — lancement de la session Hyprland (exec-once).

# ── Purge orphelins session précédente ───────
# Relogin/crash d'Hyprland → les process de l'ancienne session (waybar, fcitx5,
# mako, polkit, wl-paste...) restent vivants avec leur ancienne signature.
# Invisibles à l'écran, mais ils bloquent les nouveaux (singletons, sockets,
# ports). À purger AVANT tout lancement.
~/.config/hypr/scripts/cleanup-orphans.sh

# ── Env graphique pour le backend CC ─────────
# Le service sasquatch-cc (enabled) démarre au login AVANT Hyprland → sans
# WAYLAND_DISPLAY/HYPRLAND_INSTANCE_SIGNATURE/DISPLAY. Résultat : zenity
# (choix dossier du sélecteur) et apply-wallpaper.sh (changement de fond)
# échouent silencieusement depuis le backend. On propage l'env de la session
# au user manager systemd, puis on redémarre le service pour qu'il en hérite.
systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE DISPLAY XDG_CURRENT_DESKTOP 2>/dev/null || true

# ── Daemon du stylet (opentabletdriver → otd-daemon) ────────────────────────
# Le paquet lie son service dans graphical-session.target.wants, MAIS ce target
# n'est jamais atteint ici (Hyprland n'est pas lancé via uwsm, et le target
# refuse tout démarrage manuel : « may be requested by dependency only »).
# Résultat : `enable` ne suffisait pas, le daemon ne revenait pas au login et
# il fallait lancer `otd-daemon` à la main pour avoir le stylet.
# On le démarre donc explicitement ici ; l'env Wayland est déjà importé juste
# au-dessus, ce dont le service a besoin (ConditionEnvironment=WAYLAND_DISPLAY).
systemctl --user start opentabletdriver 2>/dev/null || true
systemctl --user restart sasquatch-cc 2>/dev/null || true

# ── Wallpaper ────────────────────────────────
# wallpaper.sh restaure le wallpaper au login via apply-wallpaper.sh (tue les
# hyprpaper orphelins d'une session passée → fond noir, puis relance propre).
~/.config/hypr/scripts/wallpaper.sh

# ── Horloge kana : plus de processus dédié ───
# L'ancienne horloge flottante (waybar/scripts/wallclock-ja.py, layer
# gtk-layer-shell) est remplacée par le widget `clock`, mode `kana`
# (cc/widgets/Sasquatch/Widgets/widgets/ClockWidget.qml) : même lecture
# hiragana, mais placeable/retirable via le Studio. Le script est archivé
# dans _archive/waybar/scripts/, plus rien ne le lance.

# ── Bar + hôte fond d'écran ─────────────────
# cc/bar et cc/background (Quickshell) sont lancés par leurs services
# sasquatch-bar / sasquatch-bg (systemd user, activés par install.sh).
# Filet pour sasquatch-bg : sur une install antérieure au lien du service
# (ou si l'enable a échoué hors session), ce start affiche quand même les
# widgets du fond ; sans effet si le service tourne déjà. L'env Wayland
# est importé plus haut, ce dont Quickshell a besoin.
systemctl --user start sasquatch-bg 2>/dev/null &

# ── Notifications ────────────────────────────
# Gardes singleton (mako/polkit/hypridle/playerctld/wl-paste ci-dessous) :
# un re-lancement manuel d'autostart dans la même session ne doit pas doubler
# les démons (cleanup-orphans ne purge que l'ancienne signature).
pgrep -u "$UID" -x mako >/dev/null || mako &

# ── IME japonais (fcitx5 + mozc) ──────────────
# Unité systemd (Restart=always) : fcitx5 mourait en silence et le clavier
# perdait la bascule hiragana sans que rien ne le signale.
systemctl --user start fcitx5 2>/dev/null || true

# ── Polkit ───────────────────────────────────
pgrep -u "$UID" -f '^/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1$' >/dev/null \
    || /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 &

# ── Idle / Lock ──────────────────────────────
# hypridle tourne TOUJOURS : le lock au capot (logind HandleLidSwitch=lock
# → lock-session → lock_cmd → hyprlock) dépend de lui. Si l'idle est
# désactivé via le panneau Settings (Super+I), settings.py écrit un conf
# lock-only (pas de timeouts de veille) mais hypridle reste lancé.
pgrep -u "$UID" -x hypridle >/dev/null || hypridle &

# ── Lecteur MPD (CC musique + finder) ────────
# Service user normalement activé par install.sh ; ce start est un filet de
# sécurité (sans effet si déjà lancé).
systemctl --user start mpd 2>/dev/null &

# File vide au boot : MPD restaure la queue depuis state_file → la playlist
# précédente restait en pause (repeat on + file à 1 piste) et le CC restait
# dessus. mpc clear → démarrage propre ; le CC bascule sur le lecteur actif.
# En arrière-plan : si mpd met du temps à répondre, la boucle (jusqu'à
# ~2,5 s) ne doit pas retarder playerctld/presse-papier/thème/langue.
(
    for _ in 1 2 3 4 5; do
        mpc clear 2>/dev/null && break
        sleep 0.5
    done
) &

# ── Media syncro (playerctl : dernier lecteur joué) ─────────────
# playerctld (fourni par playerctl) n'est PAS un service systemd : sans lui,
# playerctl (fallback media-ctl.sh, sidebar) vise le premier lecteur au lieu
# du dernier joué. Le CC a sa propre récence MPRIS (cc/player_mpris.py).
pgrep -u "$UID" -x playerctld >/dev/null || playerctld daemon &

# ── Presse-papier ────────────────────────────
pgrep -u "$UID" -f '^wl-paste --type text --watch cliphist store$' >/dev/null \
    || wl-paste --type text --watch cliphist store &
pgrep -u "$UID" -f '^wl-paste --type image --watch cliphist store$' >/dev/null \
    || wl-paste --type image --watch cliphist store &

# ── Coin supérieur gauche (libérer le workspace) ───────────────
# Le démon lit `hyprctl cursorpos` : il doit démarrer APRÈS l'import du wayland env.
systemctl --user start sasquatch-hotcorner 2>/dev/null &

# ── Thème dynamique ──────────────────────────
# apply-wallpaper.sh déclenche déjà theme-apply.sh ; l'appel direct ci-dessous
# est un filet de sécurité (verrou flock = un seul apply).
~/.config/scripts/theme-apply.sh >/dev/null 2>&1 &

# ── Langue mémorisée (FR/日本語) ───────────────
# apply-lang.sh applique la langue de settings.json (workspaces : rename
# 1..10). hyprlock et les widgets relisent
# settings.json eux-mêmes (pas de restart). Lancé APRÈS les composants pour
# re-renommer les workspaces selon la langue mémorisée au login.
~/.config/scripts/apply-lang.sh >/dev/null 2>&1 &
