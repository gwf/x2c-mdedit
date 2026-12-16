#!/usr/bin/env python3
"""Build MDEdit using a shared x2cui package; never patch or install CUI."""
import argparse
import gzip
from functools import lru_cache
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
INSTALL = Path(os.environ.get('X2C_HOME', Path.home() / '.local/x2c'))
X2C = Path(os.environ.get('X2C', INSTALL / 'bin/x2c'))
PACKAGES = Path(os.environ.get('PACKAGE_DIR', INSTALL / 'packages')).resolve()
PACKAGE = PACKAGES / 'x2cui'
UPDATE_PACKAGE = PACKAGES / 'app_update'
UPDATE_INCLUDE = UPDATE_PACKAGE / 'include'
CRASH_INCLUDE = PACKAGES / 'app_crash/include'
LOCAL_PACKAGES = ROOT / 'packages'
TESTS_DIR = ROOT / 'tests'
EDITOR_PACKAGE = LOCAL_PACKAGES / 'md_edit'
DEFAULT_INCLUDE = PACKAGE / 'native/include'
if not DEFAULT_INCLUDE.exists():
    DEFAULT_INCLUDE = PACKAGE / 'deps/include'
INCLUDE = Path(os.environ.get('CUI_INCLUDE', DEFAULT_INCLUDE)).resolve()
BUILD = ROOT / 'builds'
FILE_STORE_PACKAGES = Path(os.environ.get('FILE_STORE_PACKAGES', PACKAGES)).resolve()
FILE_STORE = FILE_STORE_PACKAGES / 'file_store'
COMMON = ['app.x', 'app-review.x', 'coedit.x', 'ollama.c', 'spelling/preferences.x', 'spelling/english.c',
          'notes-pane.x', 'document.x', 'sessions.x', 'session-storage.c',
          'document-platform.c', 'native-diagnostics.c', 'style-config.x', 'style-storage.c']
MAIN = ['main.x', *COMMON, 'tests/tests.x', 'tests/model-tests.x', 'tests/source-model-tests.x',
        'tests/source-view-tests.x']
TESTS = ['dispatch-tests', 'focus-tests', 'transition-tests', 'document-tests', 'review-tests']
MINIMUM_X2C = (0, 16, 3)
# The native window checks drive Cocoa directly.
NATIVE_WINDOW_TESTS = ('tests/native-tests.x' if sys.platform == 'darwin'
                       else 'tests/native-tests-unsupported.x')


def run(args, log):
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open('w') as out:
        out.write('argv: ' + json.dumps([str(a) for a in args]) + '\n')
        out.flush()
        try:
            status = subprocess.run([str(a) for a in args], cwd=ROOT, stdout=out,
                                    stderr=subprocess.STDOUT).returncode
        except OSError as error:
            out.write(f'{error}\n')
            status = 127
    if status:
        tail = log.read_text(errors='replace').splitlines()[1:][-40:]
        print('\n'.join(tail), file=sys.stderr)
        sys.exit(f'build-public.py: {Path(args[0]).name} failed with status {status}. '
                 f'Full log: {log}')


def check_x2c():
    """Stop before the build when x2c lacks the x2cui interface md_edit uses."""
    need = '.'.join(map(str, MINIMUM_X2C))
    hint = (f'MDEdit needs x2c {need} or newer. Set X2C_HOME to such an '
            f'installation. X2C_HOME is {INSTALL}.')
    try:
        text = subprocess.run([str(X2C), '--version'], capture_output=True, text=True).stdout
    except OSError as error:
        sys.exit(f'build-public.py: cannot run {X2C}: {error.strerror}. {hint}')
    found = re.search(r'(\d+)\.(\d+)\.(\d+)', text)
    if not found:
        sys.exit(f'build-public.py: {X2C} --version printed no version. {hint}')
    if tuple(map(int, found.groups())) < MINIMUM_X2C:
        sys.exit(f'build-public.py: {X2C} is x2c {found.group(0)}. {hint}')


@lru_cache(maxsize=1)
def english_data(directory):
    data = ROOT / 'spelling/english.gz'
    output = directory / 'english-data.inc'
    if not data.exists():
        output.write_text('static const char words[] = "";\nstatic const unsigned offsets[] = {0};\n')
        return
    offset = 0
    offsets = []
    lines = ['static const char words[] =']
    with gzip.open(data, 'rt', encoding='ascii') as source:
        for i, line in enumerate(source):
            frequency, word = line.split()
            if not re.fullmatch('[a-z]{1,47}', word) or not 1 <= int(frequency) <= 127:
                sys.exit(f'Invalid dictionary entry at line {i + 1}')
            if i % 16 == 0:
                offsets.append(str(offset))
            lines.append(f'"\\{int(frequency):03o}{word}\\0"')
            offset += len(word) + 2
    lines.append(';\nstatic const unsigned offsets[] = {' + ','.join(offsets) + '};')
    output.write_text('\n'.join(lines) + '\n')


