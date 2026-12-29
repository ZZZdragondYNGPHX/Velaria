#!/usr/bin/env bash
# Build the small offline MP4 decode path without the system's GPL FFmpeg.
# All downloads, tools and generated files stay outside the source tree.
set -euo pipefail
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
workspace_parent="$(cd -- "$script_dir/../../.." && pwd)"
video_root="${VELARIA_FRONTEND_BUILD:-$workspace_parent/VelariaBuild/frontend}/video-codecs"
export VELARIA_VIDEO_ROOT="$video_root"
export VELARIA_VIDEO_SCRIPT="$script_dir/build_video_codecs.sh"
mkdir -p "$video_root" "$video_root/build" "$video_root/prefix"

if python3 - <<'PY'
import hashlib, json, os
from pathlib import Path
root = Path(os.environ['VELARIA_VIDEO_ROOT'])
manifest = root / 'prefix/share/velaria/video-codecs.json'
try:
    data = json.loads(manifest.read_text())
    assert data['buildScriptSha256'] == hashlib.sha256(Path(os.environ['VELARIA_VIDEO_SCRIPT']).read_bytes()).hexdigest()
    for item in data['files']:
        path = root / 'prefix' / item['path']
        assert hashlib.sha256(path.read_bytes()).hexdigest() == item['sha256']
except (OSError, KeyError, ValueError, AssertionError):
    raise SystemExit(1)
PY
then
  printf '视频解码库已就绪：%s\n' "$video_root/prefix"
  exit 0
fi

