#!/usr/bin/env zsh

# ==============================================================================
# Script: MPV Side-by-Side Comparator
# Description: Plays N videos in a synced grid inside one MPV instance,
#              each tile with its own subtitles burned in.
# Requirements: mpv, ffprobe
# ==============================================================================

GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[1;34m'
CYAN='\033[1;36m'
NC='\033[0m'

show_help() {
    echo -e "${CYAN}Usage:${NC} $ZSH_ARGZERO <video_1> <video_2> [video_3 ...]"
    echo -e "\n${BLUE}Description:${NC}"
    echo -e "  Launches MPV to compare 2 or more videos in a grid (2 = side-by-side,"
    echo -e "  3-4 = 2x2, 5-6 = 3x2...). Play, pause and seeking are perfectly"
    echo -e "  synchronized because all videos share the same playback engine."
    echo -e "  Each tile shows the first text subtitle track (ASS/SRT...) of its"
    echo -e "  own file. Videos are fitted to the size of video 1. Audio: video 1."
    echo -e "\n${BLUE}Options:${NC}"
    echo -e "  -h, --help    Display this help message and exit"
}

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    show_help
    exit 0
fi

for cmd in mpv ffprobe; do
    if ! command -v $cmd &> /dev/null; then
        echo -e "${RED}Error: '$cmd' is required but not installed.${NC}"
        exit 1
    fi
done

if [[ $# -lt 2 ]]; then
    echo -e "${RED}Error: You must provide at least two video files.${NC}"
    echo -e "Run '${CYAN}$ZSH_ARGZERO --help${NC}' for more info."
    exit 1
fi

for f in "$@"; do
    if [[ ! -f "$f" ]]; then echo -e "${RED}Error: File '$f' not found.${NC}"; exit 1; fi
done

probe() { ffprobe -v error -select_streams "$1" -show_entries "stream=$2" -of csv=p=0 "$3" | head -n1; }

# Taille de référence = vidéo 1 ; les autres y sont ajustées (ratio conservé, bandes noires).
W=$(probe v:0 width "$1"); H=$(probe v:0 height "$1")
if [[ -z "$W" || -z "$H" ]]; then echo -e "${RED}Error: cannot read the size of '$1'.${NC}"; exit 1; fi

n=$#
cols=1; while (( cols * cols < n )); do (( cols++ )); done
rows=$(( (n + cols - 1) / cols ))

# Le filtre subtitles prend un chemin dans le graphe : des liens au nom neutre
# évitent d'échapper les ' : , [ ] des vrais noms de fichiers.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

echo -e "${BLUE}>>> Launching ${n}-video comparison (${cols}x${rows} grid)...${NC}"
graph="" stack="" layout=""
# mpv numérote les pistes vidéo de tous les fichiers à la suite, couvertures jointes
# comprises : la vidéo du fichier i est la 1re de son bloc, pas forcément [vid$i].
vid=1
for i in {1..$n}; do
    f="${@[$i]}"
    chain="scale=${W}:${H}:force_original_aspect_ratio=decrease,pad=${W}:${H}:-1:-1,setsar=1"
    # shortcut: seule la 1re piste de sous-titres est lue, et ignorée si c'est une image (PGS/VobSub) ; ajouter un choix de piste si besoin.
    sub="none"
    case $(probe s:0 codec_name "$f") in
        ass|ssa|subrip|srt|webvtt|mov_text|text)
            ln -s "${f:A}" "$tmp/$i.${f:e}"
            # Rendu à la résolution d'origine, avant le redimensionnement.
            chain="subtitles=filename=$tmp/$i.${f:e}:si=0,$chain"
            sub="burned" ;;
        "") ;;
        *) sub="image subs, not supported" ;;
    esac
    graph+="[vid${vid}]${chain}[v${i}];"
    (( vid += $(ffprobe -v error -select_streams v -show_entries stream=index -of csv=p=0 "$f" | wc -l) ))
    stack+="[v${i}]"
    layout+="$(( (i - 1) % cols * W ))_$(( (i - 1) / cols * H ))|"
    echo -e "  ${CYAN}[$i]${NC} ${f:t}  (subs: $sub)"
done
graph+="${stack}xstack=inputs=${n}:layout=${layout%|}:fill=black[vo]"

echo -e "\n${GREEN}Tip: Use SPACE to pause and '.' or ',' to go frame-by-frame on all videos simultaneously!${NC}"

ext=()
for f in "${@[2,-1]}"; do ext+=(--external-file="$f"); done

# --sid=no : mpv ne superpose pas en plus les sous-titres de la vidéo 1 sur toute la grille.
# --pause permet de lancer MPV en pause pour avoir le temps de s'installer.
mpv "$1" "${ext[@]}" --lavfi-complex="$graph" --sid=no --pause > /dev/null