def generated():
    directory = BUILD / 'generated'
    directory.mkdir(parents=True, exist_ok=True)
    english_data(directory)
    data = (TESTS_DIR / 'sample.md').read_bytes()
    # Adjacent escaped byte literals are valid C and independent of locale.
    lines = ['static const char md_sample_text[] =']
    lines += ['"' + ''.join('\\%03o' % c for c in data[i:i + 64]) + '"'
              for i in range(0, len(data), 64)]
    lines += [';']
    (directory / 'sample-text.h').write_text('\n'.join(lines) + '\n')
    # Example notes seed an empty library; Welcome comes first. Names are
    # paths relative to examples/, and md_example_folders lists every folder,
    # parents first, including empty ones.
    source = ROOT / 'examples'
    examples = sorted(source.rglob('*.md'),
                      key=lambda path: (path.relative_to(source).as_posix() != 'Welcome.md',
                                        path.relative_to(source).as_posix().lower()))
    folders = sorted(path.relative_to(source).as_posix()
                     for path in source.rglob('*') if path.is_dir())

    def literal(data):
        return ''.join('\\%03o' % c for c in data)

    lines = ['static const MdExample md_examples[] = {']
    for path in examples:
        data = path.read_bytes()
        lines.append('  {"' + literal(path.relative_to(source).as_posix().encode()) + '",')
        lines += ['   "' + literal(data[i:i + 64]) + '"' for i in range(0, len(data), 64)]
        lines.append('  },')
    lines += ['};', 'enum { MD_EXAMPLE_COUNT = %d };' % len(examples)]
    lines += ['static const char *const md_example_folders[] = {']
    lines += ['  "' + literal(folder.encode()) + '",' for folder in folders]
    lines += ['};', 'enum { MD_EXAMPLE_FOLDER_COUNT = %d };' % len(folders)]
    (directory / 'examples-text.h').write_text('\n'.join(lines) + '\n')
    return directory


def compile_flags(include):
    store = ['--package-dir', FILE_STORE_PACKAGES] if FILE_STORE_PACKAGES != PACKAGES else []
    return [*store, '--package-dir', PACKAGES, '--package-dir', LOCAL_PACKAGES,
            '-I', include, '--c-include-dir', include,
            '--x-include-dir', ROOT, '-I', ROOT, '--c-include-dir', ROOT,
            '--x-include-dir', TESTS_DIR, '-I', TESTS_DIR, '--c-include-dir', TESTS_DIR,
            '-I', generated(), '--c-include-dir', generated()]


def native(name, units):
    run([X2C, 'build', '-g', '-O2', *compile_flags(INCLUDE), '--x-include-dir', UPDATE_INCLUDE,
         '--x-include-dir', CRASH_INCLUDE,
         '--build-dir', BUILD / (name + '-obj'),
         '--output', BUILD / name, *units], BUILD / (name + '-build.log'))


