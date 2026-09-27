#!/usr/bin/env python3
"""Verify the 17 independent canonical properties and dev-seed isolation."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[4]
canon = (root / 'plans/erp/01_Data_Model_and_Tax_Engine.md').read_text()
section = canon.split('### 9.2 ')[1].split('### 9.3 ')[0]
properties = re.findall(r'^\| \*\*([^*]+)\*\*', section, re.M)
found = []
for path in (root / 'packages/axioma_tax/test/property').glob('*_test.dart'):
    found += re.findall(r"property\('§9\.2 PT-(\d+) [^']+'", path.read_text())
assert len(properties) == len(found) == 17, (properties, found)
assert sorted(map(int, found)) == list(range(1, 18)), found
lib = root / 'packages/axioma_tax/lib'
# Check every production carrier, including the public barrel and indirect
# helper imports. No production library can reach the demo tree.
for path in lib.rglob('*.dart'):
    if 'dev_seed' in path.parts:
        assert 'не является налоговым контентом' in path.read_text(), path
        continue
    for target in re.findall(r"(?:import|export|part)\s+['\"]([^'\"]+)", path.read_text()):
        assert 'dev_seed' not in target, (path, target)
        if not target.startswith(('package:', 'dart:')):
            assert 'dev_seed' not in (path.parent / target).resolve().parts, (path, target)
for path in (lib / 'src/dev_seed').glob('*'):
    assert 'не является налоговым контентом' in path.read_text(), path
print(f'§9.2 coverage: {len(found)}/{len(properties)}; dev_seed isolation PASS')
