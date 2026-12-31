# Sourced after setting the checkout root.
# Device builds need the 4.8 Mobile shader lock fix and metal_sync.cpp.
source "$root/tools/godot.sh"
editor=$(racer_godot "${GODOT_IOS:-}")
