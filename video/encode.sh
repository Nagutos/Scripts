#!/usr/bin/env zsh

# Échoue le pipeline si vspipe/ffmpeg plante en amont (pas seulement l'encodeur).
set -o pipefail

# --- CONFIGURATION DES CHEMINS ---
# Surchargeables via l'environnement : X265_PATH=/chemin/x265 ./encode.sh ...
# (idem X264_PATH, SVTAV1_PATH)
X265_PATH="${X265_PATH:-$HOME/Softwares/x265-aMod-Djatom}"
X264_PATH="${X264_PATH:-$HOME/Softwares/x264-aMod-Djatom}"
SVTAV1_PATH="${SVTAV1_PATH:-SvtAv1EncApp}"

# --- COULEURS ---
GREEN='\033[0;32m'
BLUE='\033[1;34m'
CYAN='\033[1;36m'
RED='\033[0;31m'
NC='\033[0m'

# --- FONCTIONS D'ENCODAGE ---

# Envoie la source en y4m sur stdout. Arguments en plus = options ffmpeg de sortie
# (ignorées pour un .vpy : c'est le script qui fixe le format).
source_y4m() {
    local input=$1; shift
    if [[ "${input:e}" == "vpy" ]]; then
        vspipe -c y4m "$input" -
    else
        ffmpeg -i "$input" -loglevel error -map 0:v:0 "$@" -f yuv4mpegpipe -strict -1 -
    fi
}

# ${=extra_args} : découpe la chaîne --extra en arguments séparés (zsh).
encode_video_x265() {
    local input=$1
    local output="${input:r}_x265.mkv"
    echo -e "${BLUE}>>> Encoding Video (x265):${NC} $input"
    source_y4m "$input" | "$X265_PATH" --y4m --preset "${preset:-veryslow}" --crf "${crf:-17}" \
        --colorprim bt709 --transfer bt709 --colormatrix bt709 --aq-mode 3 --aq-strength 0.8 \
        --psy-rd 1.20 --psy-rdoq 0.10 --output-depth 10 ${=extra_args} -o "$output" -
}

# Pas de --fps : le flux y4m porte déjà la cadence de la source.
encode_video_x264() {
    local input=$1
    local output="${input:r}_x264.mkv"
    echo -e "${BLUE}>>> Encoding Video (x264):${NC} $input"
    source_y4m "$input" | "$X264_PATH" --y4m --tune animation --preset "${preset:-veryslow}" --crf "${crf:-17}" \
        --colorprim bt709 --transfer bt709 --colormatrix bt709 --aq-mode 3 --aq-strength 0.8 \
        --psy-rd 0.90:0.15 --output-depth 10 ${=extra_args} -o "$output" -
}

# SVT-AV1 sort un flux IVF brut (à muxer ensuite avec mkvmerge).
# La profondeur (10 bits) est lue dans l'en-tête y4m.
# Profil "animation" (pas de --tune animation dans SVT-AV1) :
#   variance-boost : plus de bits pour les aplats et dégradés (contre le banding)
#   enable-qm      : matrices de quantification, garde le détail fin
#   tf-strength 1  : filtrage temporel léger, évite le bavage des contours
#   sharpness 1    : favorise des traits nets
encode_video_av1() {
    local input=$1
    local output="${input:r}_av1.ivf"
    echo -e "${BLUE}>>> Encoding Video (AV1 SVT):${NC} $input"
    source_y4m "$input" -pix_fmt yuv420p10le | "$SVTAV1_PATH" -i - --preset "${preset:-4}" --crf "${crf:-22}" \
        --tune 0 --enable-variance-boost 1 --variance-boost-strength 2 --variance-octile 6 \
        --enable-qm 1 --qm-min 8 --tf-strength 1 --sharpness 1 \
        --color-primaries 1 --transfer-characteristics 1 --matrix-coefficients 1 \
        ${=extra_args} -b "$output"
}

encode_audio_opus() {
    local input=$1
    local output="${input:r}.opus"
    echo -e "${CYAN}>>> Encoding Audio (Opus 192k):${NC} $input"
    ffmpeg -i "$input" -map 0:a:0 -c:a libopus -b:a 192k "$output" -y
}

encode_audio_flac() {
    local input=$1
    local output="${input:r}.flac"
    echo -e "${CYAN}>>> Encoding Audio (FLAC Lossless):${NC} $input"
    ffmpeg -i "$input" -map 0:a:0 -c:a flac "$output" -y
}

# --- PARSEUR DE COMMANDES ---

show_help() {
    echo -e "${BLUE}Usage:${NC} enco [options] <fichier_ou_script.vpy> [fichier2 ...]"
    echo -e "\n${CYAN}Options Vidéo:${NC}"
    echo "  -v, --x265    Encoder en x265 (Profil Djatom)            défaut : veryslow / crf 17"
    echo "  -V, --x264    Encoder en x264 (Profil Djatom Animation)  défaut : veryslow / crf 17"
    echo "  -1, --av1     Encoder en AV1 (SVT-AV1 Animation, .ivf)   défaut : preset 4 / crf 22"
    echo -e "\n${CYAN}Options Audio:${NC}"
    echo "  -a, --opus    Encoder l'audio en Opus"
    echo "  -A, --flac    Encoder l'audio en FLAC"
    echo -e "\n${CYAN}Réglages (s'appliquent aux encodeurs vidéo choisis):${NC}"
    echo "  -q, --crf N        Remplace le CRF par défaut"
    echo "  -p, --preset P     Remplace le preset par défaut"
    echo "  -x, --extra \"...\"  Options brutes ajoutées à la ligne de l'encodeur"
    echo -e "\n${CYAN}Combinaisons:${NC} les options courtes se cumulent (-av, -1a, -vV1A...)"
    echo "  Ex: enco -1a -q 24 -x \"--film-grain 8\" ep01.mkv"
    echo -e "\n${CYAN}Note:${NC} un script .vpy ne contient pas d'audio : les options audio"
    echo "  sont ignorées pour ces fichiers."
}

