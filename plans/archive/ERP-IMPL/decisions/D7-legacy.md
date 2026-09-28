---
id: D7
date: 2026-07-12
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

Perf-baseline UV-10 (SP-17, P2.17) — не one-off: методика «журнал 100k» P95 фиксируется как **повторяемый harness** (скрипт-генератор датасета + прогон-раннер в репо `tools/perf/` или `spikes/sp17_semantic_perf/`) + volume-model одностраничником в mini-report

## Почему

Владелец: нагрузочное тестирование БД повторяемо; downstream (SP-14/эпик UI/cloud-ускоритель) переиспользует
