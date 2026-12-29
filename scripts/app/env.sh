# 前端开发环境：构建产物、缓存与测试数据都放在源码目录外的 VelariaBuild。
# 用法：source scripts/app/env.sh
_workspace="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)"
_here="$_workspace/app"
if [ -z "${VELARIA_BUILD:-}" ]; then
  _source_root="$_workspace"
  if [ -f "$_workspace/.git" ]; then
    _common_git="$(git -C "$_workspace" rev-parse --path-format=absolute --git-common-dir)"
    _source_root="$(dirname "$_common_git")"
  fi
  VELARIA_BUILD="$(dirname "$_source_root")/VelariaBuild"
fi
export VELARIA_BUILD
# Linked worktrees share toolchains and download caches, but never targets,
# Flutter builds, databases or verification runs.
if [ -f "$_workspace/.git" ]; then
  _default_build="$VELARIA_BUILD/worktrees/$(basename "$_workspace")/frontend"
  # A checkout may itself live under VelariaBuild/worktrees. Keep its default
  # output beside that checkout so packaging still sees an unchanged source.
  if [ "$_default_build" = "$_workspace/frontend" ]; then
    _default_build="$VELARIA_BUILD/worktrees/$(basename "$_workspace")-build/frontend"
  fi
else
  _default_build="$VELARIA_BUILD/frontend"
fi
export VELARIA_FRONTEND_BUILD="${VELARIA_FRONTEND_BUILD:-$_default_build}"
export PUB_CACHE="$VELARIA_BUILD/pub-cache"
export TMPDIR="$VELARIA_FRONTEND_BUILD/tmp"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$VELARIA_FRONTEND_BUILD/target}"
export CARGO_HOME="${CARGO_HOME:-$VELARIA_BUILD/frontend/cargo}"
export RUSTUP_HOME="${RUSTUP_HOME:-$VELARIA_BUILD/frontend/rustup}"
export VELARIA_NATIVE_LIBRARY="${VELARIA_NATIVE_LIBRARY:-$CARGO_TARGET_DIR/debug/libnative_adapter.so}"
export VELARIA_DATA_DIR="${VELARIA_DATA_DIR:-$VELARIA_FRONTEND_BUILD/data}"
export PATH="$VELARIA_BUILD/frontend/flutter/bin:$CARGO_HOME/bin:$PATH"
_velaria_audio_plugins="$VELARIA_BUILD/frontend/system-audio/usr/lib/gstreamer-1.0"
if [ -d "$_velaria_audio_plugins" ]; then
  export GST_PLUGIN_PATH_1_0="${GST_PLUGIN_PATH_1_0:+$GST_PLUGIN_PATH_1_0:}$_velaria_audio_plugins"
fi
mkdir -p "$TMPDIR" "$CARGO_TARGET_DIR" "$VELARIA_DATA_DIR" "$VELARIA_FRONTEND_BUILD/flutter-build"
# Flutter 的 build 目录指向源码目录外。
[ -e "$_here/build" ] || ln -s "$VELARIA_FRONTEND_BUILD/flutter-build" "$_here/build"
unset _here _workspace _source_root _common_git _default_build _velaria_audio_plugins
