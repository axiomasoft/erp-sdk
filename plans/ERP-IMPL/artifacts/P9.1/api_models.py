import subprocess,json,pathlib,difflib
root=pathlib.Path.cwd();out=root/'plans/ERP-IMPL/artifacts/P9.1'
def norm(v):
 if isinstance(v,dict):return {k:norm(x) for k,x in sorted(v.items()) if k!='packagePath'}
 if isinstance(v,list):return [norm(x) for x in v]
 return v
for name in ['axioma_contracts','axioma_module_api','axioma_dev_runtime','axioma_cli','axioma_dev_sdk']:
 target=out/f'{name}-extracted.json'
 p=subprocess.run(['dart','pub','global','run','dart_apitool:main','extract','--input',str(root/'contracts'/name),'--output',str(target),'--no-analyze-platform-constraints'],capture_output=True,text=True)
 if p.returncode:raise SystemExit(p.stderr)
 before=(root/'tools/api_baselines'/f'{name}-0.1.0.json').read_text();after=json.dumps(norm(json.loads(target.read_text())),ensure_ascii=False,indent=2)+'\n';target.write_text(after)
 diff=''.join(difflib.unified_diff(before.splitlines(True),after.splitlines(True),fromfile='baseline',tofile='extracted'))
 (out/f'{name}-api.diff').write_text(diff);print(name+': '+str(len(diff))+' diff bytes');print(diff[:1800])
