# AiResto local network

Version: `it7-lan/1`. Owner: venue network operator. Producer: approved venue
network configuration; consumers: local authority/POS/KDS/discovery. Основание:
v2 §5.1–5.2/§6.5. Нормативная спецификация LAN — этот файл.

## Topology and boundaries

Один подтверждённый local authority принимает mutations, назначает order sequences,
управляет routing, serial fiscal и durable cloud outbox. Клиент не принимает роль
authority при потере heartbeat. Internet sync и LAN updates — независимые каналы;
живой интернет не доказательство доступности authority. Split-brain → H1 freeze.

Основной hub/KDS/printers подключаются wired Ethernet; Wi-Fi handheld не единственный
путь кухни. Printer IP — static/DHCP reservation; guest isolation запрещён в
служебной VLAN. Allow-list network rules разрешают только configured printer
TCP 9100/LPR и authority endpoints, printer port не публикуется в интернет.
Discovery endpoints не trusted: enrollment и credentials по H3; traffic к authority
аутентифицирован, TLS peer проверяется. Print command set выбирается profile,
не по найденному открытому порту.

## Diagnosis and recovery

Healthy → unreachable/stale discovery → diagnostic → verified healthy.
Проверить authority heartbeat, IP reservation, VLAN/port, profile command set,
self-test endpoint и отдельно KOT routing. Успешный test print не proof order delivery.
IP churn инвалидирует cache; operator verifies identity перед rebinding profile.
Два hub → fence, сверить journals по H1; не соединять очереди blind replay.

## Acceptance

Network operator проверяет internet-only outage (LAN работает), LAN-only outage
(write изолированного handheld denied), DHCP churn (automatic trust запрещён),
blocked printer port (queue сохранена). Результат deployment требует venue receipt.
