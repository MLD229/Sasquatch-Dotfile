#!/usr/bin/env bash
# ci.sh — la vérification unique de Sasquatch-Dotfile, en local, sans réseau.
#
#   scripts/ci.sh                  headless (défaut) : doit être vert partout
#   scripts/ci.sh --full           ajoute ce qui exige Quickshell/Hyprland réels
#                                  (INTRUSIF : bureaux, popups, service sasquatch-cc)
#   scripts/ci.sh --install-hook   installe le hook pre-push, sans rien écraser
#
# Code de sortie : 0 tout vert · 1 au moins un FAIL · 2 usage.
# Chaque suite est listée (OK / FAIL / SKIP + raison) ; zéro test trouvé = FAIL.
set -uo pipefail

# Un hook git peut exporter GIT_DIR & co : les tests qui créent des dépôts
# (test_update) agiraient alors sur le VRAI dépôt. On les retire avant tout.
unset $(git rev-parse --local-env-vars 2>/dev/null) 2>/dev/null

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd -P)"
cd "$ROOT" || exit 2

installe_hook() {
    local hooks dest src="$ROOT/scripts/hooks/pre-push"
    git rev-parse --git-dir >/dev/null 2>&1 || { echo "pas un dépôt git : rien à installer" >&2; exit 1; }
    if [ -n "$(git config --get core.hooksPath)" ]; then
        echo "REFUS : core.hooksPath est défini (hooks partagés). Rien n'a été modifié." >&2
        echo "Ajoutez en derniere ligne de votre pre-push : bash \"$ROOT/scripts/ci.sh\" || exit 1" >&2
        exit 1
    fi
    hooks="$(git rev-parse --git-path hooks)"
    dest="$hooks/pre-push"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        if cmp -s "$src" "$dest"; then chmod +x "$dest"; echo "déjà installé : $dest"; exit 0; fi
        echo "REFUS : un hook pre-push existe déjà ($dest). Rien n'a été modifié." >&2
        echo "Ajoutez-y en derniere ligne : bash \"$ROOT/scripts/ci.sh\" || exit 1" >&2
        exit 1
    fi
    mkdir -p "$hooks" && cp "$src" "$dest" && chmod +x "$dest" || exit 1
    echo "hook installé : $dest"
    exit 0
}

FULL=0
[ $# -gt 1 ] && { echo "un seul argument attendu (voir --help)" >&2; exit 2; }
case "${1:-}" in
    "") ;;
    --full) FULL=1 ;;
    --install-hook) installe_hook ;;
    -h|--help) sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "option inconnue : $1 (voir --help)" >&2; exit 2 ;;
esac
for outil in python3 git timeout; do
    command -v "$outil" >/dev/null || { echo "FAIL : $outil introuvable" >&2; exit 1; }
done

# ── bac à sable : rien de la session ni de ~/.config n'est lu ou modifié ─────
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sasquatch-ci.XXXXXX")" || exit 1
mkdir -p "$TMP"/{home/.config,state,cache,data,tmp,log,leurres,pyc}
mkdir -m 700 "$TMP/run"
export PYTHONDONTWRITEBYTECODE=1

# Leurres inertes pour ce qui toucherait la vraie session : hyprsunset
# (écran), systemd-inhibit (inhibiteur réel) et surtout pkill — sans lui,
# éteindre le mode bluesun tuerait le vrai hyprsunset de la session, car
# pkill matche tout processus de ce nom, leurre ou non. Les leurres
# s'éteignent seuls après 30 s si un test les abandonne.
for leurre in hyprsunset systemd-inhibit; do
    printf '#!/usr/bin/env python3\nimport time\ntime.sleep(30)\n' > "$TMP/leurres/$leurre"
    chmod +x "$TMP/leurres/$leurre"
done
printf '#!/bin/sh\nexit 0\n' > "$TMP/leurres/pkill"
chmod +x "$TMP/leurres/pkill"

isole() {
    local -a purge=(-u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY -u DISPLAY
                    -u DBUS_SESSION_BUS_ADDRESS -u TEST_PORT -u PYTHONPATH)
    local v
    for v in $(compgen -e SASQUATCH_); do purge+=(-u "$v"); done
    env "${purge[@]}" \
        HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" XDG_RUNTIME_DIR="$TMP/run" \
        XDG_STATE_HOME="$TMP/state" XDG_CACHE_HOME="$TMP/cache" XDG_DATA_HOME="$TMP/data" \
        TMPDIR="$TMP/tmp" PATH="$TMP/leurres:$PATH" "$@"
}

NOMS=() ETATS=() DETAILS=()
note() {    # nom état détail
    NOMS+=("$1"); ETATS+=("$2"); DETAILS+=("$3")
    printf '  %-4s  %-36s %s\n' "$2" "$1" "$3"
}
journal() { printf '%s/log/%s.log' "$TMP" "$(printf '%s' "$1" | tr '/ ' '__')"; }

