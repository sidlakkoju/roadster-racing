#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
if [[ -n "${BLENDER:-}" ]]; then
  blender=$BLENDER
elif [[ -x /Applications/Blender.app/Contents/MacOS/Blender ]]; then
  blender=/Applications/Blender.app/Contents/MacOS/Blender
else
  blender=blender
fi
models="$root/controller/PhoneRacer/Models"
stage="$root/controller/build/phone_export"
godot_out="$stage/godot"
usdz_out="$stage/models"
log="$stage/export.log"
tools="$root/tools/phone_assets"

rm -rf "$stage"
mkdir -p "$godot_out" "$usdz_out"
: > "$log"

convert() {
  "$blender" -b --factory-startup --python-exit-code 1 -P "$tools/glb_to_usdz.py" -- "$@" >> "$log" 2>&1 || {
    echo "Blender conversion failed for $1 (see $log)" >&2
    exit 1
  }
  grep PHONE_ASSET "$log" | tail -1
}

source "$root/tools/godot.sh"
godot_bin=$(racer_godot)
echo "Exporting cars, tracks and catalog from Godot"
(cd "$root/game" && PHONE_RACER_PLAIN_CARS=1 OUT="$godot_out" "$godot_bin" --headless --path . --script res://tools/export_phone_assets.gd >> "$log" 2>&1) || {
  echo "Godot export failed (see $log)" >&2
  exit 1
}
if grep -q "SCRIPT ERROR" "$log" || [[ ! -f "$godot_out/catalog.json" ]] || [[ -z "$(print -l "$godot_out"/track_*.glb(N))" ]]; then
  echo "Godot export produced errors or no tracks (see $log)" >&2
  exit 1
fi

for glb in "$godot_out"/car_*.glb; do
  convert "$glb" "$usdz_out/${glb:t:r}.usdz" --max-tris 100000000
done

for glb in "$godot_out"/track_*.glb(N); do
  name=${glb:t:r}
  convert "$glb" "$usdz_out/$name.usdz" --max-tris 160000 --min-object-tris 2000 --sharp-angle 50
done

cp "$godot_out/catalog.json" "$usdz_out/catalog.json"

mkdir -p "$models"
rsync -a --delete --exclude .stamp "$usdz_out/" "$models/"
touch "$models/.stamp"
du -sh "$models"
echo "phone models written to controller/PhoneRacer/Models"
