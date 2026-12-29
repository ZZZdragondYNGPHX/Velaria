#!/usr/bin/env python3
"""Capture host and cgroup counters around the existing scene profile command."""

import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def snapshot():
    sample = {"timeNs": time.time_ns(), "monotonicNs": time.monotonic_ns()}
    system = {}
    for name in (
        "pressure/cpu", "pressure/io", "pressure/memory", "diskstats",
        "meminfo", "vmstat", "loadavg",
    ):
        try:
            system[name] = (Path("/proc") / name).read_text().strip()
        except OSError as error:
            system[name] = {"unavailable": str(error)}
    sample["system"] = system
    sample["groups"] = []
    try:
        membership = Path("/proc/self/cgroup").read_text().splitlines()
        relative = next(line.split("::", 1)[1] for line in membership if line.startswith("0::"))
        root = Path("/sys/fs/cgroup")
        group = root / relative.lstrip("/")
        # A service can inherit tighter limits from any of its parent slices.
        while group != root:
            values = {"path": str(group)}
            for name in (
                "cpu.max", "cpu.stat", "cpu.pressure", "io.stat", "io.pressure",
                "memory.current", "memory.events", "memory.max", "memory.pressure",
            ):
                try:
                    values[name] = (group / name).read_text().strip()
                except OSError:
                    pass
            sample["groups"].append(values)
            group = group.parent
    except (OSError, StopIteration) as error:
        sample["cgroupUnavailable"] = str(error) or "cgroup v2 is unavailable"
    sample["finishedMonotonicNs"] = time.monotonic_ns()
    return sample


def boundary(directory, name, sample):
    write_json(directory / f"system-{name}.json", {
        key: sample[key] for key in ("timeNs", "monotonicNs", "finishedMonotonicNs", "system")
    })
    write_json(directory / f"cgroup-{name}.json", {
        key: value for key, value in sample.items() if key != "system"
    })


def measure(directory, command):
    directory.mkdir(parents=True, exist_ok=True)
    process = None
    received_signal = None

    def stop(signum, _frame):
        nonlocal received_signal
        received_signal = signum
        if process is not None and process.poll() is None:
            try:
                os.killpg(process.pid, signum)
            except ProcessLookupError:
                pass

    handlers = {sig: signal.signal(sig, stop) for sig in (signal.SIGINT, signal.SIGTERM)}
    result = 1
    started = time.monotonic()
    stopping = None
    try:
        with (directory / "system-samples.jsonl").open("w") as output:
            before = snapshot()
            boundary(directory, "before", before)
            output.write(json.dumps(before, separators=(",", ":")) + "\n")
            output.flush()
            process = subprocess.Popen(command, start_new_session=True)
            if received_signal is not None:
                stop(received_signal, None)
            next_sample = time.monotonic() + 1
            while process.poll() is None:
                now = time.monotonic()
                if received_signal is not None:
                    stopping = stopping or now
                    if now - stopping >= 5:
                        try:
                            os.killpg(process.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                if now >= next_sample:
                    output.write(json.dumps(snapshot(), separators=(",", ":")) + "\n")
                    output.flush()
                    next_sample = now + 1
                time.sleep(min(0.1, max(0, next_sample - time.monotonic())))
            result = process.returncode
    except OSError as error:
        write_json(directory / "measurement-error.json", {"error": str(error)})
    finally:
        # Stop only the command's private process group, including descendants
        # that outlived its launcher. Never target the caller's terminal group.
        if process is not None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            deadline = time.monotonic() + 5
            while True:
                process.poll()  # Reap the launcher even if a descendant remains.
                try:
                    os.killpg(process.pid, 0)
                except ProcessLookupError:
                    break
                if time.monotonic() >= deadline:
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    break
                time.sleep(0.05)
            process.wait()
        after = snapshot()
        boundary(directory, "after", after)
        with (directory / "system-samples.jsonl").open("a") as output:
            output.write(json.dumps(after, separators=(",", ":")) + "\n")
        result = 128 + received_signal if received_signal is not None else result
        if result < 0:
            result = 128 - result
        write_json(directory / "measurement.json", {
            "timeNs": time.time_ns(), "monotonicNs": time.monotonic_ns(),
            "durationSeconds": time.monotonic() - started,
            "sampleIntervalSeconds": 1, "exitCode": result,
            "signal": received_signal,
        })
        for sig, handler in handlers.items():
            signal.signal(sig, handler)
    return result


def create_temporary(parent):
    directory = Path(tempfile.mkdtemp(prefix="scene-profile-", dir=parent)).resolve()
    write_json(directory / ".profile-temporary.json", {
        "path": str(directory), "uid": os.getuid(), "ownerPid": os.getppid(),
    })
    print(directory)


def cleanup(directory, report):
    directory = directory.absolute()
    data = {"timeNs": time.time_ns(), "path": str(directory), "removed": False}
    if not directory.exists():
        data["alreadyAbsent"] = True
        write_json(report, data)
        return
    marker = directory / ".profile-temporary.json"
    owner = json.loads(marker.read_text())
    if (directory.is_symlink() or directory.resolve() != directory
            or not directory.name.startswith("scene-profile-")
            or directory.stat().st_uid != os.getuid()
            or owner["uid"] != os.getuid() or owner["path"] != str(directory)):
        raise ValueError("Refusing to remove a directory not created for this profile")
    references = []
    prefix = str(directory) + "/"
    for process in Path("/proc").glob("[0-9]*"):
        if int(process.name) == os.getpid():
            continue
        try:
            paths = [process / "exe", process / "cwd", *(process / "fd").iterdir()]
            targets = []
            for path in paths:
                try:
                    targets.append(os.readlink(path))
                except OSError:
                    pass
            try:
                targets.extend(line.split(None, 5)[-1].strip()
                               for line in (process / "maps").read_text().splitlines()
                               if len(line.split(None, 5)) == 6)
            except OSError:
                pass
            if any(target == str(directory) or target.startswith(prefix) for target in targets):
                references.append(int(process.name))
        except OSError:
            continue
    if references:
        data["retainedForPids"] = references
    else:
        shutil.rmtree(directory)
        data["removed"] = True
    write_json(report, data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="mode", required=True)
    run = subcommands.add_parser("measure")
    run.add_argument("directory", type=Path)
    run.add_argument("command", nargs=argparse.REMAINDER)
    temporary = subcommands.add_parser("temporary")
    temporary.add_argument("parent", type=Path)
    clean = subcommands.add_parser("cleanup")
    clean.add_argument("directory", type=Path)
    clean.add_argument("report", type=Path)
    args = parser.parse_args()
    if args.mode == "measure":
        command = args.command[1:] if args.command[:1] == ["--"] else args.command
        if not command:
            parser.error("measure requires a command")
        return measure(args.directory, command)
    if args.mode == "temporary":
        create_temporary(args.parent)
    else:
        cleanup(args.directory, args.report)
    return 0


if __name__ == "__main__":
    sys.exit(main())
