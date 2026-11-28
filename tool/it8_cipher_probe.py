#!/usr/bin/env python3
"""Test unchanged data sources with a separate SQLCipher native-assets profile."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parent.parent
    evidence = root / 'build/it8-cipher-probe'
    evidence.mkdir(parents=True, exist_ok=True)
    ignored = shutil.ignore_patterns('.dart_tool', 'build', '*.log', '.git')
    with tempfile.TemporaryDirectory(prefix='erp-p74-cipher-') as temporary:
        probe = Path(temporary)
        for directory in ('contracts', 'tools', 'examples'):
            shutil.copytree(root / directory, probe / directory, ignore=ignored)
        for package in (root / 'packages').glob('axioma_*'):
            shutil.copytree(package, probe / 'packages' / package.name, ignore=ignored)
        for name in ('pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml'):
            shutil.copyfile(root / name, probe / name)
        manifest = probe / 'pubspec.yaml'
        manifest.write_text(manifest.read_text() +
            '\nhooks:\n  user_defines:\n    sqlite3:\n      source: sqlcipher\n')
        owner = Path('packages/axioma_data/lib/src/telemetry/ring_buffer.dart')
        digest = hashlib.sha256((root / owner).read_bytes()).hexdigest()
        assert hashlib.sha256((probe / owner).read_bytes()).hexdigest() == digest
        with (evidence / 'cipher-pub-get.log').open('w') as log:
            subprocess.run(['flutter', 'pub', 'get', '--enforce-lockfile'], cwd=probe,
                           check=True, stdout=log, stderr=subprocess.STDOUT)
        environment = {**os.environ, 'AXIOMA_CIPHER_TEST': '1'}
        with (evidence / 'cipher-test.log').open('w') as log:
            subprocess.run(['dart', 'test', 'test/telemetry/cipher_test.dart'],
                           cwd=probe / 'packages/axioma_data', env=environment,
                           check=True, stdout=log, stderr=subprocess.STDOUT)
        (evidence / 'cipher-probe.json').write_text(json.dumps({
            'status': 'passed', 'backend': 'sqlite3 hook source=sqlcipher',
            'ownerSourceSha256': digest, 'mainWorkspaceModified': False,
            'checks': ['encrypted file persistence', 'wrong-key rejection without deletion',
                       'correct-key recovery'],
        }, indent=2) + '\n')


if __name__ == '__main__':
    main()
