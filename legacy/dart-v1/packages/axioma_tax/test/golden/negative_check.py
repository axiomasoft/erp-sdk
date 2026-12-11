#!/usr/bin/env python3
"""Prove the real golden runner rejects both amount and trace corruption."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
source = Path('test/golden/illustrative.cases.jsonl')
rows = [json.loads(l) for l in source.read_text().splitlines() if not l.startswith('#')]
for field in ('total_tax_minor', 'trace_hash'):
    original = rows[0]['expected'][field]
    rows[0]['expected'][field] = original + 1 if isinstance(original, int) else '0' * 64
    with tempfile.NamedTemporaryFile(mode='w', suffix='.jsonl') as fixture:
        fixture.write('\n'.join(json.dumps(r) for r in rows) + '\n')
        fixture.flush()
        for dialect in ('sqlite', 'postgres'):
            result = subprocess.run(['dart', 'test', 'test/golden/golden_tax_test.dart', '-r', 'expanded'], env={**os.environ, 'DIALECT': dialect, 'AXIOMA_GOLDEN_CASES': fixture.name}, capture_output=True, text=True)
            assert result.returncode != 0, (field, dialect, 'corruption accepted')
            assert 'vat-old' in result.stdout and 'amounts AND trace hash' in result.stdout, result.stdout + result.stderr
            print(f'{dialect}: corrupt {field} rejected by golden assertion')
    rows[0]['expected'][field] = original
