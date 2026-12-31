#!/usr/bin/env python3
"""Tests which engine files each system exports with, and that a Mac's are one Godot build."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import build_desktop

CACHED = """
import platform, runpy, sys
sys.platform, platform.machine = sys.argv[1], lambda: "arm64"
sys.argv = [sys.argv[2], "--cached"]
runpy.run_path(sys.argv[0], run_name="__main__")
"""


class CachedEngine(unittest.TestCase):
    def variables(self, system, *files):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            script = root / "tools/dlss/release.py"
            script.parent.mkdir(parents=True)
            shutil.copy(TOOLS / "dlss/release.py", script)
            for name in files:
                file = root / "build/dlss-template" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b"engine")
            env = {**os.environ, "GITHUB_ENV": str(root / "env"), "GODOT_VERSION": "4.8"}
            subprocess.run([sys.executable, "-c", CACHED, system, script], env=env, check=True, capture_output=True, text=True)
            return (root / "env").read_text().replace(str(root / "build/dlss-template") + "/", "").split()

    def test_mac_exports_with_its_own_editor(self):
        self.assertEqual(self.variables("darwin", "macos.zip", "editor/godot"), ["GODOT_CUSTOM_TEMPLATE=macos.zip", "GODOT=editor/godot"])

    def test_linux_keeps_the_stock_editor(self):
        files = "player.x86_64", "libnvidia-ngx-dlss.so", "NVIDIA-RTX-SDK-LICENSE.txt"
        self.assertEqual(self.variables("linux", *files), ["GODOT_CUSTOM_TEMPLATE=player.x86_64"])

    def test_missing_and_extra_files_fail(self):
        for files in (["macos.zip"], ["macos.zip", "editor/godot", "player.x86_64"]):
            with self.assertRaises(subprocess.CalledProcessError) as failed:
                self.variables("darwin", *files)
            self.assertIn("Unexpected or incomplete release files", failed.exception.stderr)


class CheckEngine(unittest.TestCase):
    def check(self, *versions):
        with tempfile.TemporaryDirectory() as folder:
            editor, player = Path(folder) / "editor", Path(folder) / "player"
            for file, version in zip((editor, player), versions):
                file.write_text(f"#!/bin/sh\necho {version}\n")
                file.chmod(0o755)
            with mock.patch.object(build_desktop, "EDITOR", str(editor)):
                build_desktop.check_engine(player)

    def test_same_build(self):
        self.check("4.8.stable.custom_build.de78ab84d", "4.8.stable.custom_build.de78ab84d")

    def test_another_build_fails(self):
        with self.assertRaisesRegex(SystemExit, "can't find them"):
            self.check("4.8.stable.official.6b1d9928d", "4.8.stable.custom_build.de78ab84d")


if __name__ == "__main__":
    unittest.main()
