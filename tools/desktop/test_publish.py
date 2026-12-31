"""Exercise the rolling release guard offline with disposable assets."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

SCRIPTS = Path(__file__).resolve().parent
MAC = "Roadster-Racing-macOS.zip"
NAMES = ["Roadster-Racing-Linux-x86_64.zip", "Roadster-Racing-Windows-x86_64.zip", MAC, "SHA256SUMS"]


def test_publish():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        dist = root / "dist"
        dist.mkdir()
        env = dict(os.environ, PATH=tmp + ":" + os.environ["PATH"], GITHUB_SHA="a" * 40,
                   GITHUB_RUN_ID="232", GITHUB_RUN_ATTEMPT="1", NOTARY_PROFILE="test")

        def mock(name, body):
            path = root / name
            path.write_text("#!/bin/bash\nset -eu\n" + body)
            path.chmod(0o755)

        def run(script, *args, success=True):
            result = subprocess.run(["bash", SCRIPTS / script, *args], cwd=root, env=env,
                                    capture_output=True, text=True)
            assert (result.returncode == 0) == success, (result.stdout, result.stderr)
            return result.stdout if script == "publish.sh" else result.stderr

        mock("gh", """
echo "$@" >> "$PWD/log"
if [[ -n ${FAIL_RENAME:-} && "$*" == *"/assets/8 -f name=SHA256SUMS"* ]]; then exit 1; fi
case "$*" in
  *"releases/tags/desktop --jq .body") echo "${NOTES-Linux and Windows built from $(printf 'e%.0s' {1..40}). macOS}";;
  *releases/tags/desktop*)
    python3 - <<'PY'
import hashlib, json, os
from pathlib import Path
assets = json.loads(Path("assets").read_text())
for asset in assets:
    if asset["name"].startswith("next-") and not os.environ.get("CORRUPT"):
        path = Path(asset["name"].split("-", 3)[-1])
        if path.exists():
            asset["digest"] = "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest()
