"""Publish a verified test-signed APK and discard this build's generated files."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import shutil

from release_retention import _active_reference, retain_releases

GENERATED = ('app/build', 'app/.dart_tool',
             'app/android/.gradle')


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def clear_generated(run):
    owner = json.loads((run / 'build-owner.json').read_text())
    if owner != {'format': 'velaria-android-intermediates', 'version': 1,
                 'root': str(run), 'generated': list(GENERATED)}:
        raise ValueError('Build ownership marker does not match this output')
    # The caller holds Android's execution lock, and Flutter/Gradle have exited.
    # Only generated paths declared when this unique build was created qualify.
    removed = []
    for relative in GENERATED:
        path = run / relative
        parts = path.relative_to(run).parts
        if any((run.joinpath(*parts[:i])).is_symlink() for i in range(1, len(parts) + 1)):
            continue
        if path.is_dir():
            if _active_reference({'payload': [], 'root': path}):
                continue
            shutil.rmtree(path)  # Child symlinks are unlinked, never followed.
            removed.append(relative)
    return removed


def publish(run, output, mode, keep=False):
    run = run.resolve(strict=True)
    output.mkdir(parents=True, exist_ok=True)
    output = output.resolve(strict=True)
    original = run / f'app/build/app/outputs/flutter-apk/app-{mode}.apk'
    verification = json.loads((run / 'apk-verification.json').read_text())
    if verification['mode'] != mode or Path(verification['apk']).resolve() != original:
        raise ValueError('Verification belongs to another APK')
    sha = digest(original)
    if verification['sha256'] != sha:
        raise ValueError('APK changed after verification')
    name = f'velaria-{run.name}-android-{mode}-{sha[:12]}-test-signed'
    apk = output / f'{name}.apk'
    manifest_path = output / f'{name}.manifest.json'
    if apk.exists() or manifest_path.exists():
        raise ValueError('Release output already exists')
    shutil.copyfile(original, apk)
    if digest(apk) != sha:
        raise ValueError('Published APK differs from verified build')
    manifest = {'format': 'velaria-android-build', 'formatVersion': 1,
                'builtAt': datetime.now(timezone.utc).isoformat(), 'mode': mode,
                'architecture': 'arm64-v8a+x86_64', 'testSigned': True,
                'files': [{'path': apk.name, 'bytes': apk.stat().st_size, 'sha256': sha}]}
    if keep:
        manifest['keep'] = True
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')
    (output / f'{name}.sha256').write_text(f'{sha}  {apk.name}\n')
    (run / 'release.json').write_text(json.dumps({
        'apk': str(apk), 'manifest': str(manifest_path), 'sha256': sha,
    }, indent=2) + '\n')
    report = retain_releases(output, manifest_path, 'velaria-android-build')
    report['removedIntermediates'] = clear_generated(run)
    (run / 'retention.json').write_text(json.dumps(report, indent=2) + '\n')
    return apk


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('run', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--mode', choices=('debug', 'release'), required=True)
    parser.add_argument('--keep', action='store_true', help='Preserve this deliverable beyond automatic retention')
    args = parser.parse_args()
    print(publish(args.run, args.output, args.mode, keep=args.keep))
