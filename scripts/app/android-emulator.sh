#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/app/env.sh

if [[ "${1:-}" != --worker ]]; then
  systemctl --user reset-failed velaria-android-emulator.service 2>/dev/null || true
  exec systemd-run --user --wait --pipe --unit=velaria-android-emulator \
    --property=MemoryMax=6G --property=MemoryHigh=5G --property=CPUQuota=250% \
    --setenv="VELARIA_BUILD=$VELARIA_BUILD" \
    /usr/bin/bash "$PWD/scripts/app/android-emulator.sh" --worker "$@"
fi
shift
export ANDROID_HOME="${ANDROID_HOME:-$VELARIA_BUILD/android/sdk}"
export JAVA_HOME="${JAVA_HOME:-$VELARIA_BUILD/android/jdk}"
export ANDROID_USER_HOME="$VELARIA_BUILD/android/user"
export ANDROID_AVD_HOME="$VELARIA_BUILD/android/avd"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"
mkdir -p "$ANDROID_USER_HOME" "$ANDROID_AVD_HOME"
exec 9>"$VELARIA_BUILD/android/execution.lock"
flock 9
if [[ ! -f "$ANDROID_AVD_HOME/velaria-api36.ini" ]]; then
  printf 'no\n' | "$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager" create avd \
    --name velaria-api36 --package 'system-images;android-36;google_apis;x86_64' \
    --device pixel_6
fi
exec "$ANDROID_HOME/emulator/emulator" -avd velaria-api36 -port 5556 \
  -memory 3072 -cores 2 -gpu swiftshader -no-audio -no-snapshot "$@"