# Suite unittest : compte lu dans « Ran N tests » ; les ignorés sont nommés.
unittest_() {   # nom commande...
    local nom="$1" log rc n ign detail; shift
    log="$(journal "$nom")"
    isole timeout 600 "$@" -v >"$log" 2>&1; rc=$?
    n="$(sed -nE 's/^Ran ([0-9]+) tests? in .*/\1/p' "$log" | tail -1)"
    if [ "$rc" -eq 124 ]; then note "$nom" FAIL "délai dépassé (600 s)"; return; fi
    if [ "${n:-0}" -eq 0 ]; then note "$nom" FAIL "0 test découvert"; return; fi
    if [ "$rc" -ne 0 ]; then note "$nom" FAIL "$n tests — $(grep -E '^FAILED' "$log" | tail -1)"; return; fi
    detail="$n tests"
    ign="$(grep -c "skipped '" "$log")"
    [ "$ign" -gt 0 ] && detail="$detail, dont $ign ignoré(s) : $(sed -nE "s/.*skipped '(.*)'.*/\1/p" "$log" | sort -u | paste -sd ';' -)"
    note "$nom" OK "$detail"
}

# Suite « script » : il faut un code 0 ET un total non nul lu dans sa sortie.
script_() {     # nom regex_du_total fichier
    local nom="$1" motif="$2" log rc n; shift 2
    log="$(journal "$nom")"
    isole timeout 600 python3 -B "$@" >"$log" 2>&1; rc=$?
    n="$(sed -nE "s@$motif@\1@p" "$log" | tail -1)"
    if [ "$rc" -eq 124 ]; then note "$nom" FAIL "délai dépassé (600 s)"
    elif [ "$rc" -ne 0 ]; then note "$nom" FAIL "code $rc${n:+ ($n vérifications)}"
    elif [ "${n:-0}" -eq 0 ]; then note "$nom" FAIL "aucun résultat lisible (0 vérification)"
    else note "$nom" OK "$n vérifications"
    fi
}

# Fichiers suivis + nouveaux non ignorés, existants, hors archives.
fichiers() {    # motif_git exclusion_regex
    git ls-files -co --exclude-standard -- "$1" 2>/dev/null | grep -vE "$2" |
        while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done
}

statique() {
    local log n f ko=0
    log="$(journal py_compile)"
    fichiers '*.py' '(^|/)_archive/' > "$TMP/py.txt"
    n="$(wc -l < "$TMP/py.txt")"
    python3 -B - "$TMP" >"$log" 2>&1 <<'PY'
import os, py_compile, sys
tmp, ko = sys.argv[1], 0
for i, path in enumerate(open(os.path.join(tmp, "py.txt")).read().splitlines()):
    try:
        py_compile.compile(path, cfile=os.path.join(tmp, "pyc", "%d.pyc" % i), doraise=True)
    except (py_compile.PyCompileError, OSError) as exc:
        print("ERREUR", path, exc)
        ko += 1
sys.exit(1 if ko else 0)
PY
    if [ $? -ne 0 ]; then note py_compile FAIL "$(grep -c '^ERREUR' "$log") fichier(s) sur $n"
    elif [ "$n" -eq 0 ]; then note py_compile FAIL "0 fichier .py trouvé"
    else note py_compile OK "$n fichiers (_archive exclu)"; fi

    log="$(journal bash-n)"; : >"$log"; n=0
    while IFS= read -r f; do
        n=$((n + 1))
        bash -n "$f" >>"$log" 2>&1 || ko=$((ko + 1))
    done < <(fichiers '*.sh' '(^|/)(_archive|Sasquatch-Files)/'; echo scripts/hooks/pre-push)
    if [ "$ko" -gt 0 ]; then note "bash -n" FAIL "$ko fichier(s) sur $n"
    elif [ "$n" -le 1 ]; then note "bash -n" FAIL "0 fichier .sh trouvé"
    else note "bash -n" OK "$n fichiers (_archive, Sasquatch-Files exclus)"; fi
}

