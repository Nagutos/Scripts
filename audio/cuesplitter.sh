#!/usr/bin/env zsh

# ==============================================================================
# Script: FLAC Cue Splitter
# Description: Splits FLAC audio files using associated .cue sheets.
#              Supports recursive subdirectory scanning.
# Requirements: ffcuesplitter
# ==============================================================================

# Colors for output
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[1;34m'
CYAN='\033[1;36m'
GRAY='\033[0;37m'
NC='\033[0m'

# ==============================================================================
# Help Menu
# ==============================================================================
show_help() {
    echo -e "${CYAN}Usage:${NC} $ZSH_ARGZERO [OPTIONS] [DIRECTORY...]"
    echo -e "\n${BLUE}Description:${NC}"
    echo -e "  Splits FLAC audio files into individual tracks using .cue sheets."
    echo -e "  Automatically navigates into subdirectories to ensure relative"
    echo -e "  paths inside .cue files resolve correctly."
    echo -e "  The original FLAC and CUE files are deleted after a successful split."
    echo -e "  Existing tracks are never overwritten: on a name clash, the new tracks"
    echo -e "  stay in <cue>_tracks.XXXXXX/ and the run exits with code 1."
    echo -e "\n${BLUE}Options:${NC}"
    echo -e "  -h, --help    Display this help message and exit"
    echo -e "\n${BLUE}Examples:${NC}"
    echo -e "  $ZSH_ARGZERO               (Scans current directory and all subdirectories)"
    echo -e "  $ZSH_ARGZERO ./MyMusic/    (Scans a specific directory recursively)"
}

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    show_help
    exit 0
fi

# ==============================================================================
# Dependency Check
# ==============================================================================
if ! command -v ffcuesplitter &> /dev/null; then
    echo -e "${RED}Error: 'ffcuesplitter' is not installed or not in PATH.${NC}"
    exit 1
fi

# ==============================================================================
# Main Processing Loop
# ==============================================================================
# If no arguments are passed, use the current directory (".")
search_dirs=("$@")
if [[ ${#search_dirs[@]} -eq 0 ]]; then
    search_dirs=(".")
fi

echo -e "${BLUE}>>> Starting CUE scanning...${NC}"
cues_found=0
failed=0

for dir in "${search_dirs[@]}"; do
    if [[ ! -d "$dir" ]]; then
        echo -e "${RED}Warning: '$dir' is not a valid directory. Skipping...${NC}"
        continue
    fi

    # Zsh trick: **/ recurses, (N) prevents error if empty, (.) ensures it's a file.
    # [cC][uU][eE] : .cue et .CUE (rips anciens), comme ffcuesplitter.
    for cue_path in "$dir"/**/*.[cC][uU][eE](N.); do
        ((cues_found++))
        
        # Extract directory and filename from path
        cue_dir="${cue_path:h}"
        cue_file="${cue_path:t}"

        echo -e "\n${CYAN}Processing:${NC} $cue_path"

        # Enter the directory of the .cue file to resolve relative audio paths safely.
        # Skip this file if we cannot enter the directory (avoids running in the wrong place).
        if ! pushd "$cue_dir" > /dev/null; then
            echo -e "  ${RED}[!] Cannot access directory:${NC} $cue_dir"
            failed=1
            continue
        fi

        # Découpe dans un dossier neuf et vide : ffcuesplitter n'y trouve aucune piste
        # existante, donc ni question ni écrasement (deux disques avec un « 02 - Outro »
        # perdaient sinon une piste). Sans -ce : l'encodage du .cue est détecté.
        out=$(mktemp -d "${cue_file:r}_tracks.XXXXXX") || { failed=1; popd > /dev/null; continue; }
        ffcuesplitter -i "$cue_file" -f flac -o "$out" -del
        log="$out/${cue_file:r}.ffcuesplitter.log"

        # ffcuesplitter renvoie 0 même en cas d'erreur ; -del ne supprime le .cue
        # qu'après un découpage complet : sa présence signale l'échec.
        if [[ -e "$cue_file" ]]; then
            echo -e "  ${RED}[!] Failed to split (originals kept):${NC} $cue_file"
            [[ -f "$log" ]] && mv -n "$log" .
            rm -rf "$out"
            failed=1
        else
            # mv -n n'écrase jamais : une piste déjà présente reste dans $out.
            for track in "$out"/*.flac(N); do mv -n "$track" .; done
            left=("$out"/*.flac(N))
            if (( ${#left} )); then
                echo -e "  ${RED}[!] Name conflict, tracks kept in:${NC} $cue_dir/$out"
                printf '      %s\n' "${left[@]:t}"
                failed=1
            else
                # Aucun souci : le log ne sert plus.
                rm -f "$log"
                rmdir "$out"
                echo -e "  ${GREEN}[+] Successfully split & cleaned:${NC} $cue_dir"
            fi
        fi

        # Return to the original directory before the next loop iteration
        popd > /dev/null
    done
done

# Final recap
if [[ $cues_found -eq 0 ]]; then
     echo -e "\n${GRAY}[-] No .cue files found in the specified directories.${NC}"
else
     echo -e "\n${GREEN}Finished processing $cues_found .cue file(s).${NC}"
fi
exit $failed
