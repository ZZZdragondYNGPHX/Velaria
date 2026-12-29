"""Trim idle Linux Cargo debug caches for Velaria. Preview unless --apply is set."""

import argparse
from contextlib import ExitStack
import fcntl
import os
from pathlib import Path
import shutil
import time


GIB = 1024 ** 3
LIMIT = 20 * GIB
INTERMEDIATES = (".fingerprint", "build", "deps", "examples")


def profiles(build):
    targets = [build / "backend-target", build / "frontend/target", build / "android/target",
               build.parent / "Velaria/target"]
    for name in ("target", "android-target"):
        targets.extend(build.glob(f"worktrees/*/frontend/{name}"))
    for target in targets:
        # Cargo omits CACHEDIR.TAG when the build script pre-created the target.
        if target.resolve() != target or not (target / ".rustc_info.json").is_file():
            continue
        for debug in (target / "debug", *target.glob("*-*-*/debug")):
            if debug.resolve() != debug or not (debug / ".cargo-build-lock").is_file():
                continue
            lock = debug / ".cargo-lock"
            if lock.is_symlink() or not lock.is_file():
                continue
            if any((debug / name).is_symlink() for name in (*INTERMEDIATES, "incremental")):
                continue
            yield debug


def tests_running(build, directories):
    # Cargo releases its directory locks before running the test executables.
    prefixes = tuple(f"{path}/" for path in directories)
    for proc in Path("/proc").iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            if proc.stat().st_uid != os.getuid():
                continue
            exe = os.readlink(proc / "exe")
            if exe.startswith(prefixes):
                return True
            if exe.endswith("/cargo"):
                cwd = Path(os.readlink(proc / "cwd"))
                if cwd.is_relative_to(build) or cwd.is_relative_to(build.parent / "Velaria"):
                    return True
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    return False


def measure(path, seen):
    """Return allocated bytes and most recent write, counting hard links once."""
    size, newest = 0, 0
    with os.scandir(path) as entries:
        for entry in entries:
            if entry.is_dir(follow_symlinks=False):
                subtotal, modified = measure(entry.path, seen)
                size += subtotal
                newest = max(newest, modified)
            elif entry.is_file(follow_symlinks=False):
                info = entry.stat(follow_symlinks=False)
                newest = max(newest, info.st_mtime)
                if info.st_nlink > 1:
                    key = (info.st_dev, info.st_ino)
                    if key in seen:
                        continue
                    seen.add(key)
                size += info.st_blocks * 512
    return size, newest


def batches(directories):
    seen = set()
    for debug in directories:
        # Keep fingerprints and their outputs consistent. Remove fingerprints
        # first so even an interrupted trim forces Cargo to rebuild missing files.
        paths = [debug / name for name in INTERMEDIATES if (debug / name).is_dir()]
        if paths:
            sizes, times = zip(*(measure(path, seen) for path in paths))
            yield (1, max(times), sum(sizes), paths)
        incremental = debug / "incremental"
        if incremental.is_dir():
            for crate in incremental.iterdir():
                if not crate.is_symlink() and crate.is_dir():
                    size, modified = measure(crate, seen)
                    yield (0, modified, size, [crate])


def trim(build, *, apply=False, limit=LIMIT):
    with ExitStack() as stack:
        directories = list(profiles(build.absolute()))
        for debug in directories:
            # Cargo 1.99 holds a shared flock on .cargo-lock throughout a build.
            # Do not wait for a busy workspace or replace any of its lock files.
            try:
                lock = stack.enter_context((debug / ".cargo-lock").open("rb"))
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except (BlockingIOError, FileNotFoundError):
                print(f"构建占用或锁缺失，跳过本轮 {debug}")
                return

        groups = sorted(batches(directories))
        total = sum(group[2] for group in groups)
        print(f"Rust 调试缓存 {total / GIB:.2f} GiB，清理阈值 {limit / GIB:g} GiB")
        if total <= limit:
            return
        if tests_running(build.absolute(), directories):
            print("测试或调试程序正在运行，跳过本轮")
            return

        for kind, modified, size, paths in groups:
            if total <= limit:
                break
            if kind and modified > time.time() - 3600:
                print("保留最近一小时写入的构建目录，下轮再检查")
                break
            if not size:
                continue
            print("清理" if apply else "预览", f"{size / GIB:.2f} GiB", *paths)
            if apply:
                for path in paths:
                    shutil.rmtree(path)
            total -= size


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, help="VelariaBuild directory")
    parser.add_argument("--apply", action="store_true", help="remove selected caches")
    args = parser.parse_args()
    trim(args.build, apply=args.apply)
