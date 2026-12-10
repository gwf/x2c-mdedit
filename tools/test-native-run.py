#!/usr/bin/env python3
"""Focused collector checks; fixtures never open an editor or user document."""
from datetime import datetime, timezone
import importlib.util
import json
import os
from pathlib import Path
import signal
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('native_run', Path(__file__).with_name('native-run.py'))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class CollectorTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='mdedit-collector-')
        self.directory = Path(self.temporary.name)
        self.root = self.directory / 'evidence'
        self.reports = self.directory / 'reports'
        self.reports.mkdir()
        self.started = time.time()
        self.ids = ['abcdef01-2345-6789-abcd-ef0123456789']

    def tearDown(self):
        self.temporary.cleanup()

    def report(self, pid=123, ids=None, captured=None):
        return ({'incident_id': 'fixture-incident'}, {
            'pid': pid, 'incident': 'fixture-incident',
            'captureTime': datetime.fromtimestamp(captured or self.started, timezone.utc).isoformat(),
            'exception': {'type': 'EXC_BAD_ACCESS'},
            'usedImages': [{'name': 'md-editor', 'uuid': (ids or self.ids)[0]}],
            'faultingThread': 0,
            'threads': [{'frames': [{'symbol': 'fixture_action', 'imageIndex': 0,
                                     'sourceFile': '/Users/private/document.md'}]}],
            'procPath': '/Users/private/document.md',
            'applicationSpecificInformation': 'private document contents',
        })

    def write_report(self, report):
        path = self.reports / 'md-editor-fixture.ips'
        path.write_text(json.dumps(report[0]) + '\n' + json.dumps(report[1]))
        return path

    def run_directory(self):
        self.root.mkdir(exist_ok=True)
        directory = self.root / 'run-fixture'
        directory.mkdir()
        (directory / runner.MARKER).touch()
        return directory

    def fixture(self, body):
        path = self.directory / 'fixture'
        path.write_text('#!/bin/sh\n' + body)
        path.chmod(0o755)
        return path

    def test_report_identity_rejects_wrong_process_build_and_time(self):
        self.assertTrue(runner.report_matches(self.report(), 123, self.started, self.ids))
        self.assertFalse(runner.report_matches(self.report(pid=456), 123, self.started, self.ids))
        self.assertFalse(runner.report_matches(self.report(ids=['different']), 123, self.started, self.ids))
        self.assertFalse(runner.report_matches(self.report(captured=self.started - 20), 123, self.started, self.ids))
        self.assertFalse(runner.report_matches(self.report(), 123, self.started, []))

    def test_apple_capture_time_with_space_before_timezone(self):
        header, body = self.report()
        body['captureTime'] = datetime.fromtimestamp(self.started).astimezone().strftime('%Y-%m-%d %H:%M:%S.%f %z')
        self.assertTrue(runner.report_matches((header, body), 123, self.started, self.ids))

    def test_late_report_and_missing_report(self):
        thread = threading.Thread(target=lambda: (time.sleep(0.1), self.write_report(self.report())))
        thread.start()
        path, report = runner.find_report(self.reports, 123, self.started, self.ids, 1)
        thread.join()
        self.assertIsNotNone(path)
        self.assertEqual(report[1]['pid'], 123)
        self.assertEqual(runner.find_report(self.reports, 456, self.started, self.ids, 0), (None, None))

    def test_summary_excludes_paths_text_and_unapproved_actions(self):
        directory = self.run_directory()
        (directory / 'actions.jsonl').write_text('\n'.join([
            json.dumps({'action': 'settings.open', 'text': 'private document contents'}),
            json.dumps({'action': 'private document contents'}),
            'malformed', json.dumps({'action': 'style.save'})]))
        report = self.report()
        result = runner.incident(directory, {'binary_sha256': 'abc', 'source_revision': 'def', 'missing': []}, -11,
                                 self.write_report(report), report)
        summary = (result / 'summary.json').read_text()
        self.assertNotIn('private', summary)
        self.assertNotIn('private', (result / 'actions.jsonl').read_text())
        self.assertEqual(json.loads(summary)['actions'], ['settings.open', 'style.save'])
        self.assertEqual((result / 'original.ips').read_text(), self.write_report(report).read_text())

    def test_dedup_uses_incident_identifier(self):
        manifest = {'binary_sha256': 'abc', 'source_revision': 'def', 'missing': []}
        report = self.report()
        first = runner.incident(self.run_directory(), manifest, -11, self.write_report(report), report)
        second = runner.incident(self.run_directory(), manifest, -11, self.write_report(report), report)
        self.assertEqual(first, second)
        self.assertEqual(len(list(self.root.glob('incident-*'))), 1)

    def test_incomplete_incident_names_missing_evidence(self):
        result = runner.incident(self.run_directory(), {'binary_sha256': 'abc', 'source_revision': 'def',
                                 'missing': ['matching debug symbols']}, -11, None, None)
        summary = json.loads((result / 'summary.json').read_text())
        self.assertFalse(summary['complete'])
        self.assertIn('matching debug symbols', summary['missing'])
        self.assertIn('matching macOS crash report', summary['missing'])

    def test_retention_leaves_unrelated_files_and_active_evidence(self):
        old = self.run_directory()
        (old / 'bytes').write_bytes(b'x' * 100)
        unrelated = self.root / 'incident-user-notes'
        unrelated.mkdir()
        (unrelated / 'notes').write_text('keep')
        active = self.root / 'run-active'
        active.mkdir()
        (active / runner.MARKER).touch()
        runner.prune(self.root, active, max_bytes=1)
        self.assertFalse(old.exists())
        self.assertTrue(active.exists())
        self.assertTrue((unrelated / 'notes').exists())

    def test_retention_preserves_other_live_runs(self):
        directory = self.run_directory()
        (directory / 'manifest.json').write_text(json.dumps({'pid': os.getpid()}))
        runner.prune(self.root, self.root / 'absent', max_bytes=0)
        self.assertTrue(directory.exists())

    def test_receipt_checks_executable_source_and_packages(self):
        repo = self.directory / 'repo'
        package = self.directory / 'packages'
        repo.mkdir()
        package.mkdir()
        (repo / 'main.x').write_text('int main() => 0;')
        (package / 'package.a').write_bytes(b'archive')
        receipt = self.directory / 'receipt.json'
        receipt.write_text(json.dumps({
            'binary_sha256': 'binary', 'revision': 'built-revision',
            'source_hashes': {'main.x': runner.sha256(repo / 'main.x')},
            'package_hashes': {'package.a': runner.sha256(package / 'package.a')},
        }))
        manifest = {'binary_sha256': 'binary', 'source_revision': 'launched-revision', 'missing': []}
        runner.read_receipt(receipt, repo, package, manifest)
        self.assertTrue(manifest['build_receipt']['binary_matches'])
        self.assertEqual(manifest['source_revision'], 'built-revision')
        self.assertEqual(manifest['missing'], [])
        (repo / 'main.x').write_text('changed since build')
        runner.read_receipt(receipt, repo, package, manifest)
        self.assertIn('source or package snapshot matching build receipt', manifest['missing'])
        self.assertEqual(manifest['build_receipt']['mismatches']['source_hashes'], ['main.x'])
        manifest['binary_sha256'] = 'another binary'
        runner.read_receipt(receipt, repo, package, manifest)
        self.assertIn('build receipt matching executable', manifest['missing'])
        self.assertIsNone(runner.source_path(repo, '../private.txt'))
        self.assertIsNone(runner.source_path(repo, '/private.txt'))

    def test_build_archive_survives_later_source_changes(self):
        app = self.directory / 'repo/md-editor'
        snapshot = app / 'builds/native-source'
        original = snapshot / 'source/md-editor/main.x'
        original.parent.mkdir(parents=True)
        original.write_text('compiled source')
        current = app / 'main.x'
        current.write_text('later source edit')
        binary = app / 'builds/md-editor'
        binary.write_bytes(b'compiled executable')
        receipt = {
            'binary_sha256': runner.sha256(binary), 'revision': 'compiled-revision',
            'source_hashes': {'md-editor/main.x': runner.sha256(original)},
            'snapshot_hashes': {'source/md-editor/main.x': runner.sha256(original)},
        }
        (app / 'builds/native-build.json').write_text(json.dumps(receipt))
        with patch.object(runner, 'APP', app), patch.object(runner, 'command', return_value=''), patch.object(runner, 'binary_uuids', return_value=self.ids):
            run, manifest = runner.prepare(binary, self.root)
        self.assertEqual((run / 'build/source/md-editor/main.x').read_text(), 'compiled source')
        self.assertEqual(manifest['source_snapshot'], 'verified build-time archive')
        self.assertNotIn('source or package snapshot matching build receipt', manifest['missing'])
        original.write_text('damaged archive')
        with patch.object(runner, 'APP', app), patch.object(runner, 'command', return_value=''), patch.object(runner, 'binary_uuids', return_value=self.ids):
            run, manifest = runner.prepare(binary, self.root)
        self.assertIn('verified build-time source archive', manifest['missing'])

    def test_symbols_must_match_binary_uuid(self):
        binary = self.directory / 'md-editor'
        symbols = Path(str(binary) + '.dSYM')
        dwarf = symbols / 'Contents/Resources/DWARF/md-editor'
        dwarf.parent.mkdir(parents=True)
        dwarf.write_bytes(b'fixture symbols')
        artifact = self.directory / 'artifact'
        artifact.mkdir()
        with patch.object(runner, 'binary_uuids', return_value=['different']):
            self.assertFalse(runner.copy_symbols(binary, artifact, self.ids))
        self.assertFalse((artifact / 'md-editor.dSYM').exists())
        with patch.object(runner, 'binary_uuids', return_value=self.ids):
            self.assertTrue(runner.copy_symbols(binary, artifact, self.ids))
        self.assertEqual((artifact / 'md-editor.dSYM/Contents/Resources/DWARF/md-editor').read_bytes(), b'fixture symbols')

    def test_log_tail_is_bounded(self):
        path = self.directory / 'diagnostics.log'
        path.write_bytes(b'A' * runner.LOG_LIMIT + b'last diagnostic')
        runner.trim_log(path)
        self.assertEqual(path.stat().st_size, runner.LOG_LIMIT)
        self.assertTrue(path.read_bytes().endswith(b'last diagnostic'))

    def test_launch_archive_and_normal_exit(self):
        fixture = self.fixture('exit 0\n')
        status = runner.supervise(fixture, ['not-a-recorded-document-name'], self.root, self.reports, 0)
        self.assertEqual(status, 0)
        directory = next(self.root.glob('run-*'))
        self.assertEqual((directory / 'build/md-editor').read_bytes(), fixture.read_bytes())
        self.assertFalse((directory / 'summary.json').exists())
        self.assertNotIn('not-a-recorded-document-name', (directory / 'manifest.json').read_text())
        self.assertFalse(list((directory / 'build/source').rglob('sample.md')))
        self.assertTrue((directory / 'build/source.patch').exists())

    def test_disposable_signal_crash_collects_incomplete_incident(self):
        fixture = self.fixture('ulimit -c 0\nkill -SEGV $$\n')
        status = runner.supervise(fixture, [], self.root, self.reports, 0)
        self.assertEqual(status, -signal.SIGSEGV)
        directory = next(self.root.glob('missing-*'))
        self.assertTrue((directory / 'summary.json').exists())

    def test_collector_failure_still_runs_child(self):
        proof = self.directory / 'child-ran'
        fixture = self.fixture('printf yes > "$1"\n')
        self.root.write_text('not a directory')
        status = runner.supervise(fixture, [str(proof)], self.root, self.reports, 0)
        self.assertEqual(status, 0)
        self.assertEqual(proof.read_text(), 'yes')

    def test_failure_after_launch_does_not_kill_child(self):
        proof = self.directory / 'child-finished'
        fixture = self.fixture('sleep 0.2\nprintf yes > "$1"\n')
        with patch.object(runner, 'trim_log', side_effect=OSError('fixture collection error')):
            status = runner.supervise(fixture, [str(proof)], self.root, self.reports, 0)
        self.assertEqual(status, 0)
        self.assertEqual(proof.read_text(), 'yes')


if __name__ == '__main__':
    unittest.main()
