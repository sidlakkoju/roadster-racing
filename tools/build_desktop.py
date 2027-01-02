#!/usr/bin/env python3
"""Build and test the native desktop ZIP for this host. See docs/BUILDING.md.

    build_desktop.py                      compile the simulation, export and test
    build_desktop.py --library <target>   only compile it for one of TARGETS
"""
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import sys

from desktop import baked_shaders
import import_cache
from desktop import check_preloads
from web.split_pck import Pack

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / "game"
BUILD = ROOT / "build"
PROJECT = BUILD / "desktop-game"
OUT = BUILD / "desktop"
NAME = "Roadster Racing"
PRESET, SUFFIX, LIB, ARCHIVE = {
    "linux": ("Linux", ".x86_64", "libracer_godot.so", "Linux-x86_64"),
    "win32": ("Windows", ".exe", "racer_godot.dll", "Windows-x86_64"),
    "darwin": ("macOS", ".app", "libracer_godot.dylib", "macOS"),
}[sys.platform]
MAC = PRESET == "macOS"
TARGETS = ["aarch64-apple-darwin", "x86_64-apple-darwin"] if MAC else ["host"]
LIBS = BUILD / "library"
SESSION = BUILD / "material-session"
SHADERS = BUILD / "mac-shaders"
EDITOR = os.environ.get("GODOT", "godot")
# CI restores the imported assets from a cache (tools/import_cache.py).
IMPORT_CACHE = os.environ.get("RACER_IMPORT_CACHE") == "1"
PLAYER = OUT / (NAME + SUFFIX)


def run(*args, cwd=ROOT, **kwargs):
    print("+", *args, flush=True)
    subprocess.run(args, cwd=cwd, check=True, **kwargs)


def player_api(sim):
    metadata = json.loads(subprocess.check_output(["cargo", "metadata", "--locked", "--format-version=1"], cwd=sim))
    package = next(p for p in metadata["packages"] if p["name"] == "gdextension-api")
    source = Path(package["manifest_path"]).parent / "src/4.7/extension_api.json"
    api = json.loads(source.read_bytes())
    classes = {
        "AudioEffect", "AudioEffectInstance", "AudioServer", "AudioStream", "AudioStreamPlayback",
        "ClassDB", "Engine", "FileAccess", "MainLoop", "Node", "OS", "Object", "PackedScene",
        "RefCounted", "Resource", "ResourceLoader", "ResourceSaver", "SceneTree", "Script",
        "ScriptExtension", "ScriptLanguage", "ScriptLanguageExtension", "Time",
    }
    for cls in api["classes"]:
        if cls["name"] not in classes:
            cls.pop("methods", None)
            cls.pop("properties", None)
    data = json.dumps(api, ensure_ascii=False).encode()
    path = BUILD / f"player-api-{hashlib.sha256(data).hexdigest()[:16]}.json"
    BUILD.mkdir(exist_ok=True)
    path.write_bytes(data)
    return path


def library(target):
    """Compile the simulation for one target and leave it in LIBS/<target>."""
    sim = ROOT / "sim"
    cargo = ["cargo", "build", "--locked", "--release", "-p", "racer_godot"]
    built = sim / "target/release" / LIB
    env = dict(os.environ)
    if target != "host":
        # Xcode 27's strip can misalign __LINKEDIT in Rust's host proc macros.
        env.update(MACOSX_DEPLOYMENT_TARGET="14.0", CARGO_PROFILE_RELEASE_STRIP="none")
        run("rustup", "target", "add", target)
        cargo += ["--target", target]
        built = sim / "target" / target / "release" / LIB
    elif not MAC:
        env["GDRUST_GODOT_API_JSON"] = str(player_api(sim))
        cargo += ["--no-default-features", "--features", "player-api"]
    run(*cargo, cwd=sim, env=env)
    dest = LIBS / target / LIB
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(built, dest)


