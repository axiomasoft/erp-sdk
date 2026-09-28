"""Documentation acceptance checks, not runtime behavior tests."""
from pathlib import Path
import re, json, unicodedata, hashlib
root=Path('docs/contracts')
errors=[]
links=0
for p in root.glob('*.md'):
    if p.name=='finance-ledger.md': continue # existing P7.1 unrelated doc has no links
    for target in re.findall(r'\[[^\]]*\]\(([^)]+)\)',p.read_text()):
        if '://' in target: continue
        file,_,anchor=target.partition('#')
        destination=(p.parent/file) if file else p
        links+=1
        if not destination.is_file():
            errors.append(f'{p.name}: missing {target}');continue
        if anchor:
            headings=re.findall(r'^#+\s+(.+)$',destination.read_text(),re.M)
            anchors=[re.sub(r'[^\w\- ]','',h.lower()).replace(' ','-') for h in headings]
            if anchor not in anchors: errors.append(f'{p.name}: missing anchor {target}')
index=(root/'it7-index.md').read_text()
ids=re.findall(r'^\| ([HP]\d+) \|',index,re.M)
expected=[f'H{i}' for i in range(1,11)]+[f'P{i}' for i in range(1,8)]
if sorted(ids)!=sorted(expected):errors.append(f'coverage IDs mismatch: {ids}')
for p in root.glob('*.md'):
    if p.name in {'finance-ledger.md','app-autoupdate-signing.md','sync-protocol.md','test-perf-strategy.md'}:continue
    if re.search(r'\b(TODO|TBD|FIXME)\b|<placeholder>',p.read_text()):errors.append(f'{p}: unresolved placeholder')
report={'result':'PASS' if not errors else 'FAIL','links_checked':links,'coverage_ids':ids,'errors':errors,
        'scope':'documentation only; Markdown target/anchor existence and 17 unique H/P IDs',
        'files':{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(root.glob('*.md'))}}
print(json.dumps(report,ensure_ascii=False,indent=2))
raise SystemExit(bool(errors))
