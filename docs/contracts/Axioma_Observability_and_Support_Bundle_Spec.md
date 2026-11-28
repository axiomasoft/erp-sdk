# H7/H8 — Observability and support bundle

Version: `it7-observability/1`. Норматив H7 §Signals и H8 §Bundle — этот файл,
детальный канон [12 §2–8](../../plans/erp/12_Observability_SLO.md).
Owner H7: product observability coordinator. Owner H8: product support exporter.
Producer H7: instrumented command/read/fiscal/sync/print paths; consumer: health/UI
и configured sinks. Producer H8: sanitized obs store; consumer: user/support tooling.

## Signals

Audit durable (write/read/AI/content journals), telemetry disposable bounded obs_*,
health reactive — три отдельных класса. Telemetry не authority прав, денег или
фискального результата. Audit хранится/защищается по owning domain policy;
сбой durable audit gate не обходится обещанием telemetry export.

Initiation mint correlation ULID; inherited causal chain сохраняет ID в command,
sync/fiscal/print/KOT/MCP/read PEP. OTLP trace_id — 16 bytes/32 hex, отдельный span_id.
Missing correlation envelope denied. Межпроцессный вход не принимает caller org
или actor за trusted context. Structured event: schema version, event ID, UTC ts,
code/level, correlation, safe typed fields. Heartbeat: pseudonymous installation/
station reference, build/lanes, observedAt, connectivity, backlog depth/oldest age,
print lag, disk status, migration/license state; без имён/credentials/payload.

Collect → sanitize → bounded store → sanitize → export; export failure → backoff,
low-priority evict before error. Business commit не зависит от disposable telemetry.
Standalone opt-in local buffer/explicit upload; local LAN aggregation at authority;
cloud scoped OTLP adapter. DO_NOT_TRACK и one-click stop+purge соблюдаются.
Health healthy/degraded/recovering выводится из current measurements; stale heartbeat
не healthy. SLI security/fiscal derivable из durable audit, а не lost buffer.
SLO/spike targets и alert thresholds не взаимозаменяемы. До SP-28 calibration
ненумерические thresholds только измеряются; включение alert требует configured
sustained window/headroom и runbook, без default «кажется медленно».

Runbook execution: diagnostic по correlation → mitigation H1/H6/regcontent →
verification текущих backlog/receipt/state → escalation owner при unresolved →
post-action receipt. Export recovery не стирает domain audit. RB-RESTORE нормативно
задан [H4](AiResto_Installer_and_Upgrade_Runbook.md#rb-restore).

## Bundle

User-requested → collecting(selected components/time window) → sanitized → sealed
archive → locally available → optionally uploaded. Cancellation/export failure
не выполняет upload; incomplete archive не successful bundle. Exporter проверяет
current scope/PDP, user видит summary до отдельного явного upload. Air-gap допускает
локальный файл. Только allow-list obs_* + safe config metadata + JSON manifest:
bundle/schema version, build/lanes, UTC generation/window, components, entry counts,
entry names/length/digests, redaction policy version и omitted counts.

Все audit-class stores (sys_audit_record, authz_read_audit, ai_action_trace,
regc_apply_log), документы, денежные values, ПДн, raw DB backup, secrets/keys,
exception free-text/locals и пользовательские paths исключены by construction.
Два sanitizer pass: запись и export; неизвестное library event DROP, pattern
redaction только defense-in-depth. Filename/path также allow-listed, не сырой path.
SQLCipher at rest для standalone store, TLS certificate verification при upload.
Bundle не является migration/backup bundle и не восстанавливает данные.

## Acceptance

H7 coordinator: lost exporter не отменяет post, correlation проходит read/write и
sync→fiscal, stale heartbeat degraded. H8 exporter: canary email/name/amount/token
в free-text/stack/path отсутствует и в store, и в archive; unknown library log
отброшен; audit tables отсутствуют; cancellation не upload. Здесь review контрактов,
PII tests и measured SLO product runtime не заявлены.