def stage():
    """Start each export with fresh sources and no geometry from another build."""
    imported, kept = PROJECT / ".godot/imported", BUILD / "desktop-imported"
    if kept.exists():
        shutil.rmtree(kept)
    if IMPORT_CACHE and imported.exists():
        imported.rename(kept)
    if PROJECT.exists():
        shutil.rmtree(PROJECT)
    shutil.copytree(GAME, PROJECT, ignore=shutil.ignore_patterns(".godot", "bin", "baked_start"))
    if kept.exists():
        imported.parent.mkdir()
        kept.rename(imported)


def native():
    # CI compiles each target in its own job, or reuses a library built from the
    # same sources, and puts them all in LIBS first.
    prebuilt = os.environ.get("RACER_PREBUILT_LIBS") == "1"
    for target in TARGETS:
        if not prebuilt:
            library(target)
        elif not (LIBS / target / LIB).is_file():
            sys.exit(f"RACER_PREBUILT_LIBS is set but {LIBS / target / LIB} is missing")
    libs = [LIBS / target / LIB for target in TARGETS]
    dest = PROJECT / "bin" / LIB
    dest.parent.mkdir(exist_ok=True)
    if MAC:
        run("lipo", "-create", *libs, "-output", dest)
        run("codesign", "--force", "--sign", "-", dest)
    else:
        shutil.copy2(libs[0], dest)


def checked_headless(exe, step, *args, cwd=ROOT, success="Godot Engine"):
    # A script error can still leave Godot with a zero exit status.
    log = BUILD / f"desktop-{step}.log"
    log.unlink(missing_ok=True)
    run(exe, "--headless", "--log-file", log, *args, cwd=cwd, timeout=180)
    output = log.read_text(encoding="utf-8")
    if success not in output or "ERROR:" in output:
        sys.exit(f"Desktop {step} failed:\n{output}")


def metal_compiler():
    """Whether the lookup Godot's exporter makes finds a compiler. xcrun can keep returning
    Xcode's placeholder after the toolchain is installed, until its cache is dropped."""
    compiler = ["xcrun", "-sdk", "macosx", "metal", "--version"]
    if subprocess.run(compiler, capture_output=True).returncode == 0:
        return True
    subprocess.run(["xcrun", "--kill-cache"], capture_output=True)
    return subprocess.run(compiler, capture_output=True).returncode == 0


def can_bake_shaders():
    """Whether this computer can compile the Mac app's Metal shaders ahead of time."""
    if not MAC:
        return False
    missing = None
    if platform.machine() != "arm64":
        missing = "an Apple silicon Mac"
    elif not metal_compiler():
        missing = "Xcode's Metal toolchain (xcodebuild -downloadComponent MetalToolchain)"
    if missing and os.environ.get("CI"):
        sys.exit(f"Baking the Metal shaders needs {missing}")
    if missing:
        print(f"warning: the first launch will compile every shader, because baking them needs {missing}", file=sys.stderr)
    return not missing


def windowed(step, *args, project=PROJECT, **env):
    """Run the editor with the game's renderer, which the shader baker needs."""
    log = BUILD / f"desktop-{step}.log"
    log.unlink(missing_ok=True)
    run(EDITOR, "--rendering-driver", "metal", "--rendering-method", "forward_plus", "--audio-driver", "Dummy",
        "--log-file", log, "--path", project, *args, env={**os.environ, "GODOT_MTL_SHADER_LOAD_STRATEGY": "lazy", **env})
    return log.read_text(encoding="utf-8")


