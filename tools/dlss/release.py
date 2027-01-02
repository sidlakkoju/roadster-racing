"""Build the desktop players from https://github.com/sidlakkoju/godot-dlss, never an editor.

    release.py                         build the release template for this system
    release.py --cached                use the template CI restored
    release.py --comparison <folder>   build the Linux player for build.sh in a folder
"""
from pathlib import Path
import os
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WINDOWS = sys.platform == "win32"
OUTPUT = ROOT / "build/dlss-template"
BINARY = OUTPUT / ("player.exe" if WINDOWS else "player.x86_64")
RUNTIME = OUTPUT / ("nvngx_dlss.dll" if WINDOWS else "libnvidia-ngx-dlss.so")
LICENSE = OUTPUT / "NVIDIA-RTX-SDK-LICENSE.txt"
# The engine release to build. Keep these here: CI rebuilds when this file changes.
ENGINE = "https://github.com/sidlakkoju/godot-dlss.git"
TAG = "4.8-dlss.8"
COMMIT = "e03ca24eb8a1cf568d37ec0de6373af4de9db0e9"
PLAYER_MODULES = (
    "astcenc", "bcdec", "freetype", "gdscript", "glslang", "jolt_physics", "mbedtls",
    "meshoptimizer", "noise", "text_server_adv", "webp", "webrtc", "websocket",
)


def checkout(engine):
    """Put the pinned release in a folder, keeping what was already compiled there."""
    def git(*args):
        return subprocess.run(["git", *args], cwd=engine, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()

    if not engine.exists():
        subprocess.run(["git", "clone", "--depth=1", "--branch", TAG, ENGINE, engine], check=True)
    elif git("rev-parse", "HEAD") != COMMIT:
        git("fetch", "--depth=1", "origin", "tag", TAG)
        git("checkout", "--detach", TAG)
    if git("rev-parse", "HEAD") != COMMIT:
        sys.exit(f"{TAG} in {engine} is not the expected commit. Use a fresh build directory.")
    # The engine pins NVIDIA's SDK and downloads it from NVIDIA/DLSS.
    subprocess.run([sys.executable, "misc/scripts/install_dlss_sdk.py"], cwd=engine, check=True)


def scons(engine, *settings):
    subprocess.run([sys.executable, "-m", "SCons", "target=template_release", "arch=x86_64", "dlss=yes",
                    "optimize=speed", "debug_symbols=no", "lto=none", "vulkan=yes", "use_volk=yes", "opengl3=yes",
                    *settings, "-j", os.environ.get("PHONE_RACER_DLSS_JOBS", str(min(os.cpu_count() or 2, 6)))],
                   cwd=engine, check=True)


def build():
    engine = ROOT / "build/dlss-source/godot-dlss"
    engine.parent.mkdir(exist_ok=True, parents=True)
    checkout(engine)
    platform = "windows" if WINDOWS else "linuxbsd"
    settings = (["use_mingw=no", "use_static_cpp=yes", "debug_crt=no", "d3d12=no"]
                if WINDOWS else ["use_llvm=yes", "linker=lld", "wayland=yes", "accesskit=no"])
    settings += ["modules_enabled_by_default=no", "disable_xr=yes", "disable_navigation_2d=yes",
                 "disable_navigation_3d=yes", "disable_physics_2d=yes", "graphite=no"]
    settings += [f"module_{name}_enabled=yes" for name in PLAYER_MODULES]
    # Reuses every object whose sources, flags and compiler are unchanged. Give it a
    # folder of its own: past the limit (in GiB), Godot deletes the oldest files in it.
    objects = os.environ.get("PHONE_RACER_DLSS_OBJECTS")
    if objects:
        settings += [f"cache_path={Path(objects).resolve().as_posix()}", "cache_limit=1"]
    scons(engine, f"platform={platform}", "disable_path_overrides=yes", *settings)
    player = "godot." + platform + ".template_release.x86_64" + (".exe" if WINDOWS else ".llvm")
    OUTPUT.mkdir(exist_ok=True)
    shutil.copy2(engine / "bin" / player, BINARY)
    # The engine's build puts NVIDIA's runtime and license next to the player.
    for file in (RUNTIME, LICENSE):
        shutil.copy2(engine / "bin" / file.name, file)


def comparison(engine, *settings):
    checkout(engine)
    scons(engine, "platform=linuxbsd", "use_llvm=yes", "linker=lld", "wayland=no", "accesskit=no",
          "dlss_frame_generation=yes", "disable_path_overrides=no", *settings)


def main():
    if sys.platform not in ("linux", "win32"):
        sys.exit("Only the Linux and Windows x86-64 players use DLSS.")
    if os.environ.get("GODOT_VERSION", "4.8") != "4.8":
        sys.exit("Use a godot-dlss release for the new Godot version.")
    if sys.argv[1:2] == ["--comparison"]:
        return comparison(Path(sys.argv[2]), *sys.argv[3:])
    if "--cached" not in sys.argv:
        build()
    if set(OUTPUT.iterdir()) != {BINARY, RUNTIME, LICENSE} or any(not p.stat().st_size for p in OUTPUT.iterdir()):
        sys.exit(f"Unexpected or incomplete release files in {OUTPUT}.")
    if "GITHUB_ENV" in os.environ:
        with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as output:
            print(f"GODOT_CUSTOM_TEMPLATE={BINARY}", file=output)
    print(f"GODOT_CUSTOM_TEMPLATE={BINARY}")


if __name__ == "__main__":
    main()
