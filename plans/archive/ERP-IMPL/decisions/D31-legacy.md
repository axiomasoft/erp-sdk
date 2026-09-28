---
id: D31
date: 2026-07-28
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**⛔ ГЕЙТ-0 несёт ДВА конфликта и один вердикт; контур линтов выведен из workspace навсегда.** Второй конфликт: `custom_lint 0.8.1` → `cli_util ^0.4.2` × `melos 7.8.2` → `cli_util ^0.5.0` — диапазоны не пересекаются, а в pub workspace dev-deps всех членов резолвятся вместе с корневым pubspec (где `melos` — dev-dep), поэтому `custom_lint` в ЛЮБОМ члене валит корневой `dart pub get` ещё до появления `drift_dev` (найден замером P1.3; пины — `RAG:✅ 2026-07-28`, `findings/RAG-P1.6-workspace-contour.md §1`; апгрейд melos не лечит — 8.2.2 тоже `^0.5.0`). Следствие: `tools/axioma_lints`/`axioma_lints_fixtures`/`axioma_fixture_dep` НЕ члены workspace ни при одном исходе гейта (требование `BP-P1-lints.md §0`, теперь доказанное), и тогда конфликт (б) исчезает из корневого резолва структурно. Жизнеспособность контура проверена замером на этом дереве: не-член внутри дерева workspace резолвится автономно (`dart pub get --directory=` → analyzer 14.1.0), и корневой `dart pub get` при таком соседе зелёный (`RAG:— (repo-grounded: findings/RAG-P1.6-workspace-contour.md §2, З-1/З-2)`; дока dart.dev ошибается только на «стрее» НА ПУТИ корень→член). Запрещены: `dependency_overrides` на cli_util/analyzer, понижение drift_dev, движение пина melos, внесение линт-пакетов в `workspace:`

## Почему

Вердикт, вынесенный по одному конфликту из двух, ложен по построению: классический путь мог бы «пройти пробу» на дереве без `drift_dev` и упасть на IT-3, когда 5 линтов уже объявлены работающими и пять Validation P4–P6 закрыты по ним