def shader_key():
    """What the compiled shaders depend on. The material step lists what decides each
    material's shader. Every other file but the scripts counts, except that only the name
    matters for pictures, sounds, fonts and data."""
    key = hashlib.sha256()
    for args in ([EDITOR, "--version"], ["xcrun", "-sdk", "macosx", "metal", "--version"],
                 ["xcrun", "-sdk", "macosx", "--show-sdk-version"]):
        key.update(subprocess.run(args, capture_output=True, text=True, check=True).stdout.splitlines()[0].encode() + b"\0")
    for file in (Path(__file__), ROOT / "tools/desktop/bake_materials.gd", ROOT / "tools/desktop/baked_shaders.py", ROOT / "tools/web/reblock_pack.py"):
        key.update(file.read_bytes() + b"\0")
    key.update(next(SESSION.rglob("shader_inputs.txt")).read_bytes() + b"\0")
    names_only = {".png", ".jpg", ".jpeg", ".webp", ".svg", ".hdr", ".exr", ".ogg", ".wav", ".mp3", ".ttf", ".otf", ".woff2", ".json", ".txt", ".md"}
    for file in sorted(GAME.rglob("*")):
        path = file.relative_to(GAME)
        if path.parts[0] in (".godot", "bin", "baked_start", "tests", "web") or file.suffix in (".gd", ".uid") or not file.is_file():
            continue
        key.update(path.as_posix().encode() + b"\0")
        if path.with_suffix("").suffix not in names_only and file.suffix not in names_only:
            key.update(hashlib.sha256(file.read_bytes()).digest())
    return key.hexdigest()


def keep_shaders(key):
    """Keep the pack's compiled shaders for later builds with the same key."""
    shutil.rmtree(SHADERS, ignore_errors=True)
    pack = Pack(next(PLAYER.rglob("*.pck")))
    for entry in pack.entries:
        if entry["res"].startswith(baked_shaders.FOLDER):
            file = SHADERS / "files" / entry["res"].removeprefix("res://")
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(pack.data[entry["ofs"]:entry["ofs"] + entry["size"]])
    (SHADERS / "key").write_text(key)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.write(f"shaders={key}\n")


def session_shaders(home):
    """The shaders Godot compiled and saved while the game ran with this home folder."""
    caches = list(home.rglob("shader_cache"))
    if not caches:
        sys.exit(f"The game left no shader cache in {home}")
    return sorted({file.relative_to(folder).as_posix() for folder in caches for file in folder.rglob("*.metal.cache")})


def used_shaders(home):
    """The shaders Godot had compiled and saved just before the session quit."""
    return set(next(home.rglob("shaders_used.txt")).read_text(encoding="utf-8").split())


def shutdown_shaders():
    """The shaders that Godot itself saves only while it quits, because nothing draws with them."""
    blank = BUILD / "blank"
    shutil.rmtree(blank, ignore_errors=True)
    home = blank / "home"
    home.mkdir(parents=True)
    # How the sky's reflections are stored is part of every scene shader's name.
    sky = [line for line in (PROJECT / "project.godot").read_text(encoding="utf-8").splitlines() if line.startswith("reflections/sky_reflections/")]
    (blank / "project.godot").write_text("\n".join(["config_version=5", "", "[rendering]", "", *sky, ""]), encoding="utf-8")
    windowed("blank", "--script", ROOT / "tools/desktop/blank_session.gd", project=blank, HOME=str(home), CFFIXED_USER_HOME=str(home))
    return set(session_shaders(home)) - used_shaders(home)


def check_session_shaders(player):
    """Play the packaged game with no shader cache. Godot saves every shader it has to
    compile, so an empty cache before it quits means the pack had them all."""
    home = BUILD / "shader-session"
    shutil.rmtree(home, ignore_errors=True)
    home.mkdir(parents=True)
    log = BUILD / "desktop-session.log"
    log.unlink(missing_ok=True)
    env = {**os.environ, "HOME": str(home), "CFFIXED_USER_HOME": str(home), "PHONE_RACER_LINKS": "0",
           "GODOT_MTL_SHADER_LOAD_STRATEGY": "lazy", "PHONE_RACER_BENCH": str(ROOT / "tools/desktop/shader_session.gd")}
    env.setdefault("CHECK_TIERS", "default,max")
    run(player / "Contents/MacOS" / NAME, "--audio-driver", "Dummy", "--log-file", log, cwd=home, env=env, timeout=2400)
    output = log.read_text(encoding="utf-8")
    print(output, flush=True)
    if "shader_session: finished" not in output or "SCRIPT ERROR" in output:
        sys.exit("The packaged game didn't finish the shader check")
    missing = sorted(used_shaders(home))
    if missing:
        sys.exit(f"{len(missing)} shaders the game needs aren't in the pack:\n" + "\n".join(missing))
    print("The pack has every shader the session used")


