#!/usr/bin/env python3
"""Tests baked_shaders.py on small hand-made shader containers."""
from pathlib import Path
import struct
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from desktop import baked_shaders


def container(name, stages, invalid=False):
    text = name.encode()
    head = [0] * 30
    head[:5] = [0x43535247, 2, 0x42424242, 3, len(stages)]
    head[8], head[16], head[19], head[20] = 1, 2, len(stages), len(text)
    head[28] = baked_shaders.INVALID if invalid else 2
    data = struct.pack("<30I", *head) + text + b"\0" * (-len(text) % 4)
    if invalid:
        return data
    data += struct.pack("<I", 1) + bytes(88) + struct.pack("<I", 0) + bytes(16)
    data += struct.pack("<%dI" % len(stages), *range(len(stages)))
    for i, (source, library, code) in enumerate(stages):
        data += struct.pack("<4I", i, len(code), 1, source + library) + code + b"\0" * (-len(code) % 4)
        data += struct.pack("<3I32s2I", 0, 1, 1, bytes(32), source, library)
    return data


def cache(*containers):
    return struct.pack("<4s2I", b"GDSC", 4, len(containers)) + b"".join(struct.pack("<I", len(c)) + c for c in containers)


class Pack:
    def __init__(self, files):
        self.data, self.entries = b"", []
        for path, data in files.items():
            self.entries.append({"res": path, "ofs": len(self.data), "size": len(data)})
            self.data += data


class BakedShaders(unittest.TestCase):
    def test_counts(self):
        folder = baked_shaders.FOLDER
        total, source = baked_shaders.summary(Pack({
            "res://icon.png": b"other",
            folder + "A/1/x.metal.cache": cache(container("Sky:0", [(10, 20, b"abcde"), (7, 9, b"xyz")]), b""),
            folder + "B/1/y.metal.cache": cache(container("Fog:3", [(10, 0, b"abcd")]), container("Atomic:1", [], invalid=True)),
            folder + "B/1/y.vulkan.cache": b"ignored",
        }))
        self.assertEqual(total["files"], 2)
        self.assertEqual(total["variants"], 3)
        self.assertEqual(total["libraries"], 2)
        self.assertEqual(total["source_stages"], 1)
        self.assertEqual(total["runtime_variants"], 1)
        self.assertEqual(dict(source), {"Fog": 1, "Atomic": 1})

    def test_empty(self):
        total, source = baked_shaders.summary(Pack({"res://icon.png": b"other"}))
        self.assertEqual((total["libraries"], len(source)), (0, 0))

    def test_shrink(self):
        def unpack(code):
            return code[1:]

        def pack(code):
            return b"+" + code

        compiled = container("Sky:0", [(3, 5, b"-srcLIBRA"), (2, 0, b"-ab")])
        small = baked_shaders.shrink(cache(compiled, b"", container("Atomic:1", [], invalid=True)), unpack, pack)
        first, empty, invalid = baked_shaders.variants(small)
        self.assertEqual(baked_shaders.container(first), ("Sky:0", [(0, 0, 5), (1, 2, 0)]))
        self.assertIn(b"+LIBRA", first)
        self.assertIn(b"-ab", first)
        self.assertNotIn(b"src", first)
        self.assertEqual((empty, baked_shaders.container(invalid)[1]), (b"", []))
        with self.assertRaises(ValueError):
            baked_shaders.shrink(cache(container("Sky:0", [(3, 6, b"-srcLIBRA")])), unpack, pack)

    def test_twins(self):
        def unpack(code):
            return code[1:]

        def pack(code):
            return b"+" + code

        caches = [cache(container("Sky:0", [(3, 0, b"-src")])), cache(container("Sky:1", [(3, 5, b"-srcLIBRA")]))]
        twins = baked_shaders.compiled_stages(caches, unpack)
        self.assertEqual(list(twins.values()), [b"LIBRA"])
        fixed = next(baked_shaders.variants(baked_shaders.shrink(caches[0], unpack, pack, twins)))
        self.assertEqual(baked_shaders.container(fixed), ("Sky:0", [(0, 0, 5)]))
        self.assertIn(b"+LIBRA", fixed)

    def test_unknown_format(self):
        with self.assertRaises(ValueError):
            baked_shaders.container(struct.pack("<30I", *range(30)))


if __name__ == "__main__":
    unittest.main()