# Initialisation des variables
do_x265=false
do_x264=false
do_av1=false
do_opus=false
do_flac=false
crf=""
preset=""
extra_args=""
files=()

# Lit la valeur d'une option ; refuse une valeur absente.
need_value() {
    if [[ -z "$2" ]]; then
        echo -e "${RED}L'option $1 attend une valeur.${NC}"; exit 1
    fi
}

# Analyse des arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --x265) do_x265=true ;;
        --x264) do_x264=true ;;
        --av1)  do_av1=true ;;
        --opus) do_opus=true ;;
        --flac) do_flac=true ;;
        -q|--crf)    need_value "$1" "$2"; crf=$2; shift ;;
        -p|--preset) need_value "$1" "$2"; preset=$2; shift ;;
        -x|--extra)  need_value "$1" "$2"; extra_args=$2; shift ;;
        -h|--help) show_help; exit 0 ;;
        --*) echo -e "${RED}Option non reconnue : $1${NC}"; exit 1 ;;
        # Options courtes cumulées : -av1A = -a -v -1 -A
        -?*)
            for flag in ${(s::)1#-}; do
                case "$flag" in
                    v) do_x265=true ;;
                    V) do_x264=true ;;
                    1) do_av1=true ;;
                    a) do_opus=true ;;
                    A) do_flac=true ;;
                    *) echo -e "${RED}Option non reconnue : -$flag (dans $1)${NC}"; exit 1 ;;
                esac
            done ;;
        *) files+=("$1") ;;
    esac
    shift # Passe à l'argument suivant
done

# Vérification finale
if [[ ${#files[@]} -eq 0 ]]; then
    echo -e "${RED}Erreur : Aucun fichier spécifié.${NC}"
    show_help
    exit 1
fi

for file in "${files[@]}"; do
    if [[ ! -f "$file" ]]; then
        echo -e "${RED}Erreur : Le fichier '$file' n'existe pas.${NC}"
        exit 1
    fi
done

# Au moins une opération doit être demandée
if [[ "$do_x265" != true && "$do_x264" != true && "$do_av1" != true && "$do_opus" != true && "$do_flac" != true ]]; then
    echo -e "${RED}Erreur : Aucune opération sélectionnée (vidéo et/ou audio).${NC}"
    show_help
    exit 1
fi

# --- Vérification des dépendances selon les opérations demandées ---
has_vpy=false
has_media=false
for file in "${files[@]}"; do
    [[ "${file:e}" == "vpy" ]] && has_vpy=true || has_media=true
done

if [[ "$has_vpy" == true ]] && ! command -v vspipe &> /dev/null; then
    echo -e "${RED}Erreur : 'vspipe' (VapourSynth) est requis pour les scripts .vpy.${NC}"
    exit 1
fi
if [[ "$has_media" == true ]] && ! command -v ffmpeg &> /dev/null; then
    echo -e "${RED}Erreur : 'ffmpeg' est requis mais n'est pas installé.${NC}"
    exit 1
fi
if [[ "$do_x265" == true && ! -x "$X265_PATH" ]]; then
    echo -e "${RED}Erreur : encodeur x265 introuvable : '$X265_PATH'${NC}"
    exit 1
fi
if [[ "$do_x264" == true && ! -x "$X264_PATH" ]]; then
    echo -e "${RED}Erreur : encodeur x264 introuvable : '$X264_PATH'${NC}"
    exit 1
fi

if [[ "$do_av1" == true ]] && ! command -v "$SVTAV1_PATH" &> /dev/null; then
    echo -e "${RED}Erreur : encodeur SVT-AV1 introuvable : '$SVTAV1_PATH'${NC}"
    exit 1
fi

# Exécution des tâches : on continue en cas d'échec et on fait le bilan à la fin.
failures=()

run_task() {
    local label=$1; shift
    if ! "$@"; then
        echo -e "${RED}[!] Échec : $label${NC}"
        failures+=("$label")
    fi
}

for file in "${files[@]}"; do
    [[ "$do_x265" == true ]] && run_task "x265 — $file" encode_video_x265 "$file"
    [[ "$do_x264" == true ]] && run_task "x264 — $file" encode_video_x264 "$file"
    [[ "$do_av1" == true ]] && run_task "AV1 — $file" encode_video_av1 "$file"

    if [[ "$do_opus" == true || "$do_flac" == true ]] && [[ "${file:e}" == "vpy" ]]; then
        echo -e "${RED}[-] Audio ignoré pour '$file' : un script .vpy ne contient pas d'audio.${NC}"
        continue
    fi
    [[ "$do_opus" == true ]] && run_task "Opus — $file" encode_audio_opus "$file"
    [[ "$do_flac" == true ]] && run_task "FLAC — $file" encode_audio_flac "$file"
done

if [[ ${#failures[@]} -gt 0 ]]; then
    echo -e "\n${RED}Terminé avec ${#failures[@]} échec(s) :${NC}"
    printf '  - %s\n' "${failures[@]}"
    exit 1
fi

echo -e "\n${GREEN}Terminé !${NC}"
