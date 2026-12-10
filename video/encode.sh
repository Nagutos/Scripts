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

# --- ENCODEURS ---
# Ajouter un encodeur : une fonction encode_<nom> <entrée> <sortie>, son suffixe de
# sortie dans enc_suffix, son nom dans video_encoders ou audio_encoders, sa lettre
# dans short_flags et sa ligne dans show_help. Le mux le prend en charge tout seul.
video_encoders=(x265 x264 av1)
audio_encoders=(opus flac)
typeset -A enc_suffix=( x265 _x265.mkv  x264 _x264.mkv  av1 _av1.ivf  opus .opus  flac .flac )
typeset -A short_flags=( v x265  V x264  1 av1  a opus  A flac )
typeset -A enc_selected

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
encode_x265() {
    local input=$1 output=$2
    echo -e "${BLUE}>>> Encoding Video (x265):${NC} $input"
    source_y4m "$input" | "$X265_PATH" --y4m --preset "${preset:-veryslow}" --crf "${crf:-17}" \
        --colorprim bt709 --transfer bt709 --colormatrix bt709 --aq-mode 3 --aq-strength 0.8 \
        --psy-rd 1.20 --psy-rdoq 0.10 --output-depth 10 ${=extra_args} -o "$output" -
}

# Pas de --fps : le flux y4m porte déjà la cadence de la source.
encode_x264() {
    local input=$1 output=$2
    echo -e "${BLUE}>>> Encoding Video (x264):${NC} $input"
    source_y4m "$input" | "$X264_PATH" --y4m --tune animation --preset "${preset:-veryslow}" --crf "${crf:-17}" \
        --colorprim bt709 --transfer bt709 --colormatrix bt709 --aq-mode 3 --aq-strength 0.8 \
        --psy-rd 0.90:0.15 --output-depth 10 ${=extra_args} -o "$output" -
}

# SVT-AV1 sort un flux IVF brut (muxé ensuite en .mkv par mux_tracks).
# La profondeur (10 bits) est lue dans l'en-tête y4m.
# Profil "animation" (pas de --tune animation dans SVT-AV1) :
#   variance-boost : plus de bits pour les aplats et dégradés (contre le banding)
#   enable-qm      : matrices de quantification, garde le détail fin
#   tf-strength 1  : filtrage temporel léger, évite le bavage des contours
#   sharpness 1    : favorise des traits nets
encode_av1() {
    local input=$1 output=$2
    echo -e "${BLUE}>>> Encoding Video (AV1 SVT):${NC} $input"
    source_y4m "$input" -pix_fmt yuv420p10le | "$SVTAV1_PATH" -i - --preset "${preset:-3}" --crf "${crf:-22}" \
        --tune 0 --enable-variance-boost 1 --variance-boost-strength 2 --variance-octile 6 \
        --enable-qm 1 --qm-min 8 --tf-strength 1 --sharpness 1 \
        --color-primaries 1 --transfer-characteristics 1 --matrix-coefficients 1 \
        ${=extra_args} -b "$output"
}

encode_opus() {
    local input=$1 output=$2
    echo -e "${CYAN}>>> Encoding Audio (Opus 192k):${NC} $input"
    ffmpeg -i "$input" -map 0:a:0 -c:a libopus -b:a 192k "$output" -y
}

encode_flac() {
    local input=$1 output=$2
    echo -e "${CYAN}>>> Encoding Audio (FLAC Lossless):${NC} $input"
    ffmpeg -i "$input" -map 0:a:0 -c:a flac "$output" -y
}

# Mux des pistes encodées dans <sortie>. mkvmerge renvoie 1 pour de simples
# avertissements : seul 2 est un échec.
mux_tracks() {
    local output=$1; shift
    echo -e "${GREEN}>>> Muxing:${NC} $output"
    mkvmerge -q -o "$output" "$@"
    (( $? < 2 ))
}

# --- PARSEUR DE COMMANDES ---

