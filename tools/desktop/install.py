"""Install the pinned editor and just this runner's release template for CI.

A Mac uses the editor and template that tools/dlss/release.py builds instead.
"""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
VERSION = os.environ["GODOT_VERSION"]
VERSION_DIR = f"{VERSION}.stable"
TAG = f"{VERSION}-stable"
URL = f"https://github.com/godotengine/godot/releases/download/{TAG}/Godot_v{TAG}_"

# SHA-256 for the official editor archives and individual entries inside the TPZ.
EDITORS = {
    "linux": ("linux.x86_64", "df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893"),
    "win32": ("win64.exe", "a7e86c1dcbf8a1846f5f26c3d35a2bdd222459b5fc74c52f13f4422941e38001"),
}
TEMPLATES = {
    "linux": ("linux_release.x86_64", "b82e14a8372e07ac58abf333459175bbe2c156e2c66258390dcc7adb4900a535"),
    "win32": ("windows_release_x86_64.exe", "582330ed96d4981bc408e6db5cf2c46033c5e46c43254f229a6ab1ee1711f9eb"),
}


def verify(path, expected):
    if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        sys.exit(f"Unexpected SHA-256 for {path}")


def install():
    dest = Path(os.environ["RUNNER_TEMP"]) / "godot"
    dest.mkdir(exist_ok=True)
    name, digest = EDITORS[sys.platform]
    archive = dest / "editor.zip"
    subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", archive, URL + name + ".zip"], check=True)
    verify(archive, digest)
    with ZipFile(archive) as z:
        z.extractall(dest)
    editor = dest / f"Godot_v{TAG}_{name}"
    editor.chmod(0o755)
    data = Path(os.environ["APPDATA"]) / "Godot" if sys.platform == "win32" else Path.home() / ".local/share/godot"
    subprocess.run([editor, "--version"], check=True)
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
        print(f"GODOT={editor}", file=env)
    if not os.environ.get("GODOT_CUSTOM_TEMPLATE"):
        folder = data / "export_templates" / VERSION_DIR
        name, digest = TEMPLATES[sys.platform]
        subprocess.run([sys.executable, ROOT / "tools/web/fetch_templates.py",
                        URL + "export_templates.tpz", folder, name], check=True)
        verify(folder / name, digest)


if __name__ == "__main__":
    install()
