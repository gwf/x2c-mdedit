#!/usr/bin/env python3
"""Run native clipboard regressions, preserving existing pasteboard formats."""
import os
from pathlib import Path
import runpy
import sys

APP = Path(__file__).resolve().parents[1]
if sys.platform != 'darwin':
    raise SystemExit('Native Cocoa clipboard checks require macOS.')
os.environ.setdefault('X2C_CACHE_DIR', str(APP / 'builds/clipboard-cache'))
module = runpy.run_path(str(APP / 'build-public.py'), run_name='build_public')
module['run'](['make', '-C', module['EDITOR_PACKAGE'], 'build',
               f'X2C={module["X2C"]}', f'PACKAGE_DIR={module["PACKAGES"]}',
               f'CUI_INCLUDE={module["INCLUDE"]}'], APP / 'builds/clipboard-package.log')
obj = APP / 'builds/clipboard-native-test.o'
module['run'](['cc', '-g', '-fobjc-arc', '-c', APP / 'tests/clipboard-native-test.m', '-o', obj],
              APP / 'builds/clipboard-cocoa-build.log')
module['native']('clipboard-native-tests', ['tests/clipboard-native-tests.x', *module['COMMON'], obj])
module['run']([APP / 'builds/clipboard-native-tests'], APP / 'builds/clipboard-native-check.log')
print('Native clipboard: 10 cross-process Copy/Cut paths, both views, repeated Paste, clipboard unchanged.')
