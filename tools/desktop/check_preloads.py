#!/usr/bin/env python3
"""Fail if a script preload()s a resource that carries a script in the exported pack.

    check_preloads.py <pack.pck> <exported project>

Loading such a resource on a worker can freeze the loading screen for good
(godotengine/godot#120827). The worker compiling the preload() holds Godot's script
lock, and the worker loading the resource needs that lock for the script inside it.
load() the resource when it's needed instead. preload("x.gd") itself is safe.

This reads the pack because an import or a build step can add a script that the
project's own files don't show.
"""
from pathlib import Path
import posixpath
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from web import reblock_pack
from web.split_pck import Pack

PRELOAD = re.compile(r"""\bpreload\(\s*(["'])(.+?)\1""")
TARGET = re.compile(r'^path(?:\.\w+)?="(.*?)"', re.M)
PATH = re.compile(rb"res://[\w@./ -]+\.\w+")


def contents(pack, path):
    """What the game reads for `path`, or None if the pack doesn't have it."""
    for suffix in (".import", ".remap"):
        if path + suffix in pack.by_path:
            target = TARGET.search(pack.text(path + suffix))
            path = target[1] if target else path
            break
    entry = pack.by_path.get(path)
    if entry is None:
        return None
    data = pack.data[entry["ofs"]:entry["ofs"] + entry["size"]]
    return reblock_pack.unblock(data) if data[:4] == b"RSCC" else data


def script_in(pack, path, seen):
    """The first script `path` carries, itself or through what it refers to."""
    if path in seen:
        return None
    seen.add(path)
    data = contents(pack, path)
    if data is None:
        return None
    if b"script/source" in data:
        return path + " (built-in script)"
    for found in sorted(set(PATH.findall(data))):
        ref = found.decode()
        script = ref if ref.endswith(".gd") else script_in(pack, ref, seen)
        if script:
            return script
    return None


def problems(pack, project):
    found = []
    for file in sorted(project.rglob("*.gd")):
        script = "res://" + file.relative_to(project).as_posix()
        if script not in pack.by_path and script + ".remap" not in pack.by_path:
            continue
        code = "\n".join(line.split("#")[0] for line in file.read_text(encoding="utf-8").splitlines())
        for match in PRELOAD.finditer(code):
            number, path = code.count("\n", 0, match.start()) + 1, match[2]
            if "://" not in path:
                path = "res://" + posixpath.normpath(posixpath.join(posixpath.dirname(script[6:]), path))
            if path.endswith(".gd"):
                continue
            if contents(pack, path) is None:
                found.append(f"{script}:{number} preloads {path}, which isn't in the pack")
                continue
            inside = script_in(pack, path, set())
            if inside:
                found.append(f"{script}:{number} preloads {path}, which carries {inside}")
    return found


def check(pack, project):
    found = problems(pack, Path(project))
    if found:
        sys.exit("These can freeze the loading screen (see tools/desktop/check_preloads.py):\n  " + "\n  ".join(found))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    check(Pack(sys.argv[1]), sys.argv[2])
    print("No preloaded resource carries a script")
