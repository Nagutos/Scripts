#!/usr/bin/env bash
# Tests de bout en bout sur de petits fichiers générés (quelques secondes).
# Usage : tests/run.sh      Dépendances : ffmpeg, mkvtoolnix, jq, SvtAv1EncApp, 7z
# Optionnels (tests ignorés s'ils manquent) : x264/x265 aMod de DJATOM et scxvid,
# aux chemins par défaut des scripts ou via X265_PATH / X264_PATH / SCXVID.

set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cd "$W" || exit 1
fails=0
check() {  # check "<description>" <commande...>
    local name=$1; shift
    if "$@"; then echo "ok   - $name"; else echo "FAIL - $name"; fails=$((fails + 1)); fi
}
skip() { echo "skip - $1"; }
color() { ffprobe -v error -select_streams v:0 -show_entries stream=color_space -of csv=p=0 "$1"; }
tracks() { mkvmerge -J "$1" | jq -c '[.tracks[] | .type + ":" + (.properties.language // "und")]'; }

# Source : vidéo 320x240 non balisée, audio jpn (aac) + fre (aac), sous-titre eng.
printf '1\n00:00:00,000 --> 00:00:01,000\nhi\n' > s.srt
ffmpeg -loglevel error -f lavfi -i testsrc2=s=320x240:r=24:d=1 -f lavfi -i sine=d=1 -f lavfi -i sine=d=1 -i s.srt \
    -map 0 -map 1 -map 2 -map 3 -c:v libx264 -c:a aac -c:s srt \
    -metadata:s:a:0 language=jpn -metadata:s:a:1 language=fre -metadata:s:s:0 language=eng src.mkv || exit 1
ffmpeg -loglevel error -f lavfi -i testsrc2=s=320x240:r=24:d=1 -c:v libx264 -colorspace bt709 -color_primaries bt709 -color_trc bt709 hd.mkv

# --- encode.sh ---------------------------------------------------------------
E="$ROOT/video/encode.sh"
X265="${X265_PATH:-$HOME/Softwares/x265-aMod-Djatom}"
X264="${X264_PATH:-$HOME/Softwares/x264-aMod-Djatom}"

$E -1a -p 12 src.mkv >/dev/null 2>&1
check "encode -1a : AV1 + Opus muxés" [ "$(mkvmerge -J src_av1_muxed.mkv | jq -c '[.tracks[].codec]')" = '["AV1","Opus"]' ]
check "encode -1 : source 240p non balisée -> AV1 BT.601 NTSC" [ "$(color src_av1_muxed.mkv)" = smpte170m ]
$E -A src.mkv >/dev/null 2>&1
check "encode -A : audio seul en .mka" [ -f src_muxed.mka ]

# preset ultrafast : on teste le câblage, pas la qualité.
if [[ -x "$X265" ]]; then
    $E -va -p ultrafast src.mkv >/dev/null 2>&1
    check "encode -va : x265 + Opus muxés" [ "$(mkvmerge -J src_x265_muxed.mkv | jq -c '[.tracks[].codec]')" = '["HEVC/H.265/MPEG-H","Opus"]' ]
    check "encode -v : x265 10 bits" [ "$(ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 src_x265_muxed.mkv)" = yuv420p10le ]
    check "encode -v : source 240p non balisée -> BT.601 NTSC" [ "$(color src_x265_muxed.mkv)" = smpte170m ]
    $E -v -p ultrafast hd.mkv >/dev/null 2>&1
    check "encode -v : source balisée bt709 -> BT.709" [ "$(color hd_x265_muxed.mkv)" = bt709 ]
else
    skip "x265 introuvable ($X265)"
fi
if [[ -x "$X264" ]]; then
    $E -V -p ultrafast src.mkv >/dev/null 2>&1
    check "encode -V : x264 10 bits, BT.601 NTSC" [ "$(ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt,color_space -of csv=p=0 src_x264_muxed.mkv)" = "yuv420p10le,smpte170m" ]
else
    skip "x264 introuvable ($X264)"
fi

$E -v1 -p 2 src.mkv >/dev/null 2>&1
check "encode -v1 -p 2 : refusé (échelles de preset différentes)" [ $? -eq 1 ]
$E -v1 -x "--film-grain 8" src.mkv >/dev/null 2>&1
check "encode -v1 -x : refusé (options propres à un encodeur)" [ $? -eq 1 ]

