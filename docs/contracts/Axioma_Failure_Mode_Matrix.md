# H1 — Failure mode matrix

Version: `it7-failure/1`. Owner: product runtime coordinator. Producer: local
health probes + domain journals. Consumers: shell и оператор recovery.
Нормативный источник H1 — этот файл; основания: v2 §4–6,
[12 §6–7](../../plans/erp/12_Observability_SLO.md).

## Matrix

Healthy → degraded(reason) → recovering → healthy только после verification.
Если verification не прошла, остаётся degraded; dismiss banner не меняет state.
Действующие PDP/license/period gates обязательны во всех строках.

| Failure domain | Permitted | Denied | Recovery / verification | Recovery executor |
|:--|:--|:--|:--|:--|
| Internet down, LAN alive | локальные заказы/KDS/print, durable cloud outbox | подтверждать cloud delivery без ack | восстановить канал, drain H9 по исходным ключам, проверить backlog | venue operator |
| LAN down, internet alive | ранее авторизованный локальный просмотр, диагностика | новые authority mutations с изолированного клиента; новый POS login | восстановить LAN, сверить authority sequence и replay; cloud не заменяет hub | venue operator |
| One handheld down | другие станции работают | повторить неизвестную команду с новым key | reconnect, fetch committed result по key, затем catch-up | station operator |
| Printer down, KDS alive | KDS routing по сохранённой policy | пометить printed по одному socket write | проверить endpoint/profile, reconcile print job; marked reprint по H5 | kitchen operator |
| Fiscal link lost | диагностика и просмотр intent | blind fiscal/payment retry, paid/fiscal success без evidence | H6 reconciliation; unresolved → manual recovery | fiscal operator |
| Disk full / DB corruption | диагностика вне повреждённого store | business write/доставка с ложным ack | freeze, verified restore RB-RESTORE, integrity/smoke | installation operator |
| Schema/protocol mismatch | сохранить pending/parked согласно H9 | применить несовместимый payload | совместимый signed upgrade, H9 replay | installation operator |
| Plugin manifest mismatch | остальной shell | activate несовместимый plugin | disable вклад, compatible manifest из H2, smoke | plugin host |
| OTA applied, registry not migrated | recovery UI | unfreeze business writes | H4 rollback binary+DB/config; registry smoke | installation operator |
| Split-brain suspicion | scoped read и inspect journals | второй authority writer/автоматический merge денег | fence writers, назначить прежний подтверждённый authority, reconcile journals и intents, H6 для unknown | venue administrator |
| Telemetry export unavailable | business commands с durable audit | считать loss telemetry loss audit | bounded buffer/drop low priority, H7 health | runtime coordinator |

Split-brain recovery не вводит новый sync wire protocol или алгоритм leader election:
при недоказанном единственном writer система остаётся frozen. Сохранённые журналы
не удаляются для «устранения» конфликта. Для всех отказов UI использует
[notifications](notifications.md#priority-and-mute) и [P6](platform-internals.md#p6-degraded).

## Acceptance

Coordinator прогоняет каждый failure domain отдельно и сочетание internet+printer:
LAN KDS продолжает работать, cloud ack отсутствует, print не подтверждён.
После recovery сверяются исходные IDs/keys, duplicate effect отсутствует.
DB restore failure оставляет write frozen; runtime receipt требуется в продукте.
