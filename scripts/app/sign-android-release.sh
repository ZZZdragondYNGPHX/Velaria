#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 || $# > 3 )); then
  printf '用法：%s <Android 构建目录> <发行密钥库> [密钥别名]\n' "$0" >&2
  exit 2
fi
run=$(realpath -e -- "$1")
keystore=$(realpath -e -- "$2")
scripts=$(cd -- "$(dirname -- "$0")" && pwd)
apk="$run/app/build/app/outputs/flutter-apk/app-release.apk"
if [[ -f "$run/release.json" ]]; then
  apk=$(python3 - "$run/release.json" <<'PYRELEASE'
import hashlib, json, sys
from pathlib import Path
receipt = json.loads(Path(sys.argv[1]).read_text())
apk = Path(receipt['apk'])
with apk.open('rb') as stream:
    if hashlib.file_digest(stream, 'sha256').hexdigest() != receipt['sha256']:
        raise SystemExit('APK differs from its release receipt')
print(apk)
PYRELEASE
)
fi
test -f "$apk"
test -f "$keystore"

source "$scripts/env.sh"
sdk=${ANDROID_HOME:-$VELARIA_BUILD/android/sdk}
export PATH="${JAVA_HOME:-$VELARIA_BUILD/android/jdk}/bin:$PATH"
signer=$(find "$sdk/build-tools" -type f -name apksigner | sort -V | tail -1)
if [[ ! -x "$signer" ]]; then
  printf 'Android SDK 缺少 apksigner。\n' >&2
  exit 1
fi

# Work beside the final directory so the APK and both reports appear together.
output="$run/signed-release"
if [[ -e "$output" ]]; then
  printf '发行目录已存在：%s\n' "$output" >&2
  exit 1
fi
staged=$(mktemp -d "$run/.sign-release-XXXXXXXX")
trap 'rm -rf -- "$staged"' EXIT
options=(--ks "$keystore")
if [[ -n ${3:-} ]]; then options+=(--ks-key-alias "$3"); fi
if [[ -v VELARIA_STORE_PASSWORD ]]; then options+=(--ks-pass env:VELARIA_STORE_PASSWORD); fi
if [[ -v VELARIA_KEY_PASSWORD ]]; then options+=(--key-pass env:VELARIA_KEY_PASSWORD); fi

"$signer" sign "${options[@]}" --v4-signing-enabled false --lib-page-alignment 16384 \
  --out "$staged/velaria.apk" "$apk"
"$signer" verify --verbose --print-certs "$staged/velaria.apk" > "$staged/signature.txt"
python3 "$scripts/verify_android_apk.py" "$staged/velaria.apk" --mode release \
  --assets "$run/assets" --output "$staged/apk-verification.json" --report-apk "$output/velaria.apk"
mv -T -- "$staged" "$output"
printf '发行 APK：%s\n' "$output/velaria.apk"
