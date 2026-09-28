"""Verify the actual terminal, closure outputs, unchanged product and ready next item."""
from pathlib import Path
from datetime import datetime, timezone
import json, hashlib, runpy
from task import (plan_delivery, plan_bundle, plan_item_state, plan_decisions,
                  plan_status, task_contract, plan_evidence)
root=Path(__file__).resolve().parents[4];out=Path(__file__).resolve().parent;plan=root/'plans/ERP-IMPL'
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
baseline=json.loads((out/'baseline.json').read_text())
receipt=json.loads((out/'delivery.json').read_text())
assert plan_delivery.verify_receipt(plan,receipt)
assert receipt['status']=='🟢 Done' and receipt['journal']['result']=='closed-green'
event=json.loads((out/'terminal-event.json').read_text())
journal=(plan/'journal.jsonl').read_bytes().splitlines(keepends=True)
observation=json.loads((out/'write-site-observation.json').read_text())
assert json.loads(journal[-2])==event and json.loads(journal[-1])==observation
assert hashlib.sha256(b''.join(journal[:-2])).hexdigest()==baseline['file_sha256']['plans/ERP-IMPL/journal.jsonl']
fixes=json.loads((out/'fixes.json').read_text())
for entry in fixes['source_fixes']:
 assert sha(root/entry['path'])==entry['after_sha256'],entry['path']
preserved=json.loads((out/'preservation.json').read_text())
for name,original in preserved['preserved_sha256'].items():
 if name!='plans/ERP-IMPL/journal.jsonl':assert sha(root/name)==original,name
plan_item_state.build_states(plan,item_id='P9.1',check=True)
plan_decisions.build_views(plan,check=True)
plan_status.build_status(plan,check=True)
plan_bundle.build(plan,'P9.2',check=True)
assert plan_bundle.producer_readiness(plan,'P9.2')==()
runpy.run_path(str(out/'task_verify.py'))
validation=json.loads((out/'validation.json').read_text())
before=validation['validation_context'];now=task_contract.current_validation_context(plan,'P9.1')
assert all(now[k]==before[k] for k in before if k not in {'tree','head'})
# Reconstruct the exact pre-close native context using the preserved previous
# handoff bytes. All other declared material members retain their validated hash.
members=[]
for name in plan_evidence.material_product_paths(plan,'P9.1'):
 p=root/name
 if p.is_symlink():member={'path':name,'state':'symlink','target':str(p.readlink())}
 elif p.is_file():member={'path':name,'state':'file','sha256':sha(p)}
 else:member={'path':name,'state':'missing'}
 if name=='plans/ERP-IMPL/handoff.md':member['sha256']=baseline['file_sha256'][name]
 members.append(member)
reconstructed=hashlib.sha256(json.dumps(members,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode()).hexdigest()
assert reconstructed==before['tree'], 'Product changed after validation beyond declared handoff output'
result={'schema_version':'p91-post-close-proof/v1','checked_at':datetime.now(timezone.utc).isoformat(),
 'terminal':'closed-green','delivery_verified':True,'successor':'P9.2','successor_ready':True,
 'native_views_fresh':True,'new_lint_errors':[],'foreign_mutations':[],
 'historical_journal_prefix_unchanged':True,'source_fixes_unchanged':True,
 'validation_context_transition':{'before':before,'after':now,'changed_material_member':'plans/ERP-IMPL/handoff.md',
 'pre_close_tree_reconstructed':reconstructed,'reason':'Declared closure output; native terminal delivery binds final handoff bytes.'},
 'closure_sha256':{str(p.relative_to(root)):sha(p) for p in
   (out/'close.py',out/'post_close.py',out/'terminal-event.json',out/'delivery.json',
    out/'finalize.json',out/'checkpoint.json',out/'continuity.json',plan/'handoff.md',
    plan/'phases/P9/P9.1.state.md',plan/'bundles/P9.2.json')}}
(out/'post-close.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
(out/'handoff-final.md').write_bytes((plan/'handoff.md').read_bytes())
print(json.dumps({'terminal':'closed-green','delivery_verified':True,'ready':'P9.2',
 'new_lint_errors':0,'foreign_mutations':[],'context_change':'declared handoff output only'}))
