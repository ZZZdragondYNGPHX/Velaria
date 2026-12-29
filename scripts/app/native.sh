#!/usr/bin/env bash
# 按当前源码构建客户端使用的本机库。
set -euo pipefail
cd "$(dirname "$0")/../.."
native_temporary="${TMPDIR:-}"
source scripts/app/env.sh
if [[ -n "$native_temporary" ]]; then export TMPDIR="$native_temporary"; fi
cargo build --locked -p native-adapter "$@"
