"""Archive an installed Flutter Windows Release runner and its matching Rust tools."""
import argparse
from datetime import datetime, timezone
import json
import ntpath
from pathlib import Path, PureWindowsPath
import shutil
import struct
import subprocess
import tempfile
import uuid
import zipfile

from bundled_examples import EXAMPLES, copy_examples
from desktop_package import copy_rust_notices, digest


# DLL names are the installed targets in windows/flutter/generated_plugins.cmake.
REQUIRED = {
    'velaria.exe', 'native_adapter.dll', 'flutter_windows.dll',
    'story-cli.exe', 'vcruntime140.dll', 'msvcp140.dll',
    'audioplayers_windows_plugin.dll', 'file_selector_windows_plugin.dll',
    'record_windows_plugin.dll', 'url_launcher_windows_plugin.dll', 'video_player_win_plugin.dll',
    'data/icudtl.dat', 'data/app.so', 'data/flutter_assets/AssetManifest.bin',
    'data/flutter_assets/NOTICES.Z', 'licenses/rust-packages.json', 'licenses/flutter-engine.txt',
    'licenses/flutter-engine-origin.md', 'licenses/flutter-runner.txt',
} | {f'samples/{name}' for name in EXAMPLES}


def check_payload(root):
    for path in sorted(REQUIRED):
        if not (root / path).is_file() or not (root / path).stat().st_size:
            raise ValueError(f'Missing Windows distribution file: {path}')
    for binary in root.iterdir():
        if binary.suffix.lower() not in {'.dll', '.exe'}:
            continue
        with binary.open('rb') as stream:
            if stream.read(2) != b'MZ':
                raise ValueError(f'Invalid PE image: {binary.name}')
            stream.seek(60)
            stream.seek(struct.unpack('<I', stream.read(4))[0])
            if stream.read(6) != b'PE\0\0\x64\x86':
                raise ValueError(f'Expected Windows x64 PE image: {binary.name}')


