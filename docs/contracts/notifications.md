# Notifications contract

Version: `it7-notifications/1`. Owner: shell notification host. Producers:
approval service, scheduler M3.8, health sublayer, domain post-commit signals.
Consumers: scoped UI inbox/banner и optional product delivery adapters.
Основания: [00 §12.2](../../plans/erp/00_MASTER_PLAN_V3.md),
[12 §7](../../plans/erp/12_Observability_SLO.md). Нормативный источник — этот файл.

## Delivery

Notification: stable ID, org, audience/subject scope, producer key, event revision,
dedup key, code + typed safe arguments, priority, createdAt UTC, expiresAt?,
correlation/causation, optional action reference (resource/revision, без credentials).
Не передавать документ/финансовый payload в push preview или telemetry.
Delivery state: queued → delivered → read/acknowledged либо expired; failed transport
→ queued с backoff. Acknowledged не означает выполненную бизнес-команду.

Производитель сохраняет durable reminder/approval intent либо восстанавливает
health из source state. EventBus после commit — сигнал, не гарантия доставки.
Host delivery имеет at-least-once semantics: дедупликация по
(org, audience, producer, dedup key, event revision), стабильный ID на retry.
Одинаковый key с другим содержимым той же revision — conflict, не overwrite.
Receipt по ID означает доставку конкретному каналу, не другим каналам.
Read/ack применяются идемпотентно. Новая revision может уведомить повторно.

## Priority and mute

Critical: потеря trust, uncertain fiscal, запрет записей/migration failure.
Action-required: approval/deadline. Informational: обычный sync/progress.
User mute ограничен org/topic и временем; informational можно подавить,
action-required остаётся в inbox с индикатором, critical нельзя скрыть/mute.
Mute гасит звук/push, не durable intent, capability restriction или audit.
Health banner выводится из текущего состояния, а не исчезает по dismiss старого сообщения.

## Contours and recovery

Standalone: local inbox и scheduler, нет обязательного cloud/push; air-gap очередь
локальна. Local server: authority хранит intent, LAN fan-out; потеря интернета
не останавливает inbox POS/KDS. Cloud: scoped durable inbox и optional adapters.
Потеря LAN/канала оставляет queued; восстановление повторяет с теми же IDs.
Очередь bounded по configured capacity: informational coalesce/expire допустим,
critical/action-required нельзя молча выкинуть; storage failure даёт явный health
и оставляет source intent для catch-up. Значения capacity/retry задаёт host;
без capacity configuration доставка не запускается.

При login/org switch host заново проверяет audience и current PDP для ссылки;
данные прежнего пользователя не отображаются. Block/revoke не перенаправляют
его сообщения другому user. Delivery не исполняет action: click создаёт команду,
которая заново проверяет PDP, resource revision, expiry/confirmation.
Expired approval не оживает после offline доставки; UI показывает expired.

## Acceptance

Два delivery одной revision → одна строка inbox, два ack → один переход;
muted critical остаётся видим; потеря LAN → queued → reconnect → delivered
без двойной команды; истёкшая approval → deny. Владелец shell notification host
доказывает эти исходы в IT-6, этот документ не утверждает готовый dispatcher.
