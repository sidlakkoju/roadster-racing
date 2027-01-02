"""Build the engine for the desktop downloads from https://github.com/sidlakkoju/godot-dlss.

    release.py                         build what this system exports with
    release.py --cached                use the files CI restored
    release.py --comparison <folder>   build the Linux player for build.sh in a folder

Linux and Windows get an x86-64 player with DLSS. A Mac gets a universal release template
without it, and the editor from the same commit. Godot names compiled Metal shaders after
the engine's commit, so a player never finds the ones that another build's editor compiled.
"""
from pathlib import Path
import hashlib
import os
import platform
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WINDOWS = sys.platform == "win32"
MAC = sys.platform == "darwin"
OUTPUT = ROOT / "build/dlss-template"
BINARY = OUTPUT / ("player.exe" if WINDOWS else "macos.zip" if MAC else "player.x86_64")
RUNTIME = OUTPUT / ("nvngx_dlss.dll" if WINDOWS else "libnvidia-ngx-dlss.so")
LICENSE = OUTPUT / "NVIDIA-RTX-SDK-LICENSE.txt"
EDITOR = OUTPUT / "editor/godot"
FILES = {BINARY, EDITOR} if MAC else {BINARY, RUNTIME, LICENSE}
# The engine release to build. Keep these here: CI rebuilds when this file changes.
ENGINE = "https://github.com/sidlakkoju/godot-dlss.git"
TAG = "4.8-dlss.9"
COMMIT = "de78ab84d6e76a3bd313bf0ad6b5924951f0f5ae"
DLSS = ["target=template_release", "arch=x86_64", "optimize=speed", "dlss=yes", "use_volk=yes"]
MAC_LIBRARIES = {
    "moltenvk": ("https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-macos.tar",
                 "f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e"),
    "angle-arm64-macos": ("https://github.com/godotengine/godot-angle-static/releases/download/chromium%2F8118.1/godot-angle-static-arm64-macos-release.zip",
                          "e04ab7af05995749ec66f363a720ec72071ff85df6996a36127a4770962ceb6a"),
    "angle-x86_64-macos": ("https://github.com/godotengine/godot-angle-static/releases/download/chromium%2F8118.1/godot-angle-static-x86_64-macos-release.zip",
                           "63fb4c8e9afdfe7a1be005540f0f8d24c34ce684b78a4e0adcc60320a78fea0a"),
    "accesskit": ("https://github.com/godotengine/godot-accesskit-c-static/releases/download/0.23.1/accesskit-c-0.23.1.zip",
                  "b9b42ccf2443c880afdb69057347c0d359e10865e29c35bff92ef7a4981ec3f7"),
}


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
    if not MAC:
        subprocess.run([sys.executable, "misc/scripts/install_dlss_sdk.py"], cwd=engine, check=True)


def mac_libraries(folder):
    """Download the libraries that Godot's own Mac builds link."""
    for name, (url, digest) in MAC_LIBRARIES.items():
        archive = folder / name / url.rsplit("/", 1)[1]
        archive.parent.mkdir(exist_ok=True, parents=True)
        subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", archive, url], check=True)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            sys.exit(f"Unexpected SHA-256 for {url}")
        shutil.unpack_archive(archive, archive.parent)
    return [f"vulkan_sdk_path={folder}/moltenvk/MoltenVK/MoltenVK/static/MoltenVK.xcframework",
            f"angle_libs={folder}/angle", f"accesskit_sdk_path={folder}/accesskit/accesskit-c-0.23.1"]


def scons(engine, *settings):
    subprocess.run([sys.executable, "-m", "SCons", "debug_symbols=no", "lto=none", "vulkan=yes", "opengl3=yes",
                    *settings, "-j", os.environ.get("PHONE_RACER_DLSS_JOBS", str(min(os.cpu_count() or 2, 6)))],
                   cwd=engine, check=True)


def build_mac(engine, *cache):
    settings = ["platform=macos", "dlss=no", "use_volk=no", *mac_libraries(engine.parent / "mac-libraries"), *cache]
    template = ["target=template_release", "disable_path_overrides=yes", *settings]
    scons(engine, "arch=x86_64", *template)
    scons(engine, "arch=arm64", "generate_bundle=yes", *template)
    scons(engine, "arch=arm64", "target=editor", *settings)
    EDITOR.parent.mkdir(exist_ok=True, parents=True)
    shutil.copy2(engine / "bin/godot_macos.zip", BINARY)
    shutil.copy2(engine / "bin/godot.macos.editor.arm64", EDITOR)


def build():
    engine = ROOT / "build/dlss-source/godot-dlss"
    engine.parent.mkdir(exist_ok=True, parents=True)
    checkout(engine)
    # Reuses every object whose sources, flags and compiler are unchanged. Give it a
    # folder of its own: past the limit (in GiB), Godot deletes the oldest files in it.
    objects = os.environ.get("PHONE_RACER_DLSS_OBJECTS")
    cache = [f"cache_path={Path(objects).resolve().as_posix()}", "cache_limit=1"] if objects else []
    if MAC:
        return build_mac(engine, *cache)
    system = "windows" if WINDOWS else "linuxbsd"
    settings = (["use_mingw=no", "use_static_cpp=yes", "debug_crt=no", "d3d12=no"]
                if WINDOWS else ["use_llvm=yes", "linker=lld", "wayland=yes", "accesskit=no"])
    scons(engine, f"platform={system}", *DLSS, "disable_path_overrides=yes", *settings, *cache)
    player = "godot." + system + ".template_release.x86_64" + (".exe" if WINDOWS else ".llvm")
    OUTPUT.mkdir(exist_ok=True)
    shutil.copy2(engine / "bin" / player, BINARY)
    # The engine's build puts NVIDIA's runtime and license next to the player.
    for file in (RUNTIME, LICENSE):
        shutil.copy2(engine / "bin" / file.name, file)


def comparison(engine, *settings):
    checkout(engine)
    scons(engine, "platform=linuxbsd", *DLSS, "use_llvm=yes", "linker=lld", "wayland=no", "accesskit=no",
          "dlss_frame_generation=yes", "disable_path_overrides=no", *settings)


def main():
    if sys.platform not in ("linux", "win32", "darwin"):
        sys.exit("The desktop downloads are for Linux, Windows and macOS.")
    if MAC and platform.machine() != "arm64":
        sys.exit("The Mac's engine needs Apple silicon, because its editor compiles the Metal shaders.")
    if os.environ.get("GODOT_VERSION", "4.8") != "4.8":
        sys.exit("Use a godot-dlss release for the new Godot version.")
    if sys.argv[1:2] == ["--comparison"]:
        return comparison(Path(sys.argv[2]), *sys.argv[3:])
    if "--cached" not in sys.argv:
        build()
    found = {file for file in OUTPUT.rglob("*") if file.is_file()}
    if found != FILES or any(not file.stat().st_size for file in found):
        sys.exit(f"Unexpected or incomplete release files in {OUTPUT}.")
    variables = [f"GODOT_CUSTOM_TEMPLATE={BINARY}"] + ([f"GODOT={EDITOR}"] if MAC else [])
    if "GITHUB_ENV" in os.environ:
        with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as output:
            print(*variables, sep="\n", file=output)
    print(*variables, sep="\n")


if __name__ == "__main__":
    main()