show_help() {
    echo -e "${BLUE}Usage:${NC} enco [options] <fichier_ou_script.vpy> [fichier2 ...]"
    echo -e "\n${CYAN}Options Vidéo:${NC}"
    echo "  -v, --x265    Encoder en x265 (Profil Djatom)            défaut : veryslow / crf 17"
    echo "  -V, --x264    Encoder en x264 (Profil Djatom Animation)  défaut : veryslow / crf 17"
    echo "  -1, --av1     Encoder en AV1 (SVT-AV1 Animation, .ivf)   défaut : preset 3 / crf 22"
    echo -e "\n${CYAN}Options Audio:${NC}"
    echo "  -a, --opus    Encoder l'audio en Opus"
    echo "  -A, --flac    Encoder l'audio en FLAC"
    echo -e "\n${CYAN}Réglages (s'appliquent aux encodeurs vidéo choisis):${NC}"
    echo "  -q, --crf N        Remplace le CRF par défaut"
    echo "  -p, --preset P     Remplace le preset par défaut"
    echo "  -x, --extra \"...\"  Options brutes ajoutées à la ligne de l'encodeur"
    echo -e "\n${CYAN}Mux:${NC} toujours fait après l'encodage. Chaque vidéo encodée est muxée"
    echo "  avec tout l'audio encodé dans <fichier>_<encodeur>_muxed.mkv ; sans vidéo,"
    echo "  l'audio encodé est muxé dans <fichier>_muxed.mka."
    echo -e "\n${CYAN}Combinaisons:${NC} les options courtes se cumulent (-av, -1a, -vV1A...)"
    echo "  Ex: enco -1a -q 24 -x \"--film-grain 8\" ep01.mkv"
    echo -e "\n${CYAN}Note:${NC} un script .vpy ne contient pas d'audio : les options audio"
    echo "  sont ignorées pour ces fichiers."
}

# Initialisation des variables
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
        -q|--crf)    need_value "$1" "$2"; crf=$2; shift ;;
        -p|--preset) need_value "$1" "$2"; preset=$2; shift ;;
        -x|--extra)  need_value "$1" "$2"; extra_args=$2; shift ;;
        -h|--help) show_help; exit 0 ;;
        --*)
            if (( ${+enc_suffix[${1#--}]} )); then
                enc_selected[${1#--}]=true
            else
                echo -e "${RED}Option non reconnue : $1${NC}"; exit 1
            fi ;;
        # Options courtes cumulées : -av1A = -a -v -1 -A
        -?*)
            for flag in ${(s::)1#-}; do
                if (( ${+short_flags[$flag]} )); then
                    enc_selected[${short_flags[$flag]}]=true
                else
                    echo -e "${RED}Option non reconnue : -$flag (dans $1)${NC}"; exit 1
                fi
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
if (( ${#enc_selected} == 0 )); then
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
if [[ -n "${enc_selected[x265]}" && ! -x "$X265_PATH" ]]; then
    echo -e "${RED}Erreur : encodeur x265 introuvable : '$X265_PATH'${NC}"
    exit 1
fi
if [[ -n "${enc_selected[x264]}" && ! -x "$X264_PATH" ]]; then
    echo -e "${RED}Erreur : encodeur x264 introuvable : '$X264_PATH'${NC}"
    exit 1
fi

if [[ -n "${enc_selected[av1]}" ]] && ! command -v "$SVTAV1_PATH" &> /dev/null; then
    echo -e "${RED}Erreur : encodeur SVT-AV1 introuvable : '$SVTAV1_PATH'${NC}"
    exit 1
fi
if ! command -v mkvmerge &> /dev/null; then
    echo -e "${RED}Erreur : 'mkvmerge' (mkvtoolnix) est requis pour le mux.${NC}"
    exit 1
fi

# Exécution des tâches : on continue en cas d'échec et on fait le bilan à la fin.
failures=()

run_task() {
    local label=$1; shift
    if ! "$@"; then
        echo -e "${RED}[!] Échec : $label${NC}"
        failures+=("$label")
        return 1
    fi
}

for file in "${files[@]}"; do
    # Sorties réussies de ce fichier, à muxer ensemble ensuite.
    videos=()
    audios=()
    for enc in "${video_encoders[@]}"; do
        out="${file:r}${enc_suffix[$enc]}"
        [[ -n "${enc_selected[$enc]}" ]] && run_task "$enc — $file" encode_$enc "$file" "$out" && videos+=("$out")
    done

    for enc in "${audio_encoders[@]}"; do
        [[ -z "${enc_selected[$enc]}" ]] && continue
        if [[ "${file:e}" == "vpy" ]]; then
            echo -e "${RED}[-] $enc ignoré pour '$file' : un script .vpy ne contient pas d'audio.${NC}"
            continue
        fi
        out="${file:r}${enc_suffix[$enc]}"
        run_task "$enc — $file" encode_$enc "$file" "$out" && audios+=("$out")
    done

    for video in "${videos[@]}"; do
        run_task "Mux — $video" mux_tracks "${video:r}_muxed.mkv" "$video" "${audios[@]}"
    done
    if (( ${#videos} == 0 && ${#audios} > 0 )); then
        run_task "Mux — $file" mux_tracks "${file:r}_muxed.mka" "${audios[@]}"
    fi
done

if [[ ${#failures[@]} -gt 0 ]]; then
    echo -e "\n${RED}Terminé avec ${#failures[@]} échec(s) :${NC}"
    printf '  - %s\n' "${failures[@]}"
    exit 1
fi

echo -e "\n${GREEN}Terminé !${NC}"
