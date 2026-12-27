#!/bin/zsh
# Builds the web version of the game into build/web.
#
#   tools/build_web.sh            build the wasm library and export the game
#   tools/build_web.sh --serve    and then serve build/web on http://localhost:8060
#
# Needs Emscripten 6.0.12 (matching Godot 4.8, set EMSDK or
# install it in ~/.local/emsdk-6.0.12), a pinned Rust nightly with rust-src and the
# wasm32-unknown-emscripten target, and the web export template pinned in
# tools/web/template.py. The script installs the Rust and template parts itself.
#
# Two results are kept in ~/.cache/phone-racer (PHONE_RACER_CACHE moves it) so that a
# new checkout doesn't repeat them: the wasm library (tools/web/build_lib.sh) and the
# imported textures of the web copy of the project, which Godot checks file by file
# and imports again where they differ. PHONE_RACER_NO_CACHE=1 does without both, and so
# does CI, which has its own caches (.github/workflows/web.yml).
set -euo pipefail
root=${0:A:h:h}
source "$root/tools/godot.sh"
editor=$(racer_godot)
version=$RACER_GODOT_VERSION.stable
store="${PHONE_RACER_CACHE:-$HOME/.cache/phone-racer}"
caching=1
[[ -n ${PHONE_RACER_NO_CACHE:-}${CI:-} ]] && caching=

# CI builds the library in its own job, or reuses one built from the same sources.
if [[ ${RACER_PREBUILT_LIBS:-} == 1 ]]; then
  [[ -f "$root/game/bin/racer_godot.wasm" ]] || { echo "RACER_PREBUILT_LIBS is set but game/bin/racer_godot.wasm is missing" >&2; exit 1; }
else
  "$root/tools/web/build_lib.sh"
fi

# The editor needs the native library to import and export.
case "$(uname -s)" in
  Darwin) native=libracer_godot.dylib ;;
  *) native=libracer_godot.so ;;
esac
[[ -f "$root/game/bin/$native" ]] || "$root/tools/build_native.sh"

out="$root/build/web"
rm -rf "$out"
mkdir -p "$out"
cd "$root/game"
"$editor" --headless --import >/dev/null 2>&1 || true
# The web build has one thread, so it plays sound effects baked here instead of
# rendering them at run time (BakedSfx). The bake is removed after the export, so a
# later export can't pick up a stale one.
baked="$root/game/audio/baked"
trap 'rm -rf "$baked"; rmdir "${baked:h}" 2>/dev/null || true' EXIT
rm -rf "$baked"
PHONE_RACER_PORT=0 "$editor" --headless --script res://tools/bake_sfx.gd 2>&1 | grep -E "bake_sfx|ERROR" || true
[[ -f "$baked/sfx_bank.res" ]] || { echo "sound effect bake failed" >&2; exit 1; }
# The web exports from a copy of game/ whose 3D textures import VRAM compressed
# (tools/web/web_textures.py); game/ and the native builds keep their imports.
# index.pck has the desktop GPU formats and index.mobile.pck the phone ones;
# shell.html loads the one the browser's GPU samples. The copy keeps its own
# import cache, seeded the first time from the last web build in any checkout, or
# from game/'s.
web_game="$root/build/web-game"
web_store="$store/web-game/$version"
# Copy-on-write where the filesystem has it, so a copy is instant and shares its blocks.
clone() {
  if [[ $(uname -s) == Darwin ]]; then
    cp -Rpc "$1" "$2" 2>/dev/null || { rm -rf "$2"; cp -Rp "$1" "$2" }
  else
    cp -a --reflink=auto "$1" "$2"
  fi
}
zmodload zsh/system
mkdir -p "$root/build"
seeded=
if [[ -n $caching && ! -d "$web_game/.godot" && -d "$web_store/current" ]]; then
  # Under a shared lock, so a build that finishes meanwhile can't swap it halfway, and
  # through a temporary name, so that a half-made copy can't look like a finished one.
  part="$root/build/.web-game.$$"
  if zsystem flock -r -t 60 -f store_lock "$web_store/lock"; then
    if clone "$web_store/current" "$part"; then
      rm -rf "$web_game"
      mv "$part" "$web_game"
      seeded=1
      echo "web project's imports copied from the last web build"
    else
      rm -rf "$part"
    fi
    zsystem flock -u $store_lock
  fi
fi
if [[ ! -d "$web_game/.godot" && -d "$root/game/.godot" ]]; then
  mkdir -p "$web_game"
  cp -a "$root/game/.godot" "$web_game/.godot"
  seeded=1
