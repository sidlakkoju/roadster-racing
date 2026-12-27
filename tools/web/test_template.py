"""Checks that template.py only ever exports with the engine it was asked for."""
import contextlib
import io
from pathlib import Path
import tempfile
import unittest
from unittest import mock
import zipfile

import template

PRESETS = """[preset.0]

name="iOS"
[preset.0.options]

custom_template/release=""

[preset.1]

name="Web"
[preset.1.options]

custom_template/debug=""
custom_template/release="{old}"
variant/extensions_support=true

[preset.2]

name="Web mobile"
[preset.2.options]

custom_template/release=""
"""


class TemplateTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.good = self.root / "good.zip"
        with zipfile.ZipFile(self.good, "w") as archive:
            for part in ("js", "wasm", "side.wasm"):
                archive.writestr(f"godot.{part}", f"engine {part}")
        self.patch("STORE", self.root / "store")
        self.patch("FORK", self.good.as_uri())
        self.patch("USE", "fork")
        self.patch("SHA256", {"fork": template.digest(self.good), "stock": "0" * 64})
        for target in (mock.patch.object(template.time, "sleep"), mock.patch.dict("os.environ", RACER_WEB_TEMPLATE="")):
            target.start()
            self.addCleanup(target.stop)

    def patch(self, name, value):
        patcher = mock.patch.object(template, name, value)
        patcher.start()
        self.addCleanup(patcher.stop)

    def fails(self, function, *args):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            function(*args)

    def test_only_the_web_preset_changes(self):
        presets = self.root / "export_presets.cfg"
        for old in ("", "/an/older/template.zip"):
            presets.write_text(PRESETS.replace("{old}", old))
            with contextlib.redirect_stdout(io.StringIO()):
                template.use(self.root)
            _, path = template.template()
            self.assertEqual(presets.read_text(), PRESETS.replace("{old}", path.as_posix()))

    def test_a_wrong_download_is_refused(self):
        self.patch("SHA256", {"fork": "1" * 64})
        self.fails(template.template)
        self.assertEqual([p for p in template.STORE.rglob("*") if p.is_file()], [])

    def test_a_missing_download_fails(self):
        self.patch("FORK", (self.root / "missing.zip").as_uri())
        self.fails(template.template)

    def test_a_damaged_copy_is_downloaded_again(self):
        _, path = template.template()
        path.write_bytes(b"damaged")
        self.assertEqual(template.digest(template.template()[1]), template.SHA256["fork"])

    def test_an_export_with_another_engine_fails(self):
        for part in ("js", "wasm", "side.wasm"):
            (self.root / f"index.{part}").write_text(f"engine {part}")
        template.check(self.root)
        (self.root / "index.side.wasm").write_text("another engine")
        self.fails(template.check, self.root)

    def test_stock_is_one_setting(self):
        self.patch("USE", "stock")
        with mock.patch.object(template, "download", side_effect=lambda which, folder: self.fail(which) if which != "stock" else (folder / template.NAME).write_bytes(b"stock")):
            self.patch("SHA256", {"fork": "1" * 64, "stock": template.hashlib.sha256(b"stock").hexdigest()})
            self.assertEqual(template.template()[0], "stock")


if __name__ == "__main__":
    unittest.main()
