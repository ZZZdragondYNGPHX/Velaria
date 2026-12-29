"""Check desktop/APK sample parity without building Flutter or Android."""
import io
import hashlib
import json
import sys
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bundled_examples import EXAMPLES, SCENARIO, copy_examples
from verify_android_apk import open_apk, verify_assets


class BundledExamplesTest(unittest.TestCase):
    workspace = Path(__file__).resolve().parents[2]

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="velaria-examples-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.assets = self.root / "assets"
        copy_examples(self.workspace, self.assets / "velaria")
        licenses = self.assets / "velaria/licenses"
        licenses.mkdir()
        (licenses / "rust-packages.json").write_text('[{"name":"fixture"}]')
        for name in ("flutter-engine.txt", "ndk-llvm.txt"):
            (licenses / name).write_text("Packaging-test fixture; not a distribution notice.")

    def archive(self):
        output = io.BytesIO()
        with zipfile.ZipFile(output, "w") as archive:
            for file in self.assets.rglob("*"):
                if file.is_file():
                    archive.write(file, f"assets/{file.relative_to(self.assets).as_posix()}")
        return zipfile.ZipFile(output)

    def test_desktop_and_android_include_all_source_files(self):
        desktop = self.root / "desktop"
        copy_examples(self.workspace, desktop)
        self.assertEqual({p.name for p in (desktop / "samples").iterdir()}, set(EXAMPLES))
        with self.archive() as archive:
            self.assertEqual(verify_assets(archive, self.assets)[0], len(EXAMPLES))
            for name in EXAMPLES:
                expected = (self.workspace / "samples" / name).read_bytes()
                self.assertEqual(archive.read(f"assets/velaria/samples/{name}"), expected)
                self.assertEqual((desktop / "samples" / name).read_bytes(), expected)

    def test_scenario_manifest_and_binary_assets(self):
        with zipfile.ZipFile(self.workspace / "samples" / SCENARIO) as archive:
            manifest = json.loads(archive.read("manifest.json"))
            self.assertEqual(manifest["format"], "velaria-scenario-v2")
            scenario = json.loads(archive.read("scenario.json"))
            self.assertEqual(manifest["workId"], scenario["workId"])
            self.assertEqual(manifest["assetCount"], len(manifest["assets"]))
            for asset in manifest["assets"]:
                data = archive.read(asset["path"])
                self.assertEqual(len(data), asset["byteSize"])
                self.assertEqual(hashlib.sha256(data).hexdigest(), asset["id"])

    def test_apk_utf8_name_without_language_flag(self):
        output = io.BytesIO()
        name = f"assets/velaria/samples/{EXAMPLES[0]}"
        with zipfile.ZipFile(output, "w") as archive:
            archive.writestr(name, b"sample")
            archive.writestr("正常.json", b"utf8")
            archive.writestr("plain.json", b"ascii")
        # Clear bit 11 in the first local header and its central directory entry.
        data = output.getbuffer()
        for offset in (6, archive.start_dir + 8):
            flags, = struct.unpack_from("<H", data, offset)
            self.assertTrue(flags & 0x800)
            struct.pack_into("<H", data, offset, flags & ~0x800)
        with open_apk(output) as archive:
            self.assertEqual(archive.read(name), b"sample")
            self.assertEqual(archive.read("正常.json"), b"utf8")
            self.assertEqual(archive.read("plain.json"), b"ascii")

    def test_verifier_rejects_omitted_sample_even_when_staging_matches(self):
        (self.assets / "velaria/samples" / EXAMPLES[0]).unlink()
        with self.archive() as archive:
            with self.assertRaisesRegex(ValueError, "Expected bundled samples"):
                verify_assets(archive, self.assets)

    def test_verifier_rejects_changed_sample(self):
        with self.archive() as archive:
            (self.assets / "velaria/samples" / EXAMPLES[0]).write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Bundled asset differs"):
                verify_assets(archive, self.assets)


if __name__ == "__main__":
    unittest.main()
