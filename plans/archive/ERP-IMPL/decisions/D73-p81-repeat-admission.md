---
id: D73
status: accepted
date: 2026-09-28
item: P8.1
items: [P8.1, finish]
supersedes: []
superseded_by: null
---

# D73 — отдельный повтор пересверки P8.1

**Authority:** прямой запрос владельца 2026-09-28 в текущей сессии:
«Я разрешаю исправить плановые хвосты, подготовить отдельный admission повторной P8.1 и затем выполнить пересверку»;
«Если исправления изменили design fingerprint, выполни необходимые штатные finish и design audit по предписанным маршрутам».
Исполнитель фиксирует уже данную авторизацию; новых owner grants не создаёт.

## Решение

Устранить N1 D72: каждый Input — отдельный существующий repo-root path;
Files — реальные Layout v2 item carriers. Проверить dry bundle P8.1 и отсутствие
новых plan-lint ошибок. Пять исключений D72 не расширять.

Нормализация меняет design fingerprint: finish frontier/high, затем отдельный
whole-plan design audit frontier/xhigh актуального fingerprint. Старый GREEN
не переносить. Только после GREEN допускается plan-run P8.1 на его маршруте
implementation/high (GPT-6 Sol/high), manual/light, solo, continue-root.
Durable start обязан получить собственные run_id, attempt=2 и provider route
receipt; исторический terminal event attempt=1 остаётся в journal без изменения.
Реестр 64 items/49 admission slots не меняется: повтор использует тот же solo
slot и новый durable run, не объявляет новую фазу или phase re-entry.

Историческое закрытие P8 и отчёт `findings/RAG-P8-stack-recheck.md`
(2026-07-27) сохраняются. Новая пересверка датируется 2026-09-28 в
`findings/RAG-P8-stack-recheck-2026-09-28.md`; raw evidence и gates —
`artifacts/P8.1-repeat-2026-09-28/`. Изменения плановых пинов допустимы только
при первичном evidence и подтверждённой совместимости; latest сам по себе
не разрешает обновление. Canon conflict → open-questions, без изменения канона.

## Почему

N1 блокирует повторное чтение исторического spec после Layout v2. Свежесть
внешних фактов требует отдельной проверки на новую дату, но сама давность
не доказывает ошибку исторического результата или дефект продукта.

## Границы

Нет переисполнения P8.2–P8.6, продуктового кода, pubspec/lock, внешней приёмки,
публикации или чужих изменений. D16/D64/D68/D70/D71 и OQ-3 сохраняются.
Отдельный повтор проверяет свежесть фактов; он не опровергает исторический
отчёт автоматически и не даёт product/release readiness.