# --- MKVCleaner.sh -----------------------------------------------------------
C="$ROOT/video/MKVCleaner.sh"
mkdir -p a b && cp src.mkv a/x.mkv && cp src.mkv b/x.mkv

$C a/x.mkv --keep-audio-lang jpn -y -o out1 >/dev/null 2>&1
check "cleaner --keep-audio-lang jpn" [ "$(tracks out1/x.mkv)" = '["video:und","audio:jpn","subtitles:eng"]' ]

$C a/x.mkv --keep-sub-name '(full' -y >/dev/null 2>&1; rc=$?
check "cleaner : regex invalide refusée, fichier intact" [ $rc -ne 0 -a "$(tracks a/x.mkv)" = "$(tracks src.mkv)" ]

$C a/x.mkv --no-subs -b -y >/dev/null 2>&1
$C a/x.mkv --drop-audio-lang fre -b -y >/dev/null 2>&1; rc=$?
check "cleaner -b : un .bak existant n'est jamais écrasé" [ $rc -eq 1 -a "$(tracks a/x.mkv.bak)" = "$(tracks src.mkv)" ]

$C a b -r --drop-audio-lang fre -y -o out2 >/dev/null 2>&1; rc=$?
check "cleaner -r -o : deux x.mkv -> le second est refusé" [ $rc -eq 1 -a -f out2/x.mkv ]

defaults() { mkvmerge -J "$1" | jq -c '[.tracks[].properties.default_track]'; }
cp src.mkv dflt.mkv
$C dflt.mkv --default-audio ger -y >/dev/null 2>&1
check "cleaner --default-audio absente : drapeaux intacts" [ "$(defaults dflt.mkv)" = "$(defaults src.mkv)" ]

cp src.mkv tags.mkv
$C tags.mkv --drop-tags -y >/dev/null 2>&1; ino=$(stat -c %i tags.mkv)
$C tags.mkv --drop-tags -y >/dev/null 2>&1
check "cleaner --drop-tags : 2e passage sans réécriture" [ "$(stat -c %i tags.mkv)" = "$ino" -a "$(mkvmerge -J tags.mkv | jq '[(.global_tags + .track_tags)[].num_entries] | add // 0')" = 0 ]

mkdir tmpl && cp src.mkv tmpl/ep.mkv && echo partiel > tmpl/.ep.mkv.remux.123.tmp.mkv
$C tmpl --drop-audio-lang fre -y >/dev/null 2>&1
check "cleaner : temporaire de remux orphelin ignoré" [ $? -eq 0 ]

mkdir up && cp src.mkv up/X.MKV
$C up --drop-audio-lang fre -y >/dev/null 2>&1
check "cleaner : extension .MKV en majuscules traitée" [ "$(tracks up/X.MKV)" = '["video:und","audio:jpn","subtitles:eng"]' ]

# --- MKVExtract.sh -----------------------------------------------------------
mkdir ex && cp src.mkv ex/ && (cd ex && printf 'y\nn\nn\njpn\n' | "$ROOT/video/MKVExtract.sh" >/dev/null 2>&1)
# Le nom peut porter un _DELAY_ (décalage de l'encodeur AAC) : on vérifie langue et extension.
check "extract : audio jpn seul, en .aac" [ "$(cd ex && ls *.aac 2>/dev/null | wc -l)" -eq 1 -a -n "$(cd ex && ls src_1_no_name_jpn*.aac 2>/dev/null)" ]

# Deux pistes jpn sans nom, même codec : un fichier chacune (l'ID dans le nom).
mkdir ex2 && ffmpeg -loglevel error -f lavfi -i testsrc2=s=160x120:r=24:d=1 -f lavfi -i sine=d=1 -f lavfi -i sine=f=880:d=1 \
    -map 0 -map 1 -map 2 -c:v libx264 -c:a aac -metadata:s:a:0 language=jpn -metadata:s:a:1 language=jpn ex2/d.mkv
(cd ex2 && printf 'y\nn\nn\n\n' | "$ROOT/video/MKVExtract.sh" >/dev/null 2>&1)
check "extract : deux pistes homonymes -> deux fichiers" [ "$(cd ex2 && ls *.aac | wc -l)" -eq 2 ]

