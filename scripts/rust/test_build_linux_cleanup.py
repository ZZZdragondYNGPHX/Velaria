"""Check the real Linux build runner with small Cargo/Dart process fixtures."""

import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import unittest


class BuildLinuxCleanupTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="backend-build-cleanup-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        scripts = self.root / "scripts/rust"
        scripts.mkdir(parents=True)
        shutil.copy2(Path(__file__).with_name("build-linux.sh"), scripts)
        self.sdk = self.root / "sdk/dart"
        self.sdk.mkdir(parents=True)
        (self.sdk / "pubspec.yaml").write_text("name: fixture\n")
        self.output = self.root / "build"
        self.scratch = self.output / "shared-tmp"
        self.scratch.mkdir(parents=True)
        (self.scratch / "other-task").write_text("preserve")
        self.external = self.root / "external"
        self.external.mkdir()
        (self.external / "user-data").write_text("preserve")
        for relative in ("cargo", "pub-cache", "target"):
            path = self.output / relative
            path.mkdir()
            (path / "existing").write_text("preserve")
        tools = self.output / "cargo/bin"
        tools.mkdir()
        self.descendant = self.root / "descendant.py"
        self.descendant.write_text('''
import os, signal, time
from pathlib import Path
output = Path(os.environ['FIXTURE_OUTPUT'])
temporary = Path(os.environ['TMPDIR'])
def stop(_signal, _frame):
    (output / 'child-saw-directory').write_text(str(temporary.is_dir()))
    if os.environ.get('FIXTURE_STUBBORN') == '1':
        return
    raise SystemExit(0)
signal.signal(signal.SIGTERM, stop)
(output / 'child.pid').write_text(str(os.getpid()))
while True:
    time.sleep(.02)
''')
        command = tools / "cargo"
        command.write_text('''#!/usr/bin/env python3
import json, os, subprocess, sys, time
from pathlib import Path
output = Path(os.environ['FIXTURE_OUTPUT'])
temporary = Path(os.environ['TMPDIR'])
tool = Path(sys.argv[0]).name
phase = tool + '-' + sys.argv[1]
with (output / 'commands.jsonl').open('a') as log:
    log.write(json.dumps({'phase': phase, 'tmp': str(temporary), 'cwd': os.getcwd()}) + '\\n')
(temporary / (phase + '.sqlite3')).write_text('test database')
link = temporary / 'external-link'
if not link.exists():
    link.symlink_to(os.environ['FIXTURE_EXTERNAL'], target_is_directory=True)
if phase == 'cargo-build':
    target = Path(os.environ['CARGO_TARGET_DIR']) / ('release' if '--release' in sys.argv else 'debug')
    target.mkdir(exist_ok=True)
    for name in ('story-cli', 'libnative_adapter.so'):
        (target / name).write_text('final artifact')
if tool == 'dart':
    assert Path.cwd().is_relative_to(temporary)
    assert Path('pubspec.yaml').read_text() == 'name: fixture\\n'
    Path('.dart_tool').mkdir(exist_ok=True)
    Path('.dart_tool/result').write_text('test cache')
mode = os.environ['FIXTURE_MODE']
trigger = {'success': 'dart-test', 'rust-fail': 'cargo-test',
           'sdk-fail': 'dart-analyze', 'term-rust': 'cargo-build',
           'term-sdk': 'dart-test'}.get(mode)
if phase == trigger:
    subprocess.Popen([sys.executable, os.environ['FIXTURE_CHILD']])
    deadline = time.monotonic() + 5
    while not (output / 'child.pid').exists():
        assert time.monotonic() < deadline
        time.sleep(.01)
    if mode.startswith('term'):
        while True:
            time.sleep(.05)
    if mode.endswith('fail'):
        sys.exit(23 if mode == 'rust-fail' else 37)
''')
        command.chmod(0o755)
        shutil.copy2(command, tools / "dart")
        self.environment = {
            **os.environ,
            "VELARIA_BUILD": str(self.output),
            "CARGO_HOME": str(self.output / "cargo"),
            "CARGO_TARGET_DIR": str(self.output / "target"),
            "PUB_CACHE": str(self.output / "pub-cache"),
            "TMPDIR": str(self.scratch),
            "FIXTURE_OUTPUT": str(self.output),
            "FIXTURE_EXTERNAL": str(self.external),
            "FIXTURE_CHILD": str(self.descendant),
            "PYTHONDONTWRITEBYTECODE": "1",
        }
        self.addCleanup(self.stop_fixture_child)

    def stop_fixture_child(self):
        marker = self.output / "child.pid"
        if marker.exists():
            try:
                os.kill(int(marker.read_text()), signal.SIGKILL)
            except ProcessLookupError:
                pass

    def invoke(self, mode, *arguments):
        return subprocess.run(
            ["bash", "scripts/rust/build-linux.sh", *arguments], cwd=self.root,
            env={**self.environment, "FIXTURE_MODE": mode},
            capture_output=True, text=True, timeout=12,
        )

    def assert_cleaned(self, profile="debug", child=True):
        commands = [json.loads(line) for line in
                    (self.output / "commands.jsonl").read_text().splitlines()]
        temporary = {row["tmp"] for row in commands}
        self.assertEqual(len(temporary), 1)
        path = Path(temporary.pop())
        self.assertEqual(path.parent, self.scratch)
        self.assertTrue(path.name.startswith("backend-linux."))
        self.assertFalse(path.exists())
        self.assertEqual([p.name for p in self.scratch.iterdir()], ["other-task"])
        self.assertEqual((self.scratch / "other-task").read_text(), "preserve")
        self.assertEqual((self.external / "user-data").read_text(), "preserve")
        self.assertEqual([p.name for p in self.sdk.iterdir()], ["pubspec.yaml"])
        for relative in ("cargo", "pub-cache", "target"):
            self.assertEqual((self.output / relative / "existing").read_text(), "preserve")
        for name in ("story-cli", "libnative_adapter.so"):
            self.assertEqual((self.output / "target" / profile / name).read_text(), "final artifact")
        if child:
            pid = (self.output / "child.pid").read_text()
            stat = Path(f"/proc/{pid}/stat")
            self.assertTrue(not stat.exists() or stat.read_text().split()[2] == "Z")
            self.assertEqual((self.output / "child-saw-directory").read_text(), "True")
        return commands

    def test_verify_success_stops_lingering_server_before_cleanup(self):
        result = self.invoke("success", "--verify")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        commands = self.assert_cleaned()
        self.assertEqual([row["phase"] for row in commands],
                         ["cargo-build", "cargo-test", "cargo-clippy", "cargo-fmt",
                          "dart-pub", "dart-analyze", "dart-test"])

    def test_rust_failure_preserves_status_and_never_starts_sdk(self):
        result = self.invoke("rust-fail", "--verify")
        self.assertEqual(result.returncode, 23, result.stdout + result.stderr)
        self.assertEqual([row["phase"] for row in self.assert_cleaned()],
                         ["cargo-build", "cargo-test"])

    def test_stubborn_server_is_killed_before_removing_its_directory(self):
        self.environment["FIXTURE_STUBBORN"] = "1"
        result = self.invoke("success", "--verify")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_cleaned()

    def test_sdk_failure_preserves_status_and_cleans_copy(self):
        result = self.invoke("sdk-fail", "--verify")
        self.assertEqual(result.returncode, 37, result.stdout + result.stderr)
        self.assertEqual(self.assert_cleaned()[-1]["phase"], "dart-analyze")

    def test_plain_release_build_also_isolates_temporary_files(self):
        result = self.invoke("build", "--release")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(self.assert_cleaned("release", child=False)), 1)

    def terminate(self, mode):
        process = subprocess.Popen(
            ["bash", "scripts/rust/build-linux.sh", "--verify"], cwd=self.root,
            env={**self.environment, "FIXTURE_MODE": mode},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        try:
            deadline = time.monotonic() + 6
            while not (self.output / "child.pid").exists():
                if process.poll() is not None or time.monotonic() > deadline:
                    self.fail("Command fixture did not start")
                time.sleep(.01)
            process.send_signal(signal.SIGTERM)
            output, _ = process.communicate(timeout=8)
            self.assertEqual(process.returncode, 143, output)
            self.assert_cleaned()
        finally:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)

    def test_term_during_rust_stops_descendants_before_cleanup(self):
        self.terminate("term-rust")

    def test_term_during_sdk_stops_descendants_before_cleanup(self):
        self.terminate("term-sdk")


if __name__ == "__main__":
    unittest.main()