def export():
    # Only the dedicated build directory may contain the optional engine and
    # redistributable runtime files. Never install it over a user's templates.
    template = os.environ.get("GODOT_CUSTOM_TEMPLATE")
    if template:
        binary = Path(template).resolve(strict=True)
        config = PROJECT / "export_presets.cfg"
        index = {"Linux": 3, "Windows": 4, "macOS": 5}[PRESET]
        key = f"[preset.{index}.options]"
        options = f'{key}\ncustom_template/release="{binary.as_posix()}"'
        config.write_text(config.read_text(encoding="utf-8").replace(key, options), encoding="utf-8")
        for file in binary.parent.iterdir():
            if file.is_file() and file != binary:
                shutil.copy2(file, OUT / file.name)

    if IMPORT_CACHE:
        import_cache.prune(PROJECT)
    run(EDITOR, "--headless", "--path", PROJECT, "--import")
    if IMPORT_CACHE:
        import_cache.record(PROJECT)
    checked_headless(EDITOR, "bake", "--path", PROJECT, "--script", (ROOT / "tools/web/bake_start.gd").as_posix(),
                     "--", "--desktop", success="bake_start: verified")
    if not can_bake_shaders():
        run(EDITOR, "--headless", "--path", PROJECT, "--export-release", PRESET, PLAYER)
        return
    shutil.rmtree(SESSION, ignore_errors=True)
    SESSION.mkdir(parents=True)
    output = windowed("materials", "--script", ROOT / "tools/desktop/bake_materials.gd",
                      HOME=str(SESSION), CFFIXED_USER_HOME=str(SESSION))
    if "bake_materials: saved" not in output or "SCRIPT ERROR" in output:
        sys.exit(f"Desktop materials failed:\n{output}")
    key = shader_key()
    if (SHADERS / "key").is_file() and (SHADERS / "key").read_text() == key:
        print(f"Reusing the compiled shaders {key}", flush=True)
        config = PROJECT / "export_presets.cfg"
        mac = "[preset.5.options]"
        before, options = config.read_text(encoding="utf-8").split(mac)
        config.write_text(before + mac + options.replace("shader_baker/enabled=true", "shader_baker/enabled=false", 1), encoding="utf-8")
        run(EDITOR, "--headless", "--path", PROJECT, "--export-release", PRESET, PLAYER)
        return SHADERS / "files"
    print(f"Compiling the shaders {key}", flush=True)
    output = windowed("export", "--export-release", PRESET, PLAYER)
    for problem in ("Metal shader baking limited to SPIR-V", "disabling shader baking", "Metal compiler", "Project export"):
        if any("ERROR:" in line or "WARNING:" in line for line in output.splitlines()
               if problem in line and "created empty library" not in line):
            sys.exit(f"Desktop export couldn't bake the shaders:\n{output}")
    return key


def recompress(shaders=None):
    """Rewrite the pack's compressed resources in larger blocks, so the ZIP shrinks."""
    pack = next((PLAYER / "Contents/Resources" if MAC else OUT).glob("*.pck"))
    # Reading a model's dependencies in the garage decompresses its first block, on the
    # main thread. 256 KiB blocks save most of what 1 MiB ones do and add about 0.3 ms
    # to that for the roadster instead of 1.8.
    run(sys.executable, ROOT / "tools/web/reblock_pack.py", "--block-size", str(256 << 10), *(["--add", shaders] if isinstance(shaders, Path) else ["--shaders"] if MAC else []), pack)
    if MAC:
        # The app's signature covers the pack. Nested code keeps its own.
        run("codesign", "--force", "--sign", "-", "--preserve-metadata=entitlements", PLAYER)


