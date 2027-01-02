#!/usr/bin/env python3
import os
import plistlib
import shutil
import struct
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import template

HERE = Path(__file__).resolve().parent
COMMIT = template.FORK.commit
WARNING = "WARNING: Metal shader baking limited to SPIR-V: Unable to determine toolchain properties"
EDITOR = """#!/bin/bash
[[ "$*" != --version ]] || echo "4.8.stable.custom_build.$FAKE_COMMIT"
[[ "$*" == *--export-* ]] || exit 0
echo "$FAKE_LOG"
cp export_presets.cfg "$FAKE_ROOT/exported_presets.cfg"
out=$(dirname "${@: -1}")
mkdir -p "$out/PhoneRacerGame.xcodeproj" "$out/PhoneRacerGame/dylibs/bin" "$out/PhoneRacerGame.xcframework/ios-arm64"
echo "$FAKE_ENGINE" > "$out/PhoneRacerGame.xcframework/ios-arm64/libgodot.a"
echo "dummy.cpp in Sources" > "$out/PhoneRacerGame.xcodeproj/project.pbxproj"
touch "$out/PhoneRacerGame/dummy.cpp"
cp -R "$FAKE_ROOT/game/bin/libracer_godot.ios.xcframework" "$out/PhoneRacerGame/dylibs/bin/"
[[ -z "$FAKE_PACK" ]] || cp "$FAKE_PACK" "$out/PhoneRacerGame.pck"
"""
XCRUN = """#!/bin/bash
echo "$*" >> "$FAKE_ROOT/xcrun.log"
if [[ "$*" == *iphoneos* && "$FAKE_IOS_METAL" != 0 ]]; then
  echo "error: error: cannot execute tool 'metal' due to missing Metal Toolchain" >&2
  exit "$FAKE_IOS_METAL"
fi
echo "Apple metal version 32023.928"
"""


def shader(libraries):
    reflection = [0] * 16
    reflection[14] = len(libraries)
    data = struct.pack("<5I", 0x43535247, 2, 0x42424242, 3, len(libraries))
    data += struct.pack("<16I", *reflection) + bytes(36)
    data += struct.pack(f"<{len(libraries)}I", *range(len(libraries)))
    for stage, library in enumerate(libraries):
        blob = b"source!" + library
        data += struct.pack("<4I", stage, len(blob), 0, len(blob))
        data += blob + bytes(-len(blob) % 4)
        data += struct.pack("<3I32sII", 0, 0, 0, bytes(32), 7, len(library))
    return data


def pack(path, libraries):
    variant = shader(libraries)
    cache = struct.pack("<4sIII", b"GDSC", 4, 2, 0) + struct.pack("<I", len(variant)) + variant
    name = b"shader.metal.cache\0\0"
    header = struct.pack("<6IQQ", 0x43504447, 4, 4, 8, 0, 2, 40, 40 + len(cache))
    entry = struct.pack("<II", 1, len(name)) + name + struct.pack("<QQ16sI", 0, len(cache), bytes(16), 0)
    path.write_bytes(header + cache + entry)


