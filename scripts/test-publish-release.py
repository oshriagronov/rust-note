#!/usr/bin/env python3
"""Exercise the release publisher with local packages and a fake GitHub API."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import zipfile


SCRIPTS = Path(__file__).resolve().parent
REPOSITORY = "example/rust-note"
COMMIT = "a" * 40
DATE = "2026-12-23T12:00:00+00:00"

# The fake CLI deliberately makes an implicitly published draft Latest, as GitHub
# does. It splits the release list across pages and records all writes.
MOCK_GH = r'''
#!/usr/bin/env python3
import hashlib
import json
import os
from pathlib import Path
import sys

path = Path(os.environ["MOCK_STATE"])
state = json.loads(path.read_text())
args = sys.argv[1:]
if args[0] == "api":
    if args[-1].endswith("/releases/latest"):
        release = next((r for r in state["releases"] if r["tag_name"] == state["latest"]), None)
        if release is None:
            sys.exit(1)
        print(json.dumps(release))
    else:
        releases = state["releases"]
        print(json.dumps([releases[:1], releases[1:]]))
    sys.exit(0)

assert args[0] == "release", args
action, tag = args[1:3]
state["writes"].append(args)
if action == "create":
    state["releases"].append({"tag_name": tag, "draft": True, "prerelease": False, "assets": []})
else:
    release = next(r for r in state["releases"] if r["tag_name"] == tag)
    if action == "upload":
        for asset in args[3:args.index("--repo")]:
            data = Path(asset).read_bytes()
            release["assets"].append({"name": asset, "state": "uploaded",
                                      "digest": "sha256:" + hashlib.sha256(data).hexdigest()})
    elif action == "edit":
        if "--draft=false" in args:
            release["draft"] = False
            if "--latest=false" not in args and not state.get("ignore_latest_edit"):
                state["latest"] = tag
        if "--latest" in args and not state.get("ignore_latest_edit"):
            state["latest"] = tag
    else:
        raise AssertionError(args)
path.write_text(json.dumps(state))
'''.lstrip()


def remote_release(tag, draft=False, prerelease=False, complete=True):
    names = [f"rust-note-{tag}.apk", f"rust-note-{tag}.ipa", "sidestore.json"]
    return {
        "tag_name": tag, "draft": draft, "prerelease": prerelease,
        "assets": [
            {"name": name, "state": "uploaded", "digest": "sha256:" + "b" * 64}
            for name in names
        ] if complete else [],
    }


class PublisherTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.state = self.root / "state.json"
        self.executable("gh", MOCK_GH)
        self.executable("git", f"""#!/bin/bash
case "$1" in
    ls-remote) printf '%s\\t%s\\n' '{COMMIT}' "$4" ;;
    show) printf '%s\\n' '{DATE}' ;;
    *) exit 1 ;;
