#!/bin/bash
# apply-wallpaper.sh — applique un wallpaper SANS waypaper (binaire disparu).
#
# Usage :
#   apply-wallpaper.sh [chemin]   → applique le chemin donné (backend CC,
#                                   /api/wallpaper/apply → wallpaper.py).
#   apply-wallpaper.sh            → restaure le wallpaper de config.ini
#                                   (login : wallpaper.sh, ex-`waypaper --restore`).
#
# Chaîne (reproduit waypaper --restore sans la dépendance) :
#   1. tue les hyprpaper orphelins d'une session passée (un hyprpaper déjà
#      vivant n'était pas remplacé → IPC mort → fond noir, alors que la
#      palette suivait quand même) ;
#   2. relance hyprpaper dans la session courante ;
#   3. wallpaper sur TOUS les monitors (preload silencieux pour vieilles
#      versions ; v0.8 n'en a pas besoin) ;
#   4. theme-apply.sh <wallpaper> (ex-post_command de waypaper : palette
#      kitty/hyprlock/…).
#
# Note service systemd : sasquatch-cc tourne SANS WAYLAND_DISPLAY ni
# HYPRLAND_INSTANCE_SIGNATURE (import-environment capricieux) → on les
# détecte ici, on ne dépend jamais de l'env hérité.
set -u

# ── Environnement (auto-détection) ────────────────────────────────
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ -z "${WAYLAND_DISPLAY:-}" ]; then
    # Exclure les .lock : wayland-1.lock n'est pas un display.
    WAYLAND_DISPLAY=$(ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -1 | xargs -r basename)
    export WAYLAND_DISPLAY
fi
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    HYPRLAND_INSTANCE_SIGNATURE=$(ls -t "$XDG_RUNTIME_DIR"/hypr/ 2>/dev/null | head -1)
    export HYPRLAND_INSTANCE_SIGNATURE
fi
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    echo "apply-wallpaper: instance hyprland introuvable" >&2
    exit 1
fi

# ── Sérialiser les applys ──────────────────────────────────────────
# Deux applys en rafale (login + picker, clics rapides) se tuaient/relançaient
# hyprpaper mutuellement et rm le socket de l'autre : le dernier choix n'était
# pas garanti. On attend le verrou ; le fd est fermé (8>&-) pour les process
# qui survivent (hyprpaper, theme-apply en arrière-plan), sinon ils
# garderaient le verrou pour toujours.
exec 8>"$XDG_RUNTIME_DIR/sasquatch-wallpaper.lock"
if ! flock -w 30 8; then
    echo "apply-wallpaper: verrou occupé >30 s, apply ignoré" >&2
    exit 1
fi

# ── Déterminer le wallpaper ────────────────────────────────────────
CONFIG_INI="$HOME/.config/waypaper/config.ini"
WALL="${1:-}"
EXPLICIT=0
if [ -n "$WALL" ]; then
    EXPLICIT=1
    if [ ! -f "$WALL" ]; then
        # Argument explicite invalide ≠ restauration : ne PAS retomber en
        # silence sur l'ancien fond de config.ini (le backend a déjà écrit
        # le nouveau chemin → config et écran désynchronisés, succès mensonger).
        echo "apply-wallpaper: wallpaper introuvable: $WALL" >&2
        exit 1
    fi
    # Absolu : un chemin relatif persisté dans config.ini serait introuvable
    # au login suivant (cwd différent).
    WALL=$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$WALL")
else
    # Restaure depuis config.ini. Clé exacte (wallpaperengine_folder commence
    # aussi par "wallpaper") ; préfixe moniteur retiré seulement devant ~/ ou /
    # (un chemin "/home/.../a:b.jpg" ne doit pas être tronqué au ":").
    RAW=$(grep -m1 '^wallpaper[[:space:]]*=' "$CONFIG_INI" 2>/dev/null | sed 's/^[^=]*= *//; s/^[^\/:~]*:\(\~\|\/\)/\1/')
    case "$RAW" in
        "~"*) WALL="$HOME${RAW#\~}" ;;
        *)    WALL="$RAW" ;;
    esac
fi
if [ "$EXPLICIT" -eq 1 ]; then
    # Persister le choix ici (folder + wallpaper), pas seulement côté backend :
    # set-wall.sh appelle ce script directement et le fond revenait à l'ancien
    # au login suivant. Atomique, préserve le reste de config.ini.
    WALL="$WALL" CONFIG_INI="$CONFIG_INI" python3 - <<'PYEOF' || echo "apply-wallpaper: config.ini non persisté" >&2
import os, sys, tempfile
wall, cfg = os.environ["WALL"], os.environ["CONFIG_INI"]
if "\n" in wall or "\r" in wall:
    # Un chemin avec saut de ligne injecterait des clés dans config.ini.
    sys.exit(1)
try:
    lines = open(cfg).readlines()
except OSError:
    lines = []
out, wf, ww = [], False, False
for line in lines:
    key = line.strip().partition("=")[0].strip()
    if key == "folder":
        if not wf:
            out.append(f"folder = {os.path.dirname(wall)}\n")
        wf = True
    elif key == "wallpaper":
        if not ww:
            out.append(f"wallpaper = {wall}\n")
        ww = True
    else:
        out.append(line)
if not wf:
    out.append(f"folder = {os.path.dirname(wall)}\n")
