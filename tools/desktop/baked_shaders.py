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
ZSTD = 1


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


def compiled_stages(caches, unpack):
    """The library of each stage that also appears without one, by hash. Two exporter threads
    that compile the same stage at once can share a temporary file, and one gets nothing."""
    empty, found = set(), {}
    for wanted in (False, True):
        for cache in caches:
            for data in filter(None, variants(cache)):
                for _, source, library, code, flags, tail in walk(data):
                    if not wanted and not library:
                        empty.add(tail[4:44])
                    elif wanted and library and tail[4:44] in empty and tail[4:44] not in found:
                        found[tail[4:44]] = (unpack(code) if flags else code)[source:]
    return found


def walk(data):
    """(stage, source bytes, library bytes, stored code, compression, reflection) of each stage."""
    name, stages = container(data)
    head = struct.unpack_from("<30I", data)
    at = 120 + pad(head[20])
    for _ in range(head[16] if stages else 0):
        at += 4 + 88 * struct.unpack_from("<I", data, at)[0]
    at += 16 * head[8] + 4 * head[19]
    for stage, source, library in stages:
        packed, flags = struct.unpack_from("<2I", data, at + 4)
        tail = at + 16 + pad(packed)
        yield stage, source, library, data[at + 16:at + 16 + packed], flags, data[tail:tail + 52]
        at = tail + 52


def shrink_container(data, unpack, pack, twins={}):
    """The same container without the source of its compiled stages, which Godot doesn't read."""
    name, stages = container(data)
    if not stages:
        return data
    head = struct.unpack_from("<30I", data)
    at = 120 + pad(head[20])
    for _ in range(head[16]):
        at += 4 + 88 * struct.unpack_from("<I", data, at)[0]
    at += 16 * head[8] + 4 * head[19]
    out = bytearray(data[:at])
    for stage, source, library, code, flags, tail in walk(data):
        size = source + library
        plain = unpack(code) if flags else code
        if len(plain) != size:
            raise ValueError(f"unexpected stage size in {name}")
        twin = twins.get(tail[4:44])
        if library or twin:
            plain = plain[source:] if library else twin
            code, flags, size = pack(plain), ZSTD, len(plain)
            tail = tail[:44] + struct.pack("<2I", 0, size)
        out += struct.pack("<4I", stage, len(code), flags, size) + code + b"\0" * (pad(len(code)) - len(code)) + tail
    return bytes(out)


def shrink(data, unpack, pack, twins={}):
    """A cache file with every container shrunk."""
    out = bytearray(data[:12])
    for variant in variants(data):
        if variant:
            variant = shrink_container(variant, unpack, pack, twins)
        out += struct.pack("<I", len(variant)) + variant
    return bytes(out)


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
