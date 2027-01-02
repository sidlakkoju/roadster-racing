#!/usr/bin/env python3
"""The engine the iPhone and iPad game runs on: Godot's iOS export template, checked by SHA-256.

Without options this gets the template ready. RACER_IOS_TEMPLATE picks another one, for comparisons:

    fork              https://github.com/sidlakkoju/godot-dlss, the default. Compiled on
                      this Mac while the pinned release has no template to download.
    build-from-fork   the same engine, always compiled on this Mac
    stock             Godot's own release

A device export compiles the Metal shaders into files named after the editor's commit. An
engine from another commit doesn't find them, so the phone compiles every shader again while
the game starts. The fork's template therefore comes with an editor from the same commit.

An editor can crash when it finds the cache of another build of the same Godot version. The
_sc_ file makes the fork's editor keep its settings and caches in its own folder.
"""
import argparse
import fcntl
import hashlib
import inspect
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
from typing import NamedTuple, Optional
import urllib.request
import zipfile


class Engine(NamedTuple):
    repository: str
    tag: str
    commit: str
    sha256: Optional[str]


USE = "fork"

NAME = "ios.zip"
FORK = Engine("https://github.com/sidlakkoju/godot-dlss", "4.8-dlss.9", "de78ab84d6e76a3bd313bf0ad6b5924951f0f5ae", None)
STOCK = Engine("https://github.com/godotengine/godot", "4.8-stable", "6b1d9928daae3867beddb1110a99468b4b09cf34",
               "03c70ecf0ae27885ca93ce942e74dd4c0d5f7354370f7fa2152ba68c24174d1e")
ENGINES = {"fork": FORK, "build-from-fork": FORK._replace(sha256=None), "stock": STOCK}
STORE = Path(os.environ.get("PHONE_RACER_CACHE") or Path.home() / ".cache/phone-racer") / "ios-templates"
TOOLS = Path(__file__).resolve().parents[1]
LIBRARY = "ios-arm64/libgodot.a"


def chosen():
    which = os.environ.get("RACER_IOS_TEMPLATE") or USE
    if which not in ENGINES:
        sys.exit(f"template.py: no iOS template called {which}. Use {', '.join(ENGINES)}.")
    return which, ENGINES[which]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(*command, cwd=None):
    subprocess.run([str(part) for part in command], cwd=cwd, check=True, stdout=sys.__stderr__)


def output(*command, cwd=None):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def download(which, engine, folder):
    release = f"{engine.repository}/releases/download/{engine.tag}/"
    if which == "stock":
        run(sys.executable, TOOLS / "web/fetch_templates.py", f"{release}Godot_v{engine.tag}_export_templates.tpz", folder, NAME)
        return
    with urllib.request.urlopen(release + NAME, timeout=60) as response, open(folder / NAME, "wb") as file:
        shutil.copyfileobj(response, file)


def discard(source):
    with tempfile.TemporaryDirectory(dir=source.parent) as folder:
        source.rename(Path(folder) / "source")


def checkout(engine, source):
    if not source.exists():
        with tempfile.TemporaryDirectory(dir=source.parent) as folder:
            clone = Path(folder) / "source"
            run("git", "-c", "advice.detachedHead=false", "clone", "-q", "--depth=1", "--branch", engine.tag,
                f"{engine.repository}.git", clone)
            clone.rename(source)
    found = output("git", "rev-parse", "HEAD", cwd=source)
    if found != engine.commit:
        discard(source)
        sys.exit(f"template.py: {engine.tag} of {engine.repository} is {found}, not the pinned {engine.commit}")


def scons(source, *settings):
    environment = source / ".venv"
    uv = environment / "bin/uv"
    if not uv.exists():
        run(sys.executable, "-m", "venv", environment)
        run(environment / "bin/python", "-m", "pip", "-q", "--disable-pip-version-check", "install", "uv==0.13.15")
    run(TOOLS / "heavy.py", "--gb", 10, uv, "tool", "run", "--python", "3.13", "--from", "scons==4.11.1",
        "--with", "zstandard==0.26.0", "scons",
        f"-j{min(os.cpu_count() or 2, 6)}", "arch=arm64", "production=yes", "dlss=no", *settings, cwd=source)


def build_template(source):
    run(sys.executable, "misc/scripts/install_accesskit.py", cwd=source)
    for target in ("template_release", "template_debug"):
        scons(source, "platform=ios", f"target={target}", "vulkan=no", "generate_bundle=yes")
    return source / "bin/godot_ios.zip"


def build_editor(source):
    scons(source, "platform=macos", "target=editor", "vulkan=no", "angle=no", "accesskit=no")
    return source / "bin/godot.macos.editor.arm64"


def build_simulator(source):
    scons(source, "platform=ios", "target=template_debug", "simulator=yes", "accesskit=no", "disable_path_overrides=no")
    return source / "bin/libgodot.ios.template_debug.arm64.simulator.a"


