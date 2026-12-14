# 🎬 Video Scripts

This folder contains utilities for processing and analyzing video files.

## 📜 Available Scripts

### 1. `MKVExtract.sh`
An interactive batch tool to extract tracks (Audio, Subtitles) and attachments (Fonts) from `.mkv` files.
* **Key Feature:** Automatically detects audio delay using `ffprobe` and appends the delay value to the extracted filename.
* **Filtering:** Allows targeting specific languages (e.g., `jpn`, `eng`, `fre`, `etc...`).
* **Usage:** Run the script from inside the folder containing the `.mkv` files.

### 2. `Keyframes.sh`
Generates keyframe log files (`<video>_keyframes.log`, written next to each video) for one or multiple videos using `scxvid` and `ffmpeg`. Exits with code 1 if any video failed.
* **Key Feature:** Supports batch processing with error handling.
* **Configuration:** The `scxvid` binary is auto-detected from `PATH`. Otherwise set it explicitly:
  `SCXVID=/path/to/scxvid ./Keyframes.sh *.mp4`
* **Usage:**
  * Single file: `./Keyframes.sh my_video.mp4`
  * Multiple files: `./Keyframes.sh video1.mp4 video2.mkv`
  * Wildcards: `./Keyframes.sh *.mp4`

### 3. `encode.sh`
A flexible video/audio encoder wrapping custom `x265`/`x264` builds, `SvtAv1EncApp` (AV1) and `ffmpeg`.
* **Inputs:** Standard media files or VapourSynth scripts (`.vpy`, piped through `vspipe`).
* **Configuration:** Encoder paths default to `~/Softwares/...` and can be overridden via the
  `X265_PATH` / `X264_PATH` / `SVTAV1_PATH` environment variables.
* **Usage:**
  * x265 video: `./encode.sh -v input.mkv`
  * x264 video (animation profile): `./encode.sh -V input.mkv`
  * AV1 video (SVT-AV1 animation profile, 10-bit, muxed to `input_av1_muxed.mkv`): `./encode.sh -1 input.mkv`
  * Override CRF / preset / add raw encoder options: `./encode.sh -1 -q 24 -p 6 -x "--film-grain 8" input.mkv`
    (`-q` / `-p` / `-x` need a single video encoder per run: each encoder has its own scale and options)
  * Colour tags (BT.709 or BT.601 PAL/NTSC) follow the source's tag, or its height when untagged.
  * Audio Opus / FLAC: `./encode.sh -a input.mkv` / `./encode.sh -A input.mkv`
  * Every run ends with an automatic `mkvmerge` mux: each encoded video gets all encoded audio
    (`./encode.sh -va input.mkv` → `input_x265_muxed.mkv`); audio-only runs give `input_muxed.mka`.
    Intermediate files (`.mkv` / `.ivf` / `.opus` / `.flac`) are kept.
  * Adding an encoder: write `encode_<name>`, then register it in the encoder table at the top of the script — muxing follows.
  * Short options combine freely: `./encode.sh -av input.mkv`, `./encode.sh -vV1a input.mkv`
  * Several files at once: `./encode.sh -v ep01.mkv ep02.mkv`
  * `.vpy` scripts carry no audio: audio options are skipped for them.
  * Full options: `./encode.sh --help`

### 4. `mpv-SideBySide.sh`
Plays several videos in a grid inside a single, perfectly synchronized MPV instance.
* **Key Feature:** 2 to N videos in a grid (2 = side-by-side, 3-4 = 2x2...), all in sync; each tile burns in the first text subtitle track (ASS/SRT) of its own file.
* **Limits:** subtitles cannot be toggled (burned in), image subs (PGS) are skipped, audio comes from video 1.
* **Usage:** `./mpv-SideBySide.sh video_1.mkv video_2.mkv [video_3.mkv ...]`

### 5. `Screenshots.sh`
Grabs the same frames from a source and its encodes, as PNGs, for quality comparisons.
* **Key Feature:** frames chosen automatically: the video is split into N slices and the middle of the longest shot of each slice is kept (mid-shot = B-frames, where encodes differ most). Frame-accurate, same YUV→RGB matrix for every file.
* **Output:** `screens_<source>/<frame>_<n>_<file>.png`, sorted side by side in any image viewer.
* **Usage:** `./Screenshots.sh [-n 10] [-o dir] source.mkv encode_1.mkv [encode_2.mkv ...]`

### 6. `MKVCleaner.sh`
Removes audio / subtitle tracks from `.mkv` files without re-encoding (mkvmerge remux), file by file.
* **Selectors:** keep or drop by language (`fr` = `fre` = `fra`), track name or codec (regex), or track ID; also default flags, attachments, chapters, tags.
* **Safety:** `-l` lists tracks, `-n` simulates, `-b` keeps the original as `.bak`, `-o dir` writes elsewhere.
* **Usage:** `./MKVCleaner.sh . -l` then e.g. `./MKVCleaner.sh . --keep-audio-lang jpn --keep-sub-lang fre -n`. Full options: `./MKVCleaner.sh --help`

## 📦 Required Dependencies
* `mkvtoolnix` (mkvmerge, mkvextract) — for `MKVExtract.sh`, `MKVCleaner.sh` and `encode.sh`
* `ffmpeg` / `ffprobe` — most scripts
* `jq` — for `MKVExtract.sh` and `MKVCleaner.sh`
* `scxvid` — for `Keyframes.sh` *(set the `SCXVID` env var if not in `PATH`)*
* `x265` / `x264` / `SvtAv1EncApp` / `vspipe` — for `encode.sh`
* `mpv` — for `mpv-SideBySide.sh`
