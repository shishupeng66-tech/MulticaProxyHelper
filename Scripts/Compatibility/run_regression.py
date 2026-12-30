#!/usr/bin/env python3
"""Run only MPH-owned fixtures with a disposable HOME and no process/network I/O."""
import argparse
import contextlib
import importlib.util
import io
import json
import os
import pathlib
import socket
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[2]


def isolation_guard(event, args):
    if event in ('subprocess.Popen', 'os.system', 'os.posix_spawn', 'os.spawn',
                 'os.kill', 'os.killpg', 'socket.connect', 'socket.bind', 'socket.getaddrinfo'):
        raise RuntimeError('isolation_forbids_processes_or_network')


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--target', type=pathlib.Path, default=ROOT,
                        help='Trusted MPH checkout only; never an upstream Multica checkout')
    parser.add_argument('--output', type=pathlib.Path, default=pathlib.Path('build/compatibility-regression'))
    args = parser.parse_args()
    target = args.target.resolve()
    required = [target/'Tests/Legacy/test_launcher.py', target/'Tests/Legacy/test_recovery.py']
    if not all(path.is_file() for path in required):
        parser.error('target must be an MPH source checkout with its own isolated fixtures')
    sys.dont_write_bytecode = True
    output = args.output.resolve();output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='mph-regression-') as lab:
        # Do not expose GitHub tokens, proxy credentials or production HOME to tests.
        environment = {'HOME': lab, 'TMPDIR': lab, 'TEMP': lab, 'TMP': lab,
                       'PATH': os.defpath, 'LANG': 'en_US.UTF-8',
                       'MPH_TEST_SOURCE_ROOT': str(target), 'MPH_ISOLATION_ACTIVE': '1'}
        with patch.dict(os.environ, environment, clear=True), patch.object(pathlib.Path, 'home', return_value=pathlib.Path(lab)):
            tempfile.tempdir = lab
            sys.addaudithook(isolation_guard)
            suite = unittest.TestSuite()
            loader = unittest.TestLoader()
            for index, path in enumerate(required):
                suite.addTests(loader.loadTestsFromModule(load(path, 'mph_legacy_' + str(index))))
            for index, path in enumerate(sorted((ROOT/'Tests/Compatibility').glob('test_*.py'))):
                suite.addTests(loader.loadTestsFromModule(load(path, 'mph_compat_' + str(index))))
            stream = io.StringIO()
            result = unittest.TextTestRunner(stream=stream, verbosity=1).run(suite)
            report = {'schema': 1, 'tests_run': result.testsRun,
                      'failures': len(result.failures), 'errors': len(result.errors),
                      'skipped': len(result.skipped), 'passed': result.wasSuccessful(),
                      'isolated_home': True, 'process_and_network_audit_guard': True,
                      'production_app_or_settings_access_required': False,
                      'executed_upstream_code': False,
                      'limitations': ['Fixtures do not prove real updater/ShipIt, login, Intel, model calls or atomic idle-stop safety.']}
            (output/'regression.json').write_text(json.dumps(report, indent=2)+'\n')
            (output/'regression.txt').write_text(stream.getvalue())
            print(stream.getvalue(), end='')
            print(json.dumps(report, indent=2))
            return 0 if result.wasSuccessful() else 1

if __name__ == '__main__':
    sys.exit(main())