fi
python3 "$root/tools/web/web_textures.py" "$root/game" "$web_game"
python3 "$root/tools/web/web_cars.py" "$web_game"
# Exports with the engine pinned in tools/web/template.py, downloaded the first time.
python3 "$root/tools/web/template.py" "$web_game"
# The big files get content-hashed names so the page's service worker (game/web/sw.js)
# can keep them until they change (tools/web/hash_names.py). The library's name is
# in the pack, so it is renamed before the export, the rest after.
python3 "$root/tools/web/hash_names.py" lib "$web_game"
cd "$web_game"
# CI restores the copy's imports from a cache (tools/import_cache.py).
[[ ${RACER_IMPORT_CACHE:-} != 1 ]] || python3 "$root/tools/import_cache.py" prune "$web_game"
# Godot compares a file's content only if its time differs from the one in the cache, to
# the second. Checkouts made together share times, so give the files of a newly seeded
# copy a new one.
[[ -z $seeded ]] || find . -path ./.godot -prune -o -type f -exec touch {} +
"$editor" --headless --import > "$out.import.log" 2>&1 || true
[[ ${RACER_IMPORT_CACHE:-} != 1 ]] || python3 "$root/tools/import_cache.py" record "$web_game"
"$editor" --headless --script "$root/tools/web/bake_start.gd"
# Don't let a failed Godot script leave a previous export's list in use.
rm -f "$out.models.json"
"$editor" --headless --script "$root/tools/web/model_deps.gd" -- "$out.models.json"
"$editor" --headless --export-release Web "$out/index.html" > "$out.log" 2>&1 || true
"$editor" --headless --export-pack "Web mobile" "$out/index.mobile.pck" >> "$out.log" 2>&1 || true
grep -E "ERROR|SCRIPT ERROR" "$out.log" | head -20 || true
[[ -f "$out/index.pck" && -f "$out/index.mobile.pck" ]] || { echo "export failed, see $out.log" >&2; exit 1; }
python3 "$root/tools/web/template.py" --check "$out"
# Godot compresses scenes and meshes in 4 KiB zstd blocks, which neither compress
# well nor gzip on the way; recompress each as one block (tools/web/reblock_pack.py).
python3 "$root/tools/web/reblock_pack.py" "$out"/index{,.mobile}.pck
# The page starts with a core pack and fetches the rest while the track builds
# (tools/web/packs.json): split both packs, and check nothing left in the core refers
# to a file that moved.
python3 "$root/tools/web/split_pck.py" --models "$out.models.json" "$root/tools/web/packs.json" "$out"/index{,.mobile}.pck
"$editor" --headless --script "$root/tools/web/pack_check.gd" -- "$out/index.pck.split.json" 2>&1 | grep -E "^pack_check|^  " \
  || { echo "pack check failed" >&2; exit 1; }
# Keep the web project's imports for the next checkout's first build. Only .godot and the
# .import files: the sync tells files apart by size and time, which could mistake another
# checkout's source for this one's. If another build holds the lock, it keeps its own.
if [[ -n $caching ]]; then
  mkdir -p "$web_store"
  : >> "$web_store/lock"
  if zsystem flock -t 0 -f store_lock "$web_store/lock" 2>/dev/null; then
    rm -rf "$web_store"/{new,old}
    if clone "$web_game" "$web_store/new" \
      && find "$web_store/new" -path "$web_store/new/.godot" -prune -o -type f ! -name '*.import' -exec rm -f {} +; then
      [[ -d "$web_store/current" ]] && mv "$web_store/current" "$web_store/old"
      mv "$web_store/new" "$web_store/current"
    fi
    rm -rf "$web_store"/{new,old}
    zsystem flock -u $store_lock
  fi
fi
mkdir -p "$out/fonts"
cp "$root/game/ui/fonts/"{RoadsterDisplay,InterTight,JetBrainsMono}.ttf "$out/fonts/"
cp "$root/art/env/brand/roadster_side.png" "$out/roadster.png"
# Adjust the exported loader before its content hash is calculated.
python3 "$root/tools/web/pack_handoff.py" "$out/index.js"
# This also writes config.js, which names the mobile pack and the pairing server
# the phone link uses (web/signal; ?signal= overrides it).
python3 "$root/tools/web/hash_names.py" finish "$out" "${PHONE_RACER_SIGNAL:-}"
cp "$root/game/web/sw.js" "$root/game/web/manifest.webmanifest" "$out/"
"$editor" --headless --script "$root/tools/web/web_icons.gd" -- "$root/game/icon_ios.png" "$out" > /dev/null 2>&1 || true
[[ -f "$out/icon-512.png" ]] || { echo "web icons failed" >&2; exit 1; }
du -sh "$out"/*

if [[ ${1:-} == --serve ]]; then
  exec python3 "$root/tools/web/serve.py" "$out" 8060
fi
