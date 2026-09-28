---
id: D42
date: 2026-09-24
status: accepted
item: P5.3
items: [P2.10, P5.3]
supersedes: []
superseded_by: null
---
## Решение

Перед переносом SP-10 в D7 закрепить уточнения исполнимого PG DDL и индексной
политики, подтверждённые P2.10. Принято владельцем 2026-09-26: «Принять D42 и продолжить».
Уточнение исполнимого DDL для P5.3; публичный API и I3/I4 сохраняются. P2.10 закрывает PoC-критерии;
сигнатуры §3.8 и I2/I3/I4 не требуют пересмотра.

## Почему

Как перенести в продукт две несовместимости буквальных SQL-примеров
`briefs/SP-10-temporal.md` / `BP-P2-temporal.md`?

- TEXT::date в generated daterange отвергается PG16 с 42P17. PoC использует
  immutable make_date из фиксированных ISO-компонентов, сохраняя TEXT-паритет.
- INSERT-before-retire упирается в немедленный EXCLUDE (23P01). PoC применяет
  DEFERRABLE INITIALLY IMMEDIATE и локальное отложение проверки внутри supersede;
  self-FK остаётся немедленным. Ошибка на COMMIT полностью откатывается.

Рекомендация переноса: эти два уточнения, частичный sp_current с valid_from
третьим ключом и чистый append при закрытии интервала. UPDATE исторического
valid_to ломает replay; отрицательный эксперимент остаётся только в PoC.
Клиентские FNV-1a параметры advisory lock требуют ::int4, поскольку
drift_postgres передаёт Dart int как bigint. Паритет-дамп требует явной
канонической сортировки, независимой от SQL collation.

Полное evidence, ограничения планировщика и методика:
`spikes/sp10_temporal/README.md`; исполнимые отрицательные/положительные тесты:
`spikes/sp10_temporal/test/temporal_test.dart`.
