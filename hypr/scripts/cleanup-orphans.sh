#!/bin/bash
# cleanup-orphans.sh — purge les démons orphelins d'une session Hyprland précédente.
#
# Périmètre RÉDUIT (audit stabilité 2026-12-30) : l'ancienne version tuait
# TOUT process utilisateur portant une ancienne signature — y compris les
# fenêtres de l'utilisateur (kitty…) et les services systemd user (la barre
# démarrée par systemd après import de l'environnement Wayland pouvait être
# tuée, et Restart=on-failure + SIGTERM propre = pas de redémarrage).
# Désormais, seuls sont visés les démons de session connus ci-dessous, et
# jamais un process appartenant à un service systemd (systemd est leur
# propriétaire : il les redémarre proprement).
#
# Pourquoi ces démons : au relogin/crash, l'ancienne instance garde son
# ancienne HYPRLAND_INSTANCE_SIGNATURE, ne s'affiche plus, mais bloque la
# nouvelle (singleton fcitx5, socket mako, port CC 8765, barre fantôme).
#
# Usage : autostart.sh en tête de session, ou à la main. --dry-run liste
# sans tuer. SASQUATCH_PROC_ROOT surcharge /proc (tests).
set -u

DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1
PROC="${SASQUATCH_PROC_ROOT:-/proc}"

CUR_INST="${HYPRLAND_INSTANCE_SIGNATURE:-}"
if [ -z "$CUR_INST" ]; then
    echo "cleanup-orphans: hors session Hyprland — rien à faire"
    exit 0
fi

# Démons de session visés (comm, tronqué à 15 caractères par le noyau).
ALLOW_COMM=" quickshell fcitx5 mozc_server mako hyprpaper wl-paste cliphist polkit-gnome-au xdg-desktop-por "
# Serveurs Sasquatch lancés hors systemd : interpréteur python* dont le
# script (premier argument non-option) se termine par un de ces suffixes.
# Un simple sous-chaîne dans la cmdline viserait aussi un éditeur ouvert
# sur cc/server.py.
ALLOW_SCRIPT_SUFFIX="/cc/server.py /cc/sidebar/server.py /aiko/server.py /settings/server.py"

old_sig() {
    local entry
    [ -r "$PROC/$1/environ" ] || return 0
    while IFS= read -r -d '' entry; do
        case "$entry" in
            HYPRLAND_INSTANCE_SIGNATURE=*)
                printf '%s' "${entry#HYPRLAND_INSTANCE_SIGNATURE=}"
                return 0
                ;;
        esac
    done < "$PROC/$1/environ" 2>/dev/null
    return 0
}

# Vrai si le process appartient à un service systemd (cgroup *.service) :
# systemd le gère, on n'y touche pas.
systemd_owned() {
    [ -r "$PROC/$1/cgroup" ] || return 1
    grep -q '\.service' "$PROC/$1/cgroup" 2>/dev/null
}

# Vrai si le process est un démon de session connu (allowlist).
is_session_daemon() {
    local comm="" arg script="" pat first=1
    [ -r "$PROC/$1/comm" ] && comm="$(cat "$PROC/$1/comm" 2>/dev/null)"
    case "$ALLOW_COMM" in *" $comm "*) return 0 ;; esac
    [ -r "$PROC/$1/cmdline" ] || return 1
    while IFS= read -r -d '' arg; do
        if [ "$first" = 1 ]; then
            first=0
            case "${arg##*/}" in python|python3|python3.*) ;; *) return 1 ;; esac
            continue
        fi
        case "$arg" in -*) continue ;; esac
        script="$arg"
        break
    done < "$PROC/$1/cmdline" 2>/dev/null
    [ -n "$script" ] || return 1
    for pat in $ALLOW_SCRIPT_SUFFIX; do
        case "/$script" in *"$pat") return 0 ;; esac
    done
    return 1
}

# PIDs candidats : les nôtres uniquement.
if [ "$PROC" = "/proc" ]; then
    MY_PIDS="$(ps -u "$(id -u)" -o pid= 2>/dev/null | tr -d ' ')"
else
    MY_PIDS=""
    for d in "$PROC"/[0-9]*; do [ -d "$d" ] && MY_PIDS="$MY_PIDS ${d##*/}"; done
fi
[ -n "${MY_PIDS// /}" ] || exit 0

victims() {
    local pid sig
    for pid in $MY_PIDS; do
        [ "$pid" = "$$" ] && continue
        sig=$(old_sig "$pid")
        [ -n "$sig" ] && [ "$sig" != "$CUR_INST" ] || continue
        systemd_owned "$pid" && continue
        is_session_daemon "$pid" || continue
        printf '%s\n' "$pid"
    done
}

VICTIMS="$(victims)"
if [ -z "$VICTIMS" ]; then
    echo "cleanup-orphans: aucun orphelin"
    exit 0
fi

if [ "$DRY_RUN" = 1 ]; then
    for pid in $VICTIMS; do
        echo "cleanup-orphans: [dry-run] tuerait $pid ($(cat "$PROC/$pid/comm" 2>/dev/null))"
    done
    exit 0
fi

# Passe 1 : TERM (fermeture propre), passe 2 après 1,5 s : KILL survivants
# toujours dans le périmètre (re-vérifié, un PID a pu être recyclé).
for pid in $VICTIMS; do kill "$pid" 2>/dev/null; done
sleep 1.5
for pid in $(victims); do kill -9 "$pid" 2>/dev/null; done

echo "cleanup-orphans: purge session précédente terminée"
exit 0
