"""Exercise the Linux cache policy in a disposable VelariaBuild layout."""

from contextlib import redirect_stdout
import fcntl
import io
import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

import trim_debug_cache as cache


class DebugCacheTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="debug-cache-")
        self.addCleanup(temporary.cleanup)
        self.build = Path(temporary.name) / "VelariaBuild"
        self.debug = self.profile("backend-target")

    def profile(self, target, triple=""):
        root = self.build / target
        debug = root / triple / "debug"
        debug.mkdir(parents=True)
        (root / ".rustc_info.json").touch()
        (debug / ".cargo-build-lock").touch()
        (debug / ".cargo-lock").touch()
        return debug

    def artifact(self, path, age=7200):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(os.urandom(16384))
        modified = time.time() - age
        os.utime(path, (modified, modified))
        return path

    def trim(self, limit=0, apply=True):
        with redirect_stdout(io.StringIO()) as output:
            cache.trim(self.build, apply=apply, limit=limit)
        return output.getvalue()

    def test_threshold_preview_and_oldest_incremental_first(self):
        old = self.artifact(self.debug / "incremental/old/query-cache.bin")
        other = self.profile("frontend/target")
        recent = self.artifact(other / "incremental/recent/query-cache.bin", age=5)
        dep = self.artifact(other / "deps/libexample.rlib", age=9000)
        size = sum(p.stat().st_blocks * 512 for p in (old, recent, dep))
        self.trim(size)
        self.assertTrue(old.exists())
        self.assertIn("预览", self.trim(size - 1, apply=False))
        self.assertTrue(old.exists())
        self.trim(size - 1)
        self.assertFalse(old.exists())
        self.assertTrue(recent.exists())
        self.assertTrue(dep.exists())

    def test_reset_only_cold_intermediates_preserving_outputs(self):
        outputs = [self.artifact(self.debug / path) for path in (
            "story-cli", "libnative_adapter.so", "../release/deps/a", "notes")]
        cold = [self.artifact(self.debug / name / "a") for name in cache.INTERMEDIATES]
        other = self.profile("worktrees/check/frontend/android-target", "aarch64-linux-android")
        warm = self.artifact(other / "deps/test", age=5)
        warm_build = self.artifact(other / "build/out")
        self.trim()
        self.assertFalse(any(p.exists() for p in cold))
        for path in (*outputs, warm, warm_build, self.debug / ".cargo-lock"):
            self.assertTrue(path.exists(), path)

    def test_busy_build_or_test_skips_entire_pass(self):
        artifact = self.artifact(self.debug / "incremental/crate/cache")
        with (self.debug / ".cargo-lock").open("rb") as lock:
            fcntl.flock(lock, fcntl.LOCK_SH)
            self.assertIn("跳过", self.trim())
            self.assertTrue(artifact.exists())
        with patch.object(cache, "tests_running", return_value=True):
            self.assertIn("跳过", self.trim())
            self.assertTrue(artifact.exists())
        self.trim()
        self.assertFalse(artifact.exists())

    def test_links_unmarked_targets_and_unrelated_files_survive(self):
        external = self.profile("unrelated")
        original = self.artifact(external / "deps/saved")
        (self.debug / "deps").symlink_to(external / "deps")
        (self.build / "android").mkdir()
        (self.build / "android/target").symlink_to(external.parent)
        unmarked = self.profile("frontend/target")
        (unmarked.parent / ".rustc_info.json").unlink()
        saved = self.artifact(unmarked / "deps/saved")
        self.trim()
        self.assertTrue(original.exists())
        self.assertTrue(saved.exists())
        self.assertTrue((self.debug / "deps").is_symlink())

    def test_hard_links_count_once(self):
        original = self.artifact(self.debug / "deps/a")
        (self.debug / "deps/b").hardlink_to(original)
        self.trim(original.stat().st_blocks * 512)
        self.assertTrue(original.exists())


if __name__ == "__main__":
    unittest.main()
