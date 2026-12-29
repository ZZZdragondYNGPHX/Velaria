#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == --session ]]; then
  shift
  # A standalone registry avoids the desktop's stale accessibility socket and
  # does not need org.freedesktop.systemd1 on this isolated session bus.
  export AT_SPI_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS"
  /usr/lib/at-spi2-registryd &
  exec flutter test "$@" -d linux --reporter expanded
fi

log="$VELARIA_DATA_DIR/native-picker-services.log"
mkdir -p "$VELARIA_DATA_DIR"
# Keep auto-started portal/credential services in our process group. Their
# output goes to a file so a surviving service cannot hold verify's tee open.
setsid dbus-run-session -- "$0" --session "$@" >"$log" 2>&1 &
session_pid=$!
cleanup() {
  kill -TERM -- "-$session_pid" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
if wait "$session_pid"; then result=0; else result=$?; fi
cleanup
cat "$log"
exit "$result"