def destination(name, build):
    _, engine = chosen()
    recipe = engine.commit + inspect.getsource(build) + inspect.getsource(scons)
    return STORE / f"{engine.tag}-{hashlib.sha256(recipe.encode()).hexdigest()[:16]}" / name


def compiled(name, build):
    _, engine = chosen()
    path = destination(name, build)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path.with_name("lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not path.exists():
            if sys.platform != "darwin":
                sys.exit(f"template.py: {engine.tag} has no {name} to download, and compiling it needs a Mac with Xcode")
            print(f"template.py: compiling {name} from {engine.repository} at {engine.tag}, once for this Mac", file=sys.stderr)
            source = path.with_name("source")
            checkout(engine, source)
            build(source).rename(path)
            discard(source)
    return path


def template():
    which, engine = chosen()
    if not engine.sha256:
        return compiled(NAME, build_template)
    path = STORE / engine.sha256 / NAME
    if path.is_file() and digest(path) == engine.sha256:
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(1, 4):
        with tempfile.TemporaryDirectory(dir=path.parent) as folder:
            try:
                download(which, engine, Path(folder))
                found = digest(Path(folder) / NAME)
                if found == engine.sha256:
                    os.replace(Path(folder) / NAME, path)
                    return path
                problem = f"its SHA-256 is {found}, not {engine.sha256}"
            except (OSError, subprocess.CalledProcessError) as error:
                problem = error
        print(f"template.py: attempt {attempt} to get the {which} iOS template failed: {problem}", file=sys.stderr)
        if attempt < 3:
            time.sleep(5 * attempt)
    sys.exit(1)


def editor():
    which, _ = chosen()
    if os.environ.get("GODOT_IOS") or which == "stock":
        return os.environ.get("GODOT_IOS", "")
    program = compiled("godot", build_editor)
    program.with_name("_sc_").touch()
    return program


def use(game, preset, program):
    which, engine = chosen()
    presets = Path(game) / "export_presets.cfg"
    text = presets.read_text(encoding="utf-8")
    number = re.search(r'^\[preset\.(\d+)\]\n\nname="%s"\n' % re.escape(preset), text, re.M)
    options = number and re.search(r"^\[preset\.%s\.options\]\n(?:(?!\[preset\.).*\n)*" % number[1], text, re.M)
    if not options:
        sys.exit(f"template.py: no {preset} export preset")
    if "\nshader_baker/enabled=true\n" in options[0]:
        version = output(program, "--version")
        built = re.search(r"\.([0-9a-f]{9,40})$", version)
        if not built or not engine.commit.startswith(built[1]):
            sys.exit(f"template.py: {program} is {version}, but the {which} iOS template is built from {engine.commit[:9]}. "
                     "The phone would ignore the shaders this editor compiles. Unset GODOT_IOS to get the matching editor.")
    path = template()
    section, changed = re.subn(r'^(custom_template/(?:debug|release)=)".*"$',
                               lambda match: f'{match[1]}"{path.as_posix()}"', options[0], flags=re.M)
    if changed != 2:
        sys.exit(f"template.py: the {preset} export preset needs custom_template/debug and custom_template/release")
    presets.write_text(text[:options.start()] + section + text[options.end():], encoding="utf-8")


def check(mode, out):
    which, engine = chosen()
    library = (Path(out) / "PhoneRacerGame.xcframework" / LIBRARY).read_bytes()
    with zipfile.ZipFile(template()) as archive:
        if library != archive.read(f"libgodot.ios.{mode}.xcframework/{LIBRARY}"):
            sys.exit(f"template.py: the engine in {out} is not the {which} iOS template's")
    if engine.commit.encode() not in library:
        sys.exit(f"template.py: the {which} iOS template is not built from {engine.commit}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--build-from-fork", action="store_true", help="the same as RACER_IOS_TEMPLATE=build-from-fork")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--editor", action="store_true",
                        help="print the editor that matches the template, or nothing if it is the usual one")
    action.add_argument("--simulator", action="store_true",
                        help="print the arm64 simulator library, which is always compiled here")
    action.add_argument("--use", nargs=3, metavar=("GAME", "PRESET", "EDITOR"),
                        help="point a preset in a game folder at the template")
    action.add_argument("--check", nargs=2, metavar=("MODE", "FOLDER"),
                        help="fail unless an exported project has the template's engine")
    args = parser.parse_args()
    if args.build_from_fork:
        os.environ["RACER_IOS_TEMPLATE"] = "build-from-fork"
    try:
        if args.editor:
            print(editor())
        elif args.simulator:
            print(compiled("libgodot.simulator.a", build_simulator))
        elif args.use:
            use(*args.use)
        elif args.check:
            check(*args.check)
        else:
            path = template()
            which, engine = chosen()
            print(f"iOS engine: {which}, {engine.tag}, {digest(path)[:16]}")
    except subprocess.CalledProcessError as error:
        sys.exit(f"template.py: {' '.join(map(str, error.cmd))} failed with exit code {error.returncode}")


if __name__ == "__main__":
    main()
