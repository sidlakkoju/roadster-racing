#!/bin/zsh
set -euo pipefail
root=${0:A:h:h:h}
mode=${1:-debug}
preset=${2:-iOS}
template="$root/tools/ios/template.py"
export PHONE_RACER_CACHE=${${PHONE_RACER_CACHE:-$HOME/.cache/phone-racer}:a}
"$template"
if [[ $preset == iOS ]]; then
  GODOT_IOS=$("$template" --editor)
fi
source "$root/tools/ios/engine.sh"
# Both libraries embed the Metal source. Ignore Cargo's generated files
# when checking whether the user changed the inputs to either build.
native_build_stale() {
  local stamp=$1
  [[ ! -f "$stamp" ]] || [[ -n "$(find "$root/sim" -path "$root/sim/target" -prune -o -type f \
    \( -name '*.rs' -o -name '*.m' -o -name '*.metal' -o -name Cargo.toml -o -name Cargo.lock \) \
    -newer "$stamp" -print -quit)" ]]
}
if native_build_stale "$root/game/bin/libracer_godot.ios.xcframework/Info.plist"; then
  "$root/tools/ios/build_native.sh"
fi
# The host library also generates the stock circuit packaged for the device.
if native_build_stale "$root/game/bin/libracer_godot.dylib"; then
  "$root/tools/build_native.sh"
fi
out="$root/build/ios"
[[ $preset == "iOS Simulator" ]] && out="$root/build/ios-sim"
mkdir -p "$out"
cd "$root/game"
"$editor" --headless --import >/dev/null 2>&1 || true
log="$out/export.log"
if [[ $preset == "iOS Simulator" ]]; then
  renderer=(--headless)
else
  renderer=(--rendering-driver metal --rendering-method mobile)
  # Use the same Metal resource tracking when baking and running the app.
  export GODOT_MTL_SYNC_MODE=none
  if ! xcrun --no-cache --sdk iphoneos metal --version >/dev/null 2>&1; then
    echo "Xcode's Metal toolchain for iOS is missing, so the shaders can't be baked. Install it with: xcodebuild -downloadComponent MetalToolchain" >&2
    exit 1
  fi
fi
saved=$(mktemp -d)
cp project.godot export_presets.cfg "$saved/"
baked=""
cleanup() {
  cp "$saved"/* "$root/game/"
  rm -rf "$saved"
  if [[ -n "$baked" ]]; then
    rm -rf "$baked"
  fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
"$template" --use "$root/game" "$preset" "$editor"
if [[ $preset == "iOS Simulator" ]]; then
  # The iOS view selects its framebuffer from the packed project setting,
  # independently of the renderer selected by godot_cmdline in Info.plist.
  # Only the simulator pack needs GLES. The exit trap restores the project.
  awk '
    /^renderer\/rendering_method\.mobile=/ { next }
    { print }
    /^\[rendering\]$/ { print "renderer/rendering_method.mobile=\"gl_compatibility\"" }
  ' "$saved/project.godot" > project.godot
elif [[ $preset == "iOS" ]]; then
  # A fresh directory ensures we never package geometry from an older build.
  mkdir "$root/game/baked_start"
  baked="$root/game/baked_start"
  PHONE_RACER_PORT=0 "$editor" --headless --script "$root/tools/web/bake_start.gd" -- --ios
fi
if ! "$editor" $renderer --export-$mode "$preset" "$out/PhoneRacerGame.xcodeproj" >"$log" 2>&1 || grep -q "ERROR: Project export" "$log"; then
  grep -E "ERROR|error" "$log" >&2 || tail -20 "$log" >&2
  echo "export failed; full log in ${log#$root/}" >&2
  exit 1
fi
# Restore the editor settings before inspecting generated files. A missing
# framework can raise a zsh glob error that bypasses the EXIT trap.
cleanup
trap - EXIT HUP INT TERM
[[ -d "$out/PhoneRacerGame.xcodeproj" ]] || { echo "export failed; full log in ${log#$root/}" >&2; exit 1; }
"$template" --check "$mode" "$out"
if [[ $preset == iOS ]]; then
  # Godot generates this translation unit for app-specific C++ code.
  # A launch scheme environment variable wouldn't reach TestFlight.
  startup="$out/PhoneRacerGame/dummy.cpp"
  if [[ ! -f "$startup" ]] || ! grep -q 'dummy.cpp in Sources' "$out/PhoneRacerGame.xcodeproj/project.pbxproj"; then
    echo "Missing iOS startup source for Metal hazard tracking" >&2
    exit 1
  fi
  cat "$root/tools/ios/metal_sync.cpp" >> "$startup"
fi
# Godot writes its iOS 15 default into both generated plists, even
# though the app and the two native slices target iOS 17.
xcframework="$out/PhoneRacerGame/dylibs/bin/libracer_godot.ios.xcframework"
for plist in "$xcframework"/ios-arm64*/libracer_godot.framework/Info.plist; do
  plutil -replace MinimumOSVersion -string 17.0 "$plist"
  # The Rust library calls stat, which each framework has to declare itself.
  cp "$root/tools/ios/libracer_godot.xcprivacy" "${plist:h}/PrivacyInfo.xcprivacy"
done
if [[ $preset == iOS ]]; then
  fully_baked=true
  if grep -q "Metal shader baking limited to SPIR-V\|disabling shader baking" "$log"; then
    fully_baked=false
  fi
  "$root/tools/ios/check_shaders.py" "$out/PhoneRacerGame.pck" || fully_baked=false
  if [[ $fully_baked == false ]]; then
    rm -rf "$root/game/.godot/exported"
    if [[ $mode == release ]]; then
      echo "error: Metal shaders were not fully baked, so this release export can't ship; see ${log#$root/}" >&2
      exit 1
    fi
    echo "warning: Metal shaders were not fully baked; see ${log#$root/}" >&2
  fi
  if [[ $mode == release ]]; then
    # Recompress before Xcode signs the app. The garage has to decompress
    # the first block just to read a model's dependencies, so cap it at 64 KiB.
    if command -v zstd >/dev/null || python3 -c 'from compression import zstd' 2>/dev/null; then
      python3 "$root/tools/web/reblock_pack.py" --block-size 65536 "$out/PhoneRacerGame.pck"
    else
      echo "warning: keeping the original iOS game pack. Install zstd or use Python 3.14+ for a smaller app." >&2
    fi
  fi
fi
echo "Xcode project exported to ${out#$root/}/PhoneRacerGame.xcodeproj"
