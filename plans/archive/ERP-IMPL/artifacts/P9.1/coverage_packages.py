"""Measure adopted H10 gates on the six critical packages using their real suites."""
from pathlib import Path
import subprocess,json
root=Path(__file__).resolve().parents[4]
out=Path(__file__).resolve().parent
results={}
for name in ('axioma_data','axioma_authz','axioma_tax','axioma_finance','axioma_fiscal','axioma_receipt'):
 package=root/'packages'/name
 coverage=root/'build/p91-coverage'/name
 test=subprocess.run(['dart','test','--coverage='+str(coverage),'--exclude-tags=property','-r','expanded'],cwd=package,capture_output=True,text=True)
 print(test.stdout);print(test.stderr)
 assert test.returncode==0,(name,test.returncode)
 lcov=out/(name+'.lcov')
 formatted=subprocess.run(['dart','run','coverage:format_coverage','--lcov','--in',str(coverage),'--out',str(lcov),'--report-on',str(package/'lib'),'--ignore-files=**/*.g.dart'],cwd=root,capture_output=True,text=True)
 assert formatted.returncode==0,formatted.stderr
 lines=lcov.read_text().splitlines();found=sum(int(s[3:]) for s in lines if s.startswith('LF:'));hit=sum(int(s[3:]) for s in lines if s.startswith('LH:'))
 results[name]={'found':found,'hit':hit,'percent':round(hit*100/found,2),'threshold':90,'pass':hit*100>=found*90}
 print(json.dumps({name:results[name]}),flush=True)
(out/'critical-coverage-results.json').write_text(json.dumps(results,indent=2)+'\n')
assert all(r['pass'] for r in results.values()),results
