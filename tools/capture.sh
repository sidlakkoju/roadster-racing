#!/bin/bash
# Runs a capture script in the game with the real GPU and always ends.
#
#   tools/capture.sh res://tests/env_shots.gd
#   SIZE=2560x1440 OUT=$PWD/shots ONLY=start_chase tools/capture.sh /abs/path/shots.gd --rendering-method mobile
#
# Arguments after the script go to Godot; the environment reaches the script. OUT is
# where the images go (default logs/capture/<script>). The game plays no sound, since people
# use these computers too. On Linux the game runs in a
# virtual KWin session, so it works while the desktop is locked and never opens a
# window on it. Elsewhere it opens a normal window.
#
# A capture script that hits an error never reaches its quit(), and Godot sometimes
# hangs while closing, so a plain `timeout 900` waits out the whole 900 seconds. This
# watches the run and stops it when
#   - a script error was logged and nothing new followed for 10 s (exit 1),
#   - the process has stopped using the processor for 10 s: exit 0 if Godot
#     had logged its closing messages, otherwise 1,
#   - neither the log nor OUT changed for IDLE seconds, default 120 (exit 124),
#   - TIMEOUT seconds have passed, default 900 (exit 124).
set -uo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$root/tools/godot.sh"
(( $# )) || { sed -n '4,5s/^# *//p' "$0" >&2; exit 2; }
godot=$(racer_godot) || exit 1
script=$1
shift
case $script in
  res://*) [[ -f $root/game/${script#res://} ]] || { echo "no script $script" >&2; exit 2; } ;;
  *) [[ -f $script ]] || { echo "no script $script" >&2; exit 2; }
     script=$(cd "$(dirname "$script")" && pwd)/$(basename "$script") ;;
esac
name=$(basename "$script" .gd)
[[ $(uname -s) != Linux ]] || command -v kwin_wayland >/dev/null || { echo "needs kwin_wayland" >&2; exit 2; }
export OUT=${OUT:-$root/logs/capture/$name}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
size=${SIZE:-1600x900}
idle=${IDLE:-120}
limit=${TIMEOUT:-900}
export PHONE_RACER_PORT=0 PHONE_RACER_NO_SAVE=1
log="$OUT/$name.log"
work=$(mktemp -d)
: > "$log"

# The game writes its own PID, because KWin and D-Bus sit between it and this script.
cat > "$work/run" <<'EOF'
#!/bin/bash
"$@" >> "$LOG" 2>&1 &
echo $! > "$WORK/pid"
wait $!
echo $? > "$WORK/code"
EOF
chmod +x "$work/run"
export WORK=$work LOG=$log
game=("$work/run" "$godot" --path "$root/game" --script "$script" --resolution "$size" --audio-driver Dummy "$@")

if [[ $(uname -s) == Linux ]]; then
  # KWin takes the command as one string. Fullscreen, or its title bar takes 36 rows.
  { echo '#!/bin/bash'; printf 'exec'; printf ' %q' "${game[@]:0:2}" --display-driver x11 --fullscreen "${game[@]:2}"; echo; } > "$work/session"
  chmod +x "$work/session"
  env -u DISPLAY setsid dbus-run-session kwin_wayland --xwayland --virtual \
    --width "${size%x*}" --height "${size#*x}" --socket "wl-capture-$$" --no-lockscreen \
    --no-global-shortcuts --exit-with-session "$work/session" > "$work/kwin.log" 2>&1 &
else
  export WINDOWED=${WINDOWED-1}
  "${game[@]}" &
fi
session=$!

pid=
stop() {
  trap '' HUP INT TERM  # a second signal must not cut the cleanup short
  [[ -z $pid && -s $work/pid ]] && pid=$(< "$work/pid")
  if [[ -n $pid ]]; then
    kill "$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    kill -9 "$pid" 2>/dev/null
  fi
  # KWin leaves with its session; this is for when it doesn't.
  for _ in 1 2 3 4 5 6; do kill -0 "$session" 2>/dev/null || break; sleep 0.5; done
  if kill -- "-$session" 2>/dev/null || kill "$session" 2>/dev/null; then
    for _ in 1 2 3 4 5 6; do kill -0 "$session" 2>/dev/null || break; sleep 0.5; done
    kill -9 -- "-$session" 2>/dev/null || kill -9 "$session" 2>/dev/null
  fi
  rm -rf "$work"
}
trap stop EXIT
trap 'exit 130' HUP INT TERM

# What the run has produced so far: any change means it is still working.
# Only distinct lines count, so an error repeated every frame doesn't look like progress.
progress() { { LC_ALL=C sort -u "$log"; find "$OUT" -type f ! -name "$name.log" -newer "$work/run" -exec wc -c {} + ; } 2>/dev/null | cksum; }
# Processor time of the game with its threads. Linux gives that in whole seconds, which
# a light scene takes over 10 s to use, so add the main thread's time in 1/100 s.
cpu() {
  ps -o cputime= -p "$pid" 2>/dev/null
  [[ -r /proc/$pid/task/$pid/stat ]] && sed 's/.*) //' "/proc/$pid/task/$pid/stat" 2>/dev/null | cut -d' ' -f12,13
}
failure() { grep -qE 'SCRIPT ERROR|Failed to load script|Parse Error' "$log"; }

started=$SECONDS
changed=$SECONDS
busy=$SECONDS
last=
used=
result=
while kill -0 "$session" 2>/dev/null; do
  sleep 1
  [[ -z $pid && -s $work/pid ]] && pid=$(< "$work/pid")
  now=$(progress)
  [[ $now != "$last" ]] && { last=$now; changed=$SECONDS; }
  if [[ -n $pid ]]; then
    kill -0 "$pid" 2>/dev/null || break
    now=$(cpu)
    [[ $now != "$used" ]] && { used=$now; busy=$SECONDS; }
  fi
  if (( SECONDS - changed >= 10 )) && failure; then
    result=1 why="a script error stopped the capture"
  elif [[ -n $pid ]] && (( SECONDS - busy >= 10 && SECONDS - changed >= 10 )); then
    if grep -qE 'leaked at exit|still in use at exit|were leaked' "$log"; then
      result=0 why="it finished, then hung while closing"
    else
      result=1 why="the game stopped responding"
    fi
  elif (( SECONDS - changed >= idle )); then
    result=124 why="no output for ${idle}s; does the script call quit()?"
  elif (( SECONDS - started >= limit )); then
    result=124 why="still running after ${limit}s"
  fi
  [[ -n $result ]] && { echo "capture: stopped, $why" >&2; break; }
done

images=$(find "$OUT" -type f \( -name '*.png' -o -name '*.jpg' -o -name '*.webp' \) -newer "$work/run" | wc -l | tr -d ' ')
if [[ -z $result ]]; then
  # The game can be gone a moment before its exit code is written.
  for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s $work/code ]] && break; sleep 0.1; done
  result=$(cat "$work/code" 2>/dev/null || echo 1)
  (( result == 0 )) && failure && result=1
fi
(( result )) && grep -A3 -E 'SCRIPT ERROR|Parse Error' "$log" | head -12 >&2
echo "capture: $images images in $OUT, $((SECONDS - started))s, exit $result, log $log"
exit "$result"