# --- Keyframes.sh ------------------------------------------------------------
SCX="${SCXVID:-$(command -v scxvid 2>/dev/null || echo "$HOME/Softwares/SCXvid-standalone/scxvid")}"
if [[ -x "$SCX" ]]; then
    mkdir -p k1 k2 && cp src.mkv k1/ep.mkv && cp hd.mkv k2/ep.mkv
    SCXVID="$SCX" "$ROOT/video/Keyframes.sh" k1/ep.mkv k2/ep.mkv absent.mkv >/dev/null 2>&1; rc=$?
    check "keyframes : un log à côté de chaque vidéo" [ -s k1/ep_keyframes.log -a -s k2/ep_keyframes.log ]
    check "keyframes : code 1 si un fichier manque" [ $rc -eq 1 ]
else
    skip "scxvid introuvable ($SCX)"
fi

# --- mpv-SideBySide.sh -------------------------------------------------------
if command -v mpv >/dev/null; then
    # Faux mpv : capture une image au lieu d'ouvrir une fenêtre. mpv ne quitte pas
    # seul avec --lavfi-complex, d'où le timeout.
    mkdir -p sbs/bin sbs/out && cp src.mkv "sbs/it's a, [x].mkv"
    printf '#!/bin/sh\nexec %s "$@" --pause=no --frames=1 --vo=image --vo-image-outdir=%s --ao=null\n' \
        "$(command -v mpv)" "$W/sbs/out" > sbs/bin/mpv && chmod +x sbs/bin/mpv
    PATH="$W/sbs/bin:$PATH" timeout 10 "$ROOT/video/mpv-SideBySide.sh" "sbs/it's a, [x].mkv" hd.mkv src.mkv >/dev/null 2>&1
    check "side-by-side : 3 vidéos (sous-titres, nom spécial) -> grille 2x2" \
        [ "$(ffprobe -v error -show_entries stream=width,height -of csv=p=0 sbs/out/00000001.jpg 2>/dev/null)" = 640,480 ]
    # Couverture jointe à la vidéo 1 : la tuile 2 doit rester la vidéo 2 (mires), pas la couverture rouge.
    rm -f sbs/out/*
    ffmpeg -loglevel error -f lavfi -i color=red:s=64x64 -frames:v 1 cover.jpg
    ffmpeg -loglevel error -f lavfi -i smptebars=s=320x240:r=24:d=1 -c:v libx264 bars.mkv
    mkvmerge -q -o cov.mkv --attachment-mime-type image/jpeg --attach-file cover.jpg hd.mkv
    PATH="$W/sbs/bin:$PATH" timeout 10 "$ROOT/video/mpv-SideBySide.sh" cov.mkv bars.mkv >/dev/null 2>&1
    rgb=$(ffmpeg -loglevel error -i sbs/out/00000001.jpg -vf "crop=320:240:320:0,scale=1:1" -f rawvideo -pix_fmt rgb24 - | od -An -tu1 |
        awk '{ print ($1 > 200 && $2 < 40 && $3 < 40) ? "rouge" : "autre" }')
    check "side-by-side : couverture jointe ignorée (tuile 2 = vidéo 2)" [ "$rgb" = autre ]
else
    skip "mpv introuvable"
fi

# --- Screenshots.sh ----------------------------------------------------------
# 3 plans (coupes à 1 s et 2 s) ; un remux doit donner exactement les mêmes images.
ffmpeg -loglevel error -f lavfi -i testsrc2=s=320x240:r=24:d=1 -f lavfi -i smptebars=s=320x240:r=24:d=1 -f lavfi -i mandelbrot=s=320x240:r=24 \
    -filter_complex "[2]trim=duration=1,setpts=PTS-STARTPTS[m];[0][1][m]concat=n=3" -c:v libx264 cuts.mkv
ffmpeg -loglevel error -i cuts.mkv -c copy cuts_remux.mkv
"$ROOT/video/Screenshots.sh" -n 3 -o shots cuts.mkv cuts_remux.mkv >/dev/null 2>&1
check "screenshots : milieu de chaque plan (images 12, 36, 60)" [ "$(ls shots | grep -c _1_)" = 3 -a -f shots/000012_1_cuts.png -a -f shots/000036_2_cuts_remux.png -a -f shots/000060_1_cuts.png ]
check "screenshots : source et remux identiques à l'image près" cmp -s shots/000036_1_cuts.png shots/000036_2_cuts_remux.png

timeout 5 "$ROOT/video/Screenshots.sh" -n >/dev/null 2>&1; rc=$?
check "screenshots -n sans valeur : refusé (pas de boucle infinie)" [ $rc -eq 1 ]

# --- cbr_to_cbz.sh -----------------------------------------------------------
cp "$ROOT/README.md" p1.txt && 7z a -tzip b.cbr p1.txt >/dev/null
"$ROOT/comics/cbr_to_cbz.sh" b.cbr >/dev/null 2>&1
check "cbr_to_cbz : .cbz créé, aucun .part restant" [ -f b.cbz -a ! -e b.cbz.part ]
"$ROOT/comics/cbr_to_cbz.sh" absent.cbr >/dev/null 2>&1
check "cbr_to_cbz : code 1 si un fichier manque" [ $? -eq 1 ]

# --- cuesplitter.sh ----------------------------------------------------------
# Le script supprime les originaux (-del) : vérifier qu'ils ne partent qu'après un découpage réussi.
if command -v ffcuesplitter >/dev/null; then
    cue='FILE "album.flac" WAVE\n  TRACK 01 AUDIO\n    TITLE "Un"\n    INDEX 01 00:00:00\n  TRACK 02 AUDIO\n    TITLE "Deux"\n    INDEX 01 00:01:00\n'
    mkdir -p cue/ok cue/bad
    ffmpeg -loglevel error -f lavfi -i sine=d=2 cue/ok/album.flac
    printf "$cue" > cue/ok/album.cue
    echo "pas du flac" > cue/bad/album.flac; printf "$cue" > cue/bad/album.cue
    "$ROOT/audio/cuesplitter.sh" cue/ok >/dev/null 2>&1
    # Rien d'autre que les 2 pistes : originaux, log et dossier de travail supprimés.
    check "cuesplitter : 2 pistes, originaux et log supprimés" [ "$(ls -A cue/ok | wc -l)" -eq 2 -a "$(ls cue/ok/*.flac | wc -l)" -eq 2 ]
    "$ROOT/audio/cuesplitter.sh" cue/bad >/dev/null 2>&1; rc=$?
    check "cuesplitter : échec -> code 1, originaux conservés" [ $rc -eq 1 -a -f cue/bad/album.flac -a -f cue/bad/album.cue ]

    # Deux disques dans un dossier, même « 02 - Outro » : aucune piste perdue ni écrasée.
    mkdir -p cue/multi
    ffmpeg -loglevel error -f lavfi -i sine=f=300:d=2 cue/multi/d1.flac
    ffmpeg -loglevel error -f lavfi -i sine=f=600:d=2 cue/multi/d2.flac
    printf "${cue//album/d1}" | sed 's/"Un"/"Intro"/; s/"Deux"/"Outro"/' > cue/multi/d1.cue
    printf "${cue//album/d2}" | sed 's/"Un"/"Prelude"/; s/"Deux"/"Outro"/' > cue/multi/d2.cue
    "$ROOT/audio/cuesplitter.sh" cue/multi </dev/null >/dev/null 2>&1; rc=$?
    outros=(cue/multi/"02 - Outro.flac" cue/multi/d2_tracks.*/"02 - Outro.flac")
    cmp -s "${outros[0]}" "${outros[1]}" 2>/dev/null && same=oui || same=non
    check "cuesplitter : conflit de nom -> code 1, les 4 pistes conservées" \
        [ $rc -eq 1 -a "$(find cue/multi -name '*.flac' | wc -l)" -eq 4 -a -f "${outros[0]}" -a -f "${outros[1]}" -a $same = non ]

    mkdir -p cue/upper && ffmpeg -loglevel error -f lavfi -i sine=d=2 cue/upper/album.flac && printf "$cue" > cue/upper/ALBUM.CUE
    "$ROOT/audio/cuesplitter.sh" cue/upper >/dev/null 2>&1
    check "cuesplitter : extension .CUE en majuscules traitée" [ ! -e cue/upper/ALBUM.CUE -a "$(ls cue/upper/*.flac | wc -l)" -eq 2 ]
else
    skip "ffcuesplitter introuvable"
fi

echo; ((fails == 0)) && echo "Tous les tests passent." || echo "$fails échec(s)."
exit $((fails > 0))
