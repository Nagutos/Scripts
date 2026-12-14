#!/usr/bin/env zsh

# ==============================================================================
# Script: Encode Comparison Screenshots
# Description: Picks representative frames of a source (middle of the longest
#              shot in each slice of the video) and grabs the exact same frames
#              from the source and every encode, as PNGs ready to compare.
# Requirements: ffmpeg, ffprobe
# ==============================================================================

GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[1;34m'
CYAN='\033[1;36m'
NC='\033[0m'

show_help() {
    echo -e "${CYAN}Usage:${NC} $ZSH_ARGZERO [-n count] [-o dir] <source> [encode_1 ...]"
    echo -e "\n${BLUE}Description:${NC}"
    echo -e "  Detects scene cuts in the source, splits the video into <count> equal"
    echo -e "  slices and keeps the middle frame of the longest shot of each slice:"
    echo -e "  mid-shot frames are usually B-frames, where encodes differ the most."
    echo -e "  The same frames are taken from every file and saved as"
    echo -e "  <dir>/<frame>_<n>_<file>.png, so they sort side by side in any viewer."
    echo -e "\n${BLUE}Options:${NC}"
    echo -e "  -n count      Number of frames (default 10)"
    echo -e "  -o dir        Output folder (default: screens_<source name>)"
    echo -e "  -h, --help    Display this help message and exit"
}

count=10 out=""
# Une option sans valeur bloquerait shift 2 (boucle infinie) : on la refuse.
need_value() { [[ -n "$2" ]] || { echo -e "${RED}Error: $1 needs a value.${NC}"; exit 1; } }
while [[ "$1" == -* ]]; do
    case "$1" in
        -h|--help) show_help; exit 0 ;;
        -n) need_value "$1" "$2"; count=$2; shift 2 ;;
        -o) need_value "$1" "$2"; out=$2; shift 2 ;;
        *) echo -e "${RED}Error: unknown option '$1'.${NC}"; exit 1 ;;
    esac
done

for cmd in ffmpeg ffprobe; do
    if ! command -v $cmd &> /dev/null; then
        echo -e "${RED}Error: '$cmd' is required but not installed.${NC}"
        exit 1
    fi
done

if [[ $# -lt 1 ]]; then
    echo -e "${RED}Error: You must provide at least the source video.${NC}"
    echo -e "Run '${CYAN}$ZSH_ARGZERO --help${NC}' for more info."
    exit 1
fi
if [[ ! "$count" =~ ^[1-9][0-9]*$ ]]; then echo -e "${RED}Error: -n needs a positive number.${NC}"; exit 1; fi
for f in "$@"; do
    if [[ ! -f "$f" ]]; then echo -e "${RED}Error: File '$f' not found.${NC}"; exit 1; fi
done

src=$1
out=${out:-screens_${src:t:r}}
probe() { ffprobe -v error -select_streams v:0 -show_entries "$1" -of csv=p=0 "$src" | head -n1; }

fps=$(probe stream=r_frame_rate)
dur=$(probe format=duration)
height=$(probe stream=height)
# Même matrice YUV->RGB pour tous les fichiers (celle de la source, comme encode.sh),
# sinon une encode balisée bt709 face à une source non balisée change de couleur à tort.
case $(probe stream=color_space) in
    bt709) matrix=bt709 ;;
    bt470bg|smpte170m) matrix=bt601 ;;
    *) (( ${height:-1080} >= 720 )) && matrix=bt709 || matrix=bt601 ;;
esac
if [[ -z "$fps" || -z "$dur" || "$dur" == N/A ]]; then
    echo -e "${RED}Error: cannot read the frame rate or duration of '$src'.${NC}"; exit 1
fi

echo -e "${BLUE}>>> Detecting scene cuts in '${src:t}'...${NC}"
# Détection sur une image réduite : bien plus rapide, et suffisant pour trouver les coupes.
frames=($(ffmpeg -hide_banner -nostats -i "$src" -map 0:v:0 -an -sn \
        -vf "scale=320:-2,select='gt(scene,0.3)',metadata=print:file=-" -f null - 2>/dev/null |
    awk -v D="$dur" -v N="$count" -v R="$fps" '
        BEGIN { split(R, r, "/"); fps = r[1] / (r[2] ? r[2] : 1); c[0] = 0; n = 0 }
        /pts_time:/ { sub(/.*pts_time:/, ""); c[++n] = $1 + 0 }
        END {
            c[++n] = D
            for (k = 0; k < N; k++) {
                lo = k * D / N; hi = (k + 1) * D / N; best = -1; mid = (lo + hi) / 2
                for (i = 1; i <= n; i++) {
                    m = (c[i-1] + c[i]) / 2; len = c[i] - c[i-1]
                    if (m >= lo && m < hi && len > best) { best = len; mid = m }
                }
                f = int(mid * fps)
                if (!(f in seen)) { seen[f]; print f }
            }
        }'))
if (( ! $#frames )); then echo -e "${RED}Error: no frame selected.${NC}"; exit 1; fi

mkdir -p "$out" || exit 1
echo -e "${BLUE}>>> Frames: ${frames[*]}${NC}"
idx=0
for f in "$@"; do
    (( idx++ ))
    echo -e "${CYAN}  - ${f:t}${NC}"
    for fr in $frames; do
        # -ss avant -i est précis à l'image ; viser une demi-image avant absorbe
        # l'arrondi au ms des timestamps MKV.
        t=$(awk -v F="$fr" -v R="$fps" 'BEGIN { split(R, r, "/"); printf "%.6f", (F - 0.5) * (r[2] ? r[2] : 1) / r[1] }')
        (( fr == 0 )) && t=0
        ffmpeg -hide_banner -loglevel error -y -ss "$t" -i "$f" -map 0:v:0 -frames:v 1 \
            -vf "scale=in_color_matrix=$matrix:out_color_matrix=$matrix,format=rgb24" \
            "$out/$(printf %06d "$fr")_${idx}_${f:t:r}.png" ||
            echo -e "${RED}    Failed: frame $fr of '${f:t}'.${NC}"
    done
done
echo -e "${GREEN}>>> Done: $(( $#frames * $# )) screenshots in '$out'.${NC}"
