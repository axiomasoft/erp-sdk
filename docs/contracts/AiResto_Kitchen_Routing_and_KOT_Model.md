# H5 — Kitchen routing and KOT

Version: `it7-kitchen/1`. Owner: AiResto kitchen dispatcher. Producer: committed
order mutations local authority. Consumers: KDS projections, printer workers,
expeditor. Норматив H5: этот файл; основания v2 §5.3/§6.1–6.6.

## Routing and state

Routing snapshot связывает prep_station, printer_endpoint, kds_station, routing_rule,
course_policy, kot_policy, production_offset и station_capability с версией.
Для каждого committed order revision dispatcher сохраняет item→station targets,
KOT ID и print job key. Повтор revision не создаёт ещё один job. Новая routing
config действует для новых dispatch; reroute существующего требует явной команды
с исходным KOT и причиной. Отсутствующий target → recovery, не silent discard.

Order: draft → sent → partially_in_progress → ready_partial → ready; paid/void/refunded
— отдельные доменные завершения с PDP/fiscal checks. Item: pending → held → fired
→ in_progress → completed либо voided разрешённой командой. Hold/fire задаются
course policy; delayed/auto-fire — durable scheduled command, повтор идемпотентен.
Expeditor bump фиксирует actor/station/item revision; completion одного item не
закрывает остальные. KDS ack delivery не означает приготовлено или served.

## Print recovery

Durable print_job: created → dispatched → accepted_by_endpoint → printed_confirmed;
timeout → manual_recovery_required при неизвестном результате. Socket write/accept
не подтверждает физическую печать. Endpoint без такого подтверждения требует
операторской сверки; автоматического exactly-once обещания нет. Маркированный reprint
ссылается на original job, reason и actor, не запускает fiscal/payment.
Fallback printer только по сохранённой разрешённой policy, совместимому command set,
ширине/charset и текущему hardware profile; иначе operator remap + audit.

## Acceptance

Kitchen dispatcher: drinks fired, food held; duplicate send создаёт один KOT на
revision; KDS работает при internet outage; printer timeout не меняет item completed.
Authorized reprint отмечен и не вызывает fiscal/payment. Runtime/HIL не выполнены.