def native_receipt():
    """Keep build identity and symbols beside the development executable."""
    binary = BUILD / 'mdedit'
    if sys.platform == 'darwin':
        symbols = BUILD / 'mdedit.dSYM'
        if symbols.exists():
            shutil.rmtree(symbols)
        run(['dsymutil', binary, '-o', symbols], BUILD / 'mdedit-symbols.log')

    def output(args):
        result = subprocess.run(args, cwd=ROOT, capture_output=True, text=True)
        return result.stdout.strip() if result.returncode == 0 else None

    sources = {}
    for directory in (ROOT,):
        for current, directories, files in os.walk(directory):
            directories[:] = [name for name in directories
                              if name not in {'builds', '.git', 'node_modules', '__pycache__'}]
            for name in files:
                path = Path(current) / name
                if path.suffix in {'.x', '.c', '.h', '.py', '.json', '.mk'} or name in {'Makefile', 'english.gz'}:
                    sources[str(path.relative_to(ROOT))] = sha256(path.read_bytes()).hexdigest()
    snapshot = BUILD / 'native-source'
    if snapshot.exists():
        shutil.rmtree(snapshot)
    snapshot.mkdir()
    for name in sources:
        destination = snapshot / 'source' / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / name, destination)
    for directory, label in ((BUILD / 'mdedit-obj/gen', 'app-generated'),
                             (BUILD / 'generated', 'app-includes'),
                             (EDITOR_PACKAGE / 'builds', 'component-generated')):
        for path in directory.glob('*'):
            if path.is_file() and path.suffix in {'.c', '.h', '.inc', '.xi'}:
                destination = snapshot / label / path.name
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, destination)
    patch = output(['git', 'diff', 'HEAD', '--', *sources])
    (snapshot / 'source.patch').write_text((patch or '') + '\n')
    snapshot_hashes = {str(path.relative_to(snapshot)): sha256(path.read_bytes()).hexdigest()
                       for path in snapshot.rglob('*') if path.is_file()}
    packages = {}
    for directory in (PACKAGE, FILE_STORE, UPDATE_PACKAGE):
        for pattern in ('BUNDLE.json', 'src/*.x', 'native/lib/*.a', 'builds/*.a'):
            for path in directory.glob(pattern):
                if path.is_file():
                    packages[str(path.relative_to(directory.parent))] = sha256(path.read_bytes()).hexdigest()
    receipt = {
        'revision': output(['git', 'rev-parse', 'HEAD']),
        'dirty': output(['git', 'status', '--porcelain']),
        'compiler': output([str(X2C), '--version']),
        'compiler_sha256': sha256(X2C.read_bytes()).hexdigest(),
        'binary_sha256': sha256(binary.read_bytes()).hexdigest(),
        'binary_uuids': output(['dwarfdump', '--uuid', str(binary)]) if sys.platform == 'darwin' else None,
        'source_hashes': sources,
        'snapshot_hashes': snapshot_hashes,
        'package_hashes': packages,
    }
    (BUILD / 'native-build.json').write_text(json.dumps(receipt, indent=2) + '\n')


def web(name, units, browser=False):
    prefix = Path(os.environ.get('WASM_CUI_PREFIX', PACKAGE / 'wasm')).resolve()
    runtime = Path(os.environ.get('WASM_RUNTIME', INSTALL / 'lib/wasm/libx2c.a')).resolve()
    archive = Path(os.environ.get('WASM_PACKAGE', PACKAGE / 'wasm/lib/libx2cui.a')).resolve()
    directory = BUILD / 'web'
    directory.mkdir(parents=True, exist_ok=True)
    wrapper = EDITOR_PACKAGE / 'wasm-cc'
    host_archive = directory / (name + '.a')
    run([X2C, 'build', '--kind', 'static-library', '--cc', wrapper, '--ar', 'emar',
         '--meta-cc', 'cc', '-Os', *compile_flags(prefix / 'include'),
         '--build-dir', directory / (name + '-obj'), '--output', host_archive, *units],
        directory / (name + '-compile.log'))
    store_libs = [FILE_STORE / 'wasm/lib/libfile_store.a',
                  FILE_STORE / 'wasm/lib/libfile_store_support.a']
    if not store_libs[0].exists():
        store_libs = [FILE_STORE / 'builds/web/libfile_store.a',
                      FILE_STORE / 'builds/web/libfile_store_support.a']
    link = [wrapper, '-Os', host_archive, EDITOR_PACKAGE / 'builds/web/libmd_edit.a',
            archive, *store_libs, '-Wl,--whole-archive', runtime,
            '-Wl,--no-whole-archive', prefix / 'lib/libcui.a',
            '-sALLOW_MEMORY_GROWTH=1', '-sEXIT_RUNTIME=1', '-sINITIAL_MEMORY=64MB',
            '-sMAXIMUM_MEMORY=1GB', '-sSTACK_SIZE=8MB', '-sJSPI',
            '-sASYNCIFY_IGNORE_INDIRECT=1']
    run([*link, '-o', directory / (name + '-node.cjs'), '-sENVIRONMENT=node',
         '-sNODERAWFS=1'], directory / (name + '-node-link.log'))
    if browser:
        glue = EDITOR_PACKAGE / 'builds/web/glue'
        run([*link, glue / 'browser-input.o', glue / 'canvas-resize.o',
             '-Wl,--wrap=emscripten_set_canvas_element_size',
             '-Wl,--wrap=SDL_GL_GetDrawableSize', '-Wl,--wrap=cui_app_frame',
             '--emit-symbol-map', '-o', directory / (name + '.js'), '-sMODULARIZE=1',
             '-sEXPORT_ES6=1', '-sENVIRONMENT=web', '-sMIN_WEBGL_VERSION=2',
             '-sMAX_WEBGL_VERSION=2', '-sGL_ENABLE_GET_PROC_ADDRESS=1'],
            directory / (name + '-web-link.log'))
        assets = (directory / (name + '.js')).read_bytes()
        assets += (directory / (name + '.wasm')).read_bytes()
        assets += (EDITOR_PACKAGE / 'web/md-host.js').read_bytes()
        build_id = sha256(assets).hexdigest()[:16]
        if name in {'document-tests', 'notes-tests', 'session-storage-tests', 'session-app-tests'}:
            html = (ROOT / 'web/document-tests.html').read_text()
            (directory / (name + '.html')).write_text(html.replace('document-tests.js', name + '.js'))
        else:
            html = (ROOT / 'web/index.html').read_text()
            if '-sMEMORY64=2' not in os.environ.get('EMCC_CFLAGS', '').split():
                html = html.replace('memory64Required:false', 'memory64Required:true')
            html = html.replace('/* input */', (ROOT / 'web/input.js').read_text())
            (directory / 'index.html').write_text(html.replace('@MD_EDIT_BUILD@', build_id))
        shutil.copy(EDITOR_PACKAGE / 'web/md-host.js', directory)


