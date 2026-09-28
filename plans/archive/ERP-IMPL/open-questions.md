<!-- plan-projection
projection: decision-open-questions
projection_version: v1
source_scope: decisions/
through: 2026-09-28/D78
inputs_sha256: 5214c73fae9a04e242dcf6361e7d0f9dfc20dbf8f800ba80c91db335b31a1933
generated_by: task plan-views decisions
-->

# Открытые развилки

> Не править руками: это генерируемый вид.

| ID | Date | Status | Items | Решение |
|:--|:--|:--|:--|:--|
| D50 | 2026-09-27 | proposed | P5.4 | Уточнить политику миграции существующих значений sys_setting/org_setting при изменении версии/типа декларации модуля. Канон не задаёт правила преобразования, сброса или отказа. P5.4 реализует declaration_version и fail-closed mismatch; не переписывает сохранённое значение без отдельной host-owned миграции. Эволюция значений сверх базового механизма версий исключена из Scope P5.4; вопрос не блокирует текущие типизированные записи и fallback. |
| D76 | 2026-09-28 | proposed | P8.1 | Нужен отдельный продуктовый/toolchain scope на выравнивание generator graph: текущий contracts/axioma_cli/pubspec.yaml точно фиксирует analyzer 12.1.0, а drift_dev 2.35.0 требует >=13 <15. Чистый Dart solver подтверждает пустое пересечение. contracts/axioma_contracts/pubspec.yaml всё ещё объявляет Freezed ^3.2.5, хотя D39 принял ^4.0.2. Не переносить исторический GREEN P1.6 на эту текущую комбинацию. Общий baseline solver на default local Flutter не принят: standalone Dart не обнаруживает SDK; Flutter 3.35.7 блокируется по meta против analyzer 12.1.0. Не считать это обновлённым CI/build acceptance. Evidence: findings/RAG-P8-stack-recheck-2026-09-28.md и artifacts/P8.1-repeat-2026-09-28/{probe-results.json,isolated-results.json}. |
