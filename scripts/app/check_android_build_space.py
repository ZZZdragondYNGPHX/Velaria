"""Require working space before creating an Android build output."""
from pathlib import Path
import shutil
import sys


def check(paths, minimum=8 * 1024**3):
    checked = set()
    for path in paths:
        existing = Path(path).absolute()
        while not existing.exists():
            existing = existing.parent
        device = existing.stat().st_dev
        if device in checked:
            continue
        checked.add(device)
        free = shutil.disk_usage(existing).free
        if free < minimum:
            raise SystemExit(
                f'Android 构建空间不足：{existing} 可用 {free / 1024**3:.1f} GiB，'
                f'两种 ABI 与 Flutter 构建至少预留 {minimum / 1024**3:.0f} GiB。'
            )


if __name__ == '__main__':
    check(sys.argv[1:])
