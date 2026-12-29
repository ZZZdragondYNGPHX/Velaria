#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh

if [[ "${1:-}" != --worker ]]; then
  exec systemd-run --user --wait --pipe \
    --unit="velaria-android-build-$(date +%Y%m%d%H%M%S)" \
    --property=MemoryMax=6G --property=MemoryHigh=5G --property=CPUQuota=300% \
    --setenv="VELARIA_BUILD=$VELARIA_BUILD" \
    --setenv="VELARIA_FRONTEND_BUILD=$VELARIA_FRONTEND_BUILD" \
    /usr/bin/bash "$PWD/scripts/app/build-android.sh" --worker "$@"
fi
shift
mode=debug
target=lib/main.dart
integration=false
check_native=false
keep_release=false
for argument in "$@"; do
  case "$argument" in
    --debug) mode=debug ;;
    --release) mode=release ;;
    --target=*) target="${argument#--target=}" ;;
    --integration) integration=true ;;
    --check-native) check_native=true ;;
    --keep) keep_release=true ;;
    *) printf '无法识别的选项：%s\n' "$argument" >&2; exit 2 ;;
  esac
done
export ANDROID_HOME="${ANDROID_HOME:-$VELARIA_BUILD/android/sdk}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME="${JAVA_HOME:-$VELARIA_BUILD/android/jdk}"
export ANDROID_USER_HOME="$VELARIA_BUILD/android/user"
export ANDROID_AVD_HOME="$VELARIA_BUILD/android/avd"
export GRADLE_USER_HOME="$VELARIA_BUILD/android/gradle"
export VELARIA_ANDROID_DEBUG_KEYSTORE="$VELARIA_BUILD/android/debug.keystore"
export CARGO_TARGET_DIR="$VELARIA_BUILD/android/target"
if [[ -f .git ]]; then
  export CARGO_TARGET_DIR="$VELARIA_FRONTEND_BUILD/android-target"
fi
export CARGO_BUILD_JOBS=3
ndk="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$JAVA_HOME/bin:$ndk:$ANDROID_HOME/platform-tools:$PATH"
mkdir -p "$ANDROID_USER_HOME" "$ANDROID_AVD_HOME" "$GRADLE_USER_HOME"
exec 9>"$VELARIA_BUILD/android/execution.lock"
flock 9
python3 scripts/app/check_android_build_space.py "$CARGO_TARGET_DIR" "$VELARIA_FRONTEND_BUILD"
test -x "$ndk/aarch64-linux-android24-clang"
if [[ ! -f "$VELARIA_ANDROID_DEBUG_KEYSTORE" ]]; then
  keytool -genkeypair -keystore "$VELARIA_ANDROID_DEBUG_KEYSTORE" -storepass android \
    -keypass android -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 365 \
    -dname 'CN=Android Debug,O=Android,C=US'
fi
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=aarch64-linux-android24-clang
export CC_aarch64_linux_android=aarch64-linux-android24-clang
export CXX_aarch64_linux_android=aarch64-linux-android24-clang++
export AR_aarch64_linux_android=llvm-ar
export CXXSTDLIB_aarch64_linux_android=c++_static
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS='-C link-arg=-Wl,-z,max-page-size=16384'
export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER=x86_64-linux-android24-clang
export CC_x86_64_linux_android=x86_64-linux-android24-clang
export CXX_x86_64_linux_android=x86_64-linux-android24-clang++
export AR_x86_64_linux_android=llvm-ar
export CXXSTDLIB_x86_64_linux_android=c++_static
export CARGO_TARGET_X86_64_LINUX_ANDROID_RUSTFLAGS='-C link-arg=-Wl,-z,max-page-size=16384'
workspace="$PWD"
run="$VELARIA_FRONTEND_BUILD/android-build/$(date +%Y%m%d-%H%M%S)"
export VELARIA_ANDROID_JNI_LIBS="$run/jniLibs"
export VELARIA_ANDROID_ASSETS="$run/assets"
mkdir -p "$(dirname "$run")"
mkdir "$run"
python3 - "$run" <<'PYOWNER'
import json, sys
from pathlib import Path
run = Path(sys.argv[1]).resolve(strict=True)
(run / 'build-owner.json').write_text(json.dumps({
    'format': 'velaria-android-intermediates', 'version': 1, 'root': str(run),
    'generated': ['app/build', 'app/.dart_tool', 'app/android/.gradle'],
}, indent=2) + '\n')
PYOWNER
build_pid=
build_complete=false
run_build() {
  # A private process group lets TERM/EXIT stop only this compilation tree.
  setsid --wait "$@" &
  build_pid=$!
  local status=0
  wait "$build_pid" || status=$?
  if (( status != 0 )); then return "$status"; fi
  build_pid=
}
cleanup_build() {
  local status=$?
  trap - EXIT INT TERM
  if [[ -n "$build_pid" ]]; then
    kill -TERM -- "-$build_pid" 2>/dev/null || true
    for attempt in {1..30}; do
      if ! kill -0 -- "-$build_pid" 2>/dev/null; then break; fi
      sleep .1
    done
    kill -KILL -- "-$build_pid" 2>/dev/null || true
    wait "$build_pid" 2>/dev/null || true
  fi
  if ! $build_complete; then
    python3 "$workspace/scripts/app/cleanup_android_build.py" "$run" > "$run/interrupted-cleanup.json" || true
  fi
  exit "$status"
}
trap cleanup_build EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
rustup target add --toolchain 1.99.1 aarch64-linux-android x86_64-linux-android
for architecture in aarch64-linux-android x86_64-linux-android; do
  run_build cargo build --release --locked -p native-adapter --target "$architecture"
