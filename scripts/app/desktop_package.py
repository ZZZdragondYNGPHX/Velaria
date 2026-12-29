"""Files shared by the Linux and Windows desktop archives."""
import hashlib
import json
from pathlib import Path
import shutil


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def copy_rust_notices(metadata, notices):
    packages = json.loads(metadata.read_text(encoding="utf-8"))["packages"]
    overrides = json.loads((notices / "additional/rust-notice-overrides.json").read_text(encoding="utf-8"))
    inventory = []
    for package in sorted(packages, key=lambda item: (item["name"], item["version"])):
        if package["source"] is None:
            continue
        source = Path(package["manifest_path"]).parent
        destination = notices / "rust" / f'{package["name"]}-{package["version"]}'
        files = {file for file in source.rglob("*") if file.is_file() and file.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE"))}
        if package.get("license_file"):
            files.add(source / package["license_file"])
        destination.mkdir(parents=True)
        if package["name"] == "mp4parse":
            # MPL-covered library source accompanies the linked application.
            # Cargo's published source directory excludes application fixtures.
            shutil.copytree(source, notices / "sources" / f'mp4parse-{package["version"]}',
                            ignore=shutil.ignore_patterns(".cargo*"))
        for file in files:
            target = destination / file.relative_to(source)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(file, target)
        copied = sorted(file.relative_to(source).as_posix() for file in files)
        if not copied:
            override = overrides.get(package["name"], {})
            if override.get("version") != package["version"]:
                raise RuntimeError(f'需要补充 {package["name"]} {package["version"]} 的上游许可原文。')
            shutil.copy2(notices / "additional" / override["file"], destination / "LICENSE")
            copied = ["LICENSE"]
        inventory.append({"name": package["name"], "version": package["version"], "license": package["license"], "notices": copied})
    (notices / "rust-packages.json").write_text(json.dumps(inventory, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
