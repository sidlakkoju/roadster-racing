"""The engine the web version runs on: Godot's web export template, checked by SHA-256.

    template.py <web game copy>           download it if needed and export with it
    template.py --check <build folder>    fail unless the export has its engine

"fork" is https://github.com/sidlakkoju/godot-dlss, which starts the web game sooner by
not compiling scene shaders that nothing draws. "stock" is Godot's own release.
RACER_WEB_TEMPLATE=stock or =fork builds either one, for comparisons.
"""
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile

# To go back to Godot's own engine, change this to "stock".
USE = "fork"

NAME = "web_dlink_nothreads_release.zip"
# The fork's CI built this file from the commit the tag names.
FORK = "https://github.com/sidlakkoju/godot-dlss/releases/download/4.8-dlss.9/" + NAME
STOCK = "https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz"
SHA256 = {
    "fork": "85446604c345ddc9f9a0ca5d472cb29aff55370aaf6b56e526699cd04fa14cb0",
    "stock": "24dd29952a65a6d5f10991d51f097b66fe6712de2f8078baae234437cf81b745",
}
STORE = Path(os.environ.get("PHONE_RACER_CACHE") or Path.home() / ".cache/phone-racer") / "web-templates"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def download(which, folder):
    if which == "stock":
        fetch = Path(__file__).with_name("fetch_templates.py")
        subprocess.run([sys.executable, str(fetch), STOCK, str(folder), NAME], check=True)
        return
    with urllib.request.urlopen(FORK, timeout=60) as response:
        (folder / NAME).write_bytes(response.read())


def template():
    """The template's path. Downloads it unless a verified copy is there."""
    which = os.environ.get("RACER_WEB_TEMPLATE") or USE
    if which not in SHA256:
        sys.exit(f"template.py: no web template called {which}. Use fork or stock.")
    path = STORE / SHA256[which] / NAME
    if path.is_file() and digest(path) == SHA256[which]:
        return which, path
    path.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(1, 4):
        with tempfile.TemporaryDirectory(dir=path.parent) as folder:
            try:
                download(which, Path(folder))
                found = digest(Path(folder) / NAME)
                if found == SHA256[which]:
                    os.replace(Path(folder) / NAME, path)
                    return which, path
                problem = f"its SHA-256 is {found}, not {SHA256[which]}"
            except (OSError, subprocess.CalledProcessError) as error:
                problem = error
        print(f"template.py: attempt {attempt} to get the {which} web template failed: {problem}", file=sys.stderr)
        if attempt < 3:
            time.sleep(5 * attempt)
    sys.exit(1)


def use(copy):
    which, path = template()
    presets = Path(copy) / "export_presets.cfg"
    text = presets.read_text(encoding="utf-8")
    number = re.search(r'^\[preset\.(\d+)\]\n\nname="Web"\n', text, re.M)
    if not number:
        sys.exit("template.py: no Web export preset")
    text, changed = re.subn(
        r'(^\[preset\.%s\.options\]\n(?:(?!\[preset\.).*\n)*?custom_template/release=)".*"' % number.group(1),
        lambda match: f'{match.group(1)}"{path.as_posix()}"', text, count=1, flags=re.M)
    if not changed:
        sys.exit("template.py: the Web export preset has no custom_template/release")
    presets.write_text(text, encoding="utf-8")
    print(f"web engine: {which}, {SHA256[which][:16]}")


def check(out):
    which, path = template()
    with zipfile.ZipFile(path) as archive:
        for part in ("js", "wasm", "side.wasm"):
            if (Path(out) / f"index.{part}").read_bytes() != archive.read(f"godot.{part}"):
                sys.exit(f"template.py: index.{part} in {out} is not the {which} template's")


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        use(sys.argv[1])