exec > >(tee "$video_root/build.log") 2>&1
python3 - <<'PY'
import hashlib, io, os, tarfile, urllib.request, zipfile
from pathlib import Path
root = Path(os.environ['VELARIA_VIDEO_ROOT'])
sources = root / 'sources'
sources.mkdir(exist_ok=True)
archives = [
    ('ffmpeg-9.0.2.tar.xz', 'https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz', '8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e'),
    ('gst-libav-1.28.8.tar.xz', 'https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-1.28.8.tar.xz', '98ad3d7f8932c495e268708903f1c3388d5f26a0db34727a9f861ee23b724177'),
    ('gst-plugins-good-1.28.8.tar.xz', 'https://gstreamer.freedesktop.org/src/gst-plugins-good/gst-plugins-good-1.28.8.tar.xz', 'a7670ed900d3d03be744d25c1873b239896e9a82ce6d17f8febc6fffbaee9521'),
    ('nasm-2.16.03.tar.xz', 'https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/nasm-2.16.03.tar.xz', '1412a1c760bbd05db026b6c0d1657affd6631cd0a63cddb6f73cc6d4aa616148'),
]
for name, url, expected in archives:
    path = sources / name
    if not path.exists():
        pending = path.with_suffix('.pending')
        with urllib.request.urlopen(url, timeout=60) as response, pending.open('wb') as output:
            import shutil
            shutil.copyfileobj(response, output)
        pending.rename(path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        raise SystemExit(f'Source digest mismatch: {name}')
    destination = root / 'src' / name.removesuffix('.tar.xz')
    if not destination.exists():
        with tarfile.open(path) as archive:
            archive.extractall(root / 'src', filter='data')
tools = root / 'tools'
tools.mkdir(exist_ok=True)
for name, url, expected in [
    ('meson-1.12.1.whl', 'https://files.pythonhosted.org/packages/57/99/36cd25f9598eef70db97577440a70a360af505f6f01c2338a18d1556079c/meson-1.12.1-py3-none-any.whl', '930bc7542cbd9f57009e182fd014eba48cf1a0180a7b9006d2d32d8f168d8b02'),
    ('patchelf-0.19.3.0.whl', 'https://files.pythonhosted.org/packages/b3/d8/b261671a4064a145ae8129c5585ac79d121d852055043d03b66ee0aa4653/patchelf-0.19.3.0-py3-none-manylinux1_x86_64.manylinux_2_5_x86_64.musllinux_1_1_x86_64.whl', '1668a30fcc414debbb1604cd0a361b2f28a33a0ff6e74a74bc71766ee746e21f'),
]:
    path = sources / name
    if not path.exists(): path.write_bytes(urllib.request.urlopen(url, timeout=60).read())
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected: raise SystemExit(f'Tool digest mismatch: {name}')
    with zipfile.ZipFile(io.BytesIO(data)) as archive: archive.extractall(tools)
(tools / 'patchelf-0.19.3.0.data/scripts/patchelf').chmod(0o755)
PY

export PATH="$video_root/tools/bin:$PATH"
export PYTHONPATH="$video_root/tools${PYTHONPATH:+:$PYTHONPATH}"
video_jobs="${VELARIA_VIDEO_BUILD_JOBS:-4}"
video_prefix="$video_root/prefix"
patcher="$video_root/tools/patchelf-0.19.3.0.data/scripts/patchelf"
if [ ! -x "$video_root/tools/bin/nasm" ]; then
  mkdir -p "$video_root/build/nasm"
  (
    cd "$video_root/build/nasm"
    "$video_root/src/nasm-2.16.03/configure" --prefix="$video_root/tools"
    make -j"$video_jobs"
    make install
  )
fi

mkdir -p "$video_root/build/ffmpeg" "$video_prefix/share/velaria"
(
  cd "$video_root/build/ffmpeg"
  options=(--prefix="$video_prefix" --disable-everything --disable-autodetect
    --disable-gpl --disable-nonfree --disable-static --enable-shared --enable-pic
    --disable-programs --disable-doc --disable-network --disable-avdevice
    --build-suffix=-vela-video --enable-avcodec --enable-avformat --enable-avfilter
    --enable-swresample --enable-swscale --enable-decoder=h264,aac
    --enable-parser=h264,aac --enable-demuxer=mov --enable-protocol=file)
  printf '%q ' "$video_root/src/ffmpeg-9.0.2/configure" "${options[@]}" > "$video_prefix/share/velaria/ffmpeg-configure.txt"
  printf '\n' >> "$video_prefix/share/velaria/ffmpeg-configure.txt"
  "$video_root/src/ffmpeg-9.0.2/configure" "${options[@]}"
  make -j"$video_jobs"
  make install
)
# Separate SONAMEs prevent a system codec scan from substituting GPL FFmpeg.
# pkg-config aliases only affect this build prefix; the link names stay distinct.
for library in avcodec avformat avfilter avutil swscale swresample; do
  cp "$video_prefix/lib/pkgconfig/lib${library}-vela-video.pc" "$video_prefix/lib/pkgconfig/lib${library}.pc"
done
for library in "$video_prefix"/lib/lib*-vela-video.so.*; do
  if [ ! -L "$library" ]; then "$patcher" --set-rpath '$ORIGIN' "$library"; fi
done
export PKG_CONFIG_PATH="$video_prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="$video_prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for project in gst-libav gst-plugins-good; do
  options=(--prefix "$video_prefix" --libdir lib --buildtype release
    --wrap-mode=nofallback -Dauto_features=disabled -Dtests=disabled -Ddoc=disabled)
  if [ "$project" = gst-plugins-good ]; then options+=(-Disomp4=enabled -Dexamples=disabled); fi
  if [ -f "$video_root/build/$project/build.ninja" ]; then options+=(--reconfigure); fi
  python3 -m mesonbuild.mesonmain setup "${options[@]}" "$video_root/build/$project" "$video_root/src/$project-1.28.8"
  ninja -C "$video_root/build/$project" -j"$video_jobs"
  python3 -m mesonbuild.mesonmain install -C "$video_root/build/$project"
done
"$patcher" --set-rpath '$ORIGIN/..' "$video_prefix/lib/gstreamer-1.0/libgstlibav.so"

python3 - <<'PY'
import ctypes, hashlib, json, os, shutil
from pathlib import Path
root = Path(os.environ['VELARIA_VIDEO_ROOT'])
prefix = root / 'prefix'
library = next((prefix / 'lib').glob('libavcodec-vela-video.so.*'))
avcodec = ctypes.CDLL(str(library))
avcodec.avcodec_license.restype = ctypes.c_char_p
license = avcodec.avcodec_license().decode()
if not license.startswith('LGPL'): raise SystemExit(f'Unexpected FFmpeg license: {license}')
data = prefix / 'share/velaria'
shutil.copy2(Path(os.environ['VELARIA_VIDEO_SCRIPT']), data / 'build_video_codecs.sh')
shutil.copy2(root / 'src/ffmpeg-9.0.2/COPYING.LGPLv2.1', data / 'FFmpeg-LICENSE.txt')
shutil.copy2(root / 'src/gst-libav-1.28.8/COPYING', data / 'gst-libav-LICENSE.txt')
shutil.copy2(root / 'src/gst-plugins-good-1.28.8/COPYING', data / 'gst-plugins-good-LICENSE.txt')
sources = []
for name in ['ffmpeg-9.0.2.tar.xz', 'gst-libav-1.28.8.tar.xz', 'gst-plugins-good-1.28.8.tar.xz']:
    path = root / 'sources' / name
    sources.append({'name': name, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
files = []
for path in sorted(prefix.rglob('*')):
    if path.is_file() and (path.parent == data or path.parent == prefix / 'lib/gstreamer-1.0' or (path.parent == prefix / 'lib' and '.so' in path.name)):
        if path.name != 'video-codecs.json':
            files.append({'path': str(path.relative_to(prefix)), 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
manifest = {'format': 'velaria-video-codecs', 'version': 1, 'ffmpeg': '9.0.2', 'gstreamer': '1.28.8', 'license': license, 'sources': sources, 'files': files,
            'buildScriptSha256': hashlib.sha256(Path(os.environ['VELARIA_VIDEO_SCRIPT']).read_bytes()).hexdigest()}
(data / 'video-codecs.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(f'视频解码库已构建：{prefix} ({license})')
PY
