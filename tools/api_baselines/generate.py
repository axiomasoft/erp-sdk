#!/usr/bin/env python3
"""Refresh reviewed public API models using the separately pinned dart_apitool.

Run only after reviewing contract compatibility. No upload or baseline promotion
is implicit in api-check. Product trains require separately supplied baselines.
"""
import hashlib
import json
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = pathlib.Path(__file__).resolve().parent
PACKAGES = [
    'axioma_contracts',
    'axioma_ir',
    'axioma_query_dsl',
    'axioma_module_api',
    'axioma_dev_runtime',
    'axioma_cli',
    'axioma_dev_mcp',
    'axioma_dev_sdk',
]


def normalize(value):
    if isinstance(value, dict):
        return {key: normalize(item) for key, item in sorted(value.items()) if key != 'packagePath'}
    if isinstance(value, list):
        return [normalize(item) for item in value]
    return value


index = {'schema_version': 'axioma-api-baselines/v1', 'host': '0.1.0', 'tool': 'dart_apitool/0.23.2', 'packages': {}}
with tempfile.TemporaryDirectory() as scratch:
    subprocess.run([
        'dart', str(ROOT / 'contracts/axioma_cli/lib/src/api_extractor.dart'),
        str(ROOT / 'contracts'), str(ROOT / '.dart_tool/package_config.json'),
        scratch, *PACKAGES,
    ], check=True)
    for package in PACKAGES:
        target = OUT / f'{package}-0.1.0.json'
        model = json.loads((pathlib.Path(scratch) / f'{package}.json').read_text())
        target.write_text(json.dumps(normalize(model), ensure_ascii=False, indent=2) + '\n')
        index['packages'][package] = {'path': target.name, 'sha256': hashlib.sha256(target.read_bytes()).hexdigest()}
        print(f'Extracted {package}', flush=True)
(OUT / 'index.json').write_text(json.dumps(index, indent=2) + '\n')
