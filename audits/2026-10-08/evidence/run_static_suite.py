#!/usr/bin/env python3
"""Analyze native packages on the available Dart toolchain; do not resolve deps."""
import json
import pathlib
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[3]
out = pathlib.Path(__file__).resolve().parent
inventory = json.loads((out / 'inventory.json').read_text())
results = []
for package in inventory['packages']:
    if package['name'] in {'axioma_ui', 'axioma_router', 'axioma_core'}:
        continue
    result = subprocess.run([sys.executable, str(out / 'run_check.py'), '--name',
        'analyze-' + package['name'], '--', 'dart', 'analyze', '--fatal-infos', package['path']],
        cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    meta = json.loads((out / ('analyze-' + package['name'] + '.json')).read_text())
    results.append(meta)
    (out / 'static-suite.json').write_text(json.dumps(results, ensure_ascii=False, indent=2) + '\n')
    print(package['name'], result.returncode, flush=True)
