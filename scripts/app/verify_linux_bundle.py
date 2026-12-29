"""Verify a moved archive through its own CLI and optional real desktop process."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import tarfile
import tempfile
import time

from verify_story import verify_story


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--gui", action="store_true", help="Also launch the actual app on the current X11 display")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix="linux-bundle-", dir=args.output.resolve()))
    # Keep only the requested report/screenshots after success, failure or TERM.
    # subprocess.run and launch() reap their own children before this scope exits.
    def interrupted(signum, _frame):
        raise SystemExit(128 + signum)

    previous = signal.signal(signal.SIGTERM, interrupted)
    temporary = None
    try:
        with tempfile.TemporaryDirectory(prefix="verification-", dir=run) as directory:
            temporary = Path(directory)
            verify(args, run, temporary)
    finally:
        signal.signal(signal.SIGTERM, previous)
        (run / "cleanup.json").write_text(json.dumps({
            "temporary": str(temporary) if temporary else None,
            "removed": temporary is not None and not temporary.exists(),
        }, indent=2) + "\n")


def verify(args, run, temporary):
    extracted = temporary / "中文 解压位置"
    extracted.mkdir()
    with tarfile.open(args.archive) as archive:
        archive.extractall(extracted, filter="data")
    app = extracted / "Velaria"
    manifest = json.loads((app / "archive-manifest.json").read_text())
    assert args.archive.name.startswith(f"velaria-{manifest['version']}-linux-"), "Archive and manifest versions disagree"
    for entry in manifest["files"]:
        file = app / entry["path"]
        if not file.resolve().is_relative_to(app.resolve()):
            raise RuntimeError("Manifest file escaped the application directory")
        with file.open("rb") as stream:
            actual = hashlib.file_digest(stream, "sha256").hexdigest()
        assert actual == entry["sha256"], entry["path"]
        assert file.stat().st_size == entry["bytes"], entry["path"]

    unrelated = temporary / "其他 工作目录"
    unrelated.mkdir()
    environment = os.environ.copy()
    environment.pop("VELARIA_NATIVE_LIBRARY", None)
    environment.pop("VELARIA_DATA_DIR", None)
    # Resolve application libraries through the packaged RUNPATH.
    environment.pop("LD_LIBRARY_PATH", None)
    environment["XDG_DATA_HOME"] = str(temporary / "用户内容")
    if args.gui:
        environment["GDK_BACKEND"] = "x11"
    environment["VELARIA_DATA_DIR"] = environment["XDG_DATA_HOME"]
    database = Path(environment["VELARIA_DATA_DIR"]) / "velaria.db"
    database.parent.mkdir(parents=True)

    def launch(label):
        log = run / f"{label}.log"
        with log.open("w") as output:
            process = subprocess.Popen([str(app / "velaria")], cwd=unrelated, env=environment, stdout=output, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 20
                window = None
                while time.monotonic() < deadline:
                    if process.poll() is not None:
                        raise RuntimeError(f"Application exited: {log.read_text()}")
                    maps = Path(f"/proc/{process.pid}/maps").read_text()
                    windows = subprocess.run(["xdotool", "search", "--onlyvisible", "--pid", str(process.pid)], capture_output=True, text=True).stdout.split()
                    packaged = str(app / "lib/libnative_adapter.so") in maps
                    if packaged and windows and database.exists():
                        window = windows[0]
                        (run / f"{label}-maps.txt").write_text(maps)
                        break
                    time.sleep(0.1)
                assert window is not None, "App did not load its packaged core or finish sample bootstrap"
                time.sleep(1)
                assert process.poll() is None, log.read_text()
                subprocess.run(["import", "-window", window, str(run / f"{label}.png")], check=True)
            finally:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()

    if args.gui:
        launch("first-launch")
    checkpoint = verify_story(app, app / "tools/story-cli", database, unrelated, environment)
    result = {"archive": str(args.archive), "mode": manifest["mode"], "verifiedFiles": len(manifest["files"]),
              "offlineWorks": 1, "saveRestore": True, "moved": True,
              "guiLoadedPackagedCore": args.gui, "firstLaunchInstalledExamples": args.gui}
    if args.gui:
        launch("before-move")
    app = app.rename(temporary / "再次搬移 应用")
    verify_story(app, app / "tools/story-cli", database, unrelated, environment, checkpoint)
    if args.gui:
        launch("after-move")
    (run / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(f"发行验证通过：{run}")


if __name__ == "__main__":
    main()
