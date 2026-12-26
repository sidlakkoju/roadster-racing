#!/usr/bin/env python3
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_export_shaders import pack

HERE = Path(__file__).resolve().parent
COMMIT = "a" * 40
GIT = f"""#!/bin/bash
case "$*" in
  "fetch origin main") ;;
  *--git-common-dir) echo "$FAKE_ROOT/.git" ;;
  rev-parse*|rev-list*) echo {COMMIT} ;;
  show*) echo 2026-01-01 ;;
  *) echo "unexpected git $*" >&2; exit 1 ;;
esac
"""
XCODEBUILD = """#!/usr/bin/env python3
import os, plistlib, sys
from pathlib import Path
with open(os.environ["FAKE_ROOT"] + "/xcodebuild.log", "a") as log:
    log.write(" ".join(sys.argv[1:]) + "\\n")
info = Path(sys.argv[sys.argv.index("-archivePath") + 1]) / "Info.plist"
data = plistlib.loads(info.read_bytes())
data["Distributions"] = [{"uploadEvent": {"state": "success"}, "uploadedBuildNumber": "7"}]
info.write_bytes(plistlib.dumps(data))
"""


class TestFlightShaders(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        ios = self.root / "tools/ios"
        ios.mkdir(parents=True)
        for name in ("testflight.sh", "check_shaders.py"):
            shutil.copy(HERE / name, ios)
        (self.root / "bin").mkdir()
        for name, text in (("git", GIT), ("codesign", "#!/bin/bash\n"), ("xcodebuild", XCODEBUILD)):
            path = self.root / "bin" / name
            path.write_text(text)
            path.chmod(0o755)

    def run_script(self, target, libraries, *options):
        scheme = "PhoneRacerGame" if target == "game" else "PhoneRacer"
        archives = self.root / "home/Library/Developer/Xcode/Archives/2026-01-01"
        self.archive = archives / f"{scheme} {COMMIT}.xcarchive"
        app = self.archive / f"Products/Applications/{scheme}.app"
        app.mkdir(parents=True)
        (self.archive / "Info.plist").write_bytes(plistlib.dumps({"ApplicationProperties": {
            "CFBundleIdentifier": f"com.phoneracer.{target}.p3x24ujsh2",
            "Team": "P3X24UJSH2",
            "ApplicationPath": f"Applications/{scheme}.app",
            "CFBundleShortVersionString": "0.1",
        }}))
        if libraries is not None:
            pack(app / "PhoneRacerGame.pck", libraries)
        env = dict(os.environ, HOME=str(self.root / "home"), FAKE_ROOT=str(self.root),
                   PATH=f"{self.root / 'bin'}:{os.environ['PATH']}")
        return subprocess.run([self.root / "tools/ios/testflight.sh", target, COMMIT, *options], env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)

    def assert_stopped(self, result):
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("1 compiled, 1 source only", result.stdout)
        self.assertIn(f"Remove it before rebuilding, or it will be reused: {self.archive}", result.stdout)
        self.assertTrue(self.archive.is_dir())
        self.assertFalse((self.root / "xcodebuild.log").exists())

    def assert_uploaded(self, result):
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("TestFlight upload confirmed", result.stdout)
        self.assertEqual((self.root / "xcodebuild.log").read_text().count("-exportArchive"), 1)

    def test_source_only_archive_stops_before_upload(self):
        self.assert_stopped(self.run_script("game", (b"MTLB", b""), "--upload"))

    def test_source_only_archive_stops_without_upload(self):
        self.assert_stopped(self.run_script("game", (b"MTLB", b"")))

    def test_compiled_archive_uploads(self):
        result = self.run_script("game", (b"MTLB", b"MTLB"), "--upload")
        self.assert_uploaded(result)
        self.assertIn("2 compiled, 0 source only", result.stdout)

    def test_controller_skips_check(self):
        result = self.run_script("controller", None, "--upload")
        self.assert_uploaded(result)
        self.assertNotIn("Metal shader", result.stdout)


if __name__ == "__main__":
    unittest.main()