print(json.dumps(assets))
PY
    ;;
  *git/refs/tags/desktop*) [[ -z ${FAIL_TAG:-} ]];;
  */compare/*)
    [[ $* == *"/compare/$(printf "${PUBLISHED:-e}%.0s" {1..40})...$GITHUB_SHA "* ]]
    if grep -q 'release upload' log; then echo "${AFTER-$BEFORE}"; else echo "$BEFORE"; fi;;
esac
""")
        for name in NAMES[:-1]:
            with zipfile.ZipFile(dist / name, "w") as archive:
                archive.writestr("test", name)
        names = NAMES + ["next-232-1-" + name for name in NAMES]
        assets = [dict(name=name, id=i+1, label="Notarized " + "b"*40, digest="sha256:" + str(i)*64)
                  for i, name in enumerate(names)]
        for directory in [dist, root]:
            (directory / "assets").write_text(json.dumps(assets))

        env["BEFORE"] = "ahead"
        run("publish.sh")
        log = (dist / "log").read_text()
        assert "refs/tags/desktop -f sha=" + "a"*40 in log
        assert "next-232-1-" + MAC not in log and "Notarized " + "b"*40 in log
        assert "2"*64 + "  " + MAC in (dist / "SHA256SUMS").read_text()

        # Replaced ZIPs add their downloads to the totals in the notes. The Mac's stays.
        (dist / "assets").write_text(json.dumps([dict(a, download_count=a["id"] * 10) for a in assets]))
        env["NOTES"] = ("Linux and Windows built from " + "e"*40 + f". <!-- downloads of replaced builds: "
                        f"{NAMES[0]}=5 {NAMES[1]}=0 {MAC}=7 -->")
        (dist / "log").write_text("")
        run("publish.sh")
        assert f"replaced builds: {NAMES[0]}=15 {NAMES[1]}=20 {MAC}=7 -->" in (dist / "log").read_text()
        del env["NOTES"]
        (dist / "assets").write_text(json.dumps(assets))

        # GitHub can refuse the tag. The downloads and notes must still be finished.
        (dist / "log").write_text("")
        env["FAIL_TAG"] = "1"
        run("publish.sh")
        del env["FAIL_TAG"]
        log = (dist / "log").read_text()
        assert "built from " + "a"*40 in log and log.count("DELETE") == 3

        mock("uname", "echo Darwin")
        for cmd in ["codesign", "spctl", "xcrun", "ditto"]:
            mock(cmd, "exit 0")
        (dist / "log").unlink()
        env["PUBLISHED"] = "b"
        run("publish.sh", "--mac-only", dist)
        log = (dist / "log").read_text()
        assert "label=Notarized " + "a"*40 in log and "next-232-1-" + MAC in log
        assert "Linux and Windows built from " + "e"*40 + ". macOS universal: Notarized " + "a"*40 in log
        assert "refs/tags" not in log
        assert "next-232-1-" + NAMES[0] not in log
        sums = dict(reversed(line.split("  ")) for line in (dist / "SHA256SUMS").read_text().splitlines())
        assert sums == {NAMES[0]: "0"*64, NAMES[1]: "1"*64, MAC: hashlib.sha256((dist / MAC).read_bytes()).hexdigest()}
        for status, current in [("ahead", "true"), ("identical", "true"), ("behind", "false")]:
            env["BEFORE"] = status
            (dist / "log").write_text("")
            (root / "log").write_text("")
            assert run("publish.sh", "--mac-current").strip() == current
        for status in ["diverged", ""]:
            env["BEFORE"] = status
            run("publish.sh", "--mac-current", success=False)
        env["BEFORE"] = "identical"
        # This commit against the published one, before and after the upload.
        # Empty is a failed API call.
        both = [(), ("--mac-only", dist)]
        for modes, change, success, uploaded in [
                (both, dict(CORRUPT="yes"), False, True),
                (both, dict(BEFORE="behind"), True, False),
                (both, dict(BEFORE="diverged"), False, False),
                (both, dict(BEFORE=""), False, False),
                (both, dict(NOTES="No commit"), False, False),
                (both, dict(AFTER="behind"), True, True),
                (both, dict(AFTER="diverged"), False, True),
                (both, dict(AFTER=""), False, True)]:
            for args in modes:
                (dist / "log").write_text("")
                saved = dict(env)
                env.update(change, PUBLISHED="b" if args else "e")
                run("publish.sh", *args, success=success)
                env.clear()
                env.update(saved)
                log = (dist / "log").read_text()
                assert "PATCH" not in log and "release edit" not in log
                assert ("release upload" in log) == uploaded
                staged = 2 if args else 3
                assert log.count("DELETE") == (staged if success and uploaded else 0)
        (dist / "log").write_text("")
        env["FAIL_RENAME"] = "1"
        run("publish.sh", "--mac-only", dist, success=False)
        log = (dist / "log").read_text()
        assert "DELETE" not in log and "release edit" not in log
        assert "/assets/4 -f name=SHA256SUMS" in log and "/assets/3 -f name=" + MAC in log
        del env["FAIL_RENAME"]
        unlabelled = [dict(a, label="") for a in assets]
        (dist / "assets").write_text(json.dumps(unlabelled))
        (dist / "log").write_text("")
        run("publish.sh", "--mac-only", dist)
        log = (dist / "log").read_text()
        assert "/compare/" not in log and "label=Notarized " + "a"*40 in log
        (dist / "assets").write_text(json.dumps(assets))
        mock("spctl", "exit 1")
        (dist / "log").unlink()
        run("publish.sh", "--mac-only", dist, success=False)
        assert not (dist / "log").exists()
        assert "Wrong archive digest" in run("notarize.sh", dist / MAC, "0"*64, success=False)


if __name__ == "__main__":
    test_publish()