esac
""")
        self.executable("sleep", "#!/bin/sh\nexit 0\n")
        self.env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}",
                        GITHUB_REPOSITORY=REPOSITORY, MOCK_STATE=str(self.state))

    def executable(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o700)

    def set_state(self, releases=(), latest=None, **kwargs):
        self.state.write_text(json.dumps({
            "releases": list(releases), "latest": latest, "writes": [], **kwargs,
        }))

    def packages(self, tag):
        (self.root / f"rust-note-{tag}.apk").write_bytes(b"verified apk fixture")
        ipa = self.root / f"rust-note-{tag}.ipa"
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/Runner.app/Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "org.rustnote.rustNote",
                "CFBundleDisplayName": "Rust Note",
                "CFBundleShortVersionString": tag[1:],
                "CFBundleVersion": "20",
                "MinimumOSVersion": "15.0",
                "UIDeviceFamily": [2],
            }))
        subprocess.run([
            "python3", str(SCRIPTS / "build-sidestore-source.py"),
            REPOSITORY, tag, str(ipa), DATE, str(self.root / "sidestore.json"),
        ], check=True)

    def matching_release(self, tag, draft=False):
        release = remote_release(tag, draft=draft)
        for asset in release["assets"]:
            data = (self.root / asset["name"]).read_bytes()
            asset["digest"] = "sha256:" + hashlib.sha256(data).hexdigest()
        return release

    def publish(self, tag, success=True):
        result = subprocess.run(
            ["bash", str(SCRIPTS / "publish-release.sh"), tag, COMMIT],
            cwd=self.root, env=self.env, text=True, capture_output=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return json.loads(self.state.read_text()), result

    def test_first_release_and_verified_source(self):
        tag = "v0.16.0"
        self.packages(tag)
        self.set_state()
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], tag)
        self.assertFalse(state["releases"][0]["draft"])
        listing = json.loads((self.root / "sidestore.json").read_text())
        version = listing["apps"][0]["versions"][0]
        self.assertEqual(version["version"], "0.16.0")
        self.assertTrue(version["downloadURL"].endswith(f"/{tag}/rust-note-{tag}.ipa"))
        self.assertEqual(version["sha256"], hashlib.sha256(
            (self.root / f"rust-note-{tag}.ipa").read_bytes()).hexdigest())
        self.assertEqual(len(state["releases"][0]["assets"]), 3)

    def test_old_draft_publishes_without_moving_latest(self):
        tag = "v0.9.9"
        newest = "v0.10.0"
        self.packages(tag)
        self.set_state([remote_release(newest), self.matching_release(tag, draft=True)],
                       latest=newest)
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], newest)
        self.assertIn("--latest=false", state["writes"][-1])
        self.assertFalse(state["releases"][1]["draft"])
        self.assertEqual(len(state["writes"]), 1)

    def test_new_version_beats_older_version_but_not_unpublished_draft(self):
        tag = "v0.16.10"
        self.packages(tag)
        self.set_state([remote_release("v0.16.9"),
                        remote_release("v1.0.0", draft=True),
                        remote_release("v2.0.0", prerelease=True),
                        remote_release("v3.0.0-rc.1")],
                       latest="v0.16.9")
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], tag)
        self.assertIn("--latest", state["writes"][-1])

    def test_highest_published_rerun_repairs_latest_without_uploading(self):
        tag = "v0.16.0"
        self.packages(tag)
        self.set_state([remote_release("v0.15.1"), self.matching_release(tag)],
                       latest="v0.15.1")
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], tag)
        self.assertEqual(state["writes"], [["release", "edit", tag, "--latest", "--repo", REPOSITORY]])

    def test_highest_published_rerun_changes_nothing_when_latest_is_correct(self):
        tag = "v0.16.0"
        self.packages(tag)
        self.set_state([remote_release("v0.15.1"), self.matching_release(tag)],
                       latest=tag)
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], tag)
        self.assertEqual(state["writes"], [])

    def test_older_published_rerun_changes_nothing(self):
        tag = "v0.15.1"
        self.packages(tag)
        self.set_state([self.matching_release(tag), remote_release("v0.16.0")],
                       latest="v0.16.0")
        state, _ = self.publish(tag)
        self.assertEqual(state["latest"], "v0.16.0")
        self.assertEqual(state["writes"], [])

    def test_conflicting_asset_blocks_publication(self):
        tag = "v0.16.0"
        self.packages(tag)
        self.set_state([remote_release(tag, draft=True)], latest=None)
        state, result = self.publish(tag, success=False)
        self.assertIn("different or incomplete", result.stderr)
        self.assertTrue(state["releases"][0]["draft"])
        self.assertEqual(state["writes"], [])

    def test_wrong_latest_is_detected(self):
        tag = "v0.15.1"
        self.packages(tag)
        self.set_state([self.matching_release(tag), remote_release("v0.16.0")],
                       latest=tag)
        state, result = self.publish(tag, success=False)
        self.assertIn("expected v0.16.0", result.stderr)
        self.assertEqual(state["writes"], [])

    def test_latest_missing_asset_is_detected(self):
        tag = "v0.15.1"
        self.packages(tag)
        self.set_state([self.matching_release(tag), remote_release("v0.16.0", complete=False)],
                       latest="v0.16.0")
        state, result = self.publish(tag, success=False)
        self.assertIn("Inspect the release and its assets", result.stderr)
        self.assertEqual(state["writes"], [])


if __name__ == "__main__":
    unittest.main()
