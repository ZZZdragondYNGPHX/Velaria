"""Exercise the native desktop entry against isolated XDG data and real GTK launch."""
import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--gui", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="desktop-entry-", dir=args.output.resolve()))
    # Executed only as a path argument. No character in this name is shell code.
    app = root / '中文 " 引号 $ ` % = $(touch NEVER) \\\n应用\n'
    shutil.copytree(args.bundle.resolve(), app)
    env = os.environ.copy()
    env.pop("VELARIA_DATA_DIR", None)
    env.pop("VELARIA_NATIVE_LIBRARY", None)
    env["XDG_DATA_HOME"] = str(root / "用户 内容")
    env["XDG_CONFIG_HOME"] = str(root / "配置")
    env["GDK_BACKEND"] = "x11"
    entry = Path(env["XDG_DATA_HOME"]) / "applications/app.velaria.velaria.desktop"
    preserved = Path(env["XDG_DATA_HOME"]) / "velaria/sentinel.txt"
    preserved.parent.mkdir(parents=True)
    preserved.write_text("用户已有内容")
    unrelated = root / "其他工作目录"
    unrelated.mkdir()

    def command(action, expected=0, machine=False):
        headless = env.copy()
        headless.pop("DISPLAY", None)
        headless.pop("WAYLAND_DISPLAY", None)
        arguments = [str(app / "velaria"), f"--desktop-{action}"]
        if machine:
            arguments.append("--desktop-json")
        result = subprocess.run(arguments, env=headless, cwd=unrelated, capture_output=True, text=True, timeout=10)
        assert result.returncode == expected, (action, result.stdout, result.stderr)
        if machine:
            value = json.loads(result.stdout)
            assert value["version"] == 1 and value["ok"] == (expected == 0), value
            assert isinstance(value["message"], str) and isinstance(value["details"], str), value
            return value
        return result.stdout.strip()

    def validate():
        result = subprocess.run(["desktop-file-validate", str(entry)], capture_output=True, text=True)
        assert result.returncode == 0 and not result.stdout and not result.stderr, (result.stdout, result.stderr)
        command_line = next(line[5:] for line in entry.read_text().splitlines() if line.startswith("Exec="))
        assert command_line.isascii()
        assert "MimeType=x-scheme-handler/velaria;" in entry.read_text()

    def application_pids():
        result = []
        for process in Path("/proc").iterdir():
            if not process.name.isdigit():
                continue
            try:
                if (process / "exe").resolve() == app / "velaria":
                    result.append(int(process.name))
            except (OSError, RuntimeError):
                pass
        return result

    def launch(label):
        assert not application_pids()
        with (root / f"{label}.log").open("w") as log:
            started = subprocess.run(["gtk-launch", "app.velaria.velaria"], cwd=unrelated, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=10)
            assert started.returncode == 0
            launched = []
            try:
                deadline = time.monotonic() + 20
                window = None
                while time.monotonic() < deadline:
                    launched = application_pids()
                    for pid in launched:
                        maps = Path(f"/proc/{pid}/maps").read_text()
                        # /proc escapes newlines in mapped file names.
                        native_path = str(app / "lib/libnative_adapter.so").replace("\n", "\\012")
                        windows = subprocess.run(["xdotool", "search", "--onlyvisible", "--pid", str(pid)], capture_output=True, text=True).stdout.split()
                        if native_path in maps and windows:
                            window = windows[0]
                            break
                    if window:
                        break
                    time.sleep(0.1)
                assert window is not None, (root / f"{label}.log").read_text()
                time.sleep(1)
                original_pids = application_pids()
                reopened = subprocess.run(["gtk-launch", "app.velaria.velaria"], cwd=unrelated, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=10)
                assert reopened.returncode == 0
                time.sleep(1)
                assert application_pids() == original_pids, "A second menu launch opened another application process"
                independent_env = env.copy()
                independent_data = root / f"{label}-independent-data"
                independent_env["VELARIA_DATA_DIR"] = str(independent_data)
                independent = subprocess.Popen([str(app / "velaria")], cwd=unrelated, env=independent_env, stdout=log, stderr=subprocess.STDOUT)
                try:
                    deadline = time.monotonic() + 20
                    while time.monotonic() < deadline:
                        assert independent.poll() is None, "Independent data directory reused the default application"
                        if (independent_data / "velaria.db").exists() and len(application_pids()) == 2:
                            break
                        time.sleep(0.1)
                    assert (independent_data / "velaria.db").exists()
                    assert len(application_pids()) == 2
                finally:
                    if independent.poll() is None:
                        independent.terminate()
                        independent.wait(timeout=5)
                subprocess.run(["import", "-window", window, str(root / f"{label}.png")], check=True)
            finally:
                for pid in application_pids():
                    os.kill(pid, signal.SIGTERM)
                deadline = time.monotonic() + 5
                while application_pids() and time.monotonic() < deadline:
                    time.sleep(0.1)
                for pid in application_pids():
                    os.kill(pid, signal.SIGKILL)

    assert command("status") == "missing"
    assert command("status", machine=True)["reason"] == "missing"
    command("install")
    validate()
    assert command("status") == "installed"
    stamp = entry.stat().st_mtime_ns
    command("install")
    assert entry.stat().st_mtime_ns == stamp
    assert command("install", machine=True)["reason"] == "already_installed"
    assert command("status", machine=True)["reason"] == "installed"
    assert entry.stat().st_mtime_ns == stamp
    if args.gui:
        launch("before-move")
    assert not (unrelated / "NEVER").exists()
    moved = root / "搬移后的应用"
    app.rename(moved)
    app = moved
    assert command("status") == "elsewhere"
    assert command("status", machine=True)["reason"] == "elsewhere"
    assert command("install", machine=True)["reason"] == "installed"
    validate()
    assert command("status") == "installed"
    backups = list((preserved.parent / "menu-backups").glob("*.desktop"))
    assert len(backups) == 1
    if args.gui:
        launch("after-move")
    database = preserved.parent / "velaria.db"
    saved_database = database.read_bytes() if database.exists() else None
    assert command("remove", machine=True)["reason"] == "removed"
    assert not entry.exists()
    assert command("status") == "missing"
    command("remove")
    assert len(list((preserved.parent / "menu-backups").glob("*.desktop"))) == 2
    assert preserved.read_text() == "用户已有内容"
    assert saved_database == (database.read_bytes() if database.exists() else None)
    entry.write_text("[Desktop Entry]\nType=Application\nName=Other\nExec=/bin/true\n")
    before = entry.read_bytes()
    command("install", expected=1)
    command("remove", expected=1)
    for action in ["status", "install", "remove"]:
        result = command(action, expected=1, machine=True)
        assert result["reason"] == "unmanaged_entry", result
        assert result["details"] == str(entry), result
        assert result["message"] == "应用菜单中已有其他同名入口，已保留原文件。", result
    assert entry.read_bytes() == before
    entry.rename(root / "preserved-unrelated.desktop")
    outside = root / "outside.desktop"
    outside.write_bytes(before)
    entry.symlink_to(outside)
    command("install", expected=1)
    command("remove", expected=1)
    assert entry.is_symlink() and outside.read_bytes() == before
    result = {"nativeWithoutDisplay": True, "structuredResults": True, "specialPaths": True, "idempotent": True, "moved": True, "preservedDataAndUnownedEntries": True, "gtkMenuLaunch": args.gui, "repeatedLaunchReusesWindow": args.gui, "independentDataUsesSeparateProcess": args.gui}
    (root / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(f"菜单入口验证通过：{root}")


if __name__ == "__main__":
    main()
