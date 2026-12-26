"""python3 tools/web/test_reblock_pack.py"""
import hashlib
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

import reblock_pack

SCRIPT = Path(reblock_pack.__file__)
MIB = 1 << 20
ALIGN = 16
TOTALS = (0, 100, 4096, 5000, MIB - 1, MIB, MIB + 1, 2 * MIB, 2 * MIB + 12345)


def blocks(blob):
    """An RSCC file's (block size, decompressed blocks), read as Godot's FileAccessCompressed does."""
    magic, mode, size, total = struct.unpack_from("<4sIII", blob)
    assert (magic, mode, blob[-4:]) == (b"RSCC", reblock_pack.ZSTD, b"RSCC")
    lengths = struct.unpack_from("<%dI" % (total // size + 1), blob, 16)
    at = 16 + 4 * len(lengths)
    assert at + sum(lengths) + 4 == len(blob)
    unpack = reblock_pack.codec()[0]
    out = []
    for i, length in enumerate(lengths):
        out.append(unpack(blob[at:at + length]))
        assert len(out[-1]) == (size if i < len(lengths) - 1 else total % size)
        at += length
    return size, out


def files(path):
    """The pack's files as {path: (flags, bytes)}, with every offset and MD5 checked."""
    data = Path(path).read_bytes()
    base, _directory, entries = reblock_pack.read_pack(data)
    out = {}
    for name, offset, size, md5, flags in entries:
        blob = data[base + offset:base + offset + size]
        assert offset % ALIGN == 0 and len(blob) == size and hashlib.md5(blob).digest() == md5, name
        out[name] = flags, blob
    return out


def check(before, after, limit):
    """Both packs hold the same files once decompressed, `after` in blocks of at most `limit` bytes."""
    old, new = files(before), files(after)
    assert list(old) == list(new)
    for name, (flags, blob) in old.items():
        assert new[name][0] == flags, name
        if new[name][1] == blob:
            continue
        size, parts = blocks(new[name][1])
        raw = b"".join(blocks(blob)[1])
        assert b"".join(parts) == raw and size == min(limit, len(raw) + 1), name


def rscc(raw, size=4096):
    pack = reblock_pack.codec()[1]
    parts = [pack(raw[i:i + size]) for i in range(0, len(raw) + 1, size)]
    return b"RSCC" + struct.pack("<III%dI" % len(parts), reblock_pack.ZSTD, size, len(raw), *map(len, parts)) + b"".join(parts) + b"RSCC"


class ReblockPack(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.folder = Path(folder.name)
        rng = random.Random(1)
        words = [rng.randbytes(12) for _ in range(500)]
        cls.raw = {b"%d.scn\0" % n: b"".join(rng.choices(words, k=n // 12 + 1))[:n] for n in TOTALS}
        contents = [(name, rscc(raw), 0) for name, raw in cls.raw.items()] + [(b"a.gd", b"extends Node\n", 2)]
        body, directory = bytearray(), bytearray(struct.pack("<I", len(contents)))
        for name, blob, flags in contents:
            directory += struct.pack("<I", len(name)) + name + struct.pack("<QQ", len(body), len(blob))
            directory += hashlib.md5(blob).digest() + struct.pack("<I", flags)
            body += blob + b"\0" * (-len(blob) % ALIGN)
        base = 112
        head = b"GDPC" + struct.pack("<IIIIIQQ", 4, 4, 8, 0, reblock_pack.PACK_REL_FILEBASE, base, base + len(body))
        cls.pack = cls.folder / "exported.pck"
        cls.pack.write_bytes(head.ljust(base, b"\0") + body + directory)

    def reblocked(self, name, *args):
        path = self.folder / name
        shutil.copy(self.pack, path)
        subprocess.run([sys.executable, SCRIPT, *args, path], check=True, stdout=subprocess.DEVNULL)
        return path

    def test_blocks_of_1_mib(self):
        path = self.reblocked("a.pck", "--block-size", str(MIB))
        check(self.pack, path, MIB)
        self.assertLess(path.stat().st_size, self.pack.stat().st_size)
        self.assertEqual(len(blocks(files(path)[b"%d.scn\0" % (2 * MIB)][1])[1]), 3)
        self.assertEqual(path.read_bytes(), self.reblocked("b.pck", "--block-size", str(MIB)).read_bytes())

    def test_blocks_of_256_kib(self):
        path = self.reblocked("desktop.pck", "--block-size", str(MIB // 4))
        check(self.pack, path, MIB // 4)
        self.assertEqual(len(blocks(files(path)[b"%d.scn\0" % MIB][1])[1]), 5)

    def test_one_block_by_default(self):
        new = files(self.reblocked("web.pck"))
        for name, raw in self.raw.items():
            if len(raw) >= 4096:
                self.assertEqual(new[name][1], rscc(raw, len(raw) + 1))

    def test_added_files(self):
        folder = self.folder / "extra"
        (folder / ".godot/shader_cache").mkdir(parents=True)
        (folder / ".godot/shader_cache/one.metal.cache").write_bytes(b"library")
        path = self.reblocked("added.pck", "--block-size", str(MIB), "--add", str(folder))
        new = files(path)
        added = [name for name in new if name not in files(self.pack)]
        self.assertEqual([name.rstrip(b"\0") for name in added], [b".godot/shader_cache/one.metal.cache"])
        self.assertEqual((len(added[0]) % 4, new[added[0]]), (0, (0, b"library")))
        again = subprocess.run([sys.executable, SCRIPT, "--add", folder, path], capture_output=True, text=True)
        self.assertIn("already in the pack", again.stderr)

    def test_missing_zstd_fails(self):
        path = self.folder / "none.pck"
        shutil.copy(self.pack, path)
        code = "import sys, runpy; sys.modules['compression'] = None; sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name='__main__')"
        env = {k: v for k, v in os.environ.items() if k != "CI"} | {"PATH": str(self.folder)}
        done = subprocess.run([sys.executable, "-c", code, SCRIPT, "--block-size", str(MIB), path],
                              env=env, stderr=subprocess.PIPE, text=True)
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("install zstd", done.stderr)
        self.assertEqual(path.read_bytes(), self.pack.read_bytes())


if __name__ == "__main__":
    unittest.main()
