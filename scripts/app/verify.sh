#!/usr/bin/env bash
# 在真实 Linux 原生应用中验证完整流程：加载真实本机库，驱动真实页面。
#
# 每个流程是独立进程；独立场景隔离数据，准备与重开共享场景目录。
#
# 用法：scripts/app/verify.sh [--keep-data] [integration_test/flow_xx_test.dart ...]
# 结果：VelariaBuild/frontend/verify/<时间>/{shots,verify.log,results.txt}
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh
cd app
keep_data=false
selected=()
for argument in "$@"; do
  case "$argument" in
    --keep-data) keep_data=true ;;
    --help|-h)
      printf '%s\n' '用法：scripts/app/verify.sh [--keep-data] [integration_test/flow_xx_test.dart ...]' \
        '默认结束后清理测试数据，保留日志和截图；--keep-data 用于后续单独重开验证。'
      exit 0 ;;
    *) selected+=("$argument") ;;
  esac
done
mkdir -p "$VELARIA_FRONTEND_BUILD/verify"
run="${VELARIA_VERIFY_DIR:-$(mktemp -d "$VELARIA_FRONTEND_BUILD/verify/$(date +%Y%m%d-%H%M%S)-XXXXXX")}"
mkdir -p "$run/shots"
run="$(cd "$run" && pwd)"
temporary="$(python3 ../scripts/app/profile_scene_metrics.py temporary "$TMPDIR")"
flow_pid=
stop_flow() {
  if [[ -z "$flow_pid" ]]; then return; fi
  # The private process group includes test servers and applications that can
  # outlive a failed Flutter launcher. Never signal the caller's terminal.
  kill -TERM -- "-$flow_pid" 2>/dev/null || true
  for attempt in {1..30}; do
    if ! kill -0 -- "-$flow_pid" 2>/dev/null; then break; fi
    sleep .1
  done
  kill -KILL -- "-$flow_pid" 2>/dev/null || true
  wait "$flow_pid" 2>/dev/null || true
  flow_pid=
}
run_owned() {
  setsid --wait "$@" &
  flow_pid=$!
  local status=0
  wait "$flow_pid" || status=$?
  stop_flow
  return "$status"
}
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  stop_flow
  python3 ../scripts/app/profile_scene_metrics.py cleanup "$temporary" "$run/cleanup.json" || true
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$temporary"
# 本机库始终按当前源码构建，与 SDK 的 Dart 部分保持同一版本。
run_owned ../scripts/app/native.sh
data_root="$temporary"
if $keep_data; then data_root="$run"; fi
mkdir -p "$data_root/data"
ln -sfn "$run" "$VELARIA_FRONTEND_BUILD/verify/latest"
export VELARIA_SHOT_DIR="$run/shots"
export NO_PROXY="127.0.0.1,localhost" no_proxy="127.0.0.1,localhost"

if [ "${#selected[@]}" -gt 0 ]; then
  flows=("${selected[@]}")
else
  # Numeric flow order keeps preparation before independent-process reopen,
  # including three-digit IDs. Explicit caller order remains unchanged.
  mapfile -t flows < <(printf '%s\n' integration_test/flow_*_test.dart | sort -V)
fi

failed=()
# Explicit reopen flows reuse the preceding flow's database.
scenario_for() {
  if [[ "$1" =~ ^flow_([0-9]+)_ ]]; then
    local id=$((10#${BASH_REMATCH[1]}))
    if [[ "$1" == *_reopen ]]; then id=$((id - 1)); fi
    printf 'flow_%03d\n' "$id"
  else
    printf '%s\n' "$1"
  fi
}
for flow in "${flows[@]}"; do
  name="$(basename "$flow" _test.dart)"
  scenario="$(scenario_for "$name")"
  export VELARIA_DATA_DIR="$data_root/data/$scenario"
  export XDG_DATA_HOME="$data_root/xdg/$scenario/data"
  export XDG_CONFIG_HOME="$data_root/xdg/$scenario/config"
  export XDG_CACHE_HOME="$data_root/xdg/$scenario/cache"
  mkdir -p "$VELARIA_DATA_DIR" "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
  export VELARIA_SHOT_PREFIX="${name#flow_}-"
  echo "== $flow" | tee -a "$run/verify.log"
  runner=(flutter test "$flow" -d linux --reporter expanded)
  # The native-picker test needs its own accessibility bus; never alter the
  # desktop user's bus, whose advertised AT-SPI socket may be stale.
  if [[ "$name" == flow_46_native_paths ]]; then
    runner=(timeout --kill-after=5s 180s ../scripts/app/native-picker-test.sh "$flow")
  fi
  status=0
  run_owned "${runner[@]}" > >(tee -a "$run/verify.log") 2>&1 || status=$?
  if (( status == 0 )); then
    printf 'PASS %s\n' "$flow" | tee -a "$run/results.txt"
  else
    failed+=("$flow")
    printf 'FAIL %s\n' "$flow" | tee -a "$run/results.txt"
  fi
done
echo "验证结果：$run"
if $keep_data; then printf '已保留供后续验证的数据：%s\n' "$data_root/data"; fi
if [ "${#failed[@]}" -gt 0 ]; then
  printf '未通过：%s\n' "${failed[@]}"
  exit 1
fi
