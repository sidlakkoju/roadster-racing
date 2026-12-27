#!/usr/bin/env python3
"""Launches an exported PC player and records what happened. Can compare a new Windows player with an old one.

    check_player.py caches|quits|loading|tracks|settings|race <old.zip> <out> <new.zip>  a suite, old against new
    check_player.py one <player.zip or folder> <out> <plan> [--limit S]  a single launch

On Linux a Windows player runs through Proton: set PROTON to an unpacked GE-Proton folder.
"one" also takes the Linux player, which runs directly. Either way the game gets a virtual
display and no network, and Proton gets a prefix of its own in <out>.

Every launch uses the game exactly as shipped, plus an override.cfg that loads probe.gd.
Each has a time limit. A process that doesn't exit is recorded as hung, with a dump and
its thread stacks, and then stopped. Results go to <out>/results.json and summary.md.

The profile is a folder of its own (APPDATA or XDG_DATA_HOME), so a player's saves are never touched.
"""
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
import zipfile

HERE = Path(__file__).resolve().parent
WINDOWS = sys.platform == "win32"
EXE = "Roadster Racing.exe"
LINUX_EXE = "Roadster Racing.x86_64"
USERS = ("Godot/app_userdata/Phone Racer", "godot/app_userdata/Phone Racer")    # Windows, Linux
OVERRIDE = """[application]

run/flush_stdout_on_print=true

[autoload]

EngineProbe="*{probe}"
"""


def unpack(source, folder):
    """The shipped files. Nothing in the pack or the player is changed."""
    source, folder = Path(source), Path(folder)
    if not folder.exists():
        if source.is_dir():
            shutil.copytree(source, folder)
        else:
            with zipfile.ZipFile(source) as z:
                z.extractall(folder)
            if is_native(folder):
                (folder / LINUX_EXE).chmod(0o755)
    return folder


def is_native(folder):
    """True for the Linux player."""
    return (Path(folder) / LINUX_EXE).exists()


def drive_with_probe(folder, on):
    override = folder / "override.cfg"
    if on:
        shutil.copy2(HERE / "probe.gd", folder / "probe.gd")
        override.write_text(OVERRIDE.format(probe=("" if WINDOWS or is_native(folder) else "Z:") + (folder / "probe.gd").resolve().as_posix()), encoding="utf-8")
    else:
        override.unlink(missing_ok=True)


# ---- Windows process helpers ----

def _memory_peak(handle):
    class Counters(ctypes.Structure):
        _fields_ = [("cb", ctypes.c_ulong), ("PageFaultCount", ctypes.c_ulong)] + [
            (n, ctypes.c_size_t) for n in ("PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                                           "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage", "QuotaNonPagedPoolUsage",
                                           "PagefileUsage", "PeakPagefileUsage")]
    c = Counters(cb=ctypes.sizeof(Counters))
    get = ctypes.windll.kernel32.K32GetProcessMemoryInfo
    get.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ulong]
    ok = get(ctypes.c_void_p(int(handle)), ctypes.byref(c), c.cb)
    return (c.PeakWorkingSetSize, c.PeakPagefileUsage) if ok else (0, 0)


def _cpu_seconds(handle):
    times = [ctypes.c_ulonglong() for _ in range(4)]
    get = ctypes.windll.kernel32.GetProcessTimes
    get.argtypes = [ctypes.c_void_p] * 5
    get(int(handle), *(ctypes.byref(t) for t in times))
    return (times[2].value + times[3].value) / 1e7


def _windows_of(pid):
    user, found = ctypes.windll.user32, []
    proto = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)

    def each(hwnd, _):
        owner = ctypes.c_ulong()
        user.GetWindowThreadProcessId(ctypes.c_void_p(hwnd), ctypes.byref(owner))
        if owner.value == pid and user.IsWindowVisible(ctypes.c_void_p(hwnd)):
            found.append(hwnd)
        return True
    user.EnumWindows(proto(each), None)
    return found


