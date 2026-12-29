"""Run the bundled offline examples and the actual GUI before and after moving the Windows ZIP."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

from verify_story import verify_story
from desktop_package import digest
from package_windows import extract_verified


def check_gui(app, cwd, env):
    # Inspect the real window and loaded file, then close only the process we started.
    env = {**env, 'VELARIA_VERIFY_APP': str(app), 'VELARIA_VERIFY_CWD': str(cwd),
           'VELARIA_VERIFY_TITLE': 'Velaria'}
    command = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$app = $env:VELARIA_VERIFY_APP
$p = Start-Process -FilePath (Join-Path $app 'velaria.exe') -WorkingDirectory $env:VELARIA_VERIFY_CWD -PassThru
try {
    $limit = [DateTime]::UtcNow.AddSeconds(45)
    while ([DateTime]::UtcNow -lt $limit) {
        $p.Refresh()
        if ($p.HasExited) { throw "Application exited with code $($p.ExitCode)" }
        $core = $p.Modules | Where-Object { $_.ModuleName -ieq 'native_adapter.dll' }
        if ($p.MainWindowHandle -ne 0 -and $core.FileName -ieq (Join-Path $app 'native_adapter.dll')) {
            if ($p.MainWindowTitle -cne $env:VELARIA_VERIFY_TITLE) { throw "Unexpected window title: $($p.MainWindowTitle)" }
            $evidence = @{title=$p.MainWindowTitle; packagedDll=$core.FileName}
            if (-not $p.CloseMainWindow() -or -not $p.WaitForExit(10000)) { throw 'Application did not close' }
            if ($p.ExitCode -ne 0) { throw "Application failed on exit: $($p.ExitCode)" }
            $evidence | ConvertTo-Json -Compress
            return
        }
        Start-Sleep -Milliseconds 200
    }
    throw 'Window or packaged native_adapter.dll did not become ready'
} finally {
    if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() }
    $p.Dispose()
}
'''
    window = subprocess.check_output(['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', command],
                                     env=env, timeout=65)
    return json.loads(window)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if os.name != 'nt':
        parser.error('Windows runtime verification requires a Windows desktop')
    args.output.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix='windows-bundle-', dir=args.output.resolve()))
    app = extract_verified(args.archive.resolve(), run / '中文 解压位置')
    cwd = run / '其他工作目录'
    cwd.mkdir()
    env = os.environ.copy()
    for key in ('VELARIA_NATIVE_LIBRARY', 'VELARIA_DATA_DIR'):
        env.pop(key, None)
    env['LOCALAPPDATA'] = str(run / '用户内容')
    system_root = Path(os.environ.get('SystemRoot') or os.environ.get('WINDIR') or r'C:\Windows')
    env['PATH'] = os.pathsep.join(str(directory) for directory in (
        system_root / 'System32', system_root, system_root / 'System32/WindowsPowerShell/v1.0'))
    env['VELARIA_DATA_DIR'] = env['LOCALAPPDATA']
    database = Path(env['VELARIA_DATA_DIR']) / 'velaria.db'
    database.parent.mkdir(parents=True)
    windows = [check_gui(app, cwd, env)]
    checkpoint = verify_story(app, app / 'story-cli.exe', database, cwd, env)
    app = app.rename(run / '再次搬移 应用')
    verify_story(app, app / 'story-cli.exe', database, cwd, env, checkpoint)
    windows.append(check_gui(app, cwd, env))
    result = {'archive': str(args.archive.resolve()), 'offlineWorks': 1, 'saveRestore': True,
              'archiveSha256': digest(args.archive), 'moved': True, 'windows': windows,
              'guiLoadedPackagedCore': True}
    (run / 'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(run)


if __name__ == '__main__':
    main()
