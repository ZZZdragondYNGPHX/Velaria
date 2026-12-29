"""Retain current/previous desktop or Android releases with verified ownership.

Sidecar manifests use the package's existing files/bytes/sha256 inventory.
Linux adds root and archives to locate the unpacked copy and archive together.
Unknown, modified or linked artifacts are preserved; links are never followed.
"""
from contextlib import contextmanager
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat


def _plain(path, directory=False):
    mode = path.lstat().st_mode
    return stat.S_ISDIR(mode) if directory else stat.S_ISREG(mode)


def _unlinked_directory(path):
    return all(_plain(parent, directory=True) for parent in (path, *path.parents))


def _read(path):
    if not _plain(path) or path.stat().st_size > 16 * 1024 * 1024:
        raise ValueError("Manifest is not a small regular file")
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("Manifest is not an object")
    return value


def _relative(value):
    if not isinstance(value, str) or "\\" in value:
        raise ValueError("Invalid artifact path")
    path = PurePosixPath(value)
    if path.is_absolute() or any(part in ("", ".", "..") for part in value.split("/")):
        raise ValueError("Artifact path escapes its release")
    return path


def _check_file(path, entry):
    size, sha = entry.get("bytes"), entry.get("sha256")
    if type(size) is not int or size < 0 or not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{64}", sha):
        raise ValueError("Invalid artifact digest")
    if not _plain(path) or path.stat().st_size != size:
        raise ValueError("Artifact is missing, modified or linked")
    with path.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != sha:
            raise ValueError("Artifact digest changed")


def _remove(path, *, directory=False):
    # Resolve every parent without following links even if a directory was
    # replaced between inventory verification and cleanup.
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in path.parent.parts[1:]:
            child = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = child
        if directory:
            os.rmdir(path.name, dir_fd=fd)
        else:
            os.unlink(path.name, dir_fd=fd)
    finally:
        os.close(fd)


def _active_reference(release):
    files = {str(path) for path in release["payload"]}
    directory = str(release["root"]) + "/" if release["root"] is not None else None
    roots = {str(release["root"]), str(release["root"].parent)} if directory else set()

    def owned(path):
        return path in files or path in roots or (directory is not None and path.startswith(directory))

    for process in Path("/proc").iterdir():
        if not process.name.isdigit():
            continue
        try:
            if process.stat().st_uid != os.getuid():
                continue
            for link in (process / "cwd", process / "exe", *(process / "fd").iterdir()):
                try:
                    if owned(os.readlink(link)):
                        return True
                except OSError:
                    continue
            for line in (process / "maps").read_text().splitlines():
                fields = line.split(maxsplit=5)
                if len(fields) == 6 and owned(fields[5]):
                    return True
        except (OSError, ProcessLookupError):
            continue
    return False


def _release(output, path, platform_format):
    manifest = _read(path)
    if manifest.get("format") != platform_format or manifest.get("formatVersion") != 1:
        raise ValueError("Unrecognized release format")
    built_at = datetime.datetime.fromisoformat(manifest["builtAt"])
    if built_at.tzinfo is None:
        raise ValueError("Release time needs a timezone")
    stem = path.name.removesuffix(".manifest.json")
    files = manifest["files"]
    if not isinstance(files, list) or not files or any(not isinstance(entry, dict) for entry in files):
        raise ValueError("Missing file inventory")
    if platform_format == "velaria-linux-build":
        if not stem.startswith("velaria-") or "-linux-" not in stem or manifest.get("root") != f"{stem}/Velaria":
            raise ValueError("Linux root does not match manifest name")
        root = output / manifest["root"]
        directory = output / stem
        if not _plain(directory, directory=True) or not _plain(root, directory=True):
            raise ValueError("Linked or missing release directory")
        if {entry.name for entry in directory.iterdir()} != {"Velaria"}:
            raise ValueError("Unknown files beside the application")
        inner = _read(root / "archive-manifest.json")
        if inner != {key: value for key, value in manifest.items() if key not in ("root", "archives", "keep")}:
            raise ValueError("Package and retention manifests differ")
        archives = manifest.get("archives")
        if not isinstance(archives, list) or len(archives) != 1 or not isinstance(archives[0], dict) or archives[0].get("path") != f"{stem}.tar.gz":
            raise ValueError("Unexpected Linux archive")
        expected = {"archive-manifest.json"}
        expected_dirs = {""}
        for entry in files:
            relative = _relative(entry["path"])
            if str(relative) in expected:
                raise ValueError("Duplicate inventory path")
            expected.add(str(relative))
            expected_dirs.update(str(parent) for parent in relative.parents if str(parent) != ".")
        actual, directories = set(), {""}
        for current, dirs, names in os.walk(root, followlinks=False):
            parent = Path(current)
            for name in dirs:
                child = parent / name
                if not _plain(child, directory=True):
                    raise ValueError("Linked directory in release")
                directories.add(child.relative_to(root).as_posix())
            for name in names:
                child = parent / name
                if not _plain(child):
                    raise ValueError("Non-regular file in release")
                actual.add(child.relative_to(root).as_posix())
        if actual != expected or directories != expected_dirs:
            raise ValueError("Unknown files or directories in release")
        payload = [root / entry["path"] for entry in files]
        for entry, file in zip(files, payload):
            _check_file(file, entry)
        archive = output / archives[0]["path"]
        _check_file(archive, archives[0])
        checksum = output / f"{stem}.tar.gz.sha256"
        if not _plain(checksum) or checksum.read_text().strip() != f"{archives[0]['sha256']}  {archive.name}":
            raise ValueError("Archive checksum is absent or changed")
        # The identical sidecar retains the manifest after the expanded copy goes.
        payload.extend([root / "archive-manifest.json", archive])
    elif platform_format == "velaria-android-build":
        if "root" in manifest or "archives" in manifest or len(files) != 1 or files[0].get("path") != f"{stem}.apk":
            raise ValueError("Unexpected Android artifact")
        payload = [output / files[0]["path"]]
        _check_file(payload[0], files[0])
        directories = set()
        root = None
    else:
        raise ValueError("Unsupported package producer")
    return {"manifest": manifest, "path": path, "time": built_at, "payload": payload,
            "root": root, "directories": directories}


