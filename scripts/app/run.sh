#!/usr/bin/env bash
# 构建并运行 Linux 桌面应用。
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh
cd app
[ -f "$VELARIA_NATIVE_LIBRARY" ] || ../scripts/app/native.sh
exec flutter run -d linux "$@"
