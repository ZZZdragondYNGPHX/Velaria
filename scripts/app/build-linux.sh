#!/usr/bin/env bash
# Build a relocatable Linux application, native core, examples and notices.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh
cd app
mode=release
retention_args=()
for argument in "$@"; do
  case "$argument" in
    --release) mode=release ;;
    --debug) mode=debug ;;
    --keep) retention_args=(--keep) ;;
    --help|-h)
      printf '%s\n' '用法：scripts/app/build-linux.sh [--release|--debug] [--keep]' \
        '默认构建 Release，将完整应用与归档保存到 VelariaBuild/frontend/releases。' \
        '解压后可直接运行 Velaria/velaria，用户数据使用独立的 XDG 目录。' \
        '--keep 将本次交付物排除自动清理；默认保留当前和上一份同模式发行包。'
      exit 0 ;;
    *) printf '无法识别的选项：%s\n' "$argument" >&2; exit 2 ;;
  esac
done

# Release dependencies plus the Flutter bundle and archive currently occupy
# about 3.4 GiB. Check each destination filesystem before compiling anything.
python3 - "$VELARIA_BUILD" "$CARGO_TARGET_DIR" "$VELARIA_FRONTEND_BUILD" <<'PYSPACE'
import os
import shutil
import sys

minimum = 4 * 1024**3
devices = set()
for path in sys.argv[1:]:
    device = os.stat(path).st_dev
    if device in devices:
        continue
    devices.add(device)
    free = shutil.disk_usage(path).free
    print(f'Linux build space: {path}: {free / 1024**3:.1f} GiB free; minimum 4 GiB', flush=True)
    if free < minimum:
        raise SystemExit('Linux build requires at least 4 GiB free on each destination filesystem.')
PYSPACE

workspace="$(cd .. && pwd)"
native_args=()
if [ "$mode" = release ]; then native_args+=(--release); fi
(
  cd "$workspace"
  export VELARIA_LINUX_RUNPATH=0
  # One feature/LTO graph shares dependency units across the native library and CLI.
  # Adapter build scripts add RUNPATH only to the final cdylib/binaries.
  cargo build --locked -p native-adapter -p headless-cli "${native_args[@]}"
)
# Use the core just built, regardless of any development library override.
export VELARIA_NATIVE_LIBRARY="$CARGO_TARGET_DIR/$mode/libnative_adapter.so"
flutter pub get --offline --enforce-lockfile || flutter pub get --enforce-lockfile
flutter build linux "--$mode" --no-pub

metadata_file="$(mktemp "$TMPDIR/linux-package-metadata.XXXXXX.json")"
trap 'rm -f -- "$metadata_file"' EXIT
(
  cd "$workspace"
  target="$(rustc -vV | sed -n 's/^host: //p')"
  cargo metadata --locked --offline --format-version 1 --filter-platform "$target" ||
    cargo metadata --locked --format-version 1 --filter-platform "$target"
) > "$metadata_file"
python3 ../scripts/app/package_linux.py \
  --bundle "build/linux/x64/$mode/bundle" \
  --cli "$CARGO_TARGET_DIR/$mode/story-cli" \
  --native "$VELARIA_NATIVE_LIBRARY" \
  --workspace "$workspace" \
  --flutter "$(dirname "$(dirname "$(command -v flutter)")")" \
  --metadata "$metadata_file" \
  --output "$VELARIA_FRONTEND_BUILD/releases" --mode "$mode" "${retention_args[@]}"
