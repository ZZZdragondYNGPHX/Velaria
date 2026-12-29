import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from package_android_release import GENERATED, clear_generated, publish


class AndroidReleaseTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.output = self.root / 'releases'

    def build(self, name):
        run = self.root / name
        apk = run / 'app/build/app/outputs/flutter-apk/app-release.apk'
        apk.parent.mkdir(parents=True)
        apk.write_bytes(name.encode())
        (run / 'apk-verification.json').write_text(json.dumps({
            'apk': str(apk), 'mode': 'release',
            'sha256': hashlib.sha256(apk.read_bytes()).hexdigest(),
        }))
        (run / 'build-owner.json').write_text(json.dumps({
            'format': 'velaria-android-intermediates', 'version': 1,
            'root': str(run), 'generated': list(GENERATED),
        }))
        (run / 'app/lib').mkdir()
        (run / 'app/lib/main.dart').write_text('uncommitted source copy')
        (run / 'assets').mkdir()
        (run / 'assets/notice.txt').write_text('Keep signing inputs')
        return run, apk

    def test_success_keeps_current_previous_and_signing_inputs(self):
        packages = []
        for name in ['a', 'b', 'c']:
            run, original = self.build(name)
            packages.append(publish(run, self.output, 'release'))
            self.assertFalse(original.exists())
            self.assertTrue((run / 'assets/notice.txt').is_file())
            self.assertEqual((run / 'app/lib/main.dart').read_text(),
                             'uncommitted source copy')
            receipt = json.loads((run / 'release.json').read_text())
            self.assertEqual(receipt['apk'], str(packages[-1]))
        self.assertFalse(packages[0].exists())
        self.assertTrue(packages[1].is_file())
        self.assertTrue(packages[2].is_file())

    def test_changed_apk_does_not_publish_or_remove_build(self):
        run, apk = self.build('changed')
        apk.write_bytes(b'changed after verification')
        with self.assertRaisesRegex(ValueError, 'changed after verification'):
            publish(run, self.output, 'release')
        self.assertTrue(apk.is_file())
        self.assertEqual(list(self.output.iterdir()), [])

    def test_explicit_delivery_stays_beyond_current_and_previous(self):
        run, _ = self.build('delivered')
        kept = publish(run, self.output, 'release', keep=True)
        for name in ['next', 'latest']:
            run, _ = self.build(name)
            publish(run, self.output, 'release')
        self.assertTrue(kept.is_file())
        self.assertEqual(len(list(self.output.glob('*.apk'))), 3)

    def test_missing_ownership_and_symlink_cannot_remove_external_files(self):
        run, apk = self.build('linked')
        external = self.root / 'external-cache'
        external.mkdir()
        (external / 'keep').write_text('preserve external cache')
        (run / 'app/.dart_tool').symlink_to(external, target_is_directory=True)
        removed = clear_generated(run)
        self.assertIn('app/build', removed)
        self.assertNotIn('app/.dart_tool', removed)
        self.assertEqual((external / 'keep').read_text(), 'preserve external cache')
        (run / 'build-owner.json').write_text('{}')
        with self.assertRaisesRegex(ValueError, 'ownership'):
            clear_generated(run)
        self.assertTrue((external / 'keep').is_file())

    def test_active_output_is_retained_until_process_releases_it(self):
        run, apk = self.build('active')
        with apk.open('rb'):
            self.assertEqual(clear_generated(run), [])
            self.assertTrue(apk.is_file())
        self.assertIn('app/build', clear_generated(run))
        self.assertFalse(apk.exists())

    def test_failure_and_term_stop_children_before_cleanup(self):
        scripts = Path(__file__).resolve().parent
        source = (scripts / 'build-android.sh').read_text()
        lifecycle = source[source.index('build_pid='):source.index('rustup target add')]
        for kind in ('failure', 'term'):
            with self.subTest(kind=kind):
                run, apk = self.build(kind)
                external = self.root / f'{kind}-dependency-cache'
                external.mkdir()
                marker = external / 'keep'
                marker.write_text('dependency cache')
                workspace = self.root / f'{kind}-workspace'
                entry = workspace / 'scripts/app'
                entry.mkdir(parents=True)
                (entry / 'cleanup_android_build.py').symlink_to(scripts / 'cleanup_android_build.py')
                # Use the real cleanup implementation via its own module path.
                environment = dict(os.environ, PYTHONPATH=str(scripts))
                child_pid = self.root / f'{kind}-child.pid'
                child = self.root / f'{kind}-child.py'
                child.write_text('import os,sys,time\n'
                                 'from pathlib import Path\n'
                                 'stream=open(sys.argv[1],"rb")\n'
                                 'Path(sys.argv[2]).write_text(str(os.getpid()))\n'
                                 'time.sleep(30)\n')
                script = self.root / f'{kind}.sh'
                prefix = 'set -euo pipefail\nworkspace="$1"\nrun="$2"\n'
                if kind == 'failure':
                    tail = '\nrun_build bash -c "exit 17"\n'
                else:
                    tail = '\nrun_build python3 "$3" "$4" "$5"\n'
                script.write_text(prefix + lifecycle + tail)
                process = subprocess.Popen(['bash', str(script), str(workspace), str(run),
                                            str(child), str(apk), str(child_pid)],
                                           stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                           env=environment, cwd=self.root)
                if kind == 'term':
                    import time
                    deadline = time.monotonic() + 5
                    while not child_pid.exists() and time.monotonic() < deadline:
                        time.sleep(.02)
                    self.assertTrue(child_pid.exists())
                    process.terminate()
                output, error = process.communicate(timeout=10)
                self.assertEqual(process.returncode, 17 if kind == 'failure' else 143,
                                 (output, error))
                self.assertFalse(apk.exists(), error)
                self.assertTrue(marker.is_file())
                self.assertTrue((run / 'assets/notice.txt').is_file())
                if child_pid.exists():
                    self.assertFalse(Path('/proc', child_pid.read_text()).exists())


if __name__ == '__main__':
    unittest.main()
