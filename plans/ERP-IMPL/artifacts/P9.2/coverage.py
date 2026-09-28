"""Bind the reviewer's exact 64 rows to immutable specs and native read evidence."""
from pathlib import Path
import fnmatch
import hashlib
import json
import re

ROOT = Path(__file__).resolve().parents[4]
OUT = Path(__file__).resolve().parent
sha = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()


def expand(pattern):
    match = re.search(r'\{([^{}]+)\}', pattern)
    if not match:
        return [pattern]
    return [p for item in match.group(1).split(',')
            for p in expand(pattern[:match.start()] + item + pattern[match.end():])]


def main():
    mapping = json.loads((OUT / 'coverage-map.json').read_text())['entries']
    response = json.loads((OUT / 'grok-coverage-response.json').read_text())
    proof = json.loads((OUT / 'grok-coverage-proof.json').read_text())
    baseline = json.loads((OUT / 'baseline.json').read_text())['file_sha256']
    rows = {}
    for line in response['result'].splitlines():
        if re.match(r'^\| P[1-8]\.\d+ \|', line):
            columns = [s.strip() for s in re.split(r'(?<!\\)\|', line)[1:-1]]
            assert len(columns) == 5, columns
            assert columns[0] not in rows
            rows[columns[0]] = columns
    assert len(rows) == 64 and set(rows) == {r['item_id'] for r in mapping}
    entries = []
    for item in mapping:
        assert sha(ROOT / item['spec']) == item['spec_sha256']
        declarations = re.findall(r'`([^`]+)`', item['Files'])
        declarations += re.findall(r'`([^`]+)`', rows[item['item_id']][1])
        patterns = [p for value in declarations for token in value.split('·') for p in expand(token.strip())]
        tools = []
        hashes = {}
        for call in proof['provider_tool_calls']:
            name = (call.get('args') or {}).get('path')
            if not name:
                continue
            path = Path(name)
            try:
                relative = str(path.relative_to(ROOT))
            except ValueError:
                continue
            if not any(fnmatch.fnmatchcase(relative, p) or p.startswith(relative.rstrip('/') + '/') for p in patterns):
                continue
            tools.append(call)
            if path.is_file() and relative in baseline:
                hashes[relative] = {'audited_sha256': baseline[relative], 'final_sha256': sha(path)}
        assert tools, 'No native read/search corroboration for ' + item['item_id']
        columns = rows[item['item_id']]
        entries.append({'item_id': item['item_id'], 'spec': item['spec'], 'spec_sha256': item['spec_sha256'],
                        'accepted_spec_intent': item['Intent'], 'primary_raw': columns[1],
                        'reviewer_claim': columns[2], 'static_check': columns[3],
                        'confidence_and_limits': columns[4],
                        'raw_row': next(line for line in response['result'].splitlines() if line.startswith('| ' + item['item_id'] + ' |')),
                        'corroborating_native_tools': tools, 'primary_sha256': hashes,
                        'runtime_acceptance': 'Root binding checks; reviewer performed static review only.'})
    result = {'schema_version': 'p92-independent-coverage/v1', 'model': proof['response_model'],
              'session_id': response['session_id'], 'response_sha256': sha(OUT / 'grok-coverage-response.json'),
              'mapping_sha256': sha(OUT / 'coverage-map.json'), 'entries': entries,
              'limits': 'All original response/coverage defects preserved. Corrected registry is the final independent first-pass coverage. Native operations include offsets/limits; carrier hashes do not assert every line was read.'}
    (OUT / 'coverage.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({'IDs': len(entries), 'provider_read_corroboration': 'PASS', 'spec_hashes': 'PASS'}))


if __name__ == '__main__':
    main()