@contextmanager
def _lock(output):
    fd = os.open(output / ".release-retention.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise ValueError("Retention lock is not a regular file")
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def retain_releases(output, current_manifest, platform_format,
                    grouping_fields=("mode", "architecture"), keep=2, preserve=()):
    """Remove only older verified payloads; keep manifests and external evidence.

    Call after all current artifacts and checksums have been published. Invalid
    current input disables cleanup entirely. Failures preserve candidate files.
    """
    output = Path(os.path.abspath(output))
    current_manifest = Path(os.path.abspath(current_manifest))
    report = {"removed": [], "kept": [], "skipped": []}
    try:
        if keep < 2 or current_manifest.parent != output or not _unlinked_directory(output):
            raise ValueError("Invalid release root or retention count")
        with _lock(output):
            current = _release(output, current_manifest, platform_format)
            group = tuple(current["manifest"][field] for field in grouping_fields)
            candidates = [current]
            for path in sorted(output.glob("*.manifest.json")):
                if path == current_manifest:
                    continue
                try:
                    value = _read(path)
                    if value.get("format") != platform_format or tuple(value.get(field) for field in grouping_fields) != group:
                        continue
                    candidates.append(_release(output, path, platform_format))
                except (OSError, ValueError, TypeError, KeyError) as error:
                    report["skipped"].append({"manifest": path.name, "reason": str(error)})
            candidates.sort(key=lambda item: (item["time"], item["path"].name), reverse=True)
            retained = {current_manifest}
            for item in candidates:
                if len(retained) >= keep:
                    break
                retained.add(item["path"])
            retained.update(item["path"] for item in candidates
                            if item["manifest"].get("keep") is True or item["path"].name in preserve)
            for item in candidates:
                if item["path"] in retained:
                    report["kept"].append(item["path"].name)
                    continue
                try:
                    # Recheck immediately before mutation; no rmtree/glob deletion.
                    checked = _release(output, item["path"], platform_format)
                    if _active_reference(checked):
                        raise ValueError("Release is in use by a running process")
                    for file in checked["payload"]:
                        _remove(file)
                    if checked["root"] is not None:
                        for relative in sorted(checked["directories"] - {""}, key=lambda value: len(PurePosixPath(value).parts), reverse=True):
                            _remove(checked["root"] / relative, directory=True)
                        _remove(checked["root"], directory=True)
                        _remove(checked["root"].parent, directory=True)
                    report["removed"].append(item["path"].name)
                except (OSError, ValueError, TypeError, KeyError) as error:
                    report["skipped"].append({"manifest": item["path"].name, "reason": str(error)})
    except (OSError, ValueError, TypeError, KeyError) as error:
        report["skipped"].append({"manifest": current_manifest.name, "reason": str(error)})
    return report


def record_linux_releases(output, current_name, *, keep_current=False):
    """Locate legacy Linux builds through their own manifests and checksums.

    Sidecars carry the same inventory plus the two artifact locations. Existing
    sidecars are never overwritten, and incomplete/unknown folders are ignored.
    """
    output = Path(os.path.abspath(output))
    if not _unlinked_directory(output):
        raise ValueError("Linked release output")
    with _lock(output):
        for directory in output.iterdir():
            if not directory.name.startswith("velaria-") or "-linux-" not in directory.name:
                continue
            sidecar = output / f"{directory.name}.manifest.json"
            if sidecar.exists() or sidecar.is_symlink():
                continue
            try:
                root = directory / "Velaria"
                if not _plain(directory, directory=True) or not _plain(root, directory=True):
                    continue
                manifest = _read(root / "archive-manifest.json")
                if manifest.get("format") != "velaria-linux-build" or manifest.get("formatVersion") != 1:
                    continue
                archive = output / f"{directory.name}.tar.gz"
                checksum = output / f"{archive.name}.sha256"
                if not _plain(archive) or not _plain(checksum):
                    continue
                match = re.fullmatch(r"([0-9a-f]{64})  " + re.escape(archive.name) + r"\n?", checksum.read_text())
                if match is None:
                    continue
                manifest["root"] = f"{directory.name}/Velaria"
                manifest["archives"] = [{"path": archive.name, "bytes": archive.stat().st_size, "sha256": match[1]}]
                if directory.name == current_name and keep_current:
                    manifest["keep"] = True
                # Exclusive creation avoids replacing user-owned sidecars/links.
                with sidecar.open("x", encoding="utf-8") as stream:
                    json.dump(manifest, stream, ensure_ascii=False, indent=2)
                    stream.write("\n")
            except (OSError, ValueError, KeyError, TypeError):
                continue
    return output / f"{current_name}.manifest.json"
