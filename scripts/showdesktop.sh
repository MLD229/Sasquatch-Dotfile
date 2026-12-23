#!/usr/bin/env bash
# showdesktop.sh — « libérer le workspace » : cache toutes les fenêtres (toggle).
#
# Premier appel : chaque fenêtre mappée est déplacée SILENCIEUSEMENT vers un
# espace spécial (`special:desk`) ; le workspace courant devient donc vide et
# l'on voit le fond d'écran + les widgets. Le plan de retour (adresse →
# workspace d'origine) est écrit dans $XDG_RUNTIME_DIR.
#
# Second appel : chaque fenêtre revient exactement dans son workspace d'origine.
#
# Ne touche pas aux fenêtres déjà dans un espace spécial, ni aux scratchpads :
# elles ne sont pas comptées et donc pas déplacées.
#
# Appelé par : Super+X et le coin supérieur gauche (scripts/hotcorner.sh).
set -uo pipefail

STATE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/sasquatch-showdesktop.json"
SPECIAL="desk"

# Sérialise Super+X et le coin chaud : deux appels simultanés liraient le même
# état et se marcheraient dessus (masquage + restauration entrelacés).
exec 9>"${STATE}.lock"
flock -w 10 9 || exit 1

if [ -f "$STATE" ]; then
    # ── Restauration ──────────────────────────────────────────────────────
    if python3 - "$STATE" <<'PY'
import json, re, subprocess, sys, os
ADDR_RE = re.compile(r"^0x[0-9a-fA-F]+$")
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        state = json.load(f)
    if not isinstance(state, dict) or not isinstance(state.get("windows"), list):
        raise ValueError("structure inattendue (dict + liste windows attendus)")
except Exception as e:
    # État corrompu : le mettre de côté (plan préservé pour inspection)
    # au lieu de le supprimer en silence avec les fenêtres cachées.
    aside = sys.argv[1] + ".corrupt"
    os.replace(sys.argv[1], aside)
    print(f"showdesktop: état illisible ({e}), mis de côté dans {aside}")
    sys.exit(1)
back, missing, failed = 0, 0, 0
for win in state["windows"]:
    if not isinstance(win, dict):
        continue
    addr, ws = win.get("address"), win.get("workspace")
    # Adresse/workspace validés AVANT interpolation dans le Lua de hyprctl
    # eval : un état bricolé/corrompu ne doit pas injecter de code Lua, et
    # un ws non entier plantait la restauration en traceback à chaque appel.
    if not isinstance(addr, str) or not ADDR_RE.match(addr):
        continue
    if isinstance(ws, bool) or not isinstance(ws, int) or ws < 1:
        continue
    # La fenêtre peut avoir été fermée entre-temps : le dispatcher répond
    # alors une erreur, qu'on ignore sans bruit.
    # 0.57 : plus de `hyprctl dispatch movetoworkspacesilent` — dispatcher Lua
    # window.move + sélecteur address:. `follow = false` = l'écran ne suit PAS
    # la fenêtre (c'est le sens de « silent » ; l'option `silent` n'existe plus
    # en 0.57, elle serait ignorée en silence).
    try:
        r = subprocess.run(["hyprctl", "eval",
                            'hl.dispatch(hl.dsp.window.move({window = "address:%s", '
                            'workspace = %d, follow = false}))' % (addr, ws)],
                           capture_output=True, text=True, timeout=5)
    except Exception:
        failed += 1  # hyprctl absent/timeout : pas une fenêtre disparue
        continue
    if r.returncode == 0 and "ok" in r.stdout.lower():
        back += 1
    else:
        missing += 1
print(f"showdesktop: {back} fenêtre(s) restaurée(s), {missing} disparue(s), {failed} échec(s) hyprctl")
# Aucune restauration et que des échecs hyprctl : garder le plan (le shell
# ne supprime l'état que si ce script sort en 0), le prochain appel réessaiera
# au lieu de perdre les fenêtres cachées dans special:desk.
if back == 0 and failed:
    sys.exit(1)
PY
    then
        rm -f "$STATE"
        exit 0
    fi
    # Échec de restauration : garder l'état, le prochain appel réessaiera.
    exit 1
fi

# ── Masquage ──────────────────────────────────────────────────────────────
python3 - "$STATE" "$SPECIAL" <<'PY'
import json, os, re, subprocess, sys

state_path, special = sys.argv[1], sys.argv[2]
try:
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5)
    clients = json.loads(out.stdout)
    if not isinstance(clients, list):
        raise ValueError("clients non-liste")
except Exception:
    print("showdesktop: hyprctl illisible")
    sys.exit(1)

plan = []
for c in clients:
    if not isinstance(c, dict) or not c.get("mapped", True):
        continue
    ws = c.get("workspace", {}) or {}
    if not isinstance(ws, dict):
        continue
    ws_id = ws.get("id", 0)
    if isinstance(ws_id, bool) or not isinstance(ws_id, int) or ws_id < 1:
        continue                     # espace spécial (<0) ou id inattendu
    addr = c.get("address")
    if not isinstance(addr, str) or not re.match(r"^0x[0-9a-fA-F]+$", addr):
        continue
    plan.append({"address": addr, "workspace": ws_id})

if not plan:
    print("showdesktop: aucune fenêtre à cacher")
    sys.exit(0)

# Plan écrit AVANT de déplacer : un crash en plein masquage laisse un plan de
# retour complet (restaurer une fenêtre non déplacée = la remettre où elle est).
tmp = state_path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump({"windows": plan}, f)
os.replace(tmp, state_path)  # atomique : jamais de plan à moitié écrit

moved = 0
for win in plan:
    # follow = false : on cache les fenêtres sans que l'écran ne bascule sur
    # special:desk (sinon le « bureau vide » ne serait jamais affiché).
    try:
        r = subprocess.run(["hyprctl", "eval",
                            'hl.dispatch(hl.dsp.window.move({window = "address:%s", '
                            'workspace = "special:%s", follow = false}))' % (win["address"], special)],
                           capture_output=True, text=True, timeout=5)
    except Exception:
        continue
    if r.returncode == 0 and "ok" in r.stdout.lower():
        moved += 1

if not moved:
    os.unlink(state_path)
    print("showdesktop: aucun déplacement n'a abouti")
    sys.exit(1)
print(f"showdesktop: {moved} fenêtre(s) cachée(s) — rappelle pour restaurer")
PY
