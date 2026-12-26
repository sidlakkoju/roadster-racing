#!/usr/bin/env python3
"""Recompresses a pack's compressed resources so the download shrinks.

    reblock_pack.py [--block-size <bytes>] [--shaders] [--add <folder>] <pack.pck>...

It rewrites each pack in place.

Godot saves imported scenes, meshes and fonts as RSCC files: the binary resource
compressed with zstd in independent 4 KiB blocks. Blocks that small compress
poorly, and the bytes zstd leaves are noise to the gzip that GitHub Pages serves
with and to the desktop ZIPs, so the pack downloads about as large as it is. This
rewrites each RSCC file at level 19 as a single zstd block, which Godot reads the
same way (its block size field is set past the end of the data, so it finds one
block), and then rewrites the pack's directory for the new offsets, sizes and MD5s.
The resources' bytes are unchanged once decompressed.

Godot decompresses a whole block to read any part of it, so asking a large model for
its dependencies decompresses all of it. --block-size splits larger files into blocks
of that many bytes: the desktop packs use 256 KiB (tools/build_desktop.py), the web
packs a single block (tools/build_web.sh).

--shaders also shrinks the Mac pack's compiled Metal shaders: it drops the source kept
beside each library, which Godot never reads, and compresses the library at level 19.
--add puts every file of a folder in the pack, at the same path under res://.

Needs the zstd command-line tool or Python 3.14's compression.zstd. Without either
it fails, except for a local web build, whose packs it leaves as they are.
"""
import argparse
import concurrent.futures
import functools
import hashlib
import os
import pathlib
import shutil
import struct
import subprocess
import sys

MAGIC = b"GDPC"
PACK_REL_FILEBASE = 2
ZSTD = 2  # Compression::MODE_ZSTD


def read_pack(data):
    """(header end, file base, directory entries [path bytes, offset, size, md5, flags])"""
    if data[:4] != MAGIC:
        sys.exit("reblock_pack.py: not a Godot pack")
    version, _major, _minor, _patch, flags, file_base, dir_offset = struct.unpack_from("<IIIIIQQ", data, 4)
    if version != 4 or flags != PACK_REL_FILEBASE:
        sys.exit("reblock_pack.py: unexpected pack format %d (flags %d); check the layout against Godot's file_access_pack.cpp" % (version, flags))
    off = dir_offset
    (count,) = struct.unpack_from("<I", data, off)
    off += 4
    entries = []
    for _ in range(count):
        (length,) = struct.unpack_from("<I", data, off)
        off += 4
        path = data[off:off + length]
        off += length
        offset, size = struct.unpack_from("<QQ", data, off)
        off += 16
        md5 = data[off:off + 16]
        off += 16
        (file_flags,) = struct.unpack_from("<I", data, off)
        off += 4
        entries.append([path, offset, size, md5, file_flags])
    if off != len(data):
        sys.exit("reblock_pack.py: data after the pack directory")
    return file_base, dir_offset, entries


def cli_unpack(data):
    return subprocess.run(["zstd", "-q", "-d", "-c"], input=data, stdout=subprocess.PIPE, check=True).stdout


def cli_pack(data):
    args = ["zstd", "-q", "-c", "-19", "--no-check", "--stream-size=%d" % len(data)]
    return subprocess.run(args, input=data, stdout=subprocess.PIPE, check=True).stdout


def codec():
    """(decompress, compress at level 19), or None when there is no zstd."""
    if shutil.which("zstd"):
        return cli_unpack, cli_pack
    try:
        from compression import zstd
    except ImportError:
        return None
    return zstd.decompress, lambda data: zstd.compress(data, 19)


def unblock(blob, unpack=None):
    """The resource inside one zstd RSCC file."""
    mode, block_size, total = struct.unpack_from("<III", blob, 4)
    if mode != ZSTD:
        raise ValueError("RSCC compression mode %d isn't zstd" % mode)
    # As FileAccessCompressed: one block more than whole blocks, the last maybe empty.
    count = total // block_size + 1
    sizes = struct.unpack_from("<%dI" % count, blob, 16)
    start = 16 + 4 * count
    end = start + sum(sizes)
    if blob[end:] != b"RSCC":
        raise ValueError("RSCC block table doesn't match the file")
    # Each block is a zstd frame of its own; zstd decodes the frames back to back.
    raw = (unpack or codec()[0])(blob[start:end])
    if len(raw) != total:
        raise ValueError("RSCC decompressed to %d bytes, expected %d" % (len(raw), total))
    return raw


