#!/usr/bin/env python3
"""Checks that template.py only ever exports with the engine it was asked for."""
import contextlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock
import zipfile

import template

PRESETS = """[preset.0]

name="iOS"
[preset.0.options]

custom_template/debug="{device}"
custom_template/release="{device}"
shader_baker/enabled=true

[preset.1]

name="iOS Simulator"
[preset.1.options]

custom_template/debug="{simulator}"
custom_template/release="{simulator}"

[preset.2]

name="Web"
[preset.2.options]

custom_template/debug=""
custom_template/release=""
"""
TAG = "4.8-dlss.1"
ENVIRONMENT = {
    "RACER_IOS_TEMPLATE": "",
    "GODOT_IOS": "",
    "GIT_CONFIG_GLOBAL": os.devnull,
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "test",
    "GIT_AUTHOR_EMAIL": "test@example.invalid",
    "GIT_COMMITTER_NAME": "test",
    "GIT_COMMITTER_EMAIL": "test@example.invalid",
}


class TemplateTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.enter(mock.patch.dict(os.environ, ENVIRONMENT))
        self.git("init", "-q", "fork.git")
        self.git("-C", "fork.git", "commit", "-q", "--allow-empty", "-m", "engine")
        self.git("-C", "fork.git", "tag", TAG)
        self.commit = self.git("-C", "fork.git", "rev-parse", "HEAD")
        self.release = self.root / f"fork/releases/download/{TAG}/ios.zip"
        self.release.parent.mkdir(parents=True)
        self.write_template(self.release)
        self.builds = []
        self.build_fails = False
        self.patch(template, "STORE", self.root / "store")
        self.patch(template, "USE", "fork")
        self.patch(template, "run", self.run_command)
        self.patch(template.time, "sleep", lambda seconds: None)
        self.pin(template.digest(self.release))
        self.errors = self.enter(contextlib.redirect_stderr(io.StringIO()))

    def enter(self, context):
        self.addCleanup(context.__exit__, None, None, None)
        return context.__enter__()

    def patch(self, target, name, value):
        self.enter(mock.patch.object(target, name, value))

    def pin(self, sha256, commit=None):
        fork = template.Engine((self.root / "fork").as_uri(), TAG, commit or self.commit, sha256)
        stock = template.STOCK._replace(sha256=template.digest(self.release))
        self.patch(template, "ENGINES", {"fork": fork, "build-from-fork": fork._replace(sha256=None), "stock": stock})

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.root, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()

    def write_template(self, path):
        with zipfile.ZipFile(path, "w") as archive:
            for mode in ("debug", "release"):
                archive.writestr(f"libgodot.ios.{mode}.xcframework/ios-arm64/libgodot.a", f"{mode} engine {self.commit}")

    def run_command(self, *command, cwd=None):
        command = [str(part) for part in command]
        if command[0] == "git":
            subprocess.run(command, cwd=cwd, check=True)
        elif command[0].endswith("heavy.py"):
            self.builds.append(command)
            if self.build_fails:
                raise subprocess.CalledProcessError(2, command)
            (cwd / "bin").mkdir(exist_ok=True)
            self.write_template(cwd / "bin/godot_ios.zip")
            for name in ("godot.macos.editor.arm64", "libgodot.ios.template_debug.arm64.simulator.a"):
                (cwd / "bin" / name).write_text(name)

    def on_a_mac(self):
        self.patch(template.sys, "platform", "darwin")

    def fails(self, message, function, *args):
        with self.assertRaises(SystemExit) as stopped:
            function(*args)
        self.assertIn(message, str(stopped.exception))

    def stored(self):
        return sorted(p.name for p in template.STORE.rglob("*") if p.is_file() and p.name != "lock")

    def editor(self, version):
        program = self.root / f"editor {version}"
        program.write_text(f"#!/bin/sh\necho {version}\n")
        program.chmod(0o755)
        return program

    def game(self, presets):
        (self.root / "export_presets.cfg").write_text(presets)
        return self.root

    def test_only_the_named_preset_changes(self):
        editor = self.editor(f"4.8.stable.custom_build.{self.commit[:9]}")
        path = template.template().as_posix()
        for old in ("", "/an/older/template.zip"):
            values = {"device": old, "simulator": old}
            for preset, name in (("iOS", "device"), ("iOS Simulator", "simulator")):
                game = self.game(PRESETS.format(**values))
                template.use(game, preset, editor)
                self.assertEqual((game / "export_presets.cfg").read_text(), PRESETS.format(**{**values, name: path}))

    def test_the_games_presets_have_what_it_changes(self):
        editor = self.editor(f"4.8.stable.custom_build.{self.commit[:9]}")
        text = (template.TOOLS.parent / "game/export_presets.cfg").read_text()
        for preset in ("iOS", "iOS Simulator"):
            game = self.game(text)
            template.use(game, preset, editor)
            changed = set((game / "export_presets.cfg").read_text().splitlines()) - set(text.splitlines())
            self.assertEqual(changed, {f'custom_template/{mode}="{template.template()}"' for mode in ("debug", "release")})

    def test_a_missing_preset_or_setting_fails(self):
        editor = self.editor(f"4.8.stable.custom_build.{self.commit[:9]}")
        self.fails("no iOS export preset", template.use, self.game(PRESETS.replace('"iOS"', '"iPadOS"')), "iOS", editor)
        self.fails("needs custom_template", template.use, self.game(PRESETS.replace("custom_template/debug", "debug")), "iOS", editor)

    def test_only_the_matching_editor_bakes_shaders(self):
        for version in ("4.8.stable.official.6b1d9928d", "4.8.stable.custom_build", "4.8.stable"):
            game = self.game(PRESETS)
            self.fails(f"built from {self.commit[:9]}", template.use, game, "iOS", self.editor(version))
            self.assertEqual((game / "export_presets.cfg").read_text(), PRESETS)
            template.use(game, "iOS Simulator", self.editor(version))
        os.environ["RACER_IOS_TEMPLATE"] = "stock"
        template.use(self.game(PRESETS), "iOS", self.editor("4.8.stable.official.6b1d9928d"))

    def test_a_wrong_download_is_refused(self):
        self.pin("1" * 64)
        self.fails("1", template.template)
        self.assertIn(f"its SHA-256 is {template.digest(self.release)}", self.errors.getvalue())
        self.assertEqual(self.stored(), [])

    def test_a_missing_download_fails(self):
        self.release.unlink()
        self.fails("1", template.template)
        self.assertEqual(self.stored(), [])
        self.assertEqual(self.builds, [])

    def test_a_damaged_copy_is_downloaded_again(self):
        path = template.template()
        path.write_bytes(b"damaged")
        self.assertEqual(template.digest(template.template()), template.digest(self.release))

    def test_an_export_with_another_engine_fails(self):
        library = self.root / "PhoneRacerGame.xcframework/ios-arm64/libgodot.a"
        library.parent.mkdir(parents=True)
        for mode in ("debug", "release"):
            library.write_text(f"{mode} engine {self.commit}")
            template.check(mode, self.root)
            library.write_text(f"another engine {self.commit}")
            self.fails("is not the fork iOS template's", template.check, mode, self.root)

    def test_a_template_built_from_another_commit_fails(self):
        self.pin(template.digest(self.release), "d" * 40)
        library = self.root / "PhoneRacerGame.xcframework/ios-arm64/libgodot.a"
        library.parent.mkdir(parents=True)
        library.write_text(f"release engine {self.commit}")
        self.fails("is not built from dddddddd", template.check, "release", self.root)

    def test_stock_is_one_setting(self):
        def download(which, engine, folder):
            self.assertEqual((which, engine.tag), ("stock", "4.8-stable"))
            shutil.copy(self.release, folder)

        self.patch(template, "download", download)
        for default, asked in (("fork", "stock"), ("stock", "")):
            self.patch(template, "USE", default)
            os.environ["RACER_IOS_TEMPLATE"] = asked
            template.template()
            self.assertEqual(template.editor(), "")
        os.environ["RACER_IOS_TEMPLATE"] = "upstream"
        self.fails("no iOS template called upstream", template.template)

    def test_an_unpublished_template_is_compiled_once(self):
        self.pin(None)
        self.on_a_mac()
        for _ in range(2):
            self.assertEqual(template.digest(template.template()), template.digest(self.release))
            self.assertEqual(template.editor().name, "godot")
        self.assertEqual([[part for part in build if part.startswith(("platform=", "target="))] for build in self.builds], [
            ["platform=ios", "target=template_release"], ["platform=ios", "target=template_debug"], ["platform=macos", "target=editor"]])
        self.assertEqual(self.stored(), ["_sc_", "godot", "ios.zip"])

    def test_the_editor_keeps_its_caches_to_itself(self):
        self.pin(None)
        self.on_a_mac()
        self.assertTrue(template.editor().with_name("_sc_").is_file())

    def test_build_from_fork_ignores_the_release(self):
        self.on_a_mac()
        self.assertEqual(template.template().parent.name, template.digest(self.release))
        self.assertEqual(self.builds, [])
        with mock.patch("sys.argv", ["template.py", "--build-from-fork"]), contextlib.redirect_stdout(io.StringIO()):
            template.main()
        self.assertEqual(len(self.builds), 2)
        self.assertEqual(self.stored(), ["ios.zip", "ios.zip"])

    def test_every_build_leaves_dlss_out_and_waits_for_memory(self):
        self.pin(None)
        self.on_a_mac()
        template.template()
        template.editor()
        self.assertEqual(template.compiled("simulator", template.build_simulator).read_text(),
                         "libgodot.ios.template_debug.arm64.simulator.a")
        self.assertEqual(len(self.builds), 4)
        for build in self.builds:
            self.assertEqual(build[1:3], ["--gb", "10"])
            self.assertIn("dlss=no", build)
            self.assertLessEqual(int(next(part for part in build if part.startswith("-j"))[2:]), 6)

    def test_changing_how_it_is_built_compiles_it_again(self):
        self.pin(None)
        self.on_a_mac()

        def build_differently(source):
            template.scons(source, "platform=ios", "target=template_release", "vulkan=yes")
            return source / "bin/godot_ios.zip"

        first = template.template()
        self.patch(template, "build_template", build_differently)
        self.assertNotEqual(template.template(), first)
        self.assertEqual(len(self.builds), 3)

    def test_a_moved_tag_is_never_compiled(self):
        self.pin(None)
        self.on_a_mac()
        self.git("-C", "fork.git", "commit", "-q", "--allow-empty", "-m", "moved")
        self.git("-C", "fork.git", "tag", "-f", TAG)
        self.fails(f"not the pinned {self.commit}", template.template)
        self.assertEqual(self.builds, [])
        self.assertEqual(self.stored(), [])

    def test_a_failed_build_is_resumed(self):
        self.pin(None)
        self.on_a_mac()
        self.build_fails = True
        with self.assertRaises(subprocess.CalledProcessError):
            template.template()
        self.assertNotIn("ios.zip", self.stored())
        self.git("-C", "fork.git", "tag", "-d", TAG)
        self.build_fails = False
        template.template()
        self.assertEqual(self.stored(), ["ios.zip"])

    def test_another_editor_can_be_chosen(self):
        os.environ["GODOT_IOS"] = "/my/godot"
        self.assertEqual(template.editor(), "/my/godot")
        self.assertEqual(self.builds, [])

    def test_compiling_needs_a_mac(self):
        self.pin(None)
        self.patch(template.sys, "platform", "linux")
        self.fails("needs a Mac", template.template)


if __name__ == "__main__":
    unittest.main()
