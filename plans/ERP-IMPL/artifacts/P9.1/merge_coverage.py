"""Merge all real consumer profiles before reporting each package denominator."""
from pathlib import Path
import subprocess,json,hashlib,tempfile,shutil
root=Path(__file__).resolve().parents[4];out=Path(__file__).resolve().parent
# Only completed passing test runs contribute. The initial six-package run
# exited nonzero on its coverage assertion, after every test suite passed.
profiles=['axioma_data','axioma_authz','axioma_tax','axioma_finance','axioma_fiscal','axioma_receipt','authz-control-plane','finance-fx-policy','fiscal-native-boundary-green']
collection=Path(tempfile.mkdtemp(prefix='p91-passing-coverage-'))
manifest={}
for profile in profiles:
 for source in (root/'build/p91-coverage'/profile).rglob('*.json'):
  destination=collection/profile/source.relative_to(root/'build/p91-coverage'/profile)
  destination.parent.mkdir(parents=True,exist_ok=True)
  shutil.copyfile(source,destination)
  manifest[str(source.relative_to(root))]=hashlib.sha256(source.read_bytes()).hexdigest()
(out/'coverage-profiles.json').write_text(json.dumps({'profiles':profiles,'sha256':manifest},indent=2)+'\n')
results={}
for name in ('axioma_data','axioma_authz','axioma_tax','axioma_finance','axioma_fiscal','axioma_receipt'):
 lcov=out/(name+'-merged.lcov')
 formatted=subprocess.run(['dart','run','coverage:format_coverage','--lcov','--in',str(collection),'--out',str(lcov),'--report-on',str(root/'packages'/name/'lib'),'--ignore-files=**/*.g.dart'],cwd=root,capture_output=True,text=True)
 assert formatted.returncode==0,formatted.stderr
 lines=lcov.read_text().splitlines();found=sum(int(s[3:]) for s in lines if s.startswith('LF:'));hit=sum(int(s[3:]) for s in lines if s.startswith('LH:'))
 results[name]={'found':found,'hit':hit,'percent':round(hit*100/found,2),'threshold':90,'pass':hit*100>=found*90}
 print(json.dumps({name:results[name]}),flush=True)
(out/'critical-coverage-merged.json').write_text(json.dumps(results,indent=2)+'\n')
shutil.rmtree(collection)
assert all(r['pass'] for r in results.values()),results
