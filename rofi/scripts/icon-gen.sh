#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Icon & Name Generator
#  Parcourt les fichiers .desktop, génère un menu rofi
#  avec icône auto-détectée + nom mis en forme
# ─────────────────────────────────────────────────────────────
#  Utilisation :
#    ./icon-gen.sh | rofi -dmenu -show-icons -theme sasquatch.rasi
# ─────────────────────────────────────────────────────────────

ICON_THEME="${ICON_THEME:-Papirus-Dark}"

# ── Nerd Font glyphs de fallback par catégorie ────────────────
declare -A CATEGORY_ICONS=(
    ["AudioVideo"]="󰝚"
    ["Audio"]="󰕾"
    ["Video"]="󰕧"
    ["Development"]="󰅨"
    ["Education"]="󱓇"
    ["Game"]="󰮗"
    ["Graphics"]="󰋩"
    ["Network"]="󰀂"
    ["Office"]="󰈙"
    ["Science"]="󰭒"
    ["Settings"]="󰒓"
    ["System"]="󰌢"
    ["Utility"]="󰏖"
    ["FileManager"]="󰉖"
    # Pas d'entrée TerminalEmulator : un glyphe vide est indistinguable
    # d'une clé absente dans category_glyph (test -n) et produisait une
    # ligne commençant par un espace. Sans entrée, la catégorie suivante
    # (souvent System/Utility) ou le fallback s'applique.
    ["WebBrowser"]="󰖟"
    ["TextEditor"]="󰤌"
    ["Archiving"]="󰛫"
    ["Accessibility"]="󱋬"
    ["fallback"]="󰣆"   # fallback générique (clé vide = bad array subscript en bash)
)

# ── Résolution d'icône via gtk-query-settings ou find ─────────
resolve_icon() {
    local name="$1"
    [[ -z "$name" ]] && echo "" && return

    # Icon= peut être un chemin absolu (spec .desktop) ou porter déjà
    # son extension : « ${name}.png » ne matchait alors jamais rien.
    if [[ "$name" == /* ]]; then
        [[ -f "$name" ]] && echo "$name" || echo ""
        return
    fi
    name="${name%.png}"
    name="${name%.svg}"
    name="${name%.xpm}"

    # Cherche d'abord dans le thème choisi. -print -quit : s'arrêter au
    # premier match au lieu de parcourir tout Papirus à chaque app
    # (head -1 ne fermait le tuyau qu'après coup).
    local path
    path=$(find /usr/share/icons/"$ICON_THEME" \
                /usr/share/icons/hicolor \
                /usr/share/pixmaps \
                \( -name "${name}.png" -o -name "${name}.svg" \) \
                -print -quit 2>/dev/null)

    if [[ -n "$path" ]]; then
        echo "$path"
    else
        echo ""
    fi
}

# ── Mise en forme du nom (Title Case) ────────────────────────
format_name() {
    local raw="$1"
    # Supprime les [locale] entre crochets
    raw="${raw%%\[*}"
    # Title case simple
    echo "$raw" | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) substr($i,2); print}'
}

# ── Glyph de fallback selon catégorie ─────────────────────────
category_glyph() {
    # Correspondance exacte par jeton « Categories=A;B; », dans l'ordre
    # déclaré : l'ancien test en sous-chaîne sur les clés d'un tableau
    # associatif (ordre non garanti) faisait matcher Audio dans AudioVideo.
    local cats="$1" key
    local -a parts=()
    IFS=';' read -ra parts <<< "$cats"
    for key in "${parts[@]}"; do
        if [[ -n "${CATEGORY_ICONS[$key]:-}" ]]; then
            echo "${CATEGORY_ICONS[$key]}"
            return
        fi
    done
    echo "${CATEGORY_ICONS[fallback]}"
}

# ── Parcours des fichiers .desktop ────────────────────────────
parse_desktop() {
    local file="$1"

    local name icon exec categories hidden nodisplay
    name=$(grep -m1 "^Name=" "$file" | cut -d= -f2-)
    icon=$(grep -m1 "^Icon=" "$file" | cut -d= -f2-)
    exec=$(grep -m1 "^Exec=" "$file" | cut -d= -f2- | sed 's/ %[uUfF]//')
    categories=$(grep -m1 "^Categories=" "$file" | cut -d= -f2-)
    hidden=$(grep -m1 "^Hidden=" "$file" | cut -d= -f2-)
    nodisplay=$(grep -m1 "^NoDisplay=" "$file" | cut -d= -f2-)

    # Skip les entrées cachées
    [[ "$hidden" == "true" || "$nodisplay" == "true" ]] && return
    [[ -z "$name" || -z "$exec" ]] && return

    local display_name glyph icon_path
    display_name=$(format_name "$name")
    icon_path=$(resolve_icon "$icon")
    glyph=$(category_glyph "$categories")

    if [[ -n "$icon_path" ]]; then
        # Rofi dmenu avec icône fichier
        printf "%s %s\0icon\x1f%s\n" "$glyph" "$display_name" "$icon_path"
    else
        # Fallback glyph Nerd Font uniquement
        printf "%s %s\n" "$glyph" "$display_name"
    fi
}

# ── Main ──────────────────────────────────────────────────────
DESKTOP_DIRS=(
    "$HOME/.local/share/applications"
    "/usr/share/applications"
    "/usr/local/share/applications"
)

# Déduplication par ID de fichier .desktop, premier dossier gagnant :
# l'entrée user écrase celle du système (spec XDG), ex. le
# brave-browser.desktop patché par install.sh ne doit pas apparaître
# en double à côté de l'original. sort -u ne dédupliquait que les
# lignes strictement identiques.
declare -A SEEN_DESKTOP=()
for dir in "${DESKTOP_DIRS[@]}"; do
    [[ -d "$dir" ]] || continue
    for desktop_file in "$dir"/*.desktop; do
        [[ -f "$desktop_file" ]] || continue
        desktop_id="${desktop_file##*/}"
        [[ -n "${SEEN_DESKTOP[$desktop_id]:-}" ]] && continue
        SEEN_DESKTOP["$desktop_id"]=1
        parse_desktop "$desktop_file"
    done
done | sort -u
