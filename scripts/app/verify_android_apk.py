"""Verify the packaged native libraries, offline works and dependency notices."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import zipfile

from bundled_examples import EXAMPLES


def elf_dependencies(data):
    offset = struct.unpack_from("<Q", data, 32)[0]
    size, count = struct.unpack_from("<HH", data, 54)
    segments = [struct.unpack_from("<IIQQQQQQ", data, offset + i * size) for i in range(count)]
    dynamic = next((segment for segment in segments if segment[0] == 2), None)
    if dynamic is None:
        return []
    strings = None
    names = []
    for index in range(dynamic[2], dynamic[2] + dynamic[5], 16):
        tag, value = struct.unpack_from("<QQ", data, index)
        if tag == 0:
            break
        if tag == 1:
            names.append(value)
        if tag == 5:
            strings = value
    if not names:
        return []
    if strings is None:
        raise ValueError("ELF dynamic strings are missing")
    mapped = next((segment for segment in segments if segment[0] == 1 and segment[3] <= strings < segment[3] + segment[5]), None)
    if mapped is None:
        raise ValueError("ELF dynamic strings are outside LOAD segments")
    base = mapped[2] + strings - mapped[3]
    return [data[base + name:data.index(0, base + name)].decode('ascii') for name in names]


def verify_assets(archive: zipfile.ZipFile, assets: Path):
    expected = {
        f"assets/{file.relative_to(assets).as_posix()}": file
        for file in (assets / "velaria").rglob("*")
        if file.is_file()
    }
    packaged = {
        entry.filename for entry in archive.infolist()
        if entry.filename.startswith("assets/velaria/") and not entry.is_dir()
    }
    if difference := packaged.symmetric_difference(expected):
        raise ValueError(f"Bundled asset set differs from build inputs: {sorted(difference)}")
    for name, file in expected.items():
        if archive.read(name) != file.read_bytes():
            raise ValueError(f"Bundled asset differs from build input: {name}")

    prefix = "assets/velaria/samples/"
    samples = {name.removeprefix(prefix) for name in packaged if name.startswith(prefix)}
    if samples != set(EXAMPLES):
        raise ValueError(f"Expected bundled samples: {', '.join(EXAMPLES)}")

    prefix = "assets/velaria/licenses/"
    packages = json.loads(archive.read(prefix + "rust-packages.json"))
    if not packages or not all(archive.getinfo(prefix + name).file_size for name in ("flutter-engine.txt", "ndk-llvm.txt")):
        raise ValueError("Expected Rust package inventory and Flutter/NDK notices")
    return len(samples), sum(name.startswith(prefix) for name in packaged)


def open_apk(apk):
    # Android packagers may omit the UTF-8 flag on UTF-8 entry names.
    return zipfile.ZipFile(apk, metadata_encoding="utf-8")


def verify(apk: Path, mode: str, assets: Path):
    machines = {"arm64-v8a": 183, "x86_64": 62}
    libraries = []
    by_abi = {abi: set() for abi in machines}
    with open_apk(apk) as archive, apk.open("rb") as raw:
        if len(archive.infolist()) != len(set(archive.namelist())):
            raise ValueError("Duplicate APK entry names")
        for entry in archive.infolist():
            if not entry.filename.startswith("lib/") or not entry.filename.endswith(".so"):
                continue
            _, abi, name = entry.filename.split("/")
            if abi not in machines:
                raise ValueError(f"Unsupported native ABI: {abi}")
            by_abi[abi].add(name)
            if entry.compress_type != zipfile.ZIP_STORED:
                raise ValueError(f"Compressed native library: {entry.filename}")
            raw.seek(entry.header_offset + 26)
            data_offset = entry.header_offset + 30 + sum(struct.unpack("<HH", raw.read(4)))
            if data_offset % 16384:
                raise ValueError(f"Native ZIP entry lacks 16 KB alignment: {entry.filename}")
            data = archive.read(entry)
            if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", data, 18)[0] != machines[abi]:
                raise ValueError(f"Native library has the wrong ELF architecture: {entry.filename}")
            offset = struct.unpack_from("<Q", data, 32)[0]
            size, count = struct.unpack_from("<HH", data, 54)
            loads = 0
            for index in range(count):
                kind, _, file_offset, address, _, _, _, alignment = struct.unpack_from(
                    "<IIQQQQQQ", data, offset + index * size
                )
                if kind == 1:
                    if alignment < 16384 or alignment & (alignment - 1) or (address - file_offset) % alignment:
                        raise ValueError(f"ELF LOAD lacks 16 KB alignment: {entry.filename}")
                    loads += 1
            if not loads:
                raise ValueError(f"Native library has no LOAD segments: {entry.filename}")
            needed = elf_dependencies(data)
            libraries.append({"path": entry.filename, "loads": loads, "zip16KB": True, "elf16KB": True, "needed": needed})
        required = {"libflutter.so", "libnative_adapter.so", "libdartjni.so"}
        if mode == "release":
            required.add("libapp.so")
        for abi, names in by_abi.items():
            if missing := required - names:
                raise ValueError(f"Incomplete application ABI {abi}: {sorted(missing)}")
        samples, licenses = verify_assets(archive, assets)
    with apk.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    return {"apk": str(apk.resolve()), "mode": mode, "byteLength": apk.stat().st_size, "sha256": digest,
            "abis": sorted(by_abi), "libraries": libraries, "samplesVerified": samples, "licenseFiles": licenses}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path)
    parser.add_argument("--mode", required=True, choices=("debug", "release"))
    parser.add_argument("--assets", type=Path, required=True, help="Staged Android asset directory for this build")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--report-apk", type=Path, help="Final path after publishing the verified APK")
    args = parser.parse_args()
    report = verify(args.apk, args.mode, args.assets)
    if args.report_apk:
        report["apk"] = str(args.report_apk.resolve())
    if args.output:
        args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(f"APK验证通过：{args.apk}；{len(report['libraries'])}份本机库，{report['samplesVerified']}部样例")
