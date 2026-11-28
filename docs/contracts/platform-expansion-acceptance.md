# Platform Expansion: внешний контракт приёмки

P7.8 SDK scope разрешён владельцем (ERP-IMPL D71). SDK kit и локальные проверки
не принимают RegHub или продуктовые outcomes. Все внешние строки в
`plans/archive/ERP-IMPL/artifacts/P7.8/evidence.json` имеют DEFERRED, receipts отсутствуют.
Productionization P7.7 также deferred. Никакой публикации этим scope не разрешено.

`dart run tool/platform_acceptance.dart --manifest <evidence.json>` возвращает 1
при pending, synthetic, неполных или несогласованных данных. Exit 0 подтверждает
структурную/hash consistency; donor authenticity и достаточность coverage
принимает reviewer. Заполнение PASS само по себе не создаёт доказательств.

Формат `platform-expansion-evidence/v1`: schema_version, status=PASS,
productionization={path,sha256} (полный manifest productionization-evidence/v1,
проверяемый существующим P7.7 verifier), milestones. Набор milestone keys строго
фиксирован в platformAssertions verifier:

| Key | Внешний outcome |
|:--|:--|
| marketplace | moderation, distribution, source build, signature verification |
| white_label | branding, tenant isolation |
| tts | speech output, denied permission |
| orchestration | multi-agent, capability intersection, audit |
| vertical_modules | salary, inventory, EDO, integration |
| fns_ens | FNS exchange, ENS reconciliation, replay |
| vertical_3 | approved scope, delivered vertical, integration |
| publisher_billing | agent split, entitlement, settlement, denied activation |

Каждая row содержит status=PASS и receipt={path,sha256}. Receipt:
`platform-expansion-donor/v1`, milestone, donor (названный внешний repo/product),
status=PASS, synthetic=false, evidence_class=field, build={commit,artifact,environment},
assertions (ровно обязательные boolean true поля), непустой raw_logs list и review.
Commit — 40 lowercase hex; artifact/environment/log/review — hash-bound непустые
файлы. Все paths относительные, в пределах evidence tree, без escaping/symlink
выходов. Каждый donor отвечает за фактические build/environment/logs/review.

Неназванный donor, неутверждённая vertical №3 или отсутствующий billing backend
остаются deferred. SDK не реализует эти продукты вместо владельцев. Изоляция
скомпилированного Dart кода — узкий API, статические проверки и approved build
pipeline; это не OS sandbox. Security revoke требует остановки затронутого host
image/workers по ADR-036; снятие SDK contributions не заменяет остановку процесса.
