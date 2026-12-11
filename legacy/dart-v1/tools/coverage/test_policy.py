import json
import pathlib
import subprocess
import tempfile
import unittest
from urllib.parse import urljoin

import check


class PolicyTest(unittest.TestCase):
    def test_union_does_not_double_denominator_and_retains_zero_hits(self):
        with tempfile.TemporaryDirectory() as directory:
            base = pathlib.Path(directory)
            (base / 'lib').mkdir()
            (base / 'lib/a.dart').write_text('int f() => 1;')
            path = base / 'coverage.lcov'
            path.write_text('SF:lib/a.dart\nDA:1,1\nDA:2,0\nend_of_record\n'
                            'SF:lib/a.dart\nDA:1,2\nDA:3,0\nend_of_record\n')
            report = check.summarize({'pkg': dict(path=base, threshold=80)},
                                     check.read_lcov(path, base))['pkg']
            self.assertEqual((report['hit'], report['found']), (1, 3))
            self.assertFalse(report['passed'])

    def test_empty_artifact_cannot_pass_functional_package(self):
        with tempfile.TemporaryDirectory() as directory:
            base = pathlib.Path(directory)
            (base / 'lib').mkdir()
            (base / 'lib/a.dart').write_text('int f() => 1;')
            self.assertFalse(check.summarize({'pkg': dict(path=base, threshold=80)}, {})['pkg']['passed'])
            (base / 'lib/a.dart').write_text("/// Only an export.\nlibrary; export 'package:x/x.dart';")
            self.assertTrue(check.summarize({'pkg': dict(path=base, threshold=80)}, {})['pkg']['export_only'])

    def test_all_sdk_packages_and_critical_thresholds(self):
        catalog = check.packages()
        self.assertEqual(len(catalog), 21)
        self.assertEqual({n for n, p in catalog.items() if p['threshold'] == 90},
                         {'axioma_' + n for n in check.CRITICAL})

    def test_real_vm_counts_never_called_import(self):
        """Regression for forceCompile + loader; a hit-only LCOV cannot pass."""
        with tempfile.TemporaryDirectory() as directory:
            base = pathlib.Path(directory)
            (base / 'lib').mkdir()
            (base / 'test').mkdir()
            (base / '.dart_tool').mkdir()
            source = (check.ROOT / '.dart_tool/package_config.json')
            config = json.loads(source.read_text())
            for p in config['packages']:
                p['rootUri'] = urljoin(source.as_uri(), p['rootUri'])
            config['packages'].append(dict(name='coverage_probe', rootUri=base.as_uri() + '/',
                                            packageUri='lib/', languageVersion='3.13'))
            spec = base / '.dart_tool/package_config.json'
            spec.write_text(json.dumps(config))
            (base / 'pubspec.yaml').write_text('name: coverage_probe\nenvironment:\n  sdk: ^3.13.0\n')
            (base / 'lib/never_called.dart').write_text(
                'int neverCalled(int value) {\n  final next = value + 1;\n  return next * 2;\n}\n')
            (base / 'test/load_test.dart').write_text(
                "import 'package:test/test.dart';\n"
                "import 'package:coverage_probe/never_called.dart';\n"
                "void main() { test('load only', () { expect(true, isTrue); }); }\n")
            result = subprocess.run([*check.executable(spec, 'test', 'bin/test.dart'),
                'test/load_test.dart', '--coverage=raw', '--coverage-package=coverage_probe'],
                cwd=base, capture_output=True, text=True, timeout=60)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            rows = [entry for p in (base / 'raw').rglob('*.json')
                    for entry in json.loads(p.read_text())['coverage']
                    if entry['source'] == 'package:coverage_probe/never_called.dart']
            self.assertTrue(rows, 'Unused library absent from denominator')
            self.assertGreaterEqual(len(rows[0]['hits']), 4)
            self.assertTrue(all(n == 0 for n in rows[0]['hits'][1::2]))


if __name__ == '__main__':
    unittest.main()
