---
id: D38
date: 2026-09-23
status: accepted
item: P2.11
items: [P2.11, P5.6]
supersedes: []
superseded_by: null
---
## Решение

Поменять местами выделение frontier-маршрута двум задачам: P2.11 получает `implementation/high` (Codex GPT-6 Sol), P5.6 получает `frontier/high` (Codex GPT-6 Astra). Остальные готовые P1–P6 маршруты сохраняются. P7-маршруты до `plan-design` являются предварительными.

## Почему

P2.11 — ограниченный PoC с заданным алгоритмом, детерминированным tie-правилом и измеримым p99<10 мс на модели объёмов P2.14. Провал ведёт к находке и эскалации, а не к самостоятельной смене архитектуры. P5.6 реализует общий human/MCP SQL-компилятор с обязательным PDP-предикатом: ошибка изоляции раскрывает строки другой организации. Здесь цена неверного решения выше, хотя блюпринт готов. Для обоих сохраняются `manual`, `full` и все Validation из item spec.

Grok 4.7/high — потенциально экономичная frontier-альтернатива: Cursor относит Grok 4.7 и 4.6 к одному usage pool и публикует одинаковые стандартные ставки ($2 input/$6 output на 1 млн токенов); CursorBench 4.0 показывает преимущество 4.7/high над 4.6/high при сопоставимой цене. Это не доказывает качество на ERP-задачах и не сравнивает Grok 4.7 с GPT-6 Astra/Sol. Локальный `agent --list-models` выдаёт `grok-4.7-high`, а Task Cursor mapping содержит `grok-4.7`; `_capture_argv()` фиксирует `medium` даже для high-CLI-запуска. Кроме того, проектный connect публикует Task в Codex, но не в Cursor skills. Поэтому Grok пока не ставится в исполнимый Task-лист. Переход возможен только после исправления owner-пакета Task, проверки доступности Cursor-скилла и route evidence и пилота на ограниченном PoC с теми же acceptance checks.

Источник внешних фактов: https://cursor.com/docs/models-and-pricing ; https://prod.cursor.com/docs/models/grok-4-7 ; https://cursor.com/evals ; https://developers.openai.com/api/docs/models/gpt-6-sol ; https://developers.openai.com/api/docs/models/gpt-6-astra . Ставки API и Cursor pool не равны фактической стоимости сессии без её токенов и тарифа владельца.
