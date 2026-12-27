"""Run inside gdb: saves what is needed to unwind the Windows side of every thread of a
game running through Proton. gdb's own backtrace stops at Wine's system call layer.

Writes <$CHECK_STACKS>.wine.pickle. Read it with unwind_wine.py.
"""
import os
import pickle
import struct

import gdb

inferior = gdb.selected_inferior()
maps = []
with open(f"/proc/{inferior.pid}/maps") as f:
    for line in f:
        part = line.split(None, 5)
        low, high = (int(x, 16) for x in part[0].split("-"))
        maps.append((low, high, part[1], part[5].strip() if len(part) > 5 else ""))


def read(at, size):
    """As much as can be read from `at`, up to `size`."""
    for low, high, mode, _ in maps:
        if low <= at < high and "r" in mode:
            try:
                return bytes(inferior.read_memory(at, min(size, high - at)))
            except gdb.MemoryError:
                return b""
    return b""


threads = []
for thread in inferior.threads():
    thread.switch()
    reg = lambda name: int(gdb.parse_and_eval(f"(unsigned long long)${name}")) & (1 << 64) - 1
    regs = {n: reg(n) for n in ("rip", "rsp", "rbp", "rbx", "rsi", "rdi", "r12", "r13", "r14", "r15", "gs_base")}
    teb = read(regs["gs_base"], 0x30)
    base, limit = struct.unpack_from("<QQ", teb, 8) if len(teb) == 0x30 else (0, 0)
    unix = read(regs["rsp"], 1 << 17)
    frame = None
    # Wine's syscall_frame: the registers of the Windows code that made the call.
    for at in range(0, len(unix) - 0xA0, 8):
        rip, = struct.unpack_from("<Q", unix, at + 0x70)
        rsp, = struct.unpack_from("<Q", unix, at + 0x88)
        if limit <= rsp < base and any(low <= rip < high and "x" in mode and name.lower().endswith(".dll") for low, high, mode, name in maps):
            names = ("rax", "rbx", "rcx", "rdx", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rip")
            frame = dict(zip(names, struct.unpack_from("<15Q", unix, at)))
            frame["rsp"], frame["rbp"] = rsp, struct.unpack_from("<Q", unix, at + 0x98)[0]
            break
    start = frame["rsp"] if frame else limit
    threads.append({"lwp": thread.ptid[1], "name": thread.name, "regs": regs, "frame": frame, "stack_base": base, "stack_limit": limit,
                    "stack_at": start, "stack": read(start, min(base - start, 1 << 21)) if base else b""})
with open(os.environ["CHECK_STACKS"] + ".wine.pickle", "wb") as f:
    pickle.dump({"pid": inferior.pid, "maps": maps, "threads": threads}, f)
print("saved", len(threads), "threads,", sum(t["frame"] is not None for t in threads), "in a Windows call")
