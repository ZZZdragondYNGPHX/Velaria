"""Package only the built application and public examples; never user data."""
import argparse
from contextlib import contextmanager
import datetime
import json
from pathlib import Path
import platform
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile
import urllib.request
import uuid

from bundled_examples import copy_examples
from desktop_package import copy_rust_notices, digest
from release_retention import record_linux_releases, retain_releases


@contextmanager
def cached_source(path, url):
    """Publish a source download only after its caller validates the archive."""
    if path.exists():
        yield path
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    # Concurrent packaging must not share or clean another run's partial file.
    with tempfile.TemporaryDirectory(prefix=f".{path.name}.", dir=path.parent) as scratch:
        pending = Path(scratch) / path.name
        with urllib.request.urlopen(url, timeout=60) as response, pending.open("wb") as output:
            shutil.copyfileobj(response, output)
        yield pending
        pending.replace(path)


def copy_recording_sources(root, notices, output):
    # Git builds report e.g. 17.0-98-gb096: their matching source is the
    # indicated upstream commit, rather than the older 17.0 release.
    audio_tools = json.loads((root / "data/audio-tools.json").read_text())
    if {tool["name"] for tool in audio_tools} != {"parecord", "pactl"}:
        raise SystemExit("录音工具清单不完整。")
    for tool in audio_tools:
        actual = subprocess.check_output([str(root / "tools" / tool["name"]), "--version"], text=True).splitlines()[0].split()[-1]
        if actual != tool["version"]:
            raise SystemExit(f"录音工具版本与构建清单不一致：{tool['name']}")
    for version in sorted({tool["version"] for tool in audio_tools}):
        match = re.fullmatch(r"([0-9]+\.[0-9]+(?:\.[0-9]+)?)(?:-([0-9]+)-g([0-9a-f]+))?", version)
        if match is None:
            raise SystemExit("录音工具版本无法识别。")
        if match[3]:
            source_name = f"pulseaudio-{version}.tar.gz"
            url = f"https://gitlab.freedesktop.org/pulseaudio/pulseaudio/-/archive/{match[3]}/pulseaudio-{match[3]}.tar.gz"
        else:
            source_name = f"pulseaudio-{version}.tar.xz"
            url = f"https://freedesktop.org/software/pulseaudio/releases/{source_name}"
        source_cache = output / ".sources" / source_name
        with cached_source(source_cache, url) as source:
            with tarfile.open(source) as archive:
                names = archive.getnames()
                for required in ("LICENSE", "LGPL", "meson.build", "src/utils/pacat.c", "src/utils/pactl.c"):
                    if not any(name.endswith(f"/{required}") for name in names):
                        raise SystemExit(f"录音工具源码归档不完整：{required}")
        sources = notices / "sources"
        sources.mkdir(exist_ok=True)
        shutil.copy2(source_cache, sources / source_name)


def copy_video_sources(root, notices, output):
    metadata = root / "data/video-codecs"
    codecs = json.loads((metadata / "video-codecs.json").read_text())
    if codecs.get("format") != "velaria-video-codecs" or not codecs.get("license", "").startswith("LGPL"):
        raise SystemExit("视频解码库的许可清单无法识别。")
    for item in codecs["files"]:
        relative = Path(item["path"])
        if relative.is_absolute() or ".." in relative.parts:
            raise SystemExit("视频解码库清单路径无效。")
        installed = metadata / relative.relative_to("share/velaria") if relative.is_relative_to("share/velaria") else root / relative
        if not installed.is_file() or digest(installed) != item["sha256"]:
            raise SystemExit(f"视频解码库与构建清单不一致：{relative}")
    requested = {source["name"]: source["sha256"] for source in codecs["sources"]}
    plugins = json.loads((root / "data/video-plugins.json").read_text())
    for plugin in plugins:
        if plugin["source"] not in {"gstreamer", "gst-plugins-base", "gst-plugins-bad"} or re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", plugin["version"]) is None:
            raise SystemExit("视频插件来源无法识别。")
        requested.setdefault(f'{plugin["source"]}-{plugin["version"]}.tar.xz', None)
    sources = notices / "sources"
    sources.mkdir(exist_ok=True)
    for name, expected in requested.items():
        match = re.fullmatch(r"(ffmpeg|gstreamer|gst-libav|gst-plugins-good|gst-plugins-base|gst-plugins-bad)-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.xz", name)
        if match is None:
            raise SystemExit("视频源码归档名称无效。")
        project = match[1]
        cached = output / ".sources" / name
        url = f"https://ffmpeg.org/releases/{name}" if project == "ffmpeg" else f"https://gstreamer.freedesktop.org/src/{project}/{name}"
        with cached_source(cached, url) as source:
            if expected is not None and digest(source) != expected:
                raise SystemExit(f"视频源码摘要不一致：{name}")
            with tarfile.open(source) as archive:
                required = "COPYING.LGPLv2.1" if project == "ffmpeg" else "COPYING"
                if not any(path.endswith(f"/{required}") for path in archive.getnames()):
                    raise SystemExit(f"视频源码归档缺少许可原文：{name}")
        shutil.copy2(cached, sources / name)
    shutil.copytree(metadata, notices / "video-build")


