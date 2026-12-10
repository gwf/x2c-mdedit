#!/usr/bin/env python3
"""Launch a native editor and collect local macOS crash evidence after exit."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import uuid

APP = Path(__file__).resolve().parents[1]
LOG_LIMIT = 128 * 1024
MARKER = '.mdedit-collector'
ACTIONS = {
    'settings.open', 'settings.close',
    'theme.light', 'theme.dark', 'document.new', 'document.open', 'document.save',
    'document.save-as', 'document.close', 'document.quit',
    'style.select', 'style.save', 'style.rename', 'style.delete',
}


def command(args, cwd=None):
    try:
        result = subprocess.run(args, cwd=cwd, capture_output=True, text=True,
                                timeout=15)
        return result.stdout.strip() if result.returncode == 0 else ''
    except (OSError, subprocess.TimeoutExpired):
        return ''


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + '\n')


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def binary_uuids(binary):
    text = command(['dwarfdump', '--uuid', str(binary)])
    return [value.lower() for value in re.findall(r'UUID: ([0-9A-Fa-f-]+)', text)]


def copy_source(source, destination):
    if source.is_file() and not source.is_symlink():
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, destination)


def prepare(binary, root):
    root.mkdir(parents=True, exist_ok=True)
    run = root / ('run-' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ-') + uuid.uuid4().hex[:8])
    run.mkdir()
    (run / MARKER).touch()
    artifact = run / 'build'
    artifact.mkdir()
    shutil.copy2(binary, artifact / 'md-editor')
    ids = binary_uuids(artifact / 'md-editor')
    manifest = {
        'binary_sha256': sha256(artifact / 'md-editor'), 'binary_uuids': ids,
        'source_revision': command(['git', 'rev-parse', 'HEAD'], APP),
        'compiler': command([str(Path(os.environ.get('X2C_HOME', Path.home() / '.local/x2c')) / 'bin/x2c'), '--version']),
        'source_snapshot': 'launch-time; use native-build.json for build-time provenance',
        'missing': [],
    }
    if not ids:
        manifest['missing'].append('binary UUID')
    if not copy_symbols(binary, artifact, ids):
        manifest['missing'].append('matching debug symbols')
    repo = APP.parent
    files = command(['git', 'ls-files', '-z', '--', 'md-editor', 'packages/md_edit'], repo).split('\0')
    code = [p for p in files if Path(p).suffix in {'.x', '.c', '.h', '.py', '.mk'} or Path(p).name == 'Makefile']
    install = Path(os.environ.get('X2C_HOME', Path.home() / '.local/x2c'))
    packages = Path(os.environ.get('PACKAGE_DIR', install / 'packages'))
    receipt = read_receipt(APP / 'builds/native-build.json', repo, packages, manifest)
    if receipt:
        code = sorted(set(code) | {name for name in receipt.get('source_hashes', {}) if source_path(repo, name)})
    snapshot = APP / 'builds/native-source'
    hashes = receipt.get('snapshot_hashes', {}) if receipt else {}
    snapshot_ok = bool(hashes) and manifest.get('build_receipt', {}).get('binary_matches')
    for name, expected in hashes.items():
        source = source_path(snapshot, name)
        if not source or not source.is_file() or sha256(source) != expected:
            snapshot_ok = False
    if snapshot_ok:
        for name in hashes:
            copy_source(snapshot / name, artifact / name)
        manifest['source_snapshot'] = 'verified build-time archive'
        manifest['missing'] = [reason for reason in manifest['missing']
                               if reason != 'source or package snapshot matching build receipt']
        if manifest['build_receipt']['mismatches']['package_hashes']:
            manifest['missing'].append('package snapshot matching build receipt')
    else:
        manifest['missing'].append('verified build-time source archive')
        for name in code:
            copy_source(repo / name, artifact / 'source' / name)
        diff = command(['git', 'diff', 'HEAD', '--', *code], repo) if code else ''
        (artifact / 'source.patch').write_text(diff + '\n' if diff else '')
        generated = [(APP / 'builds/md-editor-obj/gen', 'app-generated'),
                     (APP / 'builds/generated', 'app-includes')]
        for directory, name in generated:
            if directory.exists():
                for source in directory.rglob('*'):
                    if source.suffix in {'.c', '.h'}:
                        copy_source(source, artifact / name / source.relative_to(directory))
        for source in (repo / 'packages/md_edit/builds').glob('*'):
            if source.suffix in {'.c', '.h', '.inc', '.xi'}:
                copy_source(source, artifact / 'component-generated' / source.name)
    copy_source(APP / 'builds/native-build.json', artifact / 'native-build.json')
    for name in ('x2cui', 'file_store'):
        package = packages / name
        for source in (package / 'BUNDLE.json', package / 'PROFILE.md'):
            copy_source(source, artifact / 'packages' / name / source.name)
        for source in (package / 'src').glob('*'):
            if source.suffix in {'.x', '.c', '.h', '.m'}:
                copy_source(source, artifact / 'packages' / name / 'src' / source.name)
        archive = package / 'builds' / ('lib' + name + '.a')
        if archive.exists():
            manifest.setdefault('package_archive_sha256', {})[name] = sha256(archive)
    write_json(run / 'manifest.json', manifest)
    return run, manifest


def source_path(root, name):
    if not isinstance(name, str) or Path(name).is_absolute() or '..' in Path(name).parts:
        return None
    path = root / name
    try:
        return path if path.resolve().is_relative_to(root.resolve()) and not path.is_symlink() else None
    except OSError:
        return None


def read_receipt(path, repo, packages, manifest):
    try:
        receipt = json.loads(path.read_text())
        binary_matches = receipt.get('binary_sha256') == manifest['binary_sha256']
        mismatches = {}
        for field, root in [('source_hashes', repo), ('package_hashes', packages)]:
            mismatches[field] = []
            for name, expected in receipt.get(field, {}).items():
                source = source_path(root, name)
                if not source or not source.is_file() or sha256(source) != expected:
                    mismatches[field].append(name)
        manifest['build_receipt'] = {'binary_matches': binary_matches, 'mismatches': mismatches}
        if binary_matches:
            manifest['launch_revision'] = manifest['source_revision']
            manifest['source_revision'] = receipt.get('revision')
        else:
            manifest['missing'].append('build receipt matching executable')
        if any(mismatches.values()):
            manifest['missing'].append('source or package snapshot matching build receipt')
        return receipt
    except (OSError, ValueError, AttributeError, TypeError):
        manifest['missing'].append('valid build receipt')
        return None


def copy_symbols(binary, artifact, ids):
    symbols = Path(str(binary) + '.dSYM')
    if not symbols.is_dir():
        return False
    found = []
    for dwarf in (symbols / 'Contents/Resources/DWARF').glob('*'):
        found.extend(binary_uuids(dwarf))
    if not ids or set(ids) != set(found):
        return False
    shutil.copytree(symbols, artifact / 'md-editor.dSYM')
    return True


def trim_log(path):
    if path.exists() and path.stat().st_size > LOG_LIMIT:
        with path.open('r+b') as stream:
            stream.seek(-LOG_LIMIT, os.SEEK_END)
            tail = stream.read(LOG_LIMIT)
            stream.seek(0)
            stream.write(tail)
            stream.truncate()


def parse_report(path):
    try:
        text = path.read_text()
        decoder = json.JSONDecoder()
        first, end = decoder.raw_decode(text)
        remaining = text[end:].strip()
        body = json.loads(remaining) if remaining else first
        return first, body
    except (OSError, ValueError):
        return None


def report_matches(report, pid, started, ids):
    header, body = report
    if body.get('pid') != pid or not ids:
        return False
    try:
        stamp = body.get('captureTime', header.get('timestamp', ''))
        try:
            captured = datetime.fromisoformat(stamp).timestamp()
        except ValueError:
            captured = datetime.strptime(stamp, '%Y-%m-%d %H:%M:%S.%f %z').timestamp()
    except (TypeError, ValueError):
        return False
    if captured < started - 2:
        return False
    main = [image for image in body.get('usedImages', []) if image.get('name') == 'md-editor']
    return any(image.get('uuid', '').lower() in ids for image in main)


def find_report(directory, pid, started, ids, wait):
    deadline = time.monotonic() + wait
    while True:
        for path in sorted(directory.glob('md-editor*.ips'), reverse=True):
            try:
                if path.stat().st_mtime < started - 2:
                    continue
            except OSError:
                continue
            report = parse_report(path)
            if report and report_matches(report, pid, started, ids):
                return path, report
        if time.monotonic() >= deadline:
            return None, None
        time.sleep(min(0.25, max(0, deadline - time.monotonic())))


def actions(path):
    result = []
    if not path.exists():
        return result
    for line in path.read_text(errors='replace').splitlines()[-256:]:
        try:
            action = json.loads(line).get('action')
        except (ValueError, AttributeError):
            continue
        if action in ACTIONS:
            result.append(action)
    return result


def incident(run, manifest, status, report_path, report):
    name = 'missing-' + run.name.removeprefix('run-')
    safe_actions = actions(run / 'actions.jsonl')
    (run / 'actions.jsonl').write_text(''.join(json.dumps({'action': action}) + '\n' for action in safe_actions))
    summary = {
        'exit_status': status, 'binary_sha256': manifest['binary_sha256'],
        'source_revision': manifest['source_revision'], 'actions': safe_actions,
        'missing': list(manifest['missing']),
    }
    if report:
        header, body = report
        identifier = body.get('incident', header.get('incident_id', ''))
        if not identifier:
            identifier = hashlib.sha256(report_path.read_bytes()).hexdigest()
        name = 'incident-' + re.sub(r'[^a-zA-Z0-9-]', '', identifier)[:80]
        summary['incident_id'] = identifier
        summary['exception'] = body.get('exception', {})
        thread = body.get('faultingThread', 0)
        threads = body.get('threads', [])
        frames = threads[thread].get('frames', []) if isinstance(thread, int) and 0 <= thread < len(threads) else []
        summary['frames'] = [{k: frame[k] for k in ('symbol', 'symbolLocation', 'imageOffset', 'imageIndex') if k in frame} for frame in frames[:40]]
        shutil.copy2(report_path, run / 'original.ips')
    else:
        summary['missing'].append('matching macOS crash report')
    summary['complete'] = not summary['missing']
    write_json(run / 'summary.json', summary)
    destination = run.parent / name
    if destination.exists():
        # Dedup only directories created by this collector.
        if (destination / MARKER).is_file() and not destination.is_symlink():
            shutil.rmtree(run)
            return destination
        raise OSError('incident destination is not collector-owned')
    run.rename(destination)
    return destination


def active(path):
    try:
        pid = json.loads((path / 'manifest.json').read_text()).get('pid')
        if not isinstance(pid, int) or pid <= 0:
            return False
        os.kill(pid, 0)
        return True
    except PermissionError:
        return True
    except (OSError, ValueError):
        return False


def size(path):
    return sum(p.stat().st_size for p in path.rglob('*') if p.is_file() and not p.is_symlink())


def prune(root, keep, max_age=30 * 86400, max_bytes=2 * 1024 ** 3):
    entries = [p for p in root.iterdir() if p != keep and not p.is_symlink()
               and p.is_dir() and p.name.startswith(('run-', 'incident-', 'missing-'))
               and (p / MARKER).is_file() and not active(p)]
    entries.sort(key=lambda p: p.stat().st_mtime)
    total = sum(size(p) for p in entries) + (size(keep) if keep.exists() else 0)
    cutoff = time.time() - max_age
    for path in entries:
        amount = size(path)
        if path.stat().st_mtime < cutoff or total > max_bytes:
            shutil.rmtree(path)
            total -= amount


def supervise(binary, arguments, root, reports, wait):
    try:
        run, manifest = prepare(binary, root)
    except Exception as error:
        print(f'Crash collector unavailable ({type(error).__name__}); launching without collection.', file=sys.stderr)
        return subprocess.call([str(binary), *arguments], start_new_session=True)
    started = time.time()
    env = dict(os.environ, MDEDIT_ACTION_LOG=str(run / 'actions.jsonl'))
    with (run / 'diagnostics.log').open('ab', buffering=0) as log:
        child = subprocess.Popen([str(run / 'build/md-editor'), *arguments], cwd=APP,
                                 env=env, stdout=log, stderr=log, start_new_session=True)
        manifest.update(pid=child.pid, launched=datetime.fromtimestamp(started, timezone.utc).isoformat())
        try:
            write_json(run / 'manifest.json', manifest)
            prune(root, run)
            while child.poll() is None:
                for path in (run / 'diagnostics.log', run / 'actions.jsonl'):
                    trim_log(path)
                time.sleep(0.2)
            trim_log(run / 'diagnostics.log')
            trim_log(run / 'actions.jsonl')
            safe_actions = actions(run / 'actions.jsonl')
            (run / 'actions.jsonl').write_text(''.join(json.dumps({'action': action}) + '\n' for action in safe_actions))
            if child.returncode:
                report_path, report = find_report(reports, child.pid, started, manifest['binary_uuids'], wait)
                run = incident(run, manifest, child.returncode, report_path, report)
                print(f'Local crash evidence: {run}', file=sys.stderr)
            prune(root, run)
        except KeyboardInterrupt:
            print('Collector detached; the editor remains running.', file=sys.stderr)
            return 0
        except Exception as error:
            print(f'Crash collector failed ({type(error).__name__}); editor evidence remains at {run}', file=sys.stderr)
        return child.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, default=APP / 'builds/md-editor')
    parser.add_argument('--root', type=Path, default=APP / 'builds/crashes')
    parser.add_argument('--reports', type=Path, default=Path.home() / 'Library/Logs/DiagnosticReports')
    parser.add_argument('--report-wait', type=float, default=15)
    parser.add_argument('arguments', nargs=argparse.REMAINDER)
    options = parser.parse_args()
    arguments = options.arguments
    if arguments[:1] == ['--']:
        arguments = arguments[1:]
    if not math.isfinite(options.report_wait) or not 0 <= options.report_wait <= 60:
        parser.error('--report-wait must be between 0 and 60 seconds')
    status = supervise(options.binary.resolve(), arguments, options.root.resolve(),
                       options.reports.resolve(), options.report_wait)
    return 128 - status if status < 0 else status


if __name__ == '__main__':
    sys.exit(main())