def _click_close(pid):
    """What the X button sends. True once the game had a window to close."""
    windows = _windows_of(pid)
    for hwnd in windows:
        ctypes.windll.user32.PostMessageW(ctypes.c_void_p(hwnd), 0x0010, None, None)
    return bool(windows)


def _stacks(proc, base):
    """Thread stacks and a small dump of a process that doesn't exit."""
    kits = Path(os.environ.get("ProgramFiles(x86)", "")) / "Windows Kits/10/Debuggers/x64/cdb.exe"
    if kits.exists():
        with open(f"{base}.stacks.txt", "wb") as f:
            subprocess.run([kits, "-pv", "-p", str(proc.pid), "-c", "!runaway 7; ~*k 40; lm; q"], stdout=f,
                           stderr=subprocess.STDOUT, timeout=120)
    try:
        import msvcrt
        with open(f"{base}.dmp", "wb") as f:
            write = ctypes.WinDLL("dbghelp").MiniDumpWriteDump
            write.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_void_p, ctypes.c_ulong] + [ctypes.c_void_p] * 3
            write(int(proc._handle), proc.pid, msvcrt.get_osfhandle(f.fileno()), 0x1000, None, None, None)
    except OSError as error:
        print("no dump:", error)


# ---- Linux, directly or through Proton ----

SESSION = """#!/bin/bash
cd {folder}
{before}exec {command} >{log} 2>&1
"""


def _linux_start(folder, out, shots, profile, command, env):
    """The player in a nested KWin session, without a network."""
    before = ""
    # The driver's own cache belongs to the profile, so an empty profile is a cold start.
    env = {**env, "__GL_SHADER_DISK_CACHE_PATH": str((profile / "driver").resolve()), "__GL_SHADER_DISK_CACHE_SKIP_CLEANUP": "1"}
    if is_native(folder):
        before = "unset DISPLAY\n"    # KWin sets it, and X11 may not be ready yet
        command = [command[0], "--display-driver", "wayland", *command[1:]]
        env.update({"XDG_DATA_HOME": str(profile.resolve()), "XDG_CONFIG_HOME": str((profile / "config").resolve()),
                    "XDG_CACHE_HOME": str((profile / "cache").resolve())})
    else:
        data = (out / "prefix").resolve()
        roaming = data / "pfx/drive_c/users/steamuser/AppData/Roaming"
        roaming.mkdir(parents=True, exist_ok=True)
        (profile / "Godot").mkdir(parents=True, exist_ok=True)
        link = roaming / "Godot"
        if link.is_symlink():
            link.unlink()
        link.symlink_to((profile / "Godot").resolve())
        command = [str(Path(os.environ["PROTON"]) / "proton"), "waitforexitandrun", *command]
        env.update({"STEAM_COMPAT_DATA_PATH": str(data), "STEAM_COMPAT_CLIENT_INSTALL_PATH": str(data / "steam"),
                    "PROTON_ENABLE_NVAPI": "1", "WINEDEBUG": "-all", "UMU_ID": "0"})
    session = shots / "session.sh"
    session.write_text(SESSION.format(folder=shlex.quote(str(folder.resolve())), before=before,
                                      command=" ".join(shlex.quote(c) for c in command),
                                      log=shlex.quote(str((shots / "player.log").resolve()))))
    session.chmod(0o755)
    width, height = os.environ.get("SIZE", "1600x900").split("x")
    (profile / "driver").mkdir(exist_ok=True)
    env.pop("DISPLAY", None)
    return subprocess.Popen(
        ["bwrap", "--dev-bind", "/", "/", "--unshare-net", "--die-with-parent", "--unshare-pid", "--proc", "/proc",
         "dbus-run-session", "kwin_wayland", "--xwayland", "--virtual", "--width", width, "--height", height,
         "--socket", f"wl-player-{os.getpid()}", "--no-lockscreen", "--no-global-shortcuts", "--exit-with-session", str(session.resolve())],
        env=env, stdout=open(shots / "kwin.log", "wb"), stderr=subprocess.STDOUT, start_new_session=True)