# Aucun test ne doit passer inaperçu : tout .py/.sh des dossiers tests/ est
# déclaré ici ; les dossiers découverts par unittest n'acceptent que test_*.py.
DECLARES=(
    cc/sidebar/tests/test_clock.py cc/sidebar/tests/test_backend.py cc/sidebar/tests/test_ui.py
    cc/sidebar/tests/run-all.sh cc/sidebar/tests/qml-load-test.sh
    cc/widgets/tests/registry-check.py cc/widgets/tests/placement-hosts.py
    cc/widgets/tests/run-all.sh cc/widgets/tests/autoplace.sh cc/widgets/tests/bugs.sh cc/widgets/tests/polish.sh
    cc/bar/tests/run-all.sh cc/bar/tests/verify-v2.sh
    subpage/tests/verify.sh
)
inventaire() {
    local f oublis=()
    while IFS= read -r f; do
        case "$f" in
            aiko/tests/*) continue ;;                                  # exclus, voir plus bas
            tests/test_*.py|cc/tests/test_*.py|settings/tests/test_*.py) continue ;;
        esac
        printf '%s\n' "${DECLARES[@]}" | grep -qxF "$f" || oublis+=("$f")
    done < <(fichiers '*' '(^|/)_archive/' | grep -E '(^|/)tests/.*\.(py|sh)$|(^|/)test_[^/]*\.py$')
    if [ ${#oublis[@]} -gt 0 ]; then note inventaire FAIL "non déclaré : ${oublis[*]}"
    else note inventaire OK "aucune suite oubliée"; fi
}

echo "Sasquatch — vérification $([ $FULL -eq 1 ] && echo complète || echo headless)"
echo
inventaire
statique
unittest_ tests           python3 -B -m unittest discover -s tests
unittest_ cc/tests        python3 -B -m unittest discover -s cc/tests
unittest_ settings/tests  python3 -B -m unittest discover -s settings/tests
unittest_ sidebar/ui      python3 -B cc/sidebar/tests/test_ui.py
script_ sidebar/clock      '^([0-9]+)/[0-9]+ groupes OK.*'        cc/sidebar/tests/test_clock.py
script_ sidebar/backend    '^([0-9]+)/[0-9]+ vérifications OK.*'  cc/sidebar/tests/test_backend.py
script_ widgets/registry   '^résolus *: *([0-9]+)/[0-9]+.*'       cc/widgets/tests/registry-check.py
# placement-hosts n'imprime pas de total : on compte ses lignes « OK ».
nom=widgets/placement; log="$(journal "$nom")"
isole timeout 600 python3 -B cc/widgets/tests/placement-hosts.py >"$log" 2>&1; rc=$?
n="$(grep -cE '^ +OK ' "$log")"
if [ "$rc" -ne 0 ]; then note "$nom" FAIL "code $rc — $(grep -cE '^ +FAIL' "$log") échec(s)"
elif [ "$n" -eq 0 ]; then note "$nom" FAIL "0 vérification lue"
else note "$nom" OK "$n vérifications"; fi

# ── machine réelle ─────────────────────────────────────────────────────────
reel() {    # script raison_si_headless
    local s="$1" log rc
    if [ $FULL -eq 0 ]; then note "$s" SKIP "$2 (--full)"; return; fi
    if ! command -v quickshell >/dev/null 2>&1; then note "$s" FAIL "quickshell introuvable"; return; fi
    if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then note "$s" FAIL "aucune session Hyprland"; return; fi
    log="$(journal "$s")"
    timeout 900 bash "$s" >"$log" 2>&1; rc=$?      # environnement RÉEL, non isolé
    if [ "$rc" -eq 124 ]; then note "$s" FAIL "délai dépassé (900 s)"
    elif [ "$rc" -ne 0 ]; then note "$s" FAIL "code $rc"
    else note "$s" OK ""; fi
}
reel cc/sidebar/tests/run-all.sh    "exige qmllint Qt6 et Quickshell"
reel cc/bar/tests/run-all.sh        "exige Quickshell et Hyprland"
reel cc/bar/tests/verify-v2.sh      "exige la barre lancée"
reel subpage/tests/verify.sh        "exige Hyprland"
reel cc/widgets/tests/run-all.sh    "exige Quickshell et le service CC"
reel cc/widgets/tests/autoplace.sh  "exige le service CC"
reel cc/widgets/tests/bugs.sh       "exige le service CC"
reel cc/widgets/tests/polish.sh     "exige Quickshell et le service CC"
note aiko/tests SKIP "exclus de cette mission (aiko intouché), y compris en --full"

# ── résumé ─────────────────────────────────────────────────────────────────
ok=0 ko=0 sk=0
for e in "${ETATS[@]}"; do
    case "$e" in OK) ok=$((ok + 1)) ;; FAIL) ko=$((ko + 1)) ;; *) sk=$((sk + 1)) ;; esac
done
echo
if [ "$ko" -gt 0 ]; then
    for i in "${!NOMS[@]}"; do
        [ "${ETATS[$i]}" = FAIL ] || continue
        log="$(journal "${NOMS[$i]}")"
        [ "${NOMS[$i]}" = "bash -n" ] && log="$(journal bash-n)"
        echo "── ${NOMS[$i]} : ${DETAILS[$i]}"
        [ -s "$log" ] && tail -n 25 "$log" | sed 's/^/   /'
    done
    echo
    echo "ÉCHEC : $ko FAIL, $ok OK, $sk SKIP — journaux conservés dans $TMP/log"
    exit 1
fi
rm -rf "$TMP"     # ne suit pas les liens symboliques posés vers le dépôt
echo "VERT : $ok OK, $sk SKIP, 0 FAIL"
