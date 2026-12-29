"""Drive an installed android_audio_lifecycle_probe on an owned emulator.

Build its debug APK separately; this driver does not start or stop the emulator.
Only the probe application and its private forwarded HTTP port are controlled.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import time
import urllib.parse
import urllib.request


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--adb', required=True)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    prefix = [args.adb, '-s', args.serial]
    package = 'app.velaria.velaria'

    def adb(*parts, timeout=30):
        return subprocess.check_output([*prefix, *parts], timeout=timeout)

    def shell(*parts):
        return adb('shell', *parts).decode().strip()

    port = adb('forward', 'tcp:0', 'tcp:45931').decode().strip()
    base = 'http://127.0.0.1:' + port
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def get(path):
        with opener.open(base + path, timeout=3) as response:
            return response.read()

    def state(name):
        limit = time.monotonic() + 70
        last = None
        while time.monotonic() < limit:
            try:
                last = json.loads(get('/status'))
                if last['phase'] == 'failed':
                    (output / 'failure.json').write_text(json.dumps(last, indent=2))
                    raise AssertionError(last)
                if last['phase'] == name:
                    print(name, flush=True)
                    (output / (name + '.json')).write_text(json.dumps(last, indent=2))
                    return last
            except (OSError, ValueError):
                pass
            time.sleep(.2)
        raise TimeoutError((name, last))

    def proceed(name):
        get('/continue?' + urllib.parse.urlencode({'phase': name}))

    def capture(name):
        (output / (name + '.png')).write_bytes(adb('exec-out', 'screencap', '-p'))
        for service in ['audio', 'media.audio_flinger']:
            (output / (name + '-' + service + '.txt')).write_text(shell('dumpsys', service))

    def start():
        shell('am', 'start', '-W', '-n', package + '/.MainActivity')

    shell('am', 'force-stop', package)
    adb('logcat', '-c')
    try:
        start()
        state('ready')
        proceed('ready')
        state('playing')
        capture('playing')
        shell('input', 'keyevent', '3')
        proceed('playing')
        state('background-stopped')
        capture('background-stopped')
        start()
        proceed('background-stopped')
        state('transient-paused')
        capture('transient-paused')
        proceed('transient-paused')
        state('permanent-paused')
        capture('permanent-paused')
        proceed('permanent-paused')
        state('reading-pending')
        shell('input', 'keyevent', '3')
        proceed('reading-pending')
        state('background-read-cancelled')
        start()
        proceed('background-read-cancelled')
        result = state('passed')
        capture('passed')
        result.update({'api': shell('getprop', 'ro.build.version.sdk'),
                       'abi': shell('getprop', 'ro.product.cpu.abi'),
                       'pageSize': int(shell('getconf', 'PAGESIZE')),
                       'pid': shell('pidof', package)})
        for name in ['transient-paused', 'permanent-paused']:
            snapshot = (output / (name + '-audio.txt')).read_text()
            speech = [line for line in snapshot.splitlines()
                      if 'AudioPlaybackConfiguration ' in line
                      and '/' + result['pid'] + ' ' in line
                      and 'CONTENT_TYPE_SPEECH' in line]
            assert speech and all('state:paused' in line for line in speech), speech
        audio = (output / 'passed-audio.txt').read_text()
        active = [line for line in audio.splitlines()
                  if 'AudioPlaybackConfiguration ' in line
                  and '/' + result['pid'] + ' ' in line]
        assert not active, active
        focus = audio.split('Audio Focus stack entries', 1)[1].split('No external focus policy', 1)[0]
        assert package not in focus, focus
        logs = adb('logcat', '-d').decode(errors='replace')
        assert not re.search(r'(?:ANR in |Process: )app\.velaria\.velaria\b', logs)
        result['noRemainingPlayersOrFocus'] = True
        result['noCrashOrAnr'] = True
        (output / 'result.json').write_text(json.dumps(result, indent=2) + '\n')
    finally:
        (output / 'logcat.txt').write_bytes(adb('logcat', '-d'))
        shell('am', 'force-stop', package)
        adb('forward', '--remove', 'tcp:' + port)


if __name__ == '__main__':
    main()
