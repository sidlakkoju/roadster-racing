#!/bin/bash
# Only the publication job has write permission. Never execute a release artifact.
set -euo pipefail
export GH_REPO="${GITHUB_REPOSITORY:-sidlakkoju/roadster-racing}"
repo="repos/$GH_REPO"
[[ $GITHUB_SHA =~ ^[a-f0-9]{40}$ ]]
mac=Roadster-Racing-macOS.zip
others=(Roadster-Racing-{Linux-x86_64,Windows-x86_64}.zip)
title="Roadster Racing for desktop"
assets=$(gh api "$repo/releases/tags/desktop" --jq '.assets')
digest() {
  jq -er --arg name "$1" '.[] | select(.name == $name) | .digest | select(test("^sha256:[0-9a-f]{64}$")) | ltrimstr("sha256:")' <<<"$assets"
}

published() {
  local text
  if [[ ${1:-} == --mac* ]]; then
    text=$(gh api "$repo/releases/tags/desktop" --jq '.assets') || exit 1
    text=$(jq -er --arg name "$mac" '.[] | select(.name == $name) | (.label // "")' <<<"$text") || exit 1
    [[ ! $text =~ ^Notarized\ ([a-f0-9]{40})$ ]] || echo "${BASH_REMATCH[1]}"
  else
    text=$(gh api "$repo/releases/tags/desktop" --jq .body) || exit 1
    [[ $text =~ Linux\ and\ Windows\ built\ from\ ([a-f0-9]{40}) ]] ||
      { echo "The release notes don't name the published commit." >&2; exit 1; }
    echo "${BASH_REMATCH[1]}"
  fi
}
# Succeeds if a newer build is published. Exits if this one can't follow what is.
superseded() {
  local from
  from=$(published "$@") || exit 1
  [[ -n $from ]] || return 1
  case "$(gh api "$repo/compare/$from...$GITHUB_SHA" --jq .status)" in
    behind) return 0 ;;
    identical | ahead) return 1 ;;
    *) echo "Can't tell that this commit follows the published $from." >&2; exit 1 ;;
  esac
}
if [[ ${1:-} == --mac-current ]]; then
  if superseded "$@"; then echo false; else echo true; fi
  exit 0
fi

# The cross-platform job must never promote the ad-hoc Mac export.
if [[ ${1:-} == --mac-only ]]; then
  cd "$2"
  [[ $(uname) == Darwin ]]
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  ditto -x -k "$mac" "$work"
  app="$work/Roadster Racing.app"
  codesign --verify --deep --strict "$app"
  codesign --verify -R='anchor apple generic and identifier "com.sidlakkoju.roadsterracing" and certificate leaf[subject.OU] = "P3X24UJSH2"' "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=4 "$app"
  : > SHA256SUMS
  for file in "${others[@]}"; do
    hash=$(digest "$file")
    printf '%s  %s\n' "$hash" "$file" >> SHA256SUMS
  done
  shasum -a 256 "$mac" >> SHA256SUMS
  files=("$mac" SHA256SUMS)
  mac_status="Notarized $GITHUB_SHA"
  built=$(published)
else
  cd dist
  for file in "${others[@]}"; do unzip -tq "$file"; done
  sha256sum "${others[@]}" > SHA256SUMS
  hash=$(digest "$mac")
  printf '%s  %s\n' "$hash" "$mac" >> SHA256SUMS
  files=("${others[@]}" SHA256SUMS)
  mac_status=$(jq -er --arg name "$mac" '.[] | select(.name == $name) | (.label // "")' <<<"$assets")
  if [[ ! $mac_status =~ ^Notarized\ [a-f0-9]{40}$ ]]; then
    mac_status="Previous build, notarization unverified"
  fi
  built=$GITHUB_SHA
fi
notes="Linux and Windows built from $built. macOS universal: $mac_status. Unzip the entire archive before launching."

if superseded "$@"; then
  echo "A newer build is already published. Skipping this one."
  exit 0
fi
# Finish all large transfers before moving a single permanent download URL.
prefix="next-${GITHUB_RUN_ID:-local-$$}-${GITHUB_RUN_ATTEMPT:-1}"
uploads=()
for file in "${files[@]}"; do
  cp "$file" "$prefix-$file"
  uploads+=("$prefix-$file")
done
gh release upload desktop "${uploads[@]}"
rm -f "${uploads[@]}"
current=$(gh api "$repo/releases/tags/desktop" --jq '.assets')
for file in "${others[@]}" "$mac" SHA256SUMS; do
  before=$(digest "$file")
  after=$(assets="$current" digest "$file")
  [[ $before == "$after" ]] || { echo "Release changed during upload. Retry." >&2; exit 1; }
done
assets=$current
asset_id() {
  jq -er --arg name "$1" '.[] | select(.name == $name) | .id' <<<"$assets"
}
for file in "${files[@]}"; do
  [[ $(digest "$prefix-$file") == "$(shasum -a 256 "$file" | awk '{print $1}')" ]] ||
    { echo "Staged $file differs from the verified copy" >&2; exit 1; }
done
if superseded "$@"; then
  echo "A newer build was published during the upload. Keeping the existing downloads."
  for file in "${uploads[@]}"; do
    gh api -X DELETE "$repo/releases/assets/$(asset_id "$file")" --silent
  done
  exit 0
fi
# GitHub drops an asset's download count with the asset, so keep a running total of the
# replaced ZIPs in the notes. tools/desktop/downloads.sh adds the current ones.
body=$(gh api "$repo/releases/tags/desktop" --jq .body)
retired=
for file in "${others[@]}" "$mac"; do
  total=0
  [[ ! $body =~ $file=([0-9]+) ]] || total=${BASH_REMATCH[1]}
  if [[ " ${files[*]} " == *" $file "* ]]; then
    total=$((total + $(jq -r --arg name "$file" '.[] | select(.name == $name) | .download_count // 0' <<<"$assets")))
  fi
  retired+=" $file=$total"
done
notes+=$'\n\n'"<!-- downloads of replaced builds:$retired -->"
rename() {
  gh api -X PATCH "$repo/releases/assets/$1" -f name="$2" --silent
}
# Keep backups until the entire set, including SHA256SUMS, is in place.
swapped=0
restore() {
  local i name
  for ((i=swapped-1; i>=0; i--)); do
    name=${files[$i]}
    rename "$(asset_id "$prefix-$name")" "$prefix-$name"
    rename "$(asset_id "$name")" "$name"
  done
}
for file in "${files[@]}"; do
  old=$(asset_id "$file")
  new=$(asset_id "$prefix-$file")
  if [[ $file == "$mac" ]]; then
    gh api -X PATCH "$repo/releases/assets/$new" -f label="$mac_status" --silent
  fi
  if ! rename "$old" "previous-$old-$file"; then
    restore
    exit 1
  fi
  if ! rename "$new" "$file"; then
    rename "$old" "$file"
    restore
    exit 1
  fi
  swapped=$((swapped + 1))
done
gh release edit desktop --title "$title" --notes "$notes"
# Only a bookmark: GitHub refuses to let a workflow point a tag at a commit whose
# workflow files differ from main's, which a later merge can cause during the build.
if [[ ${1:-} != --mac-only ]]; then
  gh api -X PATCH "$repo/git/refs/tags/desktop" -f sha="$GITHUB_SHA" -F force=true --silent ||
    echo "::warning::Published, but the desktop tag stays at an older commit."
fi
for file in "${files[@]}"; do
  gh api -X DELETE "$repo/releases/assets/$(asset_id "$file")" --silent
done
