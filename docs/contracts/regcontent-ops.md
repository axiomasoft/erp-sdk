# RegContent operations contract

Version: `it7-regcontent-ops/1`. Owner: product regcontent coordinator. Producer:
publisher X1–X8 signed packs; consumers: axioma_regcontent/tax и operator.
Норматив operations — этот файл; cryptographic/apply канон:
[10 §3/§6/§9](../../plans/erp/10_Regulatory_Cloud.md), [01 §4](../../plans/erp/01_Data_Model_and_Tax_Engine.md).

## Receive and apply

Candidate/ParsedPack не VerifiedPack. Received → parsed/compatible → TUF verified
→ dry-run validated → scheduled → applying+golden → committed либо rejected/rollback.
Per (jurisdiction, channel) pinned root и persistent role floors; onboarding новой
страны требует trusted out-of-band bootstrap, root пакета не self-authorizes.
Sequential root chaining проверяет old AND new threshold; timestamp expiry,
snapshot binding, targets hash/version/length, ed25519 и schema/min SDK gates
обязательны до writes. Reject metadata не trusted cache. Stable/urgent lanes
независимы. App/code/license signing keys не content keys.

Apply через supersede, golden и regc_apply_log+TUF state в одной транзакции;
fail/crash → no partial applied state. SQLite idle window вне смены, busy → scheduled
с баннером, не bypass lock. После restart floors восстанавливаются из apply log.
Ошибка уже применённого пакета — supersedes+P7 correction, не delete/rollback history.

## Operations and recovery

Product coordinator диагностирует last apply/channel/entitlement + source health;
publisher owner отвечает за key ceremony/source outage/SLA release. Потеря канала
→ stale banner, сохранить applied packs. Entitlement lapse: прежние data/rules,
read/export и historical replay доступны; новые content updates gated по 10 §8/13
плоскости B, license A остаётся отдельной. Offline freshness advisory: нельзя
обещать криптографически fresh air-gap. Whole DB restore возвращает floor вместе
с log: online publisher reconciliation до новых updates, air-gap предел явно
документирован, не скрытое заявление защиты от local operator.

Root/targets threshold target 2-of-3; bootstrap 1-of-2 допустим только до первого
платящего boxed/on-prem клиента по 10 §6. Компрометация targets → root removes key
+ trusted chain; потеря/компрометация root без безопасного threshold → out-of-band
redistribution publisher'ом. До repair новые packages denied, existing historical
read/replay не трактуются как новый trust grant.
Stable cadence из frozen 10 §9 — 2 недели; urgent out-of-band. SLA delivery thresholds
калибрует publisher SP-23, клиент не выдумывает числовой SLA. Source failure алерт
publisher с runbook, не client PII. X5 actual baseline+expert review нельзя заменить
synthetic fixture.

## Acceptance and actual scope

Coordinator: tampered target/expired metadata/mixed lane → reject без writes;
golden fail → content+state rollback; restart повтор pack не даёт duplicate apply;
restore ограничение видно. RC1–RC3 P7.1: format/parser/service/schema ports есть,
ZIP/TUF/golden/apply end-to-end P7.6; здесь implementation readiness не заявлена.
