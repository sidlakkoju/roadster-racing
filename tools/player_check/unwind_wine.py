#!/usr/bin/env python3
"""Prints the Windows call stacks saved by wine_stacks.py: unwind_wine.py <file.wine.pickle> [threads...]

Frames are module+offset. They follow the unwind tables in the .exe and .dll files.
"""
import bisect
import pickle
import struct
import sys

REGS = "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15".split()


class Module:
    def __init__(self, path, base):
        self.name, self.base = path.rsplit("/", 1)[-1], base
        raw = open(path, "rb").read()
        pe = struct.unpack_from("<I", raw, 0x3C)[0]
        count, optional = struct.unpack_from("<H", raw, pe + 6)[0], struct.unpack_from("<H", raw, pe + 20)[0]
        self.size = struct.unpack_from("<I", raw, pe + 24 + 56)[0]
        self.image = bytearray(self.size)
        for i in range(count):
            size, at, length, offset = struct.unpack_from("<IIII", raw, pe + 24 + optional + 40 * i + 8)
            data = raw[offset:offset + min(size, length)]
            self.image[at:at + len(data)] = data
        table, length = struct.unpack_from("<II", raw, pe + 24 + 112 + 8 * 3)
        self.functions = [struct.unpack_from("<III", self.image, table + 12 * i) for i in range(length // 12)]
        self.starts = [f[0] for f in self.functions]
        self.exports = []
        table, length = struct.unpack_from("<II", raw, pe + 24 + 112)
        if length:
            n, functions, names, ordinals = struct.unpack_from("<IIII", self.image, table + 24)
            for i in range(n):
                name = struct.unpack_from("<I", self.image, names + 4 * i)[0]
                ordinal = struct.unpack_from("<H", self.image, ordinals + 2 * i)[0]
                self.exports.append((struct.unpack_from("<I", self.image, functions + 4 * ordinal)[0], self.image[name:self.image.index(0, name)].decode()))
            self.exports.sort()

    def function(self, rva):
        i = bisect.bisect_right(self.starts, rva) - 1
        return self.functions[i] if i >= 0 and rva < self.functions[i][1] else None

    def label(self, rva):
        found = self.function(rva)
        start = found[0] if found else None
        while found and self.image[found[2]] >> 3 & 4:  # chained: the function's first part
            codes = self.image[found[2] + 2]
            found = struct.unpack_from("<III", self.image, found[2] + 4 + 2 * (codes + codes % 2))
            start = found[0]
        i = bisect.bisect_right(self.exports, (rva, "~")) - 1
        near = f" ({self.exports[i][1]})" if i >= 0 and self.exports[i][0] == start else ""
        return f"{self.name}+0x{rva:x}" + (f" in function 0x{start:x}{near}" if start is not None else "")


def unwind(module, rva, r, word):
    """One frame up. Undoes the prologue recorded for the function around rva."""
    f = module.function(rva)
    first = True
    while f:
        image, at = module.image, f[2]
        flags, prolog, count, frame = image[at] >> 3, image[at + 1], image[at + 2], image[at + 3]
        done = rva - f[0] if first else prolog
        base = r[REGS[frame & 15]] - (frame >> 4) * 16 if frame & 15 and done >= prolog else r["rsp"]
        i = 0
        while i < count:
            offset, op = image[at + 4 + 2 * i], image[at + 5 + 2 * i]
            kind, info = op & 15, op >> 4
            extra = lambda n: struct.unpack_from("<H" if n == 1 else "<I", image, at + 6 + 2 * i)[0]
            live = done >= offset
            step = {0: 1, 1: 3 if info else 2, 2: 1, 3: 1, 4: 2, 5: 3, 6: 2, 8: 2, 9: 3, 10: 1}[kind]
            if live:
                if kind == 0:
                    r[REGS[info]] = word(r["rsp"]); r["rsp"] += 8
                elif kind == 1:
                    r["rsp"] += extra(2) if info else extra(1) * 8
                elif kind == 2:
                    r["rsp"] += info * 8 + 8
                elif kind == 3:
                    r["rsp"] = base
                elif kind in (4, 5):
                    r[REGS[info]] = word(base + (extra(1) * 8 if kind == 4 else extra(2)))
                elif kind == 10:
                    r["rip"], r["rsp"] = word(r["rsp"] + 8 * info), word(r["rsp"] + 8 * info + 24)
                    return
            i += step
        f = struct.unpack_from("<III", image, at + 4 + 2 * (count + count % 2)) if flags & 4 else None
        first = False
    r["rip"] = word(r["rsp"])
    r["rsp"] += 8


def main():
    saved = pickle.load(open(sys.argv[1], "rb"))
    modules = {}
    for low, high, _, name in saved["maps"]:
        if name.lower().endswith((".exe", ".dll")) and name not in modules:
            modules[name] = Module(name, low)
    for t in saved["threads"]:
        if sys.argv[2:] and t["name"] not in sys.argv[2:] and str(t["lwp"]) not in sys.argv[2:]:
            continue
        print(f"\nThread {t['lwp']} \"{t['name']}\"" + ("" if t["frame"] else ", not in a Windows call"))
        r = dict(t["frame"] or t["regs"])
        word = lambda at: struct.unpack_from("<Q", t["stack"], at - t["stack_at"])[0]
        try:
            for depth in range(60):
                m = next((m for m in modules.values() if m.base <= r["rip"] < m.base + m.size), None)
                if not m:
                    print(f"  #{depth} 0x{r['rip']:x}" if r["rip"] else "  (end)")
                    break
                rva = r["rip"] - m.base
                print(f"  #{depth} {m.label(rva - (depth > 0))}")
                unwind(m, rva, r, word)
        except (struct.error, KeyError) as error:
            print("  stopped:", error)


if __name__ == "__main__":
    main()