def build(args):
    workspace = args.workspace.resolve()
    metadata = args.metadata
    version = next(line.split(':', 1)[1].strip() for line in
                   (workspace / 'app/pubspec.yaml').read_text(encoding='utf-8').splitlines()
                   if line.startswith('version:'))
    stamp = datetime.now(timezone.utc)
    name = f'velaria-{version}-windows-x64-release-{stamp:%Y%m%dT%H%M%SZ}-{uuid.uuid4().hex[:8]}'
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output) as tmp:
        pending = Path(tmp)
        root = pending / 'Velaria'
        root.mkdir()
        # Only the clean Release runner, its runtime DLLs and Flutter data travel.
        shutil.copy2(args.bundle / 'velaria.exe', root)
        for dll in args.bundle.iterdir():
            if dll.suffix.lower() == '.dll':
                shutil.copy2(dll, root)
        shutil.copytree(args.bundle / 'data', root / 'data')
        if digest(root / 'native_adapter.dll') != digest(args.rust / 'native_adapter.dll'):
            raise ValueError('The embedded native_adapter.dll differs from the Rust build')
        shutil.copy2(args.rust / 'story-cli.exe', root)
        copy_examples(workspace, root)
        licenses = root / 'licenses'
        shutil.copytree(workspace / 'docs/licenses', licenses / 'additional')
        shutil.copy2(workspace / 'app/windows/FLUTTER-LICENSE', licenses / 'flutter-runner.txt')
        shutil.copy2(args.flutter / 'bin/cache/pkg/sky_engine/LICENSE', licenses / 'flutter-engine.txt')
        shutil.copy2(args.flutter / 'bin/cache/artifacts/engine/windows-x64-release/LICENSE.windows_flutter.md',
                     licenses / 'flutter-engine-origin.md')
        if metadata is None:
            metadata = pending / 'cargo-metadata.json'
            with metadata.open('wb') as output:
                subprocess.run(['cargo', 'metadata', '--format-version', '1', '--locked', '--offline',
                                '--filter-platform', 'x86_64-pc-windows-msvc'], cwd=workspace,
                               stdout=output, check=True)
        copy_rust_notices(metadata, licenses)
        (root / 'README.txt').write_text(
            'Velaria\n\n解压整个 Velaria 文件夹，双击 velaria.exe。\n'
            '首次启动时书架自带示例剧本。samples 目录包含公开剧本与扩展示例。\n'
            '可在设置中备份，升级或移动程序时保留用户数据目录。\n'
            '互动面板使用系统 WebView2 Runtime，缺少运行时时显示结构化预览。程序已静态链接 WebView2 Loader。\n'
            'story-cli.exe 提供离线命令。\n', encoding='utf-8-sig')
        check_payload(root)
        files = [{'path': f.relative_to(root).as_posix(), 'bytes': f.stat().st_size, 'sha256': digest(f)}
                 for f in sorted(root.rglob('*')) if f.is_file()]
        manifest = {'format': 'velaria-windows-build', 'formatVersion': 1, 'version': version, 'mode': 'release',
                    'builtAt': stamp.isoformat(), 'architecture': 'x64',
                    'sourceRevision': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=workspace, text=True).strip(),
                    'sourceModified': bool(subprocess.check_output(['git', 'status', '--porcelain'], cwd=workspace)),
                    'files': files}
        (root / 'archive-manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        archive = pending / (name + '.zip')
        with zipfile.ZipFile(archive, 'x', compression=zipfile.ZIP_DEFLATED,
                             compresslevel=5, strict_timestamps=False) as output:
            for file in sorted(root.rglob('*')):
                if file.is_file():
                    output.write(file, 'Velaria/' + file.relative_to(root).as_posix())
        checksum = archive.with_suffix('.zip.sha256')
        checksum.write_text(f'{digest(archive)}  {archive.name}\n', encoding='ascii')
        checksum.rename(args.output / checksum.name)
        archive.rename(args.output / archive.name)
    return (args.output / archive.name).resolve()


def invalid_component(part):
    if not part or part in {'.', '..'} or part.endswith((' ', '.')):
        return True
    if any(ord(c) < 32 or c in '\\:<>"|?*' for c in part):
        return True
    if hasattr(ntpath, 'isreserved'):
        return ntpath.isreserved(part)
    return PureWindowsPath(part).is_reserved()


def verify_tree(root):
    check_payload(root)
    manifest = json.loads((root / 'archive-manifest.json').read_text(encoding='utf-8'))
    if (manifest['format'], manifest['formatVersion'], manifest['architecture'], manifest['mode']) != (
        'velaria-windows-build', 1, 'x64', 'release'
    ):
        raise ValueError('Unexpected Windows manifest format')
    actual = {file.relative_to(root).as_posix() for file in root.rglob('*') if file.is_file()}
    actual.remove('archive-manifest.json')
    entries = manifest['files']
    if len(entries) != len(actual) or {entry['path'] for entry in entries} != actual:
        raise ValueError('Archive contents differ from the file manifest')
    for entry in entries:
        file = root / entry['path']
        if file.stat().st_size != entry['bytes'] or digest(file) != entry['sha256']:
            raise ValueError(f'Manifest mismatch: {file}')


def extract_verified(archive, destination):
    if destination.exists():
        raise FileExistsError(destination)
    expected_sum = archive.with_suffix('.zip.sha256').read_text(encoding='ascii').strip()
    if expected_sum != f'{digest(archive)}  {archive.name}':
        raise ValueError('Archive checksum mismatch')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        staging = Path(tmp) / 'unpacked'
        with zipfile.ZipFile(archive) as bundle:
            names = set()
            for item in bundle.infolist():
                path = item.filename.split('/')
                if (path[0] != 'Velaria' or len(path) < 2 or any(invalid_component(part) for part in path)
                        or item.filename.casefold() in names):
                    raise ValueError(f'Invalid or duplicate archive path: {item.filename}')
                names.add(item.filename.casefold())
            bundle.extractall(staging)
        verify_tree(staging / 'Velaria')
        staging.rename(destination)
    return destination / 'Velaria'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    pack = commands.add_parser('pack')
    for option in ('workspace', 'bundle', 'rust', 'flutter', 'output'):
        pack.add_argument('--' + option, type=Path, required=True)
    pack.add_argument('--metadata', type=Path, help='Previously captured cargo metadata for the Windows target')
    pack.add_argument('--receipt', type=Path, help='Write the archive path as UTF-8 for the calling build script')
    check = commands.add_parser('extract')
    check.add_argument('archive', type=Path)
    check.add_argument('destination', type=Path)
    args = parser.parse_args()
    if args.command == 'pack':
        archive = build(args)
        if args.receipt:
            args.receipt.write_text(str(archive), encoding='utf-8')
        print(archive)
    else:
        print(extract_verified(args.archive, args.destination))


if __name__ == '__main__':
    main()
