---
id: D21
date: 2026-07-27
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**⛔ ГЕЙТ-0 получает владельца исхода: P1.6 выведен из батча B1** — маршрут `frontier/high · manual · full` (у item'а ОТКРЫТОЕ design-решение — §9 Tier policy). Item обязан вынести вердикт по ТРЁМ исходам: (1) `custom_lint` резолвится → классический путь; (2) native `analysis_server_plugin` → адаптация правил; (3) **оба пути провалились** → item закрывается `🔴 Blocked` + эскалация D# владельцу, НЕ `🟠` «идём дальше». Добавлен guard-тест исполнимости: негативная фикстура ОБЯЗАНА дать диагностик, её зелёный прогон = провал CI-джобы (митигация M-1/M-2 `research/01-premortem.md`). RAG:— (repo-grounded: `findings/RAG-P8-stack-recheck.md §ГЕЙТ-0` — конфликт переподтверждён 2026-07-27; `phases/P4.md`–`P6.md` — 5 условных Validation «при закрытом P1.6»)

## Почему

Пять Validation в P4–P6 условны по P1.6; закрытие его `🟠` тихо вычёркивает машинные запреты `double`-денег, raw SQL, autoincrement и UPDATE-на-темпоральных на ВСЕЙ волне при формально зелёных фазах
