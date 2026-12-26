#!/usr/bin/env python3
import struct
import sys


def unpack(stream, layout):
    layout = struct.Struct("<" + layout)
    return layout.unpack(stream.read(layout.size))


def shader_caches(path):
    with open(path, "rb") as pack:
        magic, version, *_, base, directory = unpack(pack, "6IQQ")
        if (magic, version) != (0x43504447, 4):
            raise ValueError("unsupported pack format")
        pack.seek(directory)
        entries = []
        for _ in range(unpack(pack, "I")[0]):
            name = pack.read(unpack(pack, "I")[0]).rstrip(b"\0").decode()
            offset, size, _, flags = unpack(pack, "QQ16sI")
            if name.endswith(".metal.cache"):
                if flags:
                    raise ValueError(f"unsupported flags on {name}")
                entries.append((base + offset, size))
        for offset, size in entries:
            pack.seek(offset)
            yield pack.read(size)


def library_sizes(shader):
    magic, version, _, _, stages = struct.unpack_from("<5I", shader)
    if (magic, version) != (0x43535247, 2):
        raise ValueError("unsupported shader container")
    reflection = struct.unpack_from("<16I", shader, 20)
    position = (120 + reflection[15] + 3) & ~3
    for _ in range(reflection[11]):
        position += 4 + 88 * struct.unpack_from("<I", shader, position)[0]
    position += 16 * reflection[3] + 4 * stages
    for _ in range(stages):
        size = struct.unpack_from("<I", shader, position + 4)[0]
        position = (position + 16 + size + 3) & ~3
        yield struct.unpack_from("<I", shader, position + 48)[0]
        position += 52
    if position != len(shader):
        raise ValueError("unexpected shader container length")


def count_stages(path):
    compiled = source_only = 0
    for cache in shader_caches(path):
        magic, version, variants = struct.unpack_from("<4sII", cache)
        if (magic, version) != (b"GDSC", 4):
            raise ValueError("unsupported shader cache")
        position = 12
        for _ in range(variants):
            size = struct.unpack_from("<I", cache, position)[0]
            position += 4
            if size:
                for library in library_sizes(cache[position:position + size]):
                    if library:
                        compiled += 1
                    else:
                        source_only += 1
            position += size
        if position != len(cache):
            raise ValueError("unexpected shader cache length")
    return compiled, source_only


def main():
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <game.pck>", file=sys.stderr)
        return 2
    try:
        compiled, source_only = count_stages(sys.argv[1])
    except (OSError, ValueError, struct.error) as error:
        print(f"Can't check the Metal shaders in {sys.argv[1]}: {error}", file=sys.stderr)
        return 1
    print(f"Metal shader stages: {compiled} compiled, {source_only} source only")
    return 0 if compiled and not source_only else 1


if __name__ == "__main__":
    sys.exit(main())
