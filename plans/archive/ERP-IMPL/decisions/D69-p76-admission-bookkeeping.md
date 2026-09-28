---
id: D69
status: accepted
date: 2026-09-28
item: P7.6
items: [P7.6]
supersedes: []
superseded_by: null
---

# D69 — восстановление bookkeeping admission P7.6

**Actor:** executor technical decision within owner-authorized SDK P7.6.
**Evidence:** запрос владельца продолжить исходную задачу; D66/D67/D68;
`findings/P7.6-admission.md`; fresh finish и независимая проверка дельты.

## Решение

Выбран штатный finish/current-fingerprint audit перед новым execution,
без исключения design gate. Используется исходный Task runtime, не случайный
кеш. Старый GREEN не переносится; новый verdict требует свежей проверки.
Проверка текущего admission включает inventory всех фаз/items/routing и
смысловую дельту D67/D68, с reuse неизменённых исторических evidence.

## Почему

Владелец разрешил выполнить SDK P7.6 и запросил продолжение. Восстановление
производных carriers и проверка admission являются необходимой подготовкой.
Повторный запуск закрытой SDK работы не исправляет отсутствие печатных
исторических write-site labels и не нужен для проверки scope amendment.

## Consequences

- Регенерируются stale state и неверно оформленный handoff.
- Для finish сохраняется ровно проверенная совместимость D66: числовые
  read-budget diagnostics и missing исторические labels P7.1/P7.4.
- Тот же технический способ допускает missing labels уже закрытого D67
  P7.5, только при проверенных journal schema/terminal_policy, spec digest,
  implementation hashes и raw log hashes обоих validation receipts.
  Это новая явно записанная техническая совместимость, не новое разрешение
  владельца и не выдуманная историческая пара allow/allow. Исходный terminal
  event D67 не меняется, SDK evidence не переписывается.
- Совместимость затрагивает только указанную missing-label диагностику
  при finish; raw lint продолжает показывать её. Новые missing/stale inputs,
  RED acceptance и authority/route отказы остаются блокирующими.
- Новый P7.6 проходит реальные execution/write-site/acceptance gates и
  получает собственные evidence; никаких legacy исключений для него нет.
- Независимый reviewer проверяет эту совместимость вместе с D67/D68.
  Installed Task не изменяется. Production/product gates остаются pending.
