# Подготовка отдельного повторного P8.1 — D73

Владелец явно разрешил normalization, штатные finish/design audit на предписанных
маршрутах и затем P8.1. N1 нормализован в item spec; n1-validation.json:
dry bundle PASS, raw lint 5 исторических исключений D72, новых ошибок 0.
Baseline protected hashes/journal/spec/handoff сохранены в этом каталоге.

Скоуп finish: текущий authored fingerprint после N1; не менять принятые specs
прочих items, канон, продукт или исторический результат P8. Использовать точный
D72 compatibility wrapper только после его hash/evidence checks; при необходимости
скопировать `artifacts/finish-D72/finalize.py` в отдельный
`artifacts/finish-P81-repeat-2026-09-28/finalize.py` и вызывать с установленным
Task root. Wrapper пишет evidence рядом с собой; старый D72 evidence не трогать.
Он должен понижать ровно прежние пять diagnostics, никаких новых.
Далее handoff = task:plan-audit ERP-IMPL design. Не выполнять пересверку в finish.

Скоуп design audit: самостоятельный review нового fingerprint на frontier/xhigh;
проверить N1 normalization/dry bundle, D73 отдельный run без phase re-entry,
64 contracts/49 logical admission slots, D72 прежние evidence hashes и preserved
SDK/external boundaries. Не переносить старый GREEN; record свой audit-green
на точный fingerprint только после checks. Не менять продукт, specs или D72
historical reports. Evidence в artifacts/design-audit-P81-repeat-2026-09-28/;
report findings/2026-09-28-design-audit-P81-repeat.md. После GREEN handoff
`task:plan-run ERP-IMPL P8.1`; не выполнять его из audit.

Родительская сессия implementation/high затем capture provider route,
`plan-work.py prepare --command plan-run` → отдельный durable run attempt=2,
primary-source recheck → новый dated report и evidence → terminal event/finalize.
Исторический RAG-P8-stack-recheck.md и journal prefix неизменны.
