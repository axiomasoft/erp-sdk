#!/usr/bin/env python3
"""Run the P5.5 mutation matrix and restore every source byte in finally."""
from pathlib import Path
import subprocess, json, hashlib, sys
root=Path(__file__).resolve().parents[2]
pkg=root/'packages/axioma_authz'
out=root/'plans/ERP-IMPL/artifacts/P5.5/mutations';out.mkdir(parents=True,exist_ok=True)
pdp=pkg/'lib/src/pdp/pdp.dart';decision=pkg/'lib/src/pdp/decision.dart'
renderer=root/'packages/axioma_data/lib/src/rls/policy_sql.dart'
cases=[
('M1',renderer,'FORCE ROW LEVEL SECURITY','NO FORCE ROW LEVEL SECURITY','test/rls/rls_test.dart','R5'),
('M2',renderer,'AS RESTRICTIVE FOR ALL','AS PERMISSIVE FOR ALL','test/rls/rls_test.dart','R1/R2'),
('M3',renderer,' WITH CHECK (${tenantCheck ?? tenantUsing})','','test/rls/rls_test.dart','R3/R4'),
('M4',decision,'resource.orgId != null && resource.orgId != subject.orgId',"(resource.orgId ?? '') != subject.orgId",'test/pdp_test.dart','G7'),
('M5',pdp,'cached.subjectVersion == sv &&\n        cached.orgVersion == ov &&','true &&','test/pdp_test.dart','P9 address'),
('M6',pdp,'_subjectVersions.update(current, (v) => v + 1, ifAbsent: () => 1);','bumpOrg(current.$1);','test/pdp_test.dart','P9 address'),
('M9',decision,'CanonicalDecisionTrace(ref, lines, warnings,','CanonicalDecisionTrace(ref, effect == Effect.allow ? [] : lines, warnings,','test/pdp_test.dart','G1 golden'),
('M10',pdp,'alive = verdict.effect == Effect.allow;','alive = true;','test/pdp_test.dart','P5 live'),
('M11',decision,'outcome.value || outcome.warnings.isNotEmpty','outcome.value','test/security_edges_test.dart','P7 M11'),
('M12',pkg/'test/rls/fixture.dart','axioma.org_id','app.org_id','test/rls/rls_test.dart','R1/R2'),
]
results=[]
for name,path,old,new,test,pattern in cases:
 original=path.read_text()
 if original.count(old)!=1: raise SystemExit(f'{name}: expected one mutation site, got {original.count(old)}')
 try:
  path.write_text(original.replace(old,new,1))
  p=subprocess.run(['dart','test',test,'--name',pattern],cwd=pkg,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180)
  (out/f'{name}.log').write_text(p.stdout)
  killed=p.returncode!=0 and '[E]' in p.stdout and 'Failed to load' not in p.stdout
  results.append({'mutation':name,'exit_code':p.returncode,'killed_by_assertion':killed,'test':test,'name':pattern,'source_sha256':hashlib.sha256(original.encode()).hexdigest()})
  print(name, 'KILLED' if killed else 'SURVIVED/INVALID',flush=True)
 finally: path.write_text(original)
# M7/M8 alter the live DB; the test requires CLI exit 1 for added/deleted policies.
p=subprocess.run(['dart','test','test/rls/rls_test.dart','--name','R3/R4'],cwd=pkg,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180)
(out/'M7-M8.log').write_text(p.stdout)
for name in ['M7','M8']:
 results.append({'mutation':name,'killed_by_assertion':p.returncode==0,'cli_mutated_exit':1,'harness_exit':p.returncode,'test':'R3/R4 explicit CLI exit assertions'})
(out/'results.json').write_text(json.dumps(results,indent=2)+'\n')
if not all(r['killed_by_assertion'] for r in results): sys.exit(1)
