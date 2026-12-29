#!/usr/bin/env python3
"""Accompany Android native code with notices and MPL source from its Cargo graph."""
import json
from pathlib import Path
import shutil
import sys

metadata_file, workspace, destination, flutter, ndk = map(Path, sys.argv[1:])
metadata = json.loads(metadata_file.read_text())
packages = {package['id']: package for package in metadata['packages']}
nodes = {node['id']: node for node in metadata['resolve']['nodes']}
pending = [package['id'] for package in packages.values() if package['name'] == 'native-adapter']
selected = set()
while pending:
    identity = pending.pop()
    if identity in selected:
        continue
    selected.add(identity)
    pending.extend(dependency['pkg'] for dependency in nodes[identity]['deps'])

destination.mkdir(parents=True)
shutil.copytree(workspace / 'docs/licenses', destination / 'additional')
shutil.copy2(flutter / 'bin/cache/pkg/sky_engine/LICENSE', destination / 'flutter-engine.txt')
shutil.copy2(ndk / 'toolchains/llvm/prebuilt/linux-x86_64/NOTICE', destination / 'ndk-llvm.txt')
overrides = json.loads((destination / 'additional/rust-notice-overrides.json').read_text())
inventory = []
for package in sorted((packages[identity] for identity in selected), key=lambda package: (package['name'], package['version'])):
    if package['source'] is None:
        continue
    source = Path(package['manifest_path']).parent
    target = destination / 'rust' / f"{package['name']}-{package['version']}"
    target.mkdir(parents=True)
    files = {file for file in source.rglob('*') if file.is_file() and file.name.upper().startswith(('LICENSE', 'LICENCE', 'COPYING', 'NOTICE', 'COPYRIGHT'))}
    if package.get('license_file'):
        files.add(source / package['license_file'])
    for file in files:
        output = target / file.relative_to(source)
        output.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(file, output)
    override = overrides.get(package['name'])
    if override:
        if override['version'] != package['version']:
            raise RuntimeError(f"许可原文版本不一致：{package['name']}")
        shutil.copy2(destination / 'additional' / override['file'], target / 'LICENSE')
    elif not files:
        raise RuntimeError(f"缺少许可原文：{package['name']} {package['version']}")
    if 'MPL' in (package.get('license') or ''):
        shutil.copytree(source, destination / 'sources' / target.name, ignore=shutil.ignore_patterns('.cargo*'))
    inventory.append({'name': package['name'], 'version': package['version'], 'license': package['license']})
(destination / 'rust-packages.json').write_text(json.dumps(inventory, ensure_ascii=False, indent=2) + '\n')