if not ww:
    out.append(f"wallpaper = {wall}\n")
parent = os.path.dirname(cfg)
os.makedirs(parent, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=parent, prefix=".config-", suffix=".tmp")
try:
    with os.fdopen(fd, "w") as f:
        f.writelines(out)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, cfg)
except OSError:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
PYEOF
fi
if [ -z "$WALL" ] || [ ! -f "$WALL" ]; then
    echo "apply-wallpaper: wallpaper introuvable: ${WALL:-vide}" >&2
    exit 1
fi

# ── 1. Tuer les hyprpaper orphelins + attendre la mort réelle ──────
pkill -u "$UID" -x hyprpaper 2>/dev/null
for _ in $(seq 1 20); do
    pgrep -u "$UID" -x hyprpaper >/dev/null 2>&1 || break
    sleep 0.1
done

# ── 2. Relancer hyprpaper + attendre le socket FRAIS ───────────────
SOCK="$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.hyprpaper.sock"
# pkill tue le process mais PAS le fichier socket UNIX : le socket stale de
# l'ancien hyprpaper fait croire à la boucle -S que tout est prêt → hyprctl
# part dans le vide → fond noir (symptôme intermittent, surtout applies rapides).
rm -f "$SOCK"
# Lancement dans une SCOPE systemd dédiée (cgroup propre) : un simple
# `hyprpaper &` hérite du cgroup de l'appelant. Quand l'appelant est
# sasquatch-cc.service (backend, KillMode=control-group), le premier
# `systemctl restart sasquatch-cc` tue hyprpaper avec lui → plus aucune
# surface wallpaper (layer background vide) et fond noir définitif
# jusqu'au prochain apply. La scope survit au restart du service.
# Repli direct si systemd-run échoue (D-Bus indisponible…).
HP_STARTED=0
if command -v systemd-run >/dev/null 2>&1; then
    systemd-run --user --quiet --collect --scope -- hyprpaper >/dev/null 2>&1 8>&- &
    HP_PID=$!
    for _ in $(seq 1 30); do
        [ -S "$SOCK" ] && { HP_STARTED=1; break; }
        kill -0 "$HP_PID" 2>/dev/null || break
        sleep 0.1
    done
fi
if [ "$HP_STARTED" -ne 1 ]; then
    pkill -u "$UID" -x hyprpaper 2>/dev/null
    rm -f "$SOCK"
    hyprpaper >/dev/null 2>&1 8>&- &
    HP_PID=$!
    for _ in $(seq 1 30); do
        [ -S "$SOCK" ] && break
        kill -0 "$HP_PID" 2>/dev/null || break
        sleep 0.1
    done
fi
# Le socket peut exister avant que hyprpaper ait fini bind+listen : petit délai.
sleep 0.3

# ── 3. wallpaper sur tous les monitors ────────────────────────────
# v0.8 : PAS de preload nécessaire (refusé : "invalid hyprpaper request") ;
# le wallpaper accepte le path direct, espaces compris — passé en UN SEUL
# argument shell, SANS guillemets (hyprpaper les garderait littéraux).
# Le preload est conservé en tentative silencieuse pour les vieilles
# versions qui l'exigent (v0.7) ; son échec est ignoré.
hyprctl hyprpaper "preload $WALL" >/dev/null 2>&1
MONITORS=$(hyprctl monitors -j 2>/dev/null | python3 -c "import json,sys; print(' '.join(m['name'] for m in json.load(sys.stdin)))" 2>/dev/null)
# Retry ×3 : au tout début de vie de hyprpaper, la 1re commande peut partir
# avant que l'IPC soit prêt (surtout applies en rafale) ; les suivantes
# atterrissent.
if [ -n "$MONITORS" ]; then
    for MON in $MONITORS; do
        for _ in 1 2 3; do
            hyprctl hyprpaper "wallpaper $MON,$WALL" >/dev/null 2>&1
            sleep 0.3
        done
    done
else
    # Aucun monitor listé (rare) : on tente quand même le set générique.
    for _ in 1 2 3; do
        hyprctl hyprpaper "wallpaper ,$WALL" >/dev/null 2>&1
        sleep 0.3
    done
fi

# ── 4. Palette (ex-post_command waypaper) — fire & forget, le flock de
#      theme-apply.sh sérialise avec le login/les switchs rapides ────
"$HOME/.config/scripts/theme-apply.sh" "$WALL" >/dev/null 2>&1 8>&- &

# ── 5. Le placement auto suit le fond ───────────────────────────────
# op `reapply` = rejoue le DERNIER placement mémorisé (Studio « Remplir » /
# « Auto ») : les widgets se replacent et se redimensionnent pour le nouveau
# papier peint, au lieu de rester posés pour l'ancien. `auto: false` dans le
# Studio → le serveur répond `skipped` et ne touche à rien. Silencieux : sans
# backend le fond est posé quand même, c'est tout.
printf 'X-Sasquatch-Token: %s\n' "$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/sasquatch/token" 2>/dev/null)" \
    | curl -s -m 6 -H @- -X POST -H 'Content-Type: application/json' -d '{"op":"reapply"}' \
    "http://127.0.0.1:${SASQUATCH_CC_PORT:-8765}/api/widgets" >/dev/null 2>&1 || true

exit 0