def _game_pid(log):
    """The player's own process, found by its --log-file argument."""
    for entry in Path("/proc").iterdir():
        try:
            command = (entry / "cmdline").read_bytes() if entry.name.isdigit() else b""
        except OSError:
            continue
        first = command.split(b"\0")[0]
        # Proton's own helpers have the same arguments, but a Linux path to the .exe.
        if log.encode() in command and (first.endswith(EXE.encode()) and b"\\" in first or first.endswith(LINUX_EXE.encode())):
            return int(entry.name)
    return None


def _proc_peak(pid):
    try:
        status = Path(f"/proc/{pid}/status").read_text()
        return int(re.search(r"VmHWM:\s+(\d+)", status)[1]) << 10, 0
    except (OSError, TypeError):
        return 0, 0


def _proc_cpu(pid):
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()
        return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")
    except OSError:
        return 0.0


def _linux_stacks(pid, base, native):
    with open(f"{base}.stacks.txt", "wb") as f:
        if pid:
            subprocess.run(["gdb", "-nx", "-q", "-batch", "-iex", "set debuginfod enabled off", "-p", str(pid),
                            "-ex", "thread apply all bt 20", *([] if native else ["-x", str(HERE / "wine_stacks.py")])], stdout=f, stderr=subprocess.STDOUT, timeout=120,
                           env={**os.environ, "CHECK_STACKS": str(base)})


# ---- one launch ----

