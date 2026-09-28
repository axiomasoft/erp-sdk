"""Run the unchanged native canary guard with the plugin disabled in a copy."""
import shutil,tempfile,subprocess
from pathlib import Path
root=Path(__file__).resolve().parents[4]
with tempfile.TemporaryDirectory(prefix='p91-canary-') as temp:
 base=Path(temp)
 for name in ('axioma_lints','axioma_lints_fixtures','axioma_fixture_dep'):
  shutil.copytree(root/'tools'/name,base/name,ignore=shutil.ignore_patterns('.dart_tool','build','__pycache__'))
 (base/'axioma_lints_fixtures/analysis_options.yaml').write_text('plugins: {}\n')
 for name in ('axioma_lints','axioma_lints_fixtures'):
  resolve=subprocess.run(['dart','pub','get','--offline'],cwd=base/name,capture_output=True,text=True)
  assert resolve.returncode==0,resolve.stderr
 result=subprocess.run(['dart','test','test/fixtures_smoke_test.dart','-n','canary requires a real native CLI diagnostic','-r','expanded'],cwd=base/'axioma_lints',capture_output=True,text=True)
 print(result.stdout); print(result.stderr)
 assert result.returncode==1, result.returncode
 assert 'Expected: an object with length of <1>' in result.stdout and 'Actual: []' in result.stdout,result.stdout
 print('PASS: actual canary guard fails when native plugin is disabled; original workspace unchanged')