def test_units(name):
    if name == 'review-tests':
        return ['tests/review-tests.x']
    if name == 'document-tests':
        return ['tests/document-tests.x', 'document.x', 'tests/document-test-platform.c']
    return ['tests/' + name + '.x', *COMMON]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['build', 'tests', 'web', 'web-tests',
                                         'undo-tests', 'web-undo-tests',
                                         'checkpoint-tests', 'web-checkpoint-tests',
                                         'session-storage-tests', 'web-session-storage-tests',
                                         'session-app-tests', 'web-session-app-tests',
                                         'notes-tests', 'web-notes-tests'])
    args = parser.parse_args()
    check_x2c()
    package = os.environ.get('APP_PACKAGE', INSTALL / 'bin/x2c-app-package')
    version = os.environ.get('VERSION')
    packaging = [package, *(['--version', version] if version else [])]
    run([*packaging, 'identity', BUILD / 'generated/app-identity.h'], BUILD / 'app-identity.log')
    if args.action == 'web':
        run([*packaging, 'identity-js', BUILD / 'web/app-identity.js'], BUILD / 'web-identity.log')
        shutil.copy(INSTALL / 'etc/app-support.js', BUILD / 'web/app-support.js')
    BUILD.mkdir(exist_ok=True)
    os.environ.setdefault('X2C_CACHE_DIR', str(BUILD / 'cache'))
    os.environ.setdefault('EM_CACHE', str(BUILD / 'em-cache'))
    target = 'web' if args.action.startswith('web') else 'build'
    run(['make', '-C', EDITOR_PACKAGE, target, f'X2C={X2C}', f'PACKAGE_DIR={PACKAGES}',
         f'CUI_INCLUDE={INCLUDE}'], BUILD / f'md-edit-{target}.log')
    if args.action == 'build':
        run([*packaging, 'identity', '--x2cui', X2C, PACKAGE / 'BUNDLE.json',
             BUILD / 'generated/app-about.h'], BUILD / 'app-about.log')
        native('mdedit', [*MAIN, 'native-window.x', NATIVE_WINDOW_TESTS, UPDATE_INCLUDE / 'app-update-dialog.x',
                          CRASH_INCLUDE / 'app-crash-notice.x'])
        native_receipt()
    elif args.action in {'undo-tests', 'web-undo-tests',
                         'checkpoint-tests', 'web-checkpoint-tests'}:
        name = args.action.removeprefix('web-')
        units = [f'tests/{name}.x']
        build = web if target == 'web' else native
        build(name, units)
    elif args.action in {'session-storage-tests', 'web-session-storage-tests'}:
        name = 'session-storage-tests'
        units = [f'tests/{name}.x', 'tests/session-storage-platform.c',
                 'tests/document-test-platform.c']
        if target == 'web':
            web(name, units, browser=True)
        else:
            native(name, units)
    elif args.action in {'session-app-tests', 'web-session-app-tests'}:
        name = 'session-app-tests'
        units = [f'tests/{name}.x', *COMMON, 'tests/document-test-platform.c',
                 'tests/session-storage-platform.c']
        if target == 'web':
            web(name, units, browser=True)
        else:
            native(name, units)
    elif args.action == 'notes-tests':
        native('notes-tests', ['tests/notes-tests.x', *COMMON, 'tests/document-test-platform.c'])
    elif args.action == 'web-notes-tests':
        web('notes-tests', ['tests/notes-tests.x', *COMMON, 'tests/document-test-platform.c'], browser=True)
    elif args.action == 'tests':
        for name in TESTS:
            native(name, test_units(name))
    elif args.action == 'web':
        web('mdedit', [*MAIN, 'web-platform.x'], browser=True)
    else:
        for name in TESTS:
            web(name, test_units(name), browser=name == 'document-tests')


if __name__ == '__main__':
    main()
