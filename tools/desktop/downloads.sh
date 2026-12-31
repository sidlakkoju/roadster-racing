#!/bin/bash
# Prints how often each file on the project's releases has been downloaded, including the
# desktop ZIPs that newer builds replaced (publish.sh keeps their total in the notes).
# The installers download a ZIP themselves, so don't add their rows to the ZIPs'.
set -euo pipefail
repo="repos/${GITHUB_REPOSITORY:-sidlakkoju/roadster-racing}"
for tag in desktop installers; do
  gh api "$repo/releases/tags/$tag" | jq -r '
    (.body // "") as $body
    | [.assets[] | select(.name | test("^next-|SHA256SUMS$") | not)
       | {name: (.name | sub("^previous-[0-9]+-"; "")), n: .download_count}]
    | group_by(.name)[]
    | .[0].name as $name
    | (map(.n) | add) as $live
    | (($body | capture($name + "=(?<n>[0-9]+)") | .n | tonumber) // 0) as $retired
    | "\($live + $retired)\t\($name)\t(\($retired) from replaced builds)"'
done
