---
id: D72
status: accepted
date: 2026-09-28
item: finish
items: [finish, P7.1, P7.4, P7.5, P7.7, P7.8]
supersedes: []
superseded_by: null
---

# D72 — finish после SDK scope D70/D71

**Actor:** executor technical reconciliation в рамках явного запроса владельца
`$ task:plan-design ERP-IMPL finish`. Новых owner grants эта запись не создаёт.

## Решение

Свести plan/roadmap/P7 context, supporting dossier и handoff с уже принятыми
D67/D68/D70/D71. Все SDK items терминальны; product/publisher/hardware/platform
acceptance остаётся deferred/unaccepted. P7.7 SDK зависит от SDK P7.4/P7.6,
P7.8 SDK — от SDK P7.7. Actual product builds и donor receipts сохраняются
условиями соответствующей внешней приёмки. Реестр 49 admissions/64 items,
маршруты и группы не меняются. Следующий шаг — один design audit нового
fingerprint; старый GREEN не переиспользуется как новый admission.

Исходный запрос на повтор P8.1 сохранён; этот finish не проверяет внешние
факты и не переоткрывает terminal phase. После audit нужен отдельный admission
повторной пересверки. Одна лишь давность отчёта не доказывает ошибку его фактов.

## Почему

После D70/D71 summary carriers сохраняли прежние product prerequisites,
а raw lint требует печатные labels, которых исторические terminal rows
не содержат. Сведение принятых решений и проверка существующего evidence
устраняют этот разрыв без повторного исполнения продукта.

## Исторические записи закрытия

Продолжить техническую совместимость D66/D69 для P7.1/P7.4/P7.5 и применить
тот же ограниченный принцип к уже закрытым P7.7/P7.8. Допускается только
missing printed write-site labels, если journal schema и terminal_policy
проходят, текущие spec digest совпадают с terminal evidence, а хеши всех
объявленных validation logs и новых SDK receipts проверены. Для P7.5
сохраняются проверки implementation hashes и дополнительного D67 receipt.

Это совместимость представления исторического результата, не реконструкция
pre_mutation/pre_final allow, не новый product/route admission и не waiver
RED acceptance. Исходные terminal rows, статусы и SDK evidence неизменны.
P7.8 выполнен по прямому owner instruction D71; Task route не утверждается.

Воспроизводимый wrapper `artifacts/finish-D72/finalize.py` вызывает штатный
`finalize_design`, понижая только пять проверенных missing-label diagnostics
до warnings. Missing/stale inputs, digest mismatch, иные lint, authority/route
и acceptance отказы остаются блокирующими. Числовые read-budget исключения
этому проходу не требуются. Установленный Task не изменяется.

## Проверка и границы

Evidence — `artifacts/finish-D72/validation.json`, `compatibility.json` и
`finalize-result.json`. Независимый design audit должен оценить D72 явно;
raw lint продолжает показывать исторические missing labels. Проверяется
сохранённое evidence, продуктовые тесты повторно не заявляются. Чужие
изменения/shared Layout migration не входят в новое исполнение.