def launch(folder, out, label, profile, plan="", limit=300, quit_limit=None, close_at=None, env=None, args=()):
    """Runs the player once. close_at: seconds after which X is clicked, or "garage".

    Past quit_limit a player that still uses a quarter of a processor gets more time, up to
    BUSY_LIMIT: a software driver can spend minutes on shaders. An idle one is stuck.
    With IDLE_LIMIT set, a player idle for that long is stopped as stuck at any stage.
    """
    quit_limit = quit_limit or float(os.environ.get("QUIT_LIMIT", 90))
    out.mkdir(parents=True, exist_ok=True)
    shots = out / label
    shots.mkdir(exist_ok=True)
    drive_with_probe(folder, bool(plan) or close_at == "garage")
    log = (shots / "game.log").resolve()
    log.unlink(missing_ok=True)
    profile.mkdir(parents=True, exist_ok=True)
    run_env = {**os.environ, "PHONE_RACER_PORT": "0", "CHECK_PLAN": plan or "wait", "CHECK_OUT": str(shots.resolve()),
               "APPDATA": str(profile.resolve()), **(env or {})}
    run_env.pop("PHONE_RACER_NO_SAVE", None)
    native = is_native(folder)
    command = [str((folder / (LINUX_EXE if native else EXE)).resolve()), "--log-file", str(log), "--verbose", "--audio-driver", "Dummy", *args, *shlex.split(os.environ.get("PLAYER_ARGS", ""))]
    began = time.monotonic()
    pid = None
    if WINDOWS:
        proc = subprocess.Popen(command, cwd=folder, env=run_env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if not native:
            command[command.index("--log-file") + 1] = "Z:" + str(log).replace("/", "\\")
            run_env["CHECK_OUT"] = "Z:" + str(shots.resolve())
        proc = _linux_start(folder, out, shots, profile, command, run_env)
    closing = None
    peak = (0, 0)
    hung = False
    busy_limit = float(os.environ.get("BUSY_LIMIT", 0))
    idle_limit = float(os.environ.get("IDLE_LIMIT", 0))
    cpu, cpu_at, busy, active_at = 0.0, 0.0, False, 0.0
    closing_cpu = last_cpu = None    # processor time when the close was asked for, and the latest
    look_at = [float(x) for x in os.environ.get("QUIT_STACKS", "").split(",") if x]    # on Linux: save the stacks this many seconds into a quit
    while proc.poll() is None:
        time.sleep(0.1)
        now = time.monotonic() - began
        if WINDOWS:
            peak = max(peak, _memory_peak(proc._handle))
        else:
            pid = pid or _game_pid(str(log) if native else str(log.parent).replace("/", "\\"))
            peak = max(peak, _proc_peak(pid)) if pid else peak
        if now - cpu_at >= 15:
            used = _cpu_seconds(proc._handle) if WINDOWS else _proc_cpu(pid) if pid else cpu
            share = (used - cpu) / (now - cpu_at)
            busy = share > 0.25
            active_at = now if share > 0.1 or not (WINDOWS or pid) else active_at
            cpu, cpu_at = used, now
        if closing is None:
            text = log.read_text(encoding="utf-8", errors="replace") if log.exists() and int(now * 10) % 5 == 0 else ""
            if "CHECK closing" in text:
                closing = now
            elif close_at == "garage" and "CHECK garage_ready" in text or isinstance(close_at, (int, float)) and now >= close_at:
                if WINDOWS and _click_close(proc.pid):
                    closing = now
        quitting = now - closing if closing is not None else 0
        if closing is not None and (WINDOWS or pid):
            last_cpu = max(last_cpu or 0, _cpu_seconds(proc._handle) if WINDOWS else _proc_cpu(pid))
            closing_cpu = closing_cpu or last_cpu
            if look_at and quitting > look_at[0] and not WINDOWS:
                _linux_stacks(pid, shots / f"quitting-{look_at.pop(0):g}s", native)
        if idle_limit and now - active_at > idle_limit or now > limit + busy_limit or closing is None and now > limit or quitting > (busy_limit if busy and busy_limit else quit_limit):
            hung = True
            if WINDOWS:
                _stacks(proc, shots / "hung")
                proc.kill()
            else:
                _linux_stacks(pid, shots / "hung", native)
                os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
    ended = time.monotonic() - began
    text = log.read_text(encoding="utf-8", errors="replace") if log.exists() else ""
    checks = []
    for name, data in re.findall(r"^CHECK (\w+) (\{.*\})\s*$", text, re.M):
        checks.append({"what": name, **json.loads(data)})
    ready = next((c["t"] / 1000 for c in checks if c["what"] == "garage_ready"), None)
    errors = [line for line in text.splitlines() if re.match(r"(ERROR|SCRIPT ERROR|SHADER ERROR|USER ERROR):", line)]
    result = {"label": label, "exit": proc.returncode, "hung": hung, "busy": hung and busy, "stage": "quit" if closing is not None else "run",
              "seconds": round(ended, 1), "quit_seconds": round(ended - closing, 1) if closing is not None else None,
              "quit_cpu_seconds": round(last_cpu - closing_cpu, 1) if closing_cpu else None, "garage_seconds": ready, "peak_working_set_mib": peak[0] >> 20, "peak_commit_mib": peak[1] >> 20,
              "cpu_seconds": round(_cpu_seconds(proc._handle) if WINDOWS else cpu, 1),
              "shader_misses": len(re.findall(r"^Shader cache miss", text, re.M)), "errors": errors[:20], "checks": checks}
    results = out / "results.json"
    every = json.loads(results.read_text()) if results.exists() else []
    results.write_text(json.dumps(every + [result], indent=1))
    print(json.dumps({k: v for k, v in result.items() if k != "checks"}), flush=True)
    return result


def cache_files(profile):
    root = next((profile / user / "shader_cache" for user in USERS if (profile / user).exists()), profile / USERS[0] / "shader_cache")
    return {f.relative_to(root).as_posix(): hashlib.sha256(f.read_bytes()).hexdigest() for f in root.rglob("*") if f.is_file()}


def compare_caches(a, b):
    """Paths and contents of two shader caches."""
    a, b = cache_files(a), cache_files(b)
    return {"files": [len(a), len(b)], "same": sum(b.get(k) == v for k, v in a.items()),
            "different": sorted(k for k in a.keys() & b.keys() if a[k] != b[k])[:10],
            "only_first": len(a.keys() - b.keys()), "only_second": len(b.keys() - a.keys())}


# ---- the suite ----

CLOSE_AFTER = [3, 8, 15, 30, 60, 120]    # seconds into a cold start


def suite_caches(old, new, out, scale):
    """Cold starts, the update, the downgrade, and whether both engines write the same cache."""
    plan, limit = "close", 420 * scale
    a, b = out / "profiles/old", out / "profiles/new"
    launch(old, out, "old-cold", a, plan, limit)
    launch(new, out, "new-cold", b, plan, limit)
    facts = {"cold caches, old and new": compare_caches(a, b)}
    up, down = out / "profiles/update", out / "profiles/downgrade"
    shutil.copytree(a, up)
    shutil.copytree(b, down)
    launch(new, out, "update-new-on-old-cache", up, plan, limit)
    facts["after the update, against the old cache"] = compare_caches(a, up)
    launch(old, out, "downgrade-old-on-new-cache", down, plan, limit)
    facts["after the downgrade, against the new cache"] = compare_caches(b, down)
    return facts


def suite_quits(old, new, out, scale, rounds, first):
    """Closes the unmodified game at awkward moments, old and new in turn."""
    for i in range(first, first + rounds):
        for name, player in ((("old", old), ("new", new)) if i % 2 == 0 else (("new", new), ("old", old))):
            profile = out / f"profiles/{name}-{i}"
            # No probe: X is clicked while the loading screen is up and shaders compile.
            launch(player, out, f"{name}-cold-close-loading-{i}", profile, limit=420 * scale, close_at=CLOSE_AFTER[i % len(CLOSE_AFTER)])
            shutil.rmtree(profile, ignore_errors=True)
            launch(player, out, f"{name}-cold-close-garage-{i}", profile, limit=420 * scale, close_at="garage")
            launch(player, out, f"{name}-relaunch-close-garage-{i}", profile, limit=300 * scale, close_at="garage")
            shutil.rmtree(profile, ignore_errors=True)
    return {}


def suite_loading(old, new, out, scale, rounds, first):
    """Clicks X on the unmodified game `first` seconds into a cold start."""
    for i in range(rounds):
        for name, player in ((("old", old), ("new", new)) if i % 2 == 0 else (("new", new), ("old", old))):
            profile = out / f"profiles/{name}"
            launch(player, out, f"{name}-close-at-{first}s-{i}", profile, limit=420 * scale, close_at=first)
            shutil.rmtree(profile, ignore_errors=True)
    return {}


def suite_tracks(old, new, out, scale, rounds, first):
    """Launch, two track changes, quit: where a worker pool with few threads could lock up."""
    for i in range(first, first + rounds):
        for name, player in ((("old", old), ("new", new)) if i % 2 == 0 else (("new", new), ("old", old))):
            launch(player, out, f"{name}-tracks-{i}", out / f"profiles/{name}", "track=oval,track=big,close", 600 * scale)
    return {}


def suite_settings(old, new, out, scale):
    """A setting changed just before closing must still be there next time."""
    for name, player in (("old", old), ("new", new)):
        profile = out / f"profiles/{name}"
        launch(player, out, f"{name}-change-and-close", profile, "setunits", 420 * scale)
        launch(player, out, f"{name}-read-back", profile, "getunits,close", 300 * scale)
    facts = {}
    done = {r["label"]: r for r in json.loads((out / "results.json").read_text())}
    for name in ("old", "new"):
        set_to = [c["now"] for c in done[f"{name}-change-and-close"]["checks"] if c["what"] == "units"]
        read = [c["now"] for c in done[f"{name}-read-back"]["checks"] if c["what"] == "units"]
        facts[f"{name} kept the setting"] = bool(set_to) and set_to == read
    return facts


def suite_race(old, new, out, scale):
    """A longer race by day and at night in rain, on the lowest quality."""
    plan = "garage,race=0:90:12,race=3:60:12,race=2:60:12,close"
    for name, player in (("old", old), ("new", new)):
        launch(player, out, f"{name}-race", out / f"profiles/{name}", plan, 900 * scale)
    return {}


def summary(out, title, facts):
    rows = [f"## {title}", "", "| Launch | Exit | Hung | Garage s | Quit s | Peak MiB | Shaders rebuilt | Errors |",
            "| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |"]
    for r in json.loads((out / "results.json").read_text()):
        rows.append(f"| {r['label']} | {r['exit']} | {('still working, ' if r.get('busy') else '**yes**, ') + r['stage'] if r['hung'] else 'no'} | {r['garage_seconds']} | "
                    f"{r['quit_seconds']} | {r['peak_working_set_mib']} | {r['shader_misses']} | {len(r['errors'])} |")
    races = [(r["label"], c) for r in json.loads((out / "results.json").read_text()) for c in r["checks"] if c["what"] == "race"]
    if races:
        rows += ["", "| Race | Sky | Quality | Cars | Finished | Frames | Median ms | p99 ms |", "| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |"]
        rows += [f"| {l} | {c['sky']} | {c['tier']} | {c['cars']} | {c['finished']} | {c['frames']} | {c['median_ms']:.1f} | {c['p99_ms']:.1f} |" for l, c in races]
    tracks = [(r["label"], c) for r in json.loads((out / "results.json").read_text()) for c in r["checks"] if c["what"] == "track"]
    if tracks:
        rows += ["", "| Launch | Track | Changed in s | Crossings |", "| --- | --- | ---: | ---: |"]
        rows += [f"| {l} | {c['name']} | {c['ms'] / 1000:.1f} | {c['crossings']} |" for l, c in tracks]
    rows += [""] + [f"- **{k}:** {json.dumps(v)}" for k, v in facts.items()]
    text = "\n".join(rows) + "\n"
    (out / "summary.md").write_text(text, encoding="utf-8")
    print(text)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["one", "caches", "quits", "loading", "tracks", "settings", "race"])
    parser.add_argument("player", help="the player to check, or the old one for a suite")
    parser.add_argument("out", type=Path)
    parser.add_argument("plan", help="steps for probe.gd, or the new player for a suite")
    parser.add_argument("--scale", type=float, default=1, help="stretches the suites' time limits")
    parser.add_argument("--rounds", type=int, default=3, help="quits, loading: how many rounds")
    parser.add_argument("--first", type=int, default=0, help="quits: the first round's number, which sets when X is clicked; loading: when, in seconds")
    parser.add_argument("--limit", type=float, default=300, help="one: seconds the launch may take")
    parser.add_argument("--label", default="one", help="one: the launch's name in the results")
    parser.add_argument("--profile", help="one: the profile's folder name in <out>, to share it between launches")
    options = parser.parse_args()
    options.out.mkdir(parents=True, exist_ok=True)
    if options.command == "one":
        folder = Path(options.player) if Path(options.player).is_dir() else unpack(options.player, options.out / "player")
        result = launch(folder, options.out, options.label, options.out / (options.profile or "profile"), options.plan, options.limit)
        sys.exit(result["hung"] or result["exit"] != 0)
    old, new = unpack(options.player, options.out / "player-old"), unpack(options.plan, options.out / "player-new")
    run = {"caches": suite_caches, "quits": suite_quits, "loading": suite_loading, "tracks": suite_tracks, "settings": suite_settings, "race": suite_race}[options.command]
    facts = run(old, new, options.out, options.scale, *([options.rounds, options.first] if options.command in ("quits", "loading", "tracks") else []))
    summary(options.out, options.command, facts)
    # The old player is only there to compare with. Its failures are reported, not fatal.
    bad = [r["label"] for r in json.loads((options.out / "results.json").read_text())
           if (r["hung"] or r["exit"] != 0) and not r["label"].startswith(("old", "downgrade"))]
    sys.exit(f"Failed on the new player: {', '.join(bad)}" if bad else 0)


if __name__ == "__main__":
    main()
