#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh
cd app
run="${VELARIA_PROFILE_DIR:-$VELARIA_FRONTEND_BUILD/profile/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$run/shots"
run="$(cd "$run" && pwd)"
temporary="$(python3 ../scripts/app/profile_scene_metrics.py temporary "$TMPDIR")"
measurement=
stop_measurement() {
  if [[ -n "$measurement" ]]; then
    kill -TERM "$measurement" 2>/dev/null || true
    wait "$measurement" 2>/dev/null || true
    measurement=
  fi
}
cleanup() {
  local result=$?
  trap - EXIT
  stop_measurement
  python3 ../scripts/app/profile_scene_metrics.py cleanup "$temporary" "$run/cleanup.json" || true
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Keep test databases and temporary fixtures separate from requested outputs.
# Shared Flutter/Cargo outputs and dependency caches remain reusable.
export TMPDIR="$temporary"
export VELARIA_DATA_DIR="$temporary/data"
export VELARIA_SHOT_DIR="$run/shots"
mkdir -p "$VELARIA_DATA_DIR"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
export NO_PROXY="127.0.0.1,localhost" no_proxy="127.0.0.1,localhost"
../scripts/app/native.sh --release
export VELARIA_NATIVE_LIBRARY="$CARGO_TARGET_DIR/release/libnative_adapter.so"
python3 - "$run/environment.json" <<'PY'
import json, os, platform, subprocess, sys
def read(command):
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=10)
        return {'code': result.returncode, 'stdout': result.stdout, 'stderr': result.stderr}
    except (OSError, subprocess.TimeoutExpired) as error:
        return {'error': str(error)}
data = {'platform': platform.platform(), 'gdkBackend': os.environ.get('GDK_BACKEND'), 'cpu': read(['lscpu', '-J']),
        'memory': read(['free', '-b']), 'gpu': read(['glxinfo', '-B']),
        'displays': read(['xrandr', '--current'])}
with open(sys.argv[1], 'w') as file: json.dump(data, file, ensure_ascii=False, indent=2)
PY
flutter build linux --profile --target=integration_test/flow_01_library_test.dart
result=0
python3 ../scripts/app/profile_scene_metrics.py measure "$run" -- \
  flutter drive --profile -d linux --no-pub --no-keep-app-running \
  --use-application-binary="$PWD/build/linux/x64/profile/bundle/velaria" \
  --driver=integration_test/driver.dart \
  --target=integration_test/flow_01_library_test.dart > >(tee "$run/run.log") 2>&1 &
measurement=$!
wait "$measurement" || result=$?
measurement=
printf 'Profile结果：%s\n' "$run"
exit "$result"