def smoke_test():
    base = PLAYER / "Contents/Resources" if MAC else OUT
    lib = PLAYER / "Contents/Frameworks" / LIB if MAC else OUT / LIB
    exe = PLAYER / "Contents/MacOS" / NAME if MAC else PLAYER
    if not lib.is_file():
        sys.exit(f"Missing native simulation library {lib}")
    if MAC:
        # Xcode 27 lipo accepts a single architecture per verification.
        for binary in (lib, exe):
            for arch in ("arm64", "x86_64"):
                run("lipo", binary, "-verify_arch", arch)
        run("codesign", "--verify", "--deep", "--strict", PLAYER)
        info = plistlib.loads((PLAYER / "Contents/Info.plist").read_bytes())
        for key in ("NSLocalNetworkUsageDescription", "NSBluetoothAlwaysUsageDescription"):
            if not info.get(key):
                sys.exit(f"Missing {key} in Info.plist")
        if "_roadster-link._tcp" not in info.get("NSBonjourServices", []):
            sys.exit("Missing _roadster-link._tcp in NSBonjourServices")
    # Headless startup cannot exercise the GPU. Verify that the raw sources
    # loaded dynamically by the Vulkan compositor survived the Godot export.
    pack = Pack(next(base.glob("*.pck")))
    if can_bake_shaders():
        total, source = baked_shaders.summary(pack)
        print("Baked shaders:", dict(total), "compiled at runtime:", dict(source), flush=True)
        if not total["libraries"] or total["source_stages"] or total["runtime_variants"]:
            sys.exit("The pack's Metal shaders weren't compiled")
        created = session_shaders(SESSION)
        missing = [name for name in created if baked_shaders.FOLDER + name not in pack.by_path]
        unused = shutdown_shaders() if missing else set()
        for name in filter(unused.__contains__, missing):
            print("Saved only while Godot quits:", name)
        missing = [name for name in missing if name not in unused]
        print(f"The game created {len(created)} shader files while its materials were saved; {len(missing)} aren't in the pack")
        if missing or not any(name.startswith("SceneForwardClustered") for name in created):
            sys.exit("Missing shaders:\n" + "\n".join(missing))
    for file in (GAME / "tools/desktop/rt").glob("*.glslinc"):
        path = "res://" + file.relative_to(GAME).as_posix()
        if path not in pack.by_path or not pack.text(path):
            sys.exit(f"Missing ray tracing shader {path}")
    # All these files load by path, so an incomplete pack could silently
    # regenerate their contents and still pass the startup test.
    for file in (PROJECT / "baked_start").glob("*.res"):
        path = "res://" + file.relative_to(PROJECT).as_posix()
        if path not in pack.by_path or not pack.by_path[path]["size"]:
            sys.exit(f"Missing startup geometry {path}")
    check_preloads.check(pack, PROJECT)
    checked_headless(exe, "startup", "--audio-driver", "Dummy", "--quit-after", "10", cwd=OUT)


def package():
    shutil.copy2(ROOT / "CREDITS.md", OUT)
    for license in (GAME / "ui/fonts").glob("*.txt"):
        shutil.copy2(license, OUT)
    target = BUILD / f"Roadster-Racing-{ARCHIVE}.zip"
    target.unlink(missing_ok=True)
    if MAC:
        run("ditto", "-c", "-k", "--norsrc", OUT, target)
    else:
        shutil.make_archive(str(target.with_suffix("")), "zip", OUT)
    print(f"Ready: {target} ({target.stat().st_size:,} bytes)")


if __name__ == "__main__":
    os.environ.update(PHONE_RACER_PORT="0", PHONE_RACER_NO_SAVE="1")
    if sys.argv[1:2] == ["--library"]:
        library(sys.argv[2])
        sys.exit()
    if sys.argv[1:2] == ["--check-shaders"]:
        check_session_shaders(Path(sys.argv[2]).resolve())
        sys.exit()
    if OUT.exists():
        shutil.rmtree(OUT)
    OUT.mkdir(parents=True)
    stage()
    native()
    shaders = export()
    recompress(shaders)
    smoke_test()
    if isinstance(shaders, str):
        keep_shaders(shaders)
    package()
