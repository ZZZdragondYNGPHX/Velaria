#!/usr/bin/env bash
set -euo pipefail

workspace_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
export VELARIA_BUILD="${VELARIA_BUILD:-$(dirname -- "$workspace_root")/VelariaBuild}"
export CARGO_HOME="${CARGO_HOME:-$VELARIA_BUILD/cargo}"
if [[ -z "${RUSTUP_HOME:-}" && -d "$VELARIA_BUILD/rustup" ]]; then
    export RUSTUP_HOME="$VELARIA_BUILD/rustup"
fi
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$VELARIA_BUILD/backend-target}"
export TMPDIR="${TMPDIR:-$VELARIA_BUILD/tmp}"
export PUB_CACHE="${PUB_CACHE:-$VELARIA_BUILD/pub-cache}"
export PATH="$CARGO_HOME/bin:$VELARIA_BUILD/dart-sdk/bin:$PATH"

verify=false
profile=debug
cargo_args=(--locked)
for argument in "$@"; do
    case "$argument" in
        --verify) verify=true ;;
        --release) profile=release; cargo_args+=(--release) ;;
        --help|-h)
            printf '%s\n' '用法：build-linux.sh [--release] [--verify]' \
                '构建 CLI 与本机库；--verify 验证 Rust/Dart。' \
                '工具、缓存、产物与测试数据使用 VelariaBuild，可通过环境变量指定路径。'
            exit 0 ;;
        *) printf '无法识别的选项：%s\n' "$argument" >&2; exit 2 ;;
    esac
done

mkdir -p -- "$CARGO_TARGET_DIR" "$CARGO_HOME" "$TMPDIR" "$PUB_CACHE"
temporary_parent="$(cd -- "$TMPDIR" && pwd -P)"
temporary="$(mktemp -d "$temporary_parent/backend-linux.XXXXXXXX")"
command_pid=
command_running() {
    # Reparented zombies have released their files; wait only for live members.
    ps -eo pgid=,stat= | awk -v group="$command_pid" \
        '$1 == group && $2 !~ /^Z/ { live = 1 } END { exit !live }'
}
stop_command() {
    if [[ -z "$command_pid" ]]; then return; fi
    # Test servers may outlive Cargo/Dart; signal only this command's group.
    local signal attempt
    for signal in TERM KILL; do
        kill -"$signal" -- "-$command_pid" 2>/dev/null || true
        for attempt in {1..20}; do
            if ! command_running; then
                wait "$command_pid" 2>/dev/null || true
                command_pid=
                return
            fi
            sleep .1
        done
    done
    printf '子进程仍在收尾，临时目录保留：%s\n' "$temporary" >&2
    return 1
}
cleanup() {
    local status=$?
    trap - EXIT
    trap '' INT TERM
    if ! stop_command; then exit 1; fi
    cd -- "$workspace_root"
    rm -rf -- "$temporary"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$temporary"
run_command() {
    local status=0
    setsid --wait "$@" <&0 &
    command_pid=$!
    wait "$command_pid" || status=$?
    stop_command
    return "$status"
}
cd -- "$workspace_root"
run_command cargo build "${cargo_args[@]}" -p headless-cli -p native-adapter
printf 'CLI：%s\n本机库：%s\n' "$CARGO_TARGET_DIR/$profile/story-cli" "$CARGO_TARGET_DIR/$profile/libnative_adapter.so"

if "$verify"; then
    run_command cargo test --workspace "${cargo_args[@]}"
    run_command cargo clippy --workspace --all-targets "${cargo_args[@]}" -- -D warnings
    run_command cargo fmt --all --check
    # Dart writes package resolution and test caches beside pubspec.yaml.
    # Use a fresh source copy so every check runs against this worktree's files.
    sdk_check="$(mktemp -d "$TMPDIR/dart-sdk-check.XXXXXXXX")"
    run_command cp -R -- "$workspace_root/sdk/dart/." "$sdk_check/"
    printf 'SDK 验证目录：%s\n' "$sdk_check"
    export VELARIA_NATIVE_LIBRARY="$CARGO_TARGET_DIR/$profile/libnative_adapter.so"
    cd -- "$sdk_check"
    run_command dart pub get --enforce-lockfile
    run_command dart analyze
    run_command dart test --reporter expanded
fi
