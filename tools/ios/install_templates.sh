#!/bin/zsh
set -euo pipefail
root=${0:A:h:h:h}
"$root/tools/ios/template.py" "$@"
"$root/tools/ios/template.py" --editor >/dev/null
