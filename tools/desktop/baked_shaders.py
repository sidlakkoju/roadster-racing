#!/usr/bin/env python3
"""Counts the precompiled Metal libraries in a Mac pack.

    baked_shaders.py <pack.pck>

Godot's exporter skips shader baking without failing, and a shader it couldn't
compile stays in the pack as source. See docs/BUILDING.md.
"""
from collections import Counter
from pathlib import Path
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from web.split_pck import Pack

FOLDER = "res://.godot/shader_cache/"
SUFFIX = ".metal.cache"
INVALID = 0xFFFFFFFF


def pad(n):
    return (n + 3) & ~3


def container(data):
    """(shader name, [(stage, source bytes, library bytes)]) of one RenderingShaderContainerMetal."""
    head = struct.unpack_from("<30I", data)
    if head[:4] != (0x43535247, 2, 0x42424242, 3):
        raise ValueError(f"unknown Metal shader container {head[:4]}")
    name = data[120:120 + head[20]].decode()
    if head[28] == INVALID:
        return name, []
    at = 120 + pad(head[20])
    for _ in range(head[16]):
        at += 4 + 88 * struct.unpack_from("<I", data, at)[0]
    at += 16 * head[8] + 4 * head[19]
    stages = []
    for _ in range(head[4]):
        stage, packed = struct.unpack_from("<2I", data, at)
        at += 16 + pad(packed)
        stages.append((stage, *struct.unpack_from("<2I", data, at + 44)))
        at += 52
    if at != len(data):
        raise ValueError(f"unexpected Metal shader container length for {name}")
    return name, stages


def variants(data):
    """The shader containers in one cache file. A disabled variant is empty."""
    magic, version, count = struct.unpack_from("<4s2I", data)
    if magic != b"GDSC" or version != 4:
        raise ValueError("unknown shader cache file")
    at = 12
    for _ in range(count):
        size, = struct.unpack_from("<I", data, at)
        at += 4
        yield data[at:at + size]
        at += size


def summary(pack):
    total, source = Counter(), Counter()
    for entry in pack.entries:
        if not (entry["res"].startswith(FOLDER) and entry["res"].endswith(SUFFIX)):
            continue
        total["files"] += 1
        total["bytes"] += entry["size"]
        for data in variants(pack.data[entry["ofs"]:entry["ofs"] + entry["size"]]):
            if not data:
                continue
            total["variants"] += 1
            name, stages = container(data)
            if not stages:
                total["runtime_variants"] += 1
                source[name.split(":")[0]] += 1
            for _, _, library in stages:
                total["libraries" if library else "source_stages"] += 1
                if not library:
                    source[name.split(":")[0]] += 1
    return total, source


if __name__ == "__main__":
    total, source = summary(Pack(sys.argv[1]))
    print(dict(total), "compiled on the player's Mac:", dict(source))
