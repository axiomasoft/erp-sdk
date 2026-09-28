"""Close the admitted repeat using real verification and the standard Task writers."""
from pathlib import Path
from datetime import datetime,timezone
import json,hashlib
from task import task_contract,plan_evidence,plan_bundle,terminal_policy,journal,plan_work,plan_delivery,plan_readiness
root=Path(__file__).resolve().parents[4];plan=root/'plans/ERP-IMPL';out=Path(__file__).resolve().parent
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
checks=json.loads((out/'checks.json').read_text());assert checks['new_lint_errors']==[] and checks['pin_coverage']=='30/30'
assert '"dry_bundle": "PASS"' in (out/'verify.log').read_text()
route=json.loads((out/'route.json').read_text());record=json.loads((out/'repeat-admission.json').read_text())
contract=task_contract.build(plan,'P8.1',actual_route=route,carrier='task:plan-run ERP-IMPL P8.1')
graph=plan_evidence.compile_graph(plan,'P8.1',bundle=plan_bundle.model(plan,'P8.1'),readiness=plan_bundle.producer_readiness(plan,'P8.1'))
context=task_contract.current_validation_context(plan,'P8.1')
receipts=[task_contract.build_validation_receipt(contract,entry['evidence_ref'],exit_code=0,context=context,executed_at=datetime.fromisoformat(checks['checked_at']).strftime('%Y-%m-%dT%H:%M:%SZ')) for entry in contract['done']['public_acceptance']]
evaluation=task_contract.evaluate(contract,evidence_graph=graph,validation_receipts=receipts,validation_context=context)
assert evaluation['pre_mutation']==evaluation['pre_final']=='allow',evaluation
proofs=['checks.json','verify.py','verify.log','sources/manifest.json','sources/package-summary.json','workspace-inventory.json','probe-results.json','isolated-results.json','environment.json','prepare.json','repeat-admission.json','route.json','task-runtime/delivery-0.25.1.json','task-runtime/validate-0.25.1.log']
validation={'schema_version':'P8.1-primary-evidence/v1','verification':'PASS','captured_on':'2026-09-28','primary_source_hashes':checks['source_hashes'],'checks':checks,'proof_hashes':{str((out/name).relative_to(root)):sha(out/name) for name in proofs},'validation_context':context,'validation_receipts':receipts,'write_site':evaluation,'execution_binding':{entry['evidence_ref']:{'declared_clause':entry['check'],'mechanism':'Native Python predicate checks in verify.py; compiled prose is not executed as a shell command.','execution_log':'plans/ERP-IMPL/artifacts/P8.1-repeat-2026-09-28/verify.log','exit_code':0} for entry in contract['done']['public_acceptance']}}
(out/'contract.json').write_text(json.dumps(contract,ensure_ascii=False,indent=2)+'\n');(out/'evidence-graph.json').write_text(json.dumps(graph,ensure_ascii=False,indent=2)+'\n');(out/'validation.json').write_text(json.dumps(validation,ensure_ascii=False,indent=2)+'\n')
assert task_contract.current_validation_context(plan,'P8.1')==context
terminal=terminal_policy.build_decision(plan,'P8.1',result='closed-green',validation=[{'carrier':entry['check'],'status':'green','evidence_ids':['plans/ERP-IMPL/artifacts/P8.1-repeat-2026-09-28/validation.json','plans/ERP-IMPL/artifacts/P8.1-repeat-2026-09-28/verify.log']} for entry in contract['done']['public_acceptance']])
event=journal.new_entry(plan_id='ERP-IMPL',item_id='P8.1',command='plan-run',actor='gpt-6-sol/high',result='closed-green',session_id=record['session_id'],run_id=record['run_id'],attempt=record['attempt'],decision=terminal,note='Повтор D75: фактура 2026-09-28, 30 pins, primary evidence и D76. История P8/2026-07-27 сохранена. Task 0.25.1. write-site: pre_mutation: allow · pre_final: allow')
journal.append(plan,event);(out/'terminal-event.json').write_text(json.dumps(event,ensure_ascii=False,indent=2)+'\n')
(plan/'handoff.md').write_text('''# HANDOFF — 2026-09-28 — after P8.1

**Sources of truth:** decisions/D73-p81-repeat-admission.md, decisions/D74-p81-runtime-repeat-scope.md, decisions/D75-p81-exact-repeat-grant.md, decisions/D76-p81-current-compatibility-findings.md, findings/RAG-P8-stack-recheck-2026-09-28.md, artifacts/P8.1-repeat-2026-09-28/validation.json, artifacts/P8.1-repeat-2026-09-28/terminal-event.json.

**Next:** terminal: план закрыт в принятом scope; отдельный повтор P8.1 завершён.

| Параметр | Значение |
|:--|:--|
| Batch | — |
| Model | gpt-6-sol |
| Thinking | high |
| Context | continue-root |
| Суть | Разрешённый повтор завершён; дополнительных исполнений в scope нет. |

**Done:** N1 исправлен; новый finish frontier/high и независимый design audit frontier/xhigh GREEN для fingerprint 72fc8ca30472319b9712cf6d4765cf86fb81c86884754f7ec38111615b3e6389. Owning Task repeat admission исправлен и доставлен штатно; 1236 tests PASS, projections no-op. P8.1 attempt 2 завершён closed-green: 30 published pins, primary sources с SHA-256, dry bundle PASS, только пять исторических D72 lint diagnostics. write-site: pre_mutation: allow · pre_final: allow

**Remaining:** В разрешённом scope нет. Числовые нижние bounds сохраняют существующие published pins; major upgrades и remedy новых incompatibilities не выполнялись. D76 proposed — отдельный будущий продуктовый/toolchain scope: analyzer 12.1.0 против drift_dev >=13, Freezed declaration против D39, ограничение локального Flutter baseline.

**Open risks:** OQ-3 ключевая политика и миграция; eligibility/redistribution Syncfusion конкретных участников не принималась; OTel SIG создан, donation SDK открыт. Внешние P7.4–P7.8 product/publisher/hardware/platform outcomes deferred/unaccepted по D64/D68/D70/D71, без новых evidence claims. Документальная пересверка не принимает текущий ERP workspace/build или повторные P1.6 fixture tests.

**Workspace:** 1024 защищённых продуктовых/docs/canon/config/history файлов и исходный journal prefix сохранены. ERP dirty changes не коммитились. Owning Task source — scoped commit aa7aea5e; native plugin add 0.25.1, cache/source SHA matched. Чужой roadmap в owning repo сохранён. Historical P8 phase, P8.2–P8.6, первый run P8.1 и отчёт 2026-07-27 не переписаны.
''')
result=plan_work.finalize(plan,'P8.1');assert plan_delivery.verify_receipt(plan,result['receipt'])
(out/'finalize.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
(out/'delivery.json').write_text(json.dumps(result['receipt'],ensure_ascii=False,indent=2)+'\n')
assert task_contract.current_validation_context(plan,'P8.1')==context
assert plan_readiness.design_gate(plan)['allowed']
print(json.dumps({'terminal':result['terminal'],'next_exact':result['receipt']['next_exact'],'verified_delivery':True,'write_site':evaluation},ensure_ascii=False))
