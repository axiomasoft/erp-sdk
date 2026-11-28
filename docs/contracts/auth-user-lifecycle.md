# H3 — Auth and user lifecycle

Version: `it7-auth/1`. Owner: product auth host (единственный владелец H3).
Producer: локальный auth authority / cloud identity service. Consumers: shell login,
CommandBus PEP, POS/KDS и MCP host. Норматив: этот документ; основания:
[00 §5/§12.2](../../plans/erp/00_MASTER_PLAN_V3.md),
[06](../../plans/erp/06_Roles_and_Access.md), v2 §11.1.
Это контракт host-проводки, не заявление о готовом identity provider.

## Device trust

Trust хранится authority в org-scoped registry: device ID, class, binding к станции,
credential reference, trust revision, enrolled/revoked time. Классы: trusted POS,
trusted KDS, trusted backoffice, managed handheld, unknown browser. Состояния:
unknown → pending enrollment → trusted → revoked; восстановление revoked требует
нового enrollment администратором и нового credential, не флага в клиентском payload.
Discovery не является enrollment. Станция не является человеческим initiator.

Authority аутентифицирует credential и проверяет текущую trust revision до каждой
мутации. Отозванное устройство не получает write, sync apply или refresh session;
его очереди сохраняются в карантине для авторизованной сверки. Нельзя их молча
удалять или автоматически выполнять под другим человеком. KDS trust не разрешает
фискализацию. Unknown browser может пройти human login, но не получает hardware
binding. Trust ограничивает поверхность, PDP остаётся обязательным внутри неё.

При недоступности authority клиент не может доказать актуальность trust и не
создаёт собственную authority. Живой local authority работает без интернета со
своим текущим registry; offline revocation из cloud ещё не известна локальному
узлу. Этот предел явно показан оператору; облачная свежесть не утверждается.

## Human lifecycle

User: invited/locally-created → active → blocked → active (администратор) либо
retired. Первый owner создаётся по [bootstrap](AiFina_OnPrem_Bootstrap_and_License_Model.md#bootstrap),
следующие пользователи — текущим администратором своей org. Invite одноразовый,
ограничен сроком и org; повтор/expiry отклоняются. Block/retire инвалидируют
sessions и pending confirmations; исторический actor ID и аудит сохраняются.
Reset credential требует подтверждённого recovery у auth authority и аудит;
не меняет роли, org или разрешения. Существующая сессия не служит доказательством
права сбросить чужой credential. Нет default/shared admin password.

Standalone: локальная учётная запись, secure local credential store, локальное
восстановление владельцем установки. Local server: auth authority выпускает JWT
для LAN клиентов, проверяет expiry/revocation на authority. Cloud: JWT+2FA,
верификация issuer/audience/signature/expiry и org membership host'ом. В каждом
контуре refresh ротирует credential и не возрождает blocked user/revoked device.
Logout/expiry → session inactive → login; смена org очищает старые UI caches,
subscriptions и confirmations, затем создаёт новый scoped context.

Session содержит subject ID, org, session ID, verified device binding (если есть),
expiry и auth revision. Длительность/лимиты — обязательная host configuration;
при отсутствии безопасной настройки session issuance запрещён. Секреты только
в secure auth/server store; токены/PIN не попадают в notification/telemetry/bundle.

## POS PIN and authorization

PIN переключает человека на уже enrolled POS, а не доверие станции. Проверяется
authority по salted credential verifier; PIN не хранится/не логируется открыто.
Попытки ограничены host rate-limit/lockout, конфигурация обязательна; после
lockout — администратор/recovery, UI retry не обходит счётчик. При отсутствии
LAN к authority новый POS login и write запрещены; сохранённый PIN не proof.

Expired POS session: deny до CommandBus handler, экран re-auth, pending intent
сохраняется без исполнения. После PIN/login повтор проходит текущий PDP,
revision и idempotency check; исходная confirmation не переносится автоматически.
Manager PIN создаёт отдельного verified approver; он не заменяет initiator и
не даёт blanket override. dualControl/reason/confirmation удовлетворяются для
конкретного action/resource/revision/TTL; изменение revision или истечение
отменяет approval. Нельзя подтвердить собственное dualControl действие.

Authentication устанавливает identity, authorization — текущий PDP/obligations
из доверенного resolver. Разрешение UI или старый JWT не заменяет PDP. Чужая org,
подмена initiator, неизвестная obligation, недоступный auth resolver → deny без
раскрытия foreign object. AI действует от verified human initiator, не от станции.

## Acceptance

Product auth host проверяет expired session, blocked user, replay invite,
PIN lockout и device revocation: handler вызван 0 раз, очередь сохранена,
audit содержит codes/actor/org/correlation, без credentials. После легитимного
re-enrollment + re-auth разрешён только свежий PDP allow. Это acceptance сценарии
контракта; runtime тесты принадлежат IT-6/IT-8, здесь не выполнены.
