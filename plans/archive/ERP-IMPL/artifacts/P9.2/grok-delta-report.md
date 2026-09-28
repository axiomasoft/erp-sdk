Это delta recheck: сверю патч и reconciliation с текущими файлами и логами root, отдельно прочитав обе стороны Unicode в TUF.Delta recheck закрывает G-1…G-5. Неразрешённых дефектов поведения нет. Код четырёх файлов я прочитал сам; PASS и числа ниже — executed evidence root, не мой прогон. Принятый runner Flutter 3.47.3 / Dart 3.13.3 я не запускал. SHA-256 из `recheck-inputs.json` не пересчитывал: текст рабочих файлов совпадает с `source-fixes.patch`.

## Verdict

| ID | Verdict | Основание |
|---|---|---|
| G-1 | Снят. Не дефект. | `Money` в патче нет. Root probe: `nativeMaximumPlusOne` = `-9223372036854775808`, `moneyOverflowExactValue` = `9223372036854775808`, `maximumPlusOneBigIntValidInt` = false. M1–M9 — 7 тестов, exit 0. |
| G-2 | Подтверждён и закрыт. | До правки reject-тест exit 1 и вернул каноническую строку с заменой. Сейчас суррогатная руна отвергается в `tufCanonical` до `utf8.encode`, в значениях и ключах. Корректные входы идут прежним emit-путём. |
| G-3 | Не дефект. Новая FX-семантика не добавлялась. | I1 требует баланс по `base_amount_minor`. `finance-ledger.md` требует явные balancing legs. Патч finance не трогает. |
| G-4 | Текстовый nit, не runtime-дефект. | Патч не меняет authored spec и не трогает `ring_buffer.dart`. Ограничение исторического grep записано в `reconciliation.json`. |
| G-5 | Закрыт. Пины и API не менялись. | Комментарии CLI и MCP совпадают с текущим графом. format/analyze на 24 пакетах и `deps:check` — exit 0. |

**Material unresolved defects: empty.**

## G-2, что проверено по коду

В `packages/axioma_regcontent/lib/src/verify/tuf.dart` строковая ветка по-прежнему сначала отвергает руны `< 32`, затем любую руну `0xD800`–`0xDFFF`, и только после этого собирает кавычки. `_threshold` подписывает `utf8.encode(tufCanonical(m.signed))`, поэтому для отвергнутой строки encode не вызывается.

Ключ проходит тот же `tufCanonical(k)` при сборке пары. Сортировка ключей читает `runes` раньше, но байты подписи при этом не выпускаются: исключение возникает до интерполяции пары.

`String.runes` склеивает валидную пару в один скаляр вне этого диапазона. Поэтому `\ud83d\ude00` (U+1F600), U+FFFD, `я` и кавычки/обратный слэш в новый throw не попадают. Emit для них — прежний `replaceAll` слэша и кавычки; других правок функции нет. Для входов без суррогатных рун байты канонической строки не меняются.

Регрессия `packages/axioma_regcontent/test/tuf_canonical_test.dart` кодирует обе стороны: `\ud800`, `\udc00`, `\ud800x`, `\udc00\ud800` в значении и в ключе должны бросить `FormatException`; `\ufffd`, валидная пара, `я` и `r'"\'` должны пережить `utf8.encode` и `jsonDecode`.

Root evidence:

- До правки: `dart test plans/ERP-IMPL/artifacts/P9.2/tuf_canonical_repro_test.dart -r expanded`, exit 1. Ожидался throw, фактически вернулось `{"value":"�"}`.
- После: `dart test packages/axioma_regcontent/test/tuf_canonical_test.dart -r expanded`, exit 0, оба теста.
- Старый фильтр `dart test packages/axioma_regcontent/test/integration/client_test.dart -n "canonical TUF rejects" -r expanded`, exit 0.
- Probe `dart run plans/ERP-IMPL/artifacts/P9.2/reproduce.dart`, exit 0: `tufUnpairedSurrogateRejected=true`, `tufSignatureByteCollision=false`.

`collision=false` здесь не отдельное сравнение двух успешных кодировок. Первым вычисляется `tufCanonical('\ud800')`; `FormatException` обрывает выражение до `utf8.encode` и до сравнения с U+FFFD, а флаг остаётся начальным `false`. Сохранение U+FFFD доказывает второй тест, не этот флаг.

Sol F001–F010 этот разрыв не содержат. Упоминание surrogate в P9.1 относится к CanonicalJson, не к `tufCanonical`.

## G-1, G-3, G-5

G-1. `dart test packages/axioma_utils/test/property/money_arithmetic_test.dart -j1 -r expanded`, exit 0: M1–M3, M4, M5, M6, M7, M8, M9, строка `+7: All tests passed!`. Это лог root.

G-3. `plans/erp/01_Data_Model_and_Tax_Engine.md` I1: сумма дебета и кредита по `base_amount_minor`; суммы в transaction currency балансу не подлежат. `docs/contracts/finance-ledger.md`: functional debit и credit должны сойтись; balancing adjustments — explicit legs.

G-5. `contracts/axioma_cli/pubspec.yaml` по-прежнему зависит от `analyzer: 13.3.0` и не зависит от `custom_lint`. `packages/axioma_mcp/pubspec.yaml` по-прежнему зависит только от contracts, core и utils. Корень `analysis_options.yaml` подключает `axioma_lints` из `tools/axioma_lints`; у MCP `include: ../../analysis_options.yaml`. У плагина `analyzer: 14.4.0`. Комментарии описывают именно эти два графа, не старый конфликт `melos ^7.8.2`.

Root: `dart run melos run format --no-select` — 24 пакета, 0 changed, exit 0. `dart run melos run analyze --no-select` — `No issues found!` по тем же пакетам, включая `axioma_cli`, `axioma_mcp`, `axioma_regcontent`, exit 0. `dart run melos run deps:check --no-select` — `16 core packages, 5 contracts, dependencies OK`, exit 0.

Полный binding runbook этим recheck не исполнялся.