done
if $check_native; then
  run_build cargo clippy --release --locked -p native-adapter --target aarch64-linux-android -- -D warnings
fi
cargo metadata --locked --format-version 1 --filter-platform aarch64-linux-android > "$run/cargo-metadata.json"
for pair in aarch64-linux-android:arm64-v8a x86_64-linux-android:x86_64; do
  architecture="${pair%%:*}"
  abi="${pair#*:}"
  mkdir -p "$VELARIA_ANDROID_JNI_LIBS/$abi"
  cp "$CARGO_TARGET_DIR/$architecture/release/libnative_adapter.so" "$VELARIA_ANDROID_JNI_LIBS/$abi/"
  llvm-readelf -h -l -d "$VELARIA_ANDROID_JNI_LIBS/$abi/libnative_adapter.so" > "$run/$abi-elf.txt"
done
python3 - "$workspace" "$run" <<'PY'
from pathlib import Path
import shutil, sys
source, run = map(Path, sys.argv[1:])
sys.path.insert(0, str(source / "scripts/app"))
from bundled_examples import copy_examples
ignore = shutil.ignore_patterns('build','ephemeral','.dart_tool','.gradle','.flutter-plugins-dependencies','GeneratedPluginRegistrant.java','local.properties','*.iml')
shutil.copytree(source/'app',run/'app',ignore=ignore)
shutil.copytree(source/'sdk/dart',run/'sdk/dart',ignore=ignore)
copy_examples(source, run / 'assets/velaria')
PY
python3 "$workspace/scripts/app/package_android_notices.py" "$run/cargo-metadata.json" "$workspace" \
  "$VELARIA_ANDROID_ASSETS/velaria/licenses" \
  "$VELARIA_BUILD/frontend/flutter" "$ANDROID_HOME/ndk/28.2.13676358"
cd "$run/app"
run_build flutter pub get --offline --enforce-lockfile
# Flutter regenerates the native registrant for the selected mode during this
# step; --no-pub would retain Debug's dev-plugin registrant in a Release app.
run_build flutter build apk "--$mode" --target-platform android-arm64,android-x64 --target "$target"
cmp "$workspace/app/pubspec.lock" pubspec.lock
python3 "$workspace/scripts/app/verify_android_apk.py" "build/app/outputs/flutter-apk/app-$mode.apk" \
  --mode "$mode" --assets "$VELARIA_ANDROID_ASSETS" --output "$run/apk-verification.json"
if $integration; then
  pushd android >/dev/null
  run_build ./gradlew --no-daemon -Ptarget="$target" \
    -Ptarget-platform=android-arm64,android-x64 app:assembleDebugAndroidTest
  popd >/dev/null
fi
apk="$run/app/build/app/outputs/flutter-apk/app-$mode.apk"
if ! $integration && [[ "$target" == lib/main.dart ]]; then
  retention_options=()
  if $keep_release; then retention_options=(--keep); fi
  apk=$(python3 "$workspace/scripts/app/package_android_release.py" "$run" "$VELARIA_FRONTEND_BUILD/releases" --mode "$mode" "${retention_options[@]}")
fi
build_complete=true
printf 'Android构建：%s\nAPK：%s\n' "$run" "$apk"
