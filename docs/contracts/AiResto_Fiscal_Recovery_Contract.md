# H6 — Fiscal and payment recovery

Version: `it7-fiscal/1`. Owner: AiResto fiscal coordinator. Producers: registered
command и serialized driver adapter. Consumers: cashier UI, recovery worker,
financial reconciliation. Основание: v2 §6.7,
[12 RB-FISCAL-UNCERTAIN](../../plans/erp/12_Observability_SLO.md).
Нормативный источник H6 — этот файл; фактический adapter/HIL — P7.4.

## Intent and states

Сохранить org, operation/receipt ID, command key, payload hash, driver/device
binding+revision, correlation, human actor, business references до external send.
Один authority writer и per-device lock; никакого вызова драйвера из UI.
Prepared → executing → confirmed | failed-no-effect | uncertain → reconciling
→ confirmed | failed-no-effect | manual-recovery. Restart executing становится
uncertain, не prepared. Новая попытка всегда связана с original intent;
оригинальные command key/receipt identity не заменяются для обхода дедупликации.

## Reconciliation before retry

Timeout, потеря сети после device commit, crash между send и сохранением ответа
означают unknown outcome. Worker сначала читает device status/journal по receipt
identity и сверяет intent hash, сумму/currency, fiscal identity и локальный durable
journal. Evidence «чек найден» → confirmed без повторного send. Доказанное отсутствие
эффекта плюс готовность устройства → failed-no-effect; повтор той же логической
операции разрешён через serialized handler с тем же бизнес-key. Нет возможности
доказать отсутствие → manual-recovery, send запрещён. Один только timeout не proof.

Payment intent — отдельный журнал/processor identity. Unknown payment outcome
сверяется с processor, а не повторяется из-за ошибки фискализации. Подтверждённая
оплата не выдаёт fiscal confirmed, и наоборот. UI показывает оба статуса.
Нельзя создать новый payment/fiscal intent по print retry. Recovery approval
менеджера требует текущего PDP+reason+audit и evidence, PIN не доказывает отсутствие
чека. Correction/refund — новая авторизованная команда со ссылкой на original,
не удаление/изменение fiscal journal. Card data и credentials в journal не писать.

## Acceptance

Device принял чек, LAN ответ потерян, process restart: один intent → uncertain →
reconciling → confirmed по device evidence; второй send = 0. Device unavailable:
manual-recovery, denied send; доказанное отсутствие: разрешён serialized retry.
Fiscal coordinator сверяет payment, fiscal и Ledger references, double charge/receipt
= 0. Emulator, физический стенд и product receipt различаются; здесь только контракт.
