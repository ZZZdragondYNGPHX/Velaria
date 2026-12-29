import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import package_linux
from release_retention import record_linux_releases, retain_releases


def entry(path, relative):
    return {"path": relative, "bytes": path.stat().st_size,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


class ReleaseRetentionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def linux(self, day, mode="release", architecture="x86_64"):
        name = f"velaria-0.1.0-linux-{architecture}-{mode}-202611{day:02}T000000Z-abcdef01"
        app = self.root / name / "Velaria"
        (app / "lib").mkdir(parents=True)
        (app / "velaria").write_bytes(b"binary")
        (app / "lib/core.so").write_bytes(b"core")
        manifest = {"format": "velaria-linux-build", "formatVersion": 1,
                    "version": "0.1.0", "builtAt": f"2026-11-{day:02}T00:00:00+00:00",
                    "mode": mode, "architecture": architecture,
                    "files": [entry(app / "velaria", "velaria"), entry(app / "lib/core.so", "lib/core.so")]}
        (app / "archive-manifest.json").write_text(json.dumps(manifest))
        archive = self.root / f"{name}.tar.gz"
        archive.write_bytes(f"archive-{day}".encode())
        (self.root / f"{name}.tar.gz.sha256").write_text(f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n")
        return name, app, archive

    def clean(self, name):
        manifest = record_linux_releases(self.root, name)
        return retain_releases(self.root, manifest, "velaria-linux-build")

    def test_current_previous_and_small_evidence_survive(self):
        old = self.linux(1)
        previous = self.linux(2)
        current = self.linux(3)
        evidence = self.root / f"{old[0]}.verification.json"
        evidence.write_text('{"passed":true}')
        report = self.clean(current[0])
        self.assertEqual(report["removed"], [f"{old[0]}.manifest.json"])
        self.assertFalse(old[2].exists())
        self.assertFalse((old[1] / "velaria").exists())
        self.assertFalse(old[1].parent.exists())
        self.assertTrue((self.root / f"{old[0]}.manifest.json").exists())
        self.assertTrue((self.root / f"{old[0]}.tar.gz.sha256").exists())
        self.assertTrue(evidence.exists())
        for item in [previous, current]:
            self.assertTrue(item[2].exists())
            self.assertTrue((item[1] / "velaria").exists())
        self.assertEqual(self.clean(current[0])["removed"], [])

    def test_modified_unknown_and_linked_payloads_are_preserved(self):
        for mutation in ["extra-file", "extra-directory", "modified", "symlink-file", "symlink-directory", "archive-link", "bad-checksum"]:
            with self.subTest(mutation=mutation), tempfile.TemporaryDirectory() as folder:
                prior = self.root
                self.root = Path(folder)
                old, previous, current = self.linux(1), self.linux(2), self.linux(3)
                external = self.root / "user-data.bin"
                external.write_bytes(b"user-owned")
                if mutation == "extra-file":
                    (old[1] / "notes.txt").write_text("user")
                elif mutation == "extra-directory":
                    (old[1] / "user-library").mkdir()
                elif mutation == "modified":
                    (old[1] / "velaria").write_text("changed")
                elif mutation == "symlink-file":
                    (old[1] / "lib/core.so").unlink()
                    (old[1] / "lib/core.so").symlink_to(external)
                elif mutation == "symlink-directory":
                    (old[1] / "models").symlink_to(self.root, target_is_directory=True)
                elif mutation == "archive-link":
                    old[2].unlink()
                    old[2].symlink_to(external)
                else:
                    (self.root / f"{old[0]}.tar.gz.sha256").write_text("bad digest")
                self.assertEqual(self.clean(current[0])["removed"], [])
                self.assertTrue(old[2].exists())
                self.assertTrue(previous[2].exists())
                self.assertEqual(external.read_bytes(), b"user-owned")
                self.root = prior

    def test_groups_unknown_manifests_and_pending_builds_stay(self):
        old = self.linux(1)
        previous = self.linux(2)
        current = self.linux(3)
        debug = self.linux(4, mode="debug")
        arm = self.linux(5, architecture="aarch64")
        pending = self.root / ".build.pending"
        pending.mkdir()
        (pending / "temporary.so").write_text("active")
        unknown = self.root / "user.manifest.json"
        unknown.write_text('{"format":"some-other-app"}')
        self.clean(current[0])
        self.assertFalse(old[2].exists())
        for path in [previous[2], debug[2], arm[2], unknown, pending / "temporary.so"]:
            self.assertTrue(path.exists())

    def test_missing_or_corrupt_current_never_prunes_previous(self):
        old, previous, current = self.linux(1), self.linux(2), self.linux(3)
        current[2].write_text("truncated")
        self.assertEqual(self.clean(current[0])["removed"], [])
        self.assertTrue(old[2].exists())
        self.assertTrue(previous[2].exists())
        report = retain_releases(self.root, self.root / "not-complete.manifest.json", "velaria-linux-build")
        self.assertFalse(report["removed"])
        linked = self.root / "linked"
        linked.symlink_to(self.root, target_is_directory=True)
        self.assertFalse(retain_releases(linked, linked / f"{current[0]}.manifest.json", "velaria-linux-build")["removed"])

    def test_traversal_or_renamed_root_manifest_cannot_claim_user_files(self):
        old, _, current = self.linux(1), self.linux(2), self.linux(3)
        self.clean(current[0])
        external = self.root / "private.db"
        external.write_text("keep")
        manifest = json.loads((self.root / f"{current[0]}.manifest.json").read_text())
        manifest["files"] = [entry(external, "../../../private.db")]
        malicious = self.root / "velaria-other-linux-release.manifest.json"
        malicious.write_text(json.dumps(manifest))
        report = retain_releases(self.root, malicious, "velaria-linux-build")
        self.assertFalse(report["removed"])
        self.assertEqual(external.read_text(), "keep")
        self.assertTrue((self.root / f"{old[0]}.manifest.json").exists())

    def test_android_uses_same_policy_without_touching_other_files(self):
        manifests = []
        for day in range(1, 4):
            name = f"velaria-{day}-android-release"
            apk = self.root / f"{name}.apk"
            apk.write_bytes(f"apk{day}".encode())
            manifest = self.root / f"{name}.manifest.json"
            manifest.write_text(json.dumps({"format":"velaria-android-build", "formatVersion":1,
                "builtAt":f"2026-11-{day:02}T00:00:00+00:00", "mode":"release", "architecture":"arm64-v8a+x86_64",
                "files":[entry(apk, apk.name)]}))
            manifests.append(manifest)
        unknown = self.root / "user.apk"
        unknown.write_bytes(b"owned by user")
        report = retain_releases(self.root, manifests[-1], "velaria-android-build")
        self.assertEqual(len(report["removed"]), 1)
        self.assertFalse((self.root / "velaria-1-android-release.apk").exists())
        self.assertTrue((self.root / "velaria-2-android-release.apk").exists())
        self.assertTrue(unknown.exists())
        self.assertTrue(all(manifest.exists() for manifest in manifests))

    def test_explicit_deliverables_do_not_displace_previous_usable_release(self):
        pinned = self.linux(1)
        record_linux_releases(self.root, pinned[0], keep_current=True)
        previous, current = self.linux(2), self.linux(3)
        report = self.clean(current[0])
        self.assertFalse(report["removed"])
        for release in [pinned, previous, current]:
            self.assertTrue(release[2].exists())

    def test_open_release_artifact_is_preserved_until_reader_closes(self):
        old, _, current = self.linux(1), self.linux(2), self.linux(3)
        with (old[1] / "lib/core.so").open("rb"):
            report = self.clean(current[0])
            self.assertFalse(report["removed"])
            self.assertTrue(old[2].exists())
            self.assertTrue(any("in use" in entry["reason"] for entry in report["skipped"]))
        previous_cwd = Path.cwd()
        try:
            os.chdir(old[1])
            self.assertFalse(self.clean(current[0])["removed"])
        finally:
            os.chdir(previous_cwd)
        self.assertEqual(len(self.clean(current[0])["removed"]), 1)

    def test_packaging_failure_removes_only_its_staging_files(self):
        old = self.linux(1)
        bundle = self.root / "bundle"
        for name in ["velaria", "lib/libflutter_linux_gtk.so", "lib/libnative_adapter.so", "lib/libapp.so", "tools/parecord", "tools/pactl", "data/audio-tools.json"]:
            path = bundle / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"binary")
        workspace = self.root / "workspace"
        (workspace / "app").mkdir(parents=True)
        (workspace / "app/pubspec.yaml").write_text("version: 0.1.0\n")
        def fail(*args):
            candidate, archive = args[-2:]
            (candidate / "partial.so").write_bytes(b"partial")
            archive.write_bytes(b"partial archive")
            raise RuntimeError("simulated build failure")
        argv = ["package_linux.py", "--bundle", str(bundle), "--cli", str(bundle / "velaria"), "--native", str(bundle / "lib/libnative_adapter.so"), "--workspace", str(workspace), "--flutter", str(self.root), "--metadata", str(self.root / "metadata.json"), "--output", str(self.root), "--mode", "release"]
        with patch("sys.argv", argv), patch.object(package_linux.subprocess, "check_output", side_effect=["revision\n", ""]), patch.object(package_linux, "package_candidate", side_effect=fail):
            with self.assertRaisesRegex(RuntimeError, "simulated"):
                package_linux.main()
        self.assertTrue(old[2].exists())
        self.assertTrue((old[1] / "velaria").exists())
        self.assertEqual(list(self.root.glob(".*.pending")), [])

        def interrupted(*args):
            name, candidate, archive = args[-3:]
            (candidate / "partial.so").write_bytes(b"partial")
            candidate.rename(self.root / name)
            archive.write_bytes(b"partial archive")
            archive.rename(self.root / f"{name}.tar.gz")
            raise SystemExit(143)

        with patch("sys.argv", argv), patch.object(package_linux.subprocess, "check_output", side_effect=["revision\n", ""]), patch.object(package_linux, "package_candidate", side_effect=interrupted):
            with self.assertRaises(SystemExit):
                package_linux.main()
        self.assertTrue(old[2].exists())
        self.assertEqual(list(self.root.glob("*.tar.gz")), [old[2]])
        self.assertEqual(list(self.root.glob(".*.pending")), [])


if __name__ == "__main__":
    unittest.main()
