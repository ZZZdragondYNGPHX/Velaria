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
mingw_root="${MINGW_ROOT:-$VELARIA_BUILD/windows/toolchain/usr}"
export PATH="$CARGO_HOME/bin:$mingw_root/bin:$PATH"
export CC_x86_64_pc_windows_gnu="${CC_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-gcc}"
export CXX_x86_64_pc_windows_gnu="${CXX_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-g++}"
export AR_x86_64_pc_windows_gnu="${AR_x86_64_pc_windows_gnu:-x86_64-w64-mingw32-ar}"
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER="${CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER:-$CC_x86_64_pc_windows_gnu}"

tests=false
profile=debug
cargo_args=(--locked --target x86_64-pc-windows-gnu)
for argument in "$@"; do
    case "$argument" in
        --tests) tests=true ;;
        --release) profile=release; cargo_args+=(--release) ;;
        --help|-h)
            printf '%s\n' '用法：build-windows-cross.sh [--release] [--tests]' \
                '在 Linux 上用 MinGW 构建 Windows CLI/DLL；--tests 同时编译测试程序，不执行。' \
                '需要 Rust x86_64-pc-windows-gnu target 与 MinGW GCC/G++/binutils。' \
                '可设置 MINGW_ROOT；缓存和产物默认位于 VelariaBuild。' \
                'Windows 实机验证继续使用 build-windows.ps1 -Verify。'
            exit 0 ;;
        *) printf '无法识别的选项：%s\n' "$argument" >&2; exit 2 ;;
    esac
done
for compiler in "$CC_x86_64_pc_windows_gnu" "$CXX_x86_64_pc_windows_gnu" "$AR_x86_64_pc_windows_gnu"; do
    if ! command -v -- "$compiler" >/dev/null; then
        printf '缺少 Windows 编译工具：%s；请设置 MINGW_ROOT 或 PATH。\n' "$compiler" >&2
        exit 1
    fi
done
mkdir -p -- "$CARGO_TARGET_DIR" "$CARGO_HOME" "$TMPDIR"
cd -- "$workspace_root"
cargo build "${cargo_args[@]}" -p headless-cli -p native-adapter
if "$tests"; then
    cargo test --workspace "${cargo_args[@]}" --no-run
fi
# Package the MinGW runtime dependencies beside each
# executable so copying the build directory does not require a compiler PATH.
output_dir="$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/$profile"
compiler_dir="$(dirname -- "$(command -v -- "$CC_x86_64_pc_windows_gnu")")"
for library in libstdc++-6.dll libgcc_s_seh-1.dll libwinpthread-1.dll; do
    runtime_path="$("$CC_x86_64_pc_windows_gnu" -print-file-name="$library")"
    if [[ "$runtime_path" == "$library" || ! -f "$runtime_path" ]]; then
        runtime_path="$mingw_root/x86_64-w64-mingw32/bin/$library"
    fi
    if [[ ! -f "$runtime_path" ]]; then
        runtime_path="$compiler_dir/../x86_64-w64-mingw32/bin/$library"
    fi
    if [[ ! -f "$runtime_path" ]]; then
        printf '找不到 MinGW 运行库：%s。\n' "$library" >&2
        exit 1
    fi
    cp -- "$runtime_path" "$output_dir/$library"
    if "$tests"; then cp -- "$runtime_path" "$output_dir/deps/$library"; fi
done
mkdir -p -- "$output_dir/runtime-licenses"
for notice in "$mingw_root/share/licenses/mingw-w64-crt" "$mingw_root/share/licenses/mingw-w64-winpthreads" \
    "$mingw_root/share/licenses/gcc" /usr/share/licenses/gcc /usr/share/licenses/common/GPL3 /usr/share/licenses/spdx/GPL-3.0-or-later.txt; do
    if [[ -e "$notice" ]]; then cp -R -- "$notice" "$output_dir/runtime-licenses/"; fi
done
printf 'CLI：%s\n本机库：%s\n' \
    "$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/$profile/story-cli.exe" \
    "$CARGO_TARGET_DIR/x86_64-pc-windows-gnu/$profile/native_adapter.dll"
