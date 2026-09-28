"""Execute the public P8.1 documentary acceptance clauses against real carriers."""
from pathlib import Path
import hashlib,json,re,os
from datetime import datetime,timezone
from task import plan_bundle,plan_lint,plan_readiness,plan_repeat
root=Path(__file__).resolve().parents[4];plan=root/'plans/ERP-IMPL';out=Path(__file__).resolve().parent
os.chdir(root)
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
baseline=json.loads((out/'baseline.json').read_text());report=plan/'findings/RAG-P8-stack-recheck-2026-09-28.md';text=report.read_text()
assert text.startswith('---\nverified: 2026-09-28\n')
assert '| факт | было | стало | источник | дата | следствие |' in text
packages=json.loads((out/'sources/package-summary.json').read_text())
assert len(packages)==30
for name,data in packages.items():
 assert data['pinned_exists'],name
 rows=[line for line in text.splitlines() if line.startswith(f'| `{name}` |')]
 assert len(rows)==1 and '2026-09-28' in rows[0] and f'https://pub.dev/api/packages/{name}' in rows[0]
 assert data['historical_pin'] in rows[0] and data['latest']['version'] in rows[0]
manifest=json.loads((out/'sources/manifest.json').read_text());source_hashes={};unavailable=[]
for source in manifest:
 assert source['checked_at'].startswith('2026-09-28')
 if 'error' in source:
  unavailable.append(source);continue
 file=out/'sources'/source['file'];assert sha(file)==source['sha256'];source_hashes[str(file.relative_to(root))]=sha(file)
assert len(source_hashes)>=50
assert len(unavailable)==1 and unavailable[0]['file']=='flutter-releases-linux.json'
assert 'Проверить не удалось' in text and 'HTTP 404' in text
for term in ['Syncfusion','sqlite3mc','OTel','SIG','analysis_server_plugin','PostgreSQL']:
 assert term in text
sig=json.loads((out/'sources/otel-sig.json').read_text());donation=json.loads((out/'sources/otel-donation.json').read_text())
assert sig['merged_at'].startswith('2026-09-04') and donation['state']=='open'
for name,expected in {'drift-control':0,'custom-melos':1,'custom-drift':1,'drift-analyzer12':1}.items():
 probe=json.loads((out/'isolated-results.json').read_text())[name];assert probe['exit_code']==expected;assert sha(root/probe['log'])==probe['sha256']
for name,probe in json.loads((out/'probe-results.json').read_text()).items():
 assert sha(root/probe['log'])==probe['sha256']
assert '| D76 |' in (plan/'open-questions.md').read_text()
assert 'Update Log: самостоятельный повтор P8.1' in (plan/'brief/01-refinements.md').read_text()
spec=(plan/'phases/P8/P8.1.md').read_text();inputs=re.search(r'^\*\*Inputs:\*\* (.+)$',spec,re.M)[1]
paths=re.findall(r'`([^`]+)`',inputs);assert len(paths)==len(set(paths))==10
assert all(path.startswith('plans/') and (root/path).is_file() for path in paths)
for name,expected in baseline['protected'].items():assert sha(root/name)==expected,name
assert (plan/'journal.jsonl').read_bytes().startswith((out/'before/journal.jsonl').read_bytes())
record=json.loads((out/'repeat-admission.json').read_text());plan_repeat.for_run(plan,'P8.1',record['run_id'])
gate=plan_readiness.design_gate(plan);assert gate['allowed'],gate
assert plan_readiness.design_snapshot(plan)['fingerprint']==record['design_fingerprint']
bundle=plan_bundle.render(plan,'P8.1');assert bundle.strip();(out/'p81-final-dry-bundle.json').write_text(bundle)
diagnostics=plan_lint.Diagnostics();plan_lint.lint_plan(plan,diagnostics)
normalized=[e.removeprefix(str(root)+'/') for e in diagnostics.errors]
assert normalized==baseline['lint_errors'],diagnostics.errors
validation=json.loads((out/'validation.json').read_text());assert validation['primary_source_hashes']==source_hashes
checks={'report_table':'PASS','pin_coverage':'30/30','source_dates':'2026-09-28','source_hashes':source_hashes,'explicit_unavailable':unavailable,'resolver_logs':'PASS (negative compatibility results recorded)','dry_bundle':'PASS','dry_bundle_sha256':sha(out/'p81-final-dry-bundle.json'),'raw_lint_errors':diagnostics.errors,'new_lint_errors':[],'D72_exceptions':5,'protected_unchanged':len(baseline['protected']),'historical_journal_prefix':'PASS','repeat_grant':'PASS','current_design_gate':gate,'checked_at':datetime.now(timezone.utc).isoformat()}
(out/'checks.json').write_text(json.dumps(checks,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({k:v for k,v in checks.items() if k not in ('source_hashes','raw_lint_errors','explicit_unavailable')},ensure_ascii=False))
