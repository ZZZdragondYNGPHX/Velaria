"""Exercise the native runner lifecycle with small process fixtures, not Flutter."""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import unittest


class VerifyCleanupTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="velaria-verify-cleanup-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.frontend = self.root / "app"
        self.frontend.mkdir()
        scripts = self.root / "scripts/app"
        scripts.mkdir(parents=True)
        self.output = self.root / "output"
        self.scratch = self.output / "tmp"
        self.scratch.mkdir(parents=True)
        self.run = self.output / "result"
        for name in ("verify.sh", "profile_scene_metrics.py"):
            shutil.copy2(Path(__file__).parent / name, scripts / name)
        (scripts / "env.sh").write_text('''
export VELARIA_FRONTEND_BUILD="$FIXTURE_OUTPUT"
export TMPDIR="$FIXTURE_OUTPUT/tmp"
export PATH="$PWD/scripts/app:$PATH"
''')
        (scripts / "native.sh").write_text('''#!/bin/sh
if [ "${FIXTURE_NATIVE_FAIL:-}" = 1 ]; then
    printf temporary > "$TMPDIR/native.tmp"
    exit 7
fi
''')
        (scripts / "native.sh").chmod(0o755)
        flutter = scripts / "flutter"
        flutter.write_text('''#!/usr/bin/env python3
import os, signal, subprocess, sys, time
from pathlib import Path
flow = sys.argv[2]
data = Path(os.environ['VELARIA_DATA_DIR'])
marker = data / 'state'
if 'reopen' in flow:
    assert marker.read_text() == 'saved'
else:
    marker.write_text('saved')
Path(os.environ['TMPDIR'], 'fixture.tmp').write_text('temporary')
Path(os.environ['XDG_CACHE_HOME'], 'cache').write_text('temporary')
Path(os.environ['VELARIA_SHOT_DIR'], Path(flow).stem + '.txt').write_text('fixture output')
print(flow, flush=True)
if 'fail' in flow or 'wait' in flow:
    child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'])
    Path(os.environ['FIXTURE_OUTPUT'], 'child.pid').write_text(str(child.pid))
if 'fail' in flow:
    sys.exit(3)
if 'wait' in flow:
    while True:
        time.sleep(.1)
''')
        flutter.chmod(0o755)
        self.environment = {**os.environ, "FIXTURE_OUTPUT": str(self.output),
                            "VELARIA_VERIFY_DIR": str(self.run),
                            "PYTHONDONTWRITEBYTECODE": "1"}

    def invoke(self, *flows):
        return subprocess.run(["bash", "scripts/app/verify.sh", *flows],
                              cwd=self.root, env=self.environment,
                              capture_output=True, text=True, timeout=20)

    def assert_cleaned(self):
        self.assertEqual(list(self.scratch.iterdir()), [])
        self.assertTrue(json.loads((self.run / "cleanup.json").read_text())["removed"])
        self.assertTrue((self.run / "shots").is_dir())
        self.assertTrue((self.run / "verify.log").is_file())

    def assert_child_stopped(self):
        pid = (self.output / "child.pid").read_text()
        stat = Path(f"/proc/{pid}/stat")
        # An orphan can remain as a zombie until the host's reaper runs.
        self.assertTrue(not stat.exists() or stat.read_text().split()[2] == "Z")

    def test_default_shares_reopen_state_then_cleans_data_and_xdg(self):
        result = self.invoke("flow_01_prepare_test.dart", "flow_02_reopen_test.dart")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.run / "results.txt").read_text().count("PASS"), 2)
        self.assertFalse((self.run / "data").exists())
        self.assert_cleaned()

    def test_native_build_failure_cleans_temporary_files(self):
        self.environment['FIXTURE_NATIVE_FAIL'] = '1'
        result = self.invoke("flow_01_prepare_test.dart")
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)
        self.assertEqual(list(self.scratch.iterdir()), [])
        self.assertTrue(json.loads((self.run / "cleanup.json").read_text())["removed"])

    def test_failed_flow_stops_descendants_and_continues(self):
        result = self.invoke("flow_03_fail_test.dart", "flow_04_prepare_test.dart")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("FAIL flow_03", (self.run / "results.txt").read_text())
        self.assertIn("PASS flow_04", (self.run / "results.txt").read_text())
        self.assert_child_stopped()
        self.assert_cleaned()

    def test_explicit_keep_supports_separate_reopen(self):
        first = self.invoke("--keep-data", "flow_01_prepare_test.dart")
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assert_cleaned()
        second = self.invoke("--keep-data", "flow_02_reopen_test.dart")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual((self.run / "data/flow_001/state").read_text(), "saved")
        self.assert_cleaned()

    def test_term_stops_application_and_cleans_data(self):
        process = subprocess.Popen(["bash", "scripts/app/verify.sh", "flow_01_wait_test.dart"],
                                   cwd=self.root, env=self.environment,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        try:
            deadline = time.monotonic() + 8
            while not (self.output / "child.pid").exists():
                if process.poll() is not None or time.monotonic() > deadline:
                    self.fail("Fixture did not start")
                time.sleep(.02)
            process.send_signal(signal.SIGTERM)
            output, _ = process.communicate(timeout=10)
            self.assertEqual(process.returncode, 143, output)
            self.assert_child_stopped()
            self.assert_cleaned()
        finally:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)


if __name__ == "__main__":
    unittest.main()
