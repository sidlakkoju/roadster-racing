#!/usr/bin/env python3
"""Checks the published Linux and Windows downloads after a merge. Linux only.

    check_release.py <commit> <engine commit> <Desktop run ID> <out> [--linux-cache DIR] [--windows-cache DIR]

It compares the release notes, SHA256SUMS and the two ZIPs with what the merge commit's own
Desktop run built. The players don't record the game's commit, so that comparison is what
ties them to it. If all of that is right, it launches each player whose cache folder is
given, on a copy of that cache. The launch must report the engine, rebuild no shaders,
reach the garage, log no errors and quit.

A cache folder is a profile that check_player.py left behind, usually from the previous
release. --files takes a folder with downloads/ and built/ from an earlier check.

It only reads from GitHub, and never replaces <out>. Exits 1 if any check failed.
"""
import argparse
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys

import check_player

REPO = "sidlakkoju/roadster-racing"
ZIPS = {"Linux": "Roadster-Racing-Linux-x86_64.zip", "Windows": "Roadster-Racing-Windows-x86_64.zip"}
ARTIFACTS = {"Linux": "desktop-ubuntu-22.04", "Windows": "desktop-windows-2025"}
failed = []


def check(good, what, otherwise=""):
    print(f"ok    {what}" if good else f"FAIL  {what}{': ' + otherwise if otherwise else ''}", flush=True)
    if not good:
        failed.append(what)


def gh(*args):
    return subprocess.run(["gh", *args, "--repo", REPO], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def commit(text):
    if not re.fullmatch("[0-9a-f]{40}", text):
        raise argparse.ArgumentTypeError("give the full 40-character commit")
    return text


def check_files(options, files):
    notes = gh("release", "view", "desktop", "--json", "body", "-q", ".body")
    named = re.search(r"Linux and Windows built from ([0-9a-f]{40})", notes)
    check(named and named[1] == options.commit, "the release notes name the commit", f"they name {named[1] if named else 'none'}")
    head = gh("run", "view", options.run, "--json", "headSha", "-q", ".headSha")
    check(head == options.commit, "the Desktop run is for the commit", f"it's for {head}")
    downloads, built = files / "downloads", files / "built"
    if not options.files:
        gh("release", "download", "desktop", "-D", str(downloads), *(x for name in [*ZIPS.values(), "SHA256SUMS"] for x in ("-p", name)))
        for artifact in ARTIFACTS.values():
            gh("run", "download", options.run, "-n", artifact, "-D", str(built))
    sums = dict(reversed(line.split(maxsplit=1)) for line in (downloads / "SHA256SUMS").read_text().splitlines())
    for system, name in ZIPS.items():
        found = sha256(downloads / name)
        check(found == sums.get(name), f"{system}: the download matches SHA256SUMS", f"it's {found[:12]}, expected {sums.get(name, 'nothing')[:12]}")
        check(found == sha256(built / name), f"{system}: the download is the file that run built")


def check_launch(options, system, archive, cache):
    folder = check_player.unpack(archive, options.out / f"player-{system.lower()}")
    profile = options.out / f"profile-{system.lower()}"
    shutil.copytree(cache, profile, symlinks=True)
    r = check_player.launch(folder, options.out, system.lower(), profile, "garage,close", options.limit)
    engine = next((c["engine"] for c in r["checks"] if c["what"] == "start"), "none")
    check(engine == options.engine, f"{system}: the engine", f"it's {engine}")
    check(r["shader_misses"] == 0, f"{system}: no shaders rebuilt", f"{r['shader_misses']} rebuilt")
    check(r["garage_seconds"] is not None, f"{system}: reached the garage")
    check(r["exit"] == 0 and not r["hung"], f"{system}: quit normally", f"exit {r['exit']}, hung {r['hung']}")
    check(not r["errors"], f"{system}: no errors logged", "; ".join(r["errors"][:3]))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("commit", type=commit, help="the merge commit on main")
    parser.add_argument("engine", type=commit, help="COMMIT in tools/dlss/release.py")
    parser.add_argument("run", help="ID of the Desktop run on main for that commit")
    parser.add_argument("out", type=Path, help="a new folder")
    parser.add_argument("--linux-cache", type=Path, help="a profile to copy for the Linux launch")
    parser.add_argument("--windows-cache", type=Path, help="the same for the Windows launch, which needs PROTON")
    parser.add_argument("--files", type=Path, help="use the downloads/ and built/ in this folder instead of downloading them")
    parser.add_argument("--limit", type=float, default=300, help="seconds a launch may take")
    options = parser.parse_args()
    if options.out.exists():
        parser.error(f"{options.out} exists")
    options.out.mkdir(parents=True)
    files = options.files or options.out
    check_files(options, files)
    files_ok = not failed
    caches = {"Linux": options.linux_cache, "Windows": options.windows_cache}
    for system, cache in caches.items():
        if cache and not files_ok:
            print(f"      {system}: not launched, because a file check failed")
        elif cache:
            check_launch(options, system, files / "downloads" / ZIPS[system], cache)
        else:
            print(f"      {system}: not launched, no cache folder given")
    print(f"FAILED: {len(failed)}" if failed else "PASSED")
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()
