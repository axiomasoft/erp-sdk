#!/usr/bin/env python3
"""Use the resolved test runner without pub resolution (Flutter is absent).

This does not stand in for a normal bootstrap or a full Flutter CI run.
Runs packages sequentially to avoid sharing PostgreSQL fixtures concurrently.
"""
import json
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[3]
out = pathlib.Path(__file__).resolve().parent
config = root / '.dart_tool/package_config.json'
packages = json.loads(config.read_text())['packages']
runner = pathlib.Path(next(p['rootUri'][7:] for p in packages if p['name'] == 'test')) / 'bin/test.dart'
results = []
for group in ('contracts', 'packages', 'tools', 'examples'):
    for package in sorted((root / group).glob('*')):
        manifest = package / 'pubspec.yaml'
        if not manifest.is_file() or not (package / 'test').is_dir():
            continue
        name = package.name
        if name in {'axioma_core', 'axioma_ui', 'axioma_router', 'playground_app', 'axioma_lints', 'axioma_lints_fixtures', 'perf'}:
            continue
        if not (name.startswith('axioma_') or name in {'dep_graph_check', 'example_plugin'}):
            continue
        cmd = [sys.executable, str(out / 'run_check.py'), '--name', 'suite-' + name,
               '--cwd', str(package.relative_to(root)), '--', 'dart', '--packages=' + str(config),
               str(runner), '--reporter', 'expanded', '--concurrency', '1']
        result = subprocess.run(cmd, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        meta_path = out / ('suite-' + name + '.json')
        meta = json.loads(meta_path.read_text()) if meta_path.exists() else {'exit_code': result.returncode}
        log = (out / ('suite-' + name + '.log')).read_text(errors='replace')
        summary = log.splitlines()[-1:]
        record = {'package': name, **meta, 'last_line': summary}
        results.append(record)
        (out / 'native-suite.json').write_text(json.dumps(results, ensure_ascii=False, indent=2) + '\n')
        print(name, meta['exit_code'], meta.get('seconds'), summary, flush=True)
sys.exit(1 if any(r['exit_code'] != 0 for r in results) else 0)
