"""Exercise release feature sharing and the real adapter RUNPATH build scripts."""

import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parent
WORKSPACE = SCRIPTS.parents[1]


class LinuxNativeBuildTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='linux-build-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.env = dict(os.environ, CARGO_TARGET_DIR=str(self.root / 'target'))
        for key in ('RUSTFLAGS', 'CARGO_ENCODED_RUSTFLAGS',
                    'CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS',
                    'VELARIA_LINUX_RUNPATH', 'LD_LIBRARY_PATH'):
            self.env.pop(key, None)

    def write(self, path, text):
        path = self.root / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def run_command(self, *args):
        result = subprocess.run(args, cwd=self.root, env=self.env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode, 0, result.stdout)
        return result.stdout

    def dynamic(self, path):
        return self.run_command('readelf', '-d', str(path))

    def test_shared_feature_lto_units_and_final_runpath_survive_move(self):
        self.write('Cargo.toml', '[workspace]\nresolver="3"\n'
                   'members=["shared","native","cli"]\n'
                   '[profile.release]\nlto="thin"\ncodegen-units=1\n')
        shutil.copy2(WORKSPACE / 'rust-toolchain.toml', self.root)
        self.write('shared/Cargo.toml', '[package]\nname="shared"\n'
                   'version="0.1.0"\nedition="2024"\n'
                   '[features]\nnative=[]\ncli=[]\n')
        self.write('shared/src/lib.rs', '#[link(name="sample")] unsafe extern "C" '
                   '{ fn sample()->u8; }\npub fn bits()->u8 { (unsafe {sample()})'
                   ' + (cfg!(feature="native") as u8)'
                   ' + ((cfg!(feature="cli") as u8)<<1) }\n')
        self.write('shared/build.rs', 'fn main(){'
                   'println!("cargo:rerun-if-env-changed=FIXTURE_LIB");'
                   'println!("cargo:rustc-link-search=native={}",'
                   'std::env::var("FIXTURE_LIB").unwrap());}\n')
        self.write('sample.c', 'unsigned char sample(void){ return 16; }\n')
        libraries = self.root / 'libraries'
        libraries.mkdir()
        self.run_command('cc', '-shared', '-fPIC', 'sample.c',
                         '-Wl,-soname,libsample.so', '-o', 'libraries/libsample.so')
        self.env['FIXTURE_LIB'] = str(libraries)
        for member, package, binary in (
            ('native', 'native-adapter', None),
            ('cli', 'headless-cli', 'story-cli'),
        ):
            manifest = (f'[package]\nname="{package}"\nversion="0.1.0"\n'
                        'edition="2024"\n[dependencies]\n'
                        f'shared={{path="../shared",features=["{member}"]}}\n')
            if binary:
                manifest += f'[[bin]]\nname="{binary}"\npath="src/main.rs"\n'
                self.write(f'{member}/src/main.rs',
                           'fn main(){println!("{}",shared::bits());}\n')
            else:
                manifest += '[lib]\ncrate-type=["cdylib","staticlib","rlib"]\n'
                self.write(f'{member}/src/lib.rs', '#[unsafe(no_mangle)] '
                           'pub extern "C" fn bits()->u8 { shared::bits() }\n')
            self.write(f'{member}/Cargo.toml', manifest)
            shutil.copy2(WORKSPACE / 'crates' / member / 'build.rs',
                         self.root / member / 'build.rs')

        self.run_command('cargo', 'generate-lockfile', '--offline')
        build = ('cargo', 'build', '--release', '--locked', '--offline',
                 '-p', 'native-adapter', '-p', 'headless-cli', '-vv')
        ordinary = self.run_command(*build)
        shared_commands = [line for line in ordinary.splitlines()
                           if 'Running ' in line and '--crate-name shared ' in line]
        self.assertEqual(len(shared_commands), 1)
        self.assertNotIn('-rpath', shared_commands[0])
        outputs = ('libnative_adapter.so', 'story-cli')
        release = self.root / 'target/release'
        for name in outputs:
            self.assertNotIn('(RUNPATH)', self.dynamic(release / name))

        self.env['VELARIA_LINUX_RUNPATH'] = '1'
        packaged = self.run_command(*build)
        self.assertNotIn('--crate-name shared ', packaged)
        fingerprints = list(release.glob('.fingerprint/shared-*/lib-shared.json'))
        self.assertEqual(len(fingerprints), 1)
        fingerprint = json.loads(fingerprints[0].read_text())
        self.assertEqual(json.loads(fingerprint['features']),
                         ['cli', 'native'])
        self.assertEqual(fingerprint['rustflags'], [])
        for name in outputs:
            self.assertIn('[$ORIGIN:$ORIGIN/../lib]', self.dynamic(release / name))
        self.assertNotIn('Compiling ', self.run_command(*build))

        moved = self.root / '搬移后的应用'
        (moved / 'lib').mkdir(parents=True)
        (moved / 'bin').mkdir()
        shutil.copy2(libraries / 'libsample.so', moved / 'lib')
        shutil.copy2(release / outputs[0], moved / 'lib')
        shutil.rmtree(libraries)
        self.env.pop('FIXTURE_LIB')
        for name in outputs[1:]:
            shutil.copy2(release / name, moved / 'bin')
            self.assertEqual(self.run_command(str(moved / 'bin' / name)).strip(), '19')
        library = moved / 'lib' / outputs[0]
        self.assertEqual(self.run_command('python3', '-c',
                         'import ctypes,sys; lib=ctypes.CDLL(sys.argv[1]);'
                         'lib.bits.restype=ctypes.c_uint8;print(lib.bits())',
                         str(library)).strip(), '19')

        # Changing the packaging flag back does not invalidate dependencies.
        libraries.mkdir()
        shutil.copy2(moved / 'lib/libsample.so', libraries)
        self.env['FIXTURE_LIB'] = str(libraries)
        self.env.pop('VELARIA_LINUX_RUNPATH')
        ordinary_again = self.run_command(*build)
        self.assertNotIn('--crate-name shared ', ordinary_again)
        for name in outputs:
            self.assertNotIn('(RUNPATH)', self.dynamic(release / name))

    def test_space_check_stops_below_minimum_and_reports_available_space(self):
        source = (SCRIPTS / 'build-linux.sh').read_text()
        check = source.split("<<'PYSPACE'\n", 1)[1].split('\nPYSPACE', 1)[0]
        for free, passes in ((4 * 1024**3, True), (4 * 1024**3 - 1, False)):
            with self.subTest(free=free), \
                    patch('sys.argv', ['check', str(self.root)]), \
                    patch('shutil.disk_usage', return_value=shutil._ntuple_diskusage(8 * 1024**3, 0, free)), \
                    patch('builtins.print') as output:
                if passes:
                    exec(check, {})
                else:
                    with self.assertRaisesRegex(SystemExit, 'at least 4 GiB'):
                        exec(check, {})
                self.assertIn('Linux build space:', output.call_args.args[0])


if __name__ == '__main__':
    def interrupted(_signum, _frame):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, interrupted)
    unittest.main()
