#!/bin/zsh
# Build one merged app in isolation. Only --upload sends it to TestFlight,
# where internal testers get it and external groups can use it after Beta App Review.
set -euo pipefail
umask 077
if [[ $# -lt 2 || $# -gt 3 || ( $# -eq 3 && "$3" != --upload ) || ( "$1" != game && "$1" != controller ) ]]; then
  echo "usage: $0 game|controller <merge-commit> [--upload]" >&2
  exit 2
fi
target=$1
root=${0:A:h:h:h}
cd "$root"
git fetch origin main
commit=$(git rev-parse --verify --end-of-options "$2^{commit}")
if ! git rev-list --first-parent origin/main | grep -Fx "$commit" >/dev/null; then
  echo "Choose the squash commit on origin/main, not the PR branch." >&2
  exit 1
fi
common=$(git rev-parse --path-format=absolute --git-common-dir)
day=$(git show -s --format=%cs "$commit")
scheme=PhoneRacer
if [[ $target == game ]]; then
  scheme=PhoneRacerGame
fi
archive_dir="$HOME/Library/Developer/Xcode/Archives/$day"
archive="$archive_dir/$scheme $commit.xcarchive"
cache="$HOME/Library/Caches"
mkdir -p "$archive_dir" "$cache"

# Serialize uploads for the same app, including those from other worktrees.
zmodload zsh/system
lock="$cache/$scheme-testflight.lock"
touch "$lock"
zsystem flock "$lock"
work=$(mktemp -d "$cache/phone-racer-testflight.XXXXXX")
trap 'rm -rf "$work"' EXIT
export PHONE_RACER_PORT=0

# With no local configuration, keep Xcode's interactive account workflow.
# Use the same team API key for provisioning and App Store Connect.
auth=()
key_dir="$HOME/.config/phone-racer/testflight"
if [[ -d "$key_dir" ]]; then
  keys=("$key_dir"/AuthKey_*.p8(N))
  if (( ${#keys} != 1 )) || [[ ! -r "$key_dir/issuer-id" || ! -r "${keys[1]}" ]]; then
    echo "Expected one readable AuthKey_<ID>.p8 and issuer-id in $key_dir" >&2
    exit 1
  fi
  issuer=$(<"$key_dir/issuer-id")
  key_id=${keys[1]:t:r}
  key_id=${key_id#AuthKey_}
  if [[ -z "$issuer" || -z "$key_id" ]]; then
    echo "Missing App Store Connect issuer ID or key ID in $key_dir" >&2
    exit 1
  fi
  auth=(-authenticationKeyPath "${keys[1]}" -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer")
fi

if [[ ! -d "$archive" ]]; then
  # Never ship local tuning, test captures or an unmerged checkout. Only the
  # optional, untracked HD environment assets come from the main checkout.
  git archive "$commit" game sim tools controller | tar -xf - -C "$work"
  cd "$work"
  for dir in sky surfaces; do
    source_dir="${common:h}/game/env/hd/$dir"
    if [[ -d "$source_dir" ]]; then
      cp -R "$source_dir" game/env/hd/
    fi
  done
  tools/build_native.sh
  if [[ $target == game ]]; then
    tools/ios/export.sh release
    cd build/ios
  else
    # Historical squash commits predate the shared editor version check.
    if [[ -f tools/godot.sh ]]; then
      source tools/godot.sh
      editor=$(racer_godot "${GODOT_IOS:-}")
    else
      editor=${GODOT_IOS:-${GODOT:-godot}}
    fi
    "$editor" --headless --path game --import
    GODOT="$editor" tools/export_phone_assets.sh
    cd controller
    xcodegen generate -q
  fi
  xcodebuild -project "$scheme.xcodeproj" -scheme "$scheme" -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$work/dd" -allowProvisioningUpdates "${auth[@]}" \
    -archivePath "$work/$scheme.xcarchive" -quiet archive
  mv "$work/$scheme.xcarchive" "$archive"
fi

info="$archive/Info.plist"
bundle=$(plutil -extract ApplicationProperties.CFBundleIdentifier raw "$info")
team=$(plutil -extract ApplicationProperties.Team raw "$info")
if [[ $team != P3X24UJSH2 || $bundle != "com.phoneracer.$target.p3x24ujsh2" ]]; then
  echo "Unexpected team or bundle in $archive" >&2
  exit 1
fi
app=$(plutil -extract ApplicationProperties.ApplicationPath raw "$info")
codesign --verify --deep --strict "$archive/Products/$app"
if [[ $target == game ]] && ! "$root/tools/ios/check_shaders.py" "$archive/Products/$app/PhoneRacerGame.pck"; then
  echo "error: Metal shaders were not fully baked, so this archive can't ship. Remove it before rebuilding, or it will be reused: $archive" >&2
  exit 1
fi
echo "Verified $bundle at $archive"
if [[ ${3:-} != --upload ]]; then
  exit 0
fi

# Xcode records the server's build number on success. Retrying a completed
# merge should not issue a new build for the same commit.
uploaded_build() {
  python3 - "$info" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as stream:
    archive = plistlib.load(stream)
for entry in archive.get("Distributions", []):
    if entry.get("uploadEvent", {}).get("state") == "success":
        print(entry.get("uploadedBuildNumber", "number unavailable"))
        break
PY
}
build=$(uploaded_build)
if [[ -z "$build" ]]; then
  upload_plist="$work/Upload.plist"
  plutil -create xml1 "$upload_plist"
  plutil -insert method -string app-store-connect "$upload_plist"
  plutil -insert destination -string upload "$upload_plist"
  plutil -insert signingStyle -string automatic "$upload_plist"
  plutil -insert manageAppVersionAndBuildNumber -bool true "$upload_plist"
  plutil -insert testFlightInternalTestingOnly -bool false "$upload_plist"
  xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$upload_plist" \
    -exportPath "$work/export" -allowProvisioningUpdates "${auth[@]}"
  build=$(uploaded_build)
  if [[ -z "$build" ]]; then
    echo "Xcode finished without recording an upload. Check App Store Connect before retrying." >&2
    exit 1
  fi
fi
version=$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw "$info")
echo "TestFlight upload confirmed: $bundle $version ($build) from $commit"
