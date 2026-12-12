#!/usr/bin/env python3
"""Build an isolated editor package and run bounded native document stress checks."""
import argparse
import os
import runpy
from pathlib import Path
import shutil
import subprocess
import sys

APP = Path(__file__).resolve().parents[1]
BUILD = APP / 'builds/stress-probe'
INSTALL = Path(os.environ.get('X2C_HOME', Path.home() / '.local/x2c'))
X2C = Path(os.environ.get('X2C', INSTALL / 'bin/x2c'))
PACKAGES = Path(os.environ.get('PACKAGE_DIR', INSTALL / 'packages'))
INCLUDE = PACKAGES / 'x2cui/native/include'


def run(arguments, log):
    with log.open('w') as output:
        result = subprocess.run([str(a) for a in arguments], cwd=APP,
                                stdout=output, stderr=subprocess.STDOUT)
    if result.returncode:
        print('\n'.join(log.read_text(errors='replace').splitlines()[-30:]), file=sys.stderr)
        raise SystemExit(result.returncode)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--offscreen', action='store_true')
    parser.add_argument('--repository', action='append', type=Path, default=[])
    options = parser.parse_args()
    BUILD.mkdir(parents=True, exist_ok=True)
    shutil.copytree(APP / 'packages/md_edit', BUILD / 'md_edit',
                    dirs_exist_ok=True, ignore=shutil.ignore_patterns('builds', '__pycache__'))
    cache = BUILD / 'cache'
    run(['make', '-C', BUILD / 'md_edit', 'build', f'X2C={X2C}',
         f'PACKAGE_DIR={PACKAGES}', f'CUI_INCLUDE={INCLUDE}',
         f'X2C_CACHE_DIR={cache}'], BUILD / 'stress-package-build.log')
    environment = dict(os.environ, X2C_CACHE_DIR=str(cache))
    app_build = runpy.run_path(str(APP / 'build-public.py'))
    generated = app_build['generated']()
    with (BUILD / 'stress-build.log').open('w') as log:
        subprocess.run([str(X2C), 'build', '-g', '-O2', '--package-dir', str(BUILD),
                        '--package-dir', str(PACKAGES), '-I', str(INCLUDE),
                        '--c-include-dir', str(INCLUDE), '--x-include-dir', str(APP),
                        '--c-include-dir', str(APP), '--build-dir', str(BUILD / 'stress-obj'),
                        '--x-include-dir', str(APP / 'tests'), '--c-include-dir', str(APP / 'tests'),
                        '-I', str(generated), '--c-include-dir', str(generated),
                        '--output', str(BUILD / 'stress-tests'), 'tests/stress-tests.x',
                        *app_build['COMMON']], cwd=APP, env=environment,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
    mode = '--native' if sys.platform == 'darwin' and not options.offscreen else '--offscreen'
    directories = [APP, APP / 'docs', *options.repository]
    documents = sorted({path.resolve() for directory in directories for path in directory.glob('*.md')})
    with (BUILD / 'stress-results.log').open('w') as log:
        result = subprocess.run([str(BUILD / 'stress-tests'), mode, *map(str, documents)], cwd=APP,
                                stdout=log, stderr=subprocess.STDOUT, timeout=120)
    print((BUILD / 'stress-results.log').read_text())
    return result.returncode


if __name__ == '__main__':
    sys.exit(main())
