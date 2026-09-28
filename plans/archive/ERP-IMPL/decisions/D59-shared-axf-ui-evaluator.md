---
id: D59
date: 2026-09-27
status: accepted
item: P7.2
items: [P7.2]
supersedes: []
superseded_by: null
---

## Решение

Владелец явно разрешил: «Да, расширить scope axioma_utils и добавить проверки совместимости authz».
P7.2 дополнительно включает packages/axioma_utils/lib/src/expr/**,
packages/axioma_utils/lib/axioma_utils.dart, packages/axioma_utils/pubspec.yaml,
packages/axioma_utils/test/**. Общий UI expression parser/evaluator реализуется
у владельца utils; арифметика, sum/round/lookup и whitelist атрибутов не дублируются в UI.
Существующий AxfExpr.fromJson и boolean vocabulary PDP остаются неизменными;
UI expression surface отдельна от сериализуемого policy AST. Обязательны
utils tests и существующие authz unit tests. Новая authN, eval и IO запрещены.

## Почему

Канон 03 §4 требует строковых compute-выражений; P7.2 разрешает только shared
evaluator. Существующий utils/expr/axf.dart поддерживает boolean/comparison AST,
но не арифметику или функции. Первоначальный Files P7.2 не включал его владельца.
Это адресное расширение исполнения по разрешению владельца, без пересмотра PDP.