def main():
    def interrupted(signum, frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser()
    for name in ("bundle", "cli", "native", "workspace", "flutter", "metadata", "output"):
        parser.add_argument(f"--{name}", required=True, type=Path)
    parser.add_argument("--mode", required=True, choices=("debug", "release"))
    parser.add_argument("--keep", action="store_true", help="Keep this requested deliverable out of automatic retention cleanup")
    args = parser.parse_args()
    bundle = args.bundle.resolve()
    for required in (bundle / "velaria", bundle / "lib/libflutter_linux_gtk.so", bundle / "lib/libnative_adapter.so", bundle / "tools/parecord", bundle / "tools/pactl", bundle / "data/audio-tools.json", args.cli):
        if not required.is_file():
            raise SystemExit(f"发行文件缺失：{required}")
    if digest(bundle / "lib/libnative_adapter.so") != digest(args.native):
        raise SystemExit("应用中的本机库与当前构建不一致。")
    if args.mode == "release" and not (bundle / "lib/libapp.so").is_file():
        raise SystemExit("Release 应用缺少 AOT 程序。")

    pubspec = (args.workspace / "app/pubspec.yaml").read_text()
    application_version = next(line.split(":", 1)[1].strip() for line in pubspec.splitlines() if line.startswith("version:"))
    revision = subprocess.check_output(["git", "-C", str(args.workspace), "rev-parse", "HEAD"], text=True).strip()
    modified = bool(subprocess.check_output(["git", "-C", str(args.workspace), "status", "--porcelain"], text=True))
    stamp = datetime.datetime.now(datetime.timezone.utc)
    name = f"velaria-{application_version}-linux-{platform.machine()}-{args.mode}-{stamp:%Y%m%dT%H%M%SZ}-{uuid.uuid4().hex[:8]}"
    args.output.mkdir(parents=True, exist_ok=True)
    candidate = args.output / f".{name}.pending"
    candidate.mkdir()
    pending_archive = args.output / f".{name}.tar.gz.pending"
    completed = False
    try:
        package_candidate(args, bundle, application_version, revision, modified, stamp, name, candidate, pending_archive)
        completed = True
    finally:
        # Only this invocation's randomly named staging files; published builds
        # are retained until a complete newer package passes inventory checks.
        if candidate.is_dir() and not candidate.is_symlink():
            shutil.rmtree(candidate)
        pending_archive.unlink(missing_ok=True)
        if not completed:
            release = args.output / name
            if release.is_dir() and not release.is_symlink():
                shutil.rmtree(release)
            for suffix in (".tar.gz", ".tar.gz.sha256", ".manifest.json"):
                (args.output / f"{name}{suffix}").unlink(missing_ok=True)
    finish_release(args, name)


def package_candidate(args, bundle, application_version, revision, modified, stamp, name, candidate, pending_archive):
    root = candidate / "Velaria"
    shutil.copytree(bundle, root)
    (root / "tools").mkdir(exist_ok=True)
    shutil.copy2(args.cli, root / "tools/story-cli")
    copy_examples(args.workspace, root)

    notices = root / "licenses"
    shutil.copytree(args.workspace / "docs/licenses", notices / "additional")
    engine = args.flutter / "bin/cache/artifacts/engine" / ("linux-x64-release" if args.mode == "release" else "linux-x64")
    shutil.copy2(engine / "LICENSE.flutter_gtk.md", notices / "flutter-engine-origin.md")
    shutil.copy2(args.flutter / "bin/cache/pkg/sky_engine/LICENSE", notices / "flutter-engine.txt")
    # Accompany the unmodified LGPL plugins with their corresponding source.
    plugins = json.loads((root / "data/audio-plugins.json").read_text())
    for version in sorted({plugin["version"] for plugin in plugins}):
        if not version or any(character not in "0123456789." for character in version):
            raise SystemExit("音频插件版本无法识别。")
        source_name = f"gst-plugins-good-{version}.tar.xz"
        source_cache = args.output / ".sources" / source_name
        url = f"https://gstreamer.freedesktop.org/src/gst-plugins-good/{source_name}"
        with cached_source(source_cache, url) as source:
            with tarfile.open(source, "r:xz") as archive:
                if f"gst-plugins-good-{version}/COPYING" not in archive.getnames():
                    raise SystemExit("音频插件源码归档缺少许可原文。")
        sources = notices / "sources"
        sources.mkdir(exist_ok=True)
        shutil.copy2(source_cache, sources / source_name)
    copy_recording_sources(root, notices, args.output)
    copy_video_sources(root, notices, args.output)
    copy_rust_notices(args.metadata, notices)

    (root / "README.txt").write_text(
        "Velaria\n\n"
        "在文件管理器中运行 velaria，或在此目录执行 ./velaria。\n"
        "在设置中选择‘添加到应用菜单’，以后可从系统应用菜单启动。\n"
        "搬移或升级后，在新应用的设置中更新菜单入口；移除入口不会删除用户内容。\n"
        "终端也可运行 ./velaria --desktop-install 或 --desktop-remove，无需管理员权限。\n"
        "首次启动时书架自带示例剧本。samples 目录包含公开剧本与扩展示例。\n"
        "升级时解压新应用并运行即可；应用目录与用户内容独立，可先在设置中备份。\n"
        "本包不包含用户数据、模型服务设置或密钥。\n\n"
        "当前 Linux 适配基准为 Arch/CachyOS x86_64，系统需提供 GTK 3、GLib 2.66 或更新版本、OpenGL、GStreamer 与对应共享库。\n"
        "互动面板可选用系统 webkit2gtk-4.1。缺少 libwebkit2gtk-4.1.so.0 时显示结构化预览。\n"
        "WAV、MP4 H.264/AAC 播放插件、录音与设备选择工具随包提供；系统音频使用 PulseAudio 或兼容的 PipeWire 服务。\n"
        "archive-manifest.json 记录本次构建和文件摘要；licenses 包含第三方许可，\n"
        "Flutter/Dart 包的完整通知同时由 data/flutter_assets/NOTICES.Z 提供。\n"
        "tools/story-cli 是同一内核的命令行工具，直接运行可查看用法。\n",
        encoding="utf-8",
    )
    libraries = set()
    for binary in (root / "velaria", *sorted((root / "tools").iterdir()), *(file for file in sorted((root / "lib").rglob("*.so")) if file.name != "libapp.so")):
        result = subprocess.run(["ldd", str(binary)], capture_output=True, text=True, check=True)
        if "not found" in result.stdout:
            raise SystemExit(f"共享库未找到：{binary.name}\n{result.stdout}")
        for line in result.stdout.splitlines():
            if "=>" in line:
                library = line.split("=>", 1)[0].strip()
                if not (root / "lib" / library).exists():
                    libraries.add(library)
    files = [{"path": str(file.relative_to(root)), "bytes": file.stat().st_size, "sha256": digest(file)} for file in sorted(root.rglob("*")) if file.is_file()]
    manifest = {"format": "velaria-linux-build", "formatVersion": 1, "version": application_version, "mode": args.mode, "builtAt": stamp.isoformat(), "sourceRevision": revision, "sourceModified": modified, "architecture": platform.machine(), "systemLibraries": sorted(libraries), "files": files}
    (root / "archive-manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    release = args.output / name
    archive = args.output / f"{name}.tar.gz"
    def archive_entry(info):
        info.uid = info.gid = 0
        info.uname = info.gname = ""
        return info

    with tarfile.open(pending_archive, "w:gz") as output:
        output.add(root, arcname="Velaria", filter=archive_entry)
    candidate.rename(release)
    pending_archive.rename(archive)
    (args.output / f"{name}.tar.gz.sha256").write_text(f"{digest(archive)}  {archive.name}\n")


def finish_release(args, name):
    release = args.output / name
    archive = args.output / f"{name}.tar.gz"
    try:
        current_manifest = record_linux_releases(args.output, name, keep_current=args.keep)
        retained = retain_releases(args.output, current_manifest, "velaria-linux-build")
        if retained["removed"]:
            print(f"已清理 {len(retained['removed'])} 份更旧的同模式发行副本，保留当前与上一可用包。")
    except (OSError, ValueError):
        # A published package remains usable if cleanup cannot safely claim its root.
        print("发行包已保存；输出目录未满足安全清理条件，原有文件已保留。")
    print(f"应用：{release / 'Velaria/velaria'}")
    print(f"归档：{archive}")


if __name__ == "__main__":
    main()