class ExportShaders(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        ios = self.root / "tools/ios"
        ios.mkdir(parents=True)
        for name in ("export.sh", "template.py", "check_shaders.py", "metal_sync.cpp", "libracer_godot.xcprivacy"):
            shutil.copy(HERE / name, ios)
        for name in ("web/reblock_pack.py", "web/split_pck.py", "desktop/baked_shaders.py"):
            (self.root / "tools" / name).parent.mkdir(exist_ok=True)
            shutil.copy(HERE.parent / name, self.root / "tools" / name)
        with mock.patch.object(template, "STORE", self.root / "cache/ios-templates"), \
                mock.patch.dict(os.environ, RACER_IOS_TEMPLATE="build-from-fork"):
            self.template = template.destination(template.NAME, template.build_template)
        self.template.parent.mkdir(parents=True)
        with zipfile.ZipFile(self.template, "w") as archive:
            for mode in ("debug", "release"):
                archive.writestr(f"libgodot.ios.{mode}.xcframework/ios-arm64/libgodot.a", f"{mode} engine {COMMIT}\n")
        self.script("editor", EDITOR)
        self.script("bin/xcrun", XCRUN)
        (ios / "engine.sh").write_text('editor=$GODOT_IOS\n')
        framework = self.root / "game/bin/libracer_godot.ios.xcframework"
        plist = framework / "ios-arm64/libracer_godot.framework/Info.plist"
        plist.parent.mkdir(parents=True)
        plist.write_bytes(plistlib.dumps({"MinimumOSVersion": "15.0"}))
        (self.root / "sim").mkdir()
        (framework / "Info.plist").touch()
        (self.root / "game/bin/libracer_godot.dylib").touch()
        (self.root / "game/project.godot").write_text("[rendering]\n")
        self.presets = (HERE.parents[1] / "game/export_presets.cfg").read_text()
        (self.root / "game/export_presets.cfg").write_text(self.presets)

    def script(self, name, text):
        path = self.root / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(text)
        path.chmod(0o755)

    def export(self, mode="release", libraries=(b"MTLB", b"MTLB"), log="", metal=0, commit=COMMIT, engine=None):
        path = ""
        if libraries is not None:
            path = self.root / "fake.pck"
            pack(path, libraries)
        env = dict(os.environ, FAKE_ROOT=str(self.root), FAKE_LOG=log, FAKE_PACK=str(path),
                   FAKE_IOS_METAL=str(metal), FAKE_COMMIT=commit[:9], FAKE_ENGINE=engine or f"{mode} engine {COMMIT}",
                   GODOT_IOS=str(self.root / "editor"), PHONE_RACER_CACHE=str(self.root / "cache"),
                   RACER_IOS_TEMPLATE="build-from-fork", PATH=f"{self.root / 'bin'}:{os.environ['PATH']}")
        return subprocess.run([self.root / "tools/ios/export.sh", mode], env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)

    def assert_blocked(self, result):
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("error: Metal shaders were not fully baked", result.stdout)
        self.assertNotIn("compressed resources", result.stdout)
        self.assertNotIn("Xcode project exported", result.stdout)

    def test_compiled_release_passes(self):
        result = self.export()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("2 compiled, 0 source only", result.stdout)
        self.assertIn("compressed resources", result.stdout)
        self.assertIn("Xcode project exported", result.stdout)
        self.assertEqual((self.root / "xcrun.log").read_text(), "--no-cache --sdk iphoneos metal --version\n")

    def test_placeholder_compiler_stops_before_export(self):
        result = self.export(metal=1)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("Metal toolchain for iOS is missing", result.stdout)
        self.assertFalse((self.root / "build/ios/export.log").exists())

    def test_warning_blocks_release_even_with_compiled_pack(self):
        self.assert_blocked(self.export(log=WARNING))

    def test_source_only_stage_blocks_release_without_warning(self):
        result = self.export(libraries=(b"MTLB", b""))
        self.assert_blocked(result)
        self.assertIn("1 compiled, 1 source only", result.stdout)

    def test_pack_without_stages_or_missing_blocks_release(self):
        self.assert_blocked(self.export(libraries=()))
        (self.root / "build/ios/PhoneRacerGame.pck").unlink()
        self.assert_blocked(self.export(libraries=None))

    def test_only_the_export_sees_the_template(self):
        for mode in ("debug", "release"):
            result = self.export(mode=mode)
            self.assertEqual(result.returncode, 0, result.stdout)
            exported = set((self.root / "exported_presets.cfg").read_text().splitlines()) - set(self.presets.splitlines())
            self.assertEqual(exported, {f'custom_template/{which}="{self.template}"' for which in ("debug", "release")})
            self.assertEqual((self.root / "game/export_presets.cfg").read_text(), self.presets)
            self.assertEqual((self.root / "game/project.godot").read_text(), "[rendering]\n")

    def test_editor_from_another_commit_stops_before_export(self):
        result = self.export(commit=template.STOCK.commit)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(f"is built from {COMMIT[:9]}", result.stdout)
        self.assertFalse((self.root / "build/ios/export.log").exists())
        self.assertEqual((self.root / "game/export_presets.cfg").read_text(), self.presets)

    def test_another_engine_in_the_export_fails(self):
        result = self.export(engine=f"release engine {template.STOCK.commit}")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("is not the build-from-fork iOS template's", result.stdout)
        self.assertNotIn("Xcode project exported", result.stdout)

    def test_only_a_complete_export_keeps_its_shader_cache(self):
        cache = self.root / "game/.godot/exported/file_cache"
        for mode, library, kept in (("release", b"MTLB", True), ("release", b"", False), ("debug", b"", False)):
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.touch()
            self.export(mode=mode, libraries=(b"MTLB", library))
            self.assertEqual(cache.exists(), kept, (mode, library))

    def test_debug_only_warns(self):
        result = self.export(mode="debug", libraries=(b"",), log=WARNING)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("warning: Metal shaders were not fully baked", result.stdout)
        self.assertNotIn("compressed resources", result.stdout)


if __name__ == "__main__":
    unittest.main()