def reblock(blob, unpack, pack, limit=None):
    """One RSCC file recompressed in blocks of `limit` bytes (None: a single block), or None to keep it."""
    mode, block_size, total = struct.unpack_from("<III", blob, 4)
    if mode != ZSTD:
        return None
    if total < block_size:  # already a single block
        return None
    raw = unblock(blob, unpack)
    # Godot reads total // size + 1 blocks: one, when the block is larger than the data.
    size = min(limit or total + 1, total + 1)
    blocks = [pack(raw[i:i + size]) for i in range(0, total + 1, size)]
    packed = b"".join(blocks)
    # Godot doesn't notice a block that fails to decompress, so check them here.
    if unpack(packed) != raw:
        raise ValueError("recompressed RSCC doesn't decompress to the same bytes")
    new = b"RSCC" + struct.pack("<III%dI" % len(blocks), ZSTD, size, total, *map(len, blocks)) + packed + b"RSCC"
    return new if len(new) < len(blob) else None


def shrink_shaders(blobs, targets, unpack, pack, pool):
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    from desktop import baked_shaders

    @functools.lru_cache(maxsize=None)
    def packed(library):
        code = pack(library)
        if unpack(code) != library:
            raise ValueError("a recompressed shader doesn't decompress to the same bytes")
        return code

    twins = baked_shaders.compiled_stages([blobs[i] for i in targets], unpack)
    return pool.map(lambda i: baked_shaders.shrink(blobs[i], unpack, packed, twins), targets)


def rewrite(path, unpack, pack, limit=None, shaders=False, extra=None):
    with open(path, "rb") as f:
        data = f.read()
    file_base, dir_offset, entries = read_pack(data)
    # Keep the file alignment used by the exporting editor.
    align = next(a for a in (32, 16, 8, 4, 1) if all(e[1] % a == 0 for e in entries))
    blobs = [data[file_base + e[1]:file_base + e[1] + e[2]] for e in entries]
    targets = [i for i, b in enumerate(blobs) if b[:4] == b"RSCC"]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count() or 4) as pool:
        for i, new in zip(targets, pool.map(lambda i: reblock(blobs[i], unpack, pack, limit), targets)):
            if new is not None:
                blobs[i] = new
                entries[i][3] = hashlib.md5(new).digest()
        caches = [i for i, e in enumerate(entries) if shaders and e[0].rstrip(b"\0").endswith(b".metal.cache")]
        for i, new in zip(caches, shrink_shaders(blobs, caches, unpack, pack, pool)):
            blobs[i] = new
            entries[i][3] = hashlib.md5(new).digest()
    present = {e[0].rstrip(b"\0") for e in entries}
    for file in sorted(p for p in extra.rglob("*") if p.is_file()) if extra else []:
        name = file.relative_to(extra).as_posix().encode()
        if name in present:
            raise ValueError("%s is already in the pack" % name.decode())
        blob = file.read_bytes()
        blobs.append(blob)
        entries.append([name + b"\0" * (-len(name) % 4), 0, len(blob), hashlib.md5(blob).digest(), 0])
    out = bytearray(data[:file_base])
    for entry, blob in zip(entries, blobs):
        out += b"\0" * (-(len(out) - file_base) % align)
        entry[1], entry[2] = len(out) - file_base, len(blob)
        out += blob
    out += b"\0" * (-len(out) % align)
    struct.pack_into("<Q", out, 32, len(out))  # the directory's offset
    out += struct.pack("<I", len(entries))
    for name, offset, size, md5, file_flags in entries:
        out += struct.pack("<I", len(name)) + name + struct.pack("<QQ", offset, size) + md5 + struct.pack("<I", file_flags)
    with open(path + ".tmp", "wb") as f:
        f.write(out)
    os.replace(path + ".tmp", path)
    print("%s: %d compressed resources, %.1f -> %.1f MB" % (os.path.basename(path), len(targets), len(data) / 1e6, len(out) / 1e6))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--block-size", type=int, metavar="<bytes>")
    parser.add_argument("--shaders", action="store_true")
    parser.add_argument("--add", type=pathlib.Path, metavar="<folder>")
    parser.add_argument("packs", nargs="+", metavar="<pack.pck>")
    args = parser.parse_args()
    if args.block_size is not None and args.block_size < 1:
        parser.error("the block size must be positive")
    zstd = codec()
    if zstd is None:
        # CI and the desktop build must have the small packs; a local web build may go without.
        if os.environ.get("CI") or args.block_size:
            sys.exit("reblock_pack.py: no zstd tool (or Python 3.14); install zstd")
        print("reblock_pack.py: no zstd tool (or Python 3.14), so the web packs stay as exported", file=sys.stderr)
        sys.exit(0)
    for p in args.packs:
        rewrite(p, *zstd, limit=args.block_size, shaders=args.shaders, extra=args.add)
