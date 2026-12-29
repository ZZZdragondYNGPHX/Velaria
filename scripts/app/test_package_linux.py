"""Check source-cache publication and cleanup without building the application."""
import io
from pathlib import Path
import signal
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from package_linux import cached_source


class SourceCacheTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="velaria-source-cache-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.cache = self.root / "cache" / "source.tar.gz"
        self.source = self.root / "source.tar.gz"
        with tarfile.open(self.source, "w:gz") as archive:
            info = tarfile.TarInfo("source/COPYING")
            info.size = 7
            archive.addfile(info, io.BytesIO(b"license"))

    def test_validated_source_is_published_and_reused_offline(self):
        with cached_source(self.cache, self.source.as_uri()) as source:
            self.assertFalse(self.cache.exists())
            with tarfile.open(source) as archive:
                self.assertEqual(archive.extractfile("source/COPYING").read(), b"license")
        self.assertEqual(self.cache.read_bytes(), self.source.read_bytes())
        self.source.unlink()
        with cached_source(self.cache, self.source.as_uri()) as source:
            self.assertEqual(source, self.cache)
        self.assertEqual(list(self.cache.parent.iterdir()), [self.cache])

    def test_corrupt_download_does_not_poison_cache_and_can_retry(self):
        corrupt = self.root / "corrupt.tar.gz"
        corrupt.write_bytes(b"invalid archive")
        with self.assertRaises(tarfile.ReadError):
            with cached_source(self.cache, corrupt.as_uri()) as source:
                tarfile.open(source)
        self.assertEqual(list(self.cache.parent.iterdir()), [])
        with cached_source(self.cache, self.source.as_uri()) as source:
            with tarfile.open(source) as archive:
                self.assertIn("source/COPYING", archive.getnames())
        self.assertEqual(self.cache.read_bytes(), self.source.read_bytes())

    def test_failed_transfer_cleans_only_its_own_partial_download(self):
        class InterruptedStream(io.BytesIO):
            def read(self, size=-1):
                if self.tell():
                    raise OSError("connection lost")
                return super().read(size)

        other = self.cache.parent / ".another-download.pending"
        other.parent.mkdir()
        other.write_bytes(b"another build")
        with patch("package_linux.urllib.request.urlopen", return_value=InterruptedStream(b"partial")):
            with self.assertRaisesRegex(OSError, "connection lost"):
                with cached_source(self.cache, self.source.as_uri()):
                    self.fail("Incomplete transfer reached validation")
        self.assertEqual(list(self.cache.parent.iterdir()), [other])
        self.assertEqual(other.read_bytes(), b"another build")

    def test_term_during_validation_cleans_partial_download(self):
        program = """
import os, signal, sys
from pathlib import Path
from package_linux import cached_source
def interrupted(signum, frame):
    raise SystemExit(128 + signum)
signal.signal(signal.SIGTERM, interrupted)
with cached_source(Path(sys.argv[1]), sys.argv[2]) as source:
    assert source.is_file()
    os.kill(os.getpid(), signal.SIGTERM)
"""
        result = subprocess.run(
            [sys.executable, "-B", "-c", program, str(self.cache), self.source.as_uri()],
            cwd=Path(__file__).parent, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 128 + signal.SIGTERM, result.stderr)
        self.assertEqual(list(self.cache.parent.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
