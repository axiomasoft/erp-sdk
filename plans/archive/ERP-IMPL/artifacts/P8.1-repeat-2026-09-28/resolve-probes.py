"""Resolve current workspace dependencies in isolated copies; no product writes."""
from pathlib import Path
import json, subprocess, shutil, yaml, hashlib, os
root=Path(__file__).resolve().parents[4]
out=Path(__file__).resolve().parent
summary=json.loads((out/'sources/package-summary.json').read_text())
repo_root=yaml.safe_load((root/'pubspec.yaml').read_text())
# Copy only pubspec declarations, preserving workspace/path relationships.
source_files=[p for p in root.rglob('pubspec.yaml') if not any(x in p.relative_to(root).parts for x in ['.dart_tool','build','.git','artifacts'])]
probes={'baseline':{},'custom-only':{'custom_lint':'^'+summary['custom_lint']['latest']['version']},'drift-only':{'drift_dev':'^'+summary['drift_dev']['latest']['version']},'combined':{'custom_lint':'^'+summary['custom_lint']['latest']['version'],'drift_dev':'^'+summary['drift_dev']['latest']['version']}}
results={}
env=dict(os.environ)
for name, deps in probes.items():
 target=out/'probes'/name;target.mkdir(parents=True,exist_ok=True)
 for p in source_files:
  dest=target/p.relative_to(root);dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(p,dest)
 config=dict(repo_root);config['workspace']=[*config['workspace'],'gate_probe']
 (target/'pubspec.yaml').write_text(yaml.safe_dump(config,sort_keys=False))
 (target/'gate_probe').mkdir(exist_ok=True)
 (target/'gate_probe/pubspec.yaml').write_text(yaml.safe_dump({'name':'p81_gate_probe','publish_to':'none','environment':{'sdk':repo_root['environment']['sdk']},'resolution':'workspace','dev_dependencies':deps},sort_keys=False))
 shutil.copyfile(root/'pubspec.lock',target/'pubspec.lock')
 cmd=['dart','pub','get','--dry-run']
 r=subprocess.run(cmd,cwd=target,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=150,env=env)
 log=out/f'probe-{name}.log';log.write_text(r.stdout)
 results[name]={'command':'dart pub get --dry-run','cwd':str(target.relative_to(root)),'deps':deps,'flutter_root':env.get('FLUTTER_ROOT'),'dart_version':'3.13.4','exit_code':r.returncode,'log':str(log.relative_to(root)),'sha256':hashlib.sha256(log.read_bytes()).hexdigest()}
 print(name,r.returncode,flush=True)
(out/'probe-results.json').write_text(json.dumps(results,ensure_ascii=False,indent=2)+'\n')
