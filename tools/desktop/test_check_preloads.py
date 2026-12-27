"""Packs whose preloaded resources do and don't carry a script."""
from hashlib import md5
from pathlib import Path
import struct
import sys
import tempfile
from types import SimpleNamespace
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from desktop import check_preloads
from web import reblock_pack
from web.split_pck import Pack

SCRIPT = 'const A := preload("res://a.gd")\nvar plain := load("res://scripted.tres")\n\nfunc f() -> void:\n\tuse(preload("rock.jpg"))\n'
REMAP = b'[remap]\n\npath="res://.godot/imported/rock.%s"\n'


def compressed(raw):
    frame = reblock_pack.codec()[1](raw)
    return b"RSCC" + struct.pack("<4I", reblock_pack.ZSTD, len(raw) + 1, len(raw), len(frame)) + frame + b"RSCC"


class CheckPreloads(unittest.TestCase):
    def found(self, files, script=SCRIPT):
        with tempfile.TemporaryDirectory() as folder:
            project = Path(folder) / "project"
            (project / "world").mkdir(parents=True)
            (project / "world/trees.gd").write_text(script, encoding="utf-8")
            (project / "unshipped.gd").write_text('const T := preload("res://missing.png")\n', encoding="utf-8")
            files = {"world/trees.gd.remap": b'path="res://world/trees.gdc"\n', "world/trees.gdc": b"GDSC", **files}
            entries = [dict(path=path, bytes=data, flags=0, md5=md5(data).digest()) for path, data in files.items()]
            pack = str(Path(folder) / "game.pck")
            Pack.write(SimpleNamespace(version=4, major=4, minor=8, patch=0, flags=2), pack, entries)
            return check_preloads.problems(Pack(pack), project)

    def test_plain_image_passes(self):
        self.assertEqual(self.found({"world/rock.jpg.import": REMAP % b"ctex", ".godot/imported/rock.ctex": b"GST2"}), [])

    def test_scripted_import_fails(self):
        resource = b'[gd_resource type="ImageTexture"]\n[ext_resource type="Script" path="res://.godot/imported/jpeg.gd" id="1"]\n'
        found = self.found({"world/rock.jpg.import": REMAP % b"tres", ".godot/imported/rock.tres": resource})
        self.assertEqual(found, ["res://world/trees.gd:5 preloads res://world/rock.jpg, which carries res://.godot/imported/jpeg.gd"])

    def test_script_behind_another_compressed_resource_fails(self):
        scene = compressed(b"RSRC\0\0res://inner.tres\0" + bytes(5000))
        found = self.found({"world/rock.jpg.import": REMAP % b"scn", ".godot/imported/rock.scn": scene,
                            "inner.tres": b'path="res://helper.gd"'})
        self.assertIn("carries res://helper.gd", found[0])

    def test_other_ways_to_write_a_preload(self):
        script = "# preload('old.tres')\nconst A := preload('res://rock.v2.tres')\nconst B := preload(\n\t\"res://rock.v2.tres\")\n"
        found = self.found({"rock.v2.tres": b'path="res://inner.v2.tres"', "inner.v2.tres": b'path="res://helper.gd"'}, script)
        self.assertEqual([line.split(" ")[0] for line in found], ["res://world/trees.gd:2", "res://world/trees.gd:3"])

    def test_built_in_script_fails(self):
        found = self.found({"world/rock.jpg.import": REMAP % b"res", ".godot/imported/rock.res": b"RSRC\0GDScript\0script/source\0"})
        self.assertIn("built-in script", found[0])

    def test_missing_resource_fails(self):
        self.assertIn("isn't in the pack", self.found({})[0])


if __name__ == "__main__":
    unittest.main()
