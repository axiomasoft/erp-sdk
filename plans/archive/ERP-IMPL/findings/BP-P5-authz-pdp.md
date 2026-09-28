---
type: blueprint
plan: ERP-IMPL
verified: 2026-07-12
canon:
  - 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/06_Roles_and_Access.md §2.2, §4.2–4.4, §5.1, §5.2, §5.3, §5.5, §6.1–6.6, §10.1, §10.2
  - 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/briefs/SP-12-13-PDP.md (целиком)
  - 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §2.4.9–2.4.16 (строка axioma_authz)
items: [P2.12, P2.13, P5.3]
---

# Blueprint — `axioma_authz`: единый PDP + RLS-компилятор

Транскрипция замороженного канона в код-уровень. Ничего не пересматривать: инварианты
INV-AZ-1..9, бюджеты p99 и семантика шагов 0–7 — норматив. PDP = **Policy Decision Point**
(не pricing). Deny-политик, иерархии ролей и полного ReBAC НЕТ by design (06 §1.3).

## 0. Дерево папок (до файла)

```
axioma_erp_sdk/
├── spikes/                                    # P2.12/P2.13 — spike-код, ВНЕ workspace-графа melos
│   ├── sp13_pdp_latency/                      # P2.13 (SP-authz-2, латентность PDP)
│   │   ├── pubspec.yaml                       # test ^1.31.2, benchmark_harness ^2.4.0, kiri_check ^1.3.1 (опц.)
│   │   ├── lib/model.dart                     # типы §2 (зеркало 06 §5.1 — имена НЕ менять)
│   │   ├── lib/axf.dart                       # AXF-AST + evaluator + словарь атрибутов (06 §4.2)
│   │   ├── lib/snapshot.dart                  # compiled snapshot + адресная инвалидация (§4)
│   │   ├── lib/pdp.dart                       # can()/canBatch() — алгоритм §3
│   │   ├── lib/gen.dart                       # seeded-генераторы датасета, seed = 0xA210
│   │   ├── bin/bench.dart                     # перцентильный harness (§7.2) → results.json
│   │   ├── test/property_test.dart            # P1–P9
│   │   ├── test/golden_test.dart              # G1–G18 ← golden_vectors.json
│   │   ├── golden_vectors.json
│   │   └── REPORT.md                          # вердикт «подтверждён/скорректирован» + p99-таблица
│   └── sp12_rls_compiler/                     # P2.12 (SP-authz-1, RLS из политик)
│       ├── pubspec.yaml                       # postgres ^3.5.12, test; sp13 через path:-dependency
│       ├── lib/compiler.dart                  # policy → List<PgPolicyStmt> (§5)
│       ├── lib/render.dart                    # канонический SQL + diff-модель
│       ├── bin/ci_diff.dart                   # гейт INV-AZ-6: exit 1 при расхождении
│       ├── docker-compose.yaml                # postgres:16
│       ├── test/equivalence_test.dart         # R1–R2 (property PDP↔RLS, §7.1)
│       ├── test/ci_diff_test.dart             # R3–R5
│       ├── test/failclosed_test.dart          # R6–R7
│       └── REPORT.md
└── packages/                                  # P5.3 эпик AZ — типы спайков поднимаются КАК ЕСТЬ
    ├── axioma_contracts/
    │   └── lib/src/context/authz.dart         # грань Authz + Decision/Obligation (§2)
    └── axioma_authz/                          # №16, data-слой, вне критпути; зависит ТОЛЬКО от axioma_data
        ├── lib/axioma_authz.dart              # баррел
        ├── lib/src/pdp/pdp.dart               # AuthzPdp implements Authz (§3)
        ├── lib/src/pdp/snapshot.dart          # SnapshotCache + RulesVersionIndex (§4)
        ├── lib/src/policy/axf_eval.dart       # AXF-evaluator (shared с axioma_ui — открытый §8.5 канона 02; НЕ дублировать)
        ├── lib/src/policy/attr_dictionary.dart# конечный словарь §4.2 + валидатор политик (INV-AZ-7)
        ├── lib/src/policy/predicate_library.dart # именованные шаблоны 06 §4.3
        ├── lib/src/roles/role_repository.dart # builtin+custom, delegation, SoD
        ├── lib/src/rls/rls_compiler.dart      # §5 (продуктовый подъём sp12)
        ├── lib/src/rls/rls_ci_diff.dart
        ├── lib/src/audit/read_audit.dart      # исполнение obligation auditRead (repo-слой)
        ├── lib/src/schema/authz_schema.dart   # Drift SchemaModule `authz_*` (§1)
        └── test/                              # property P1–P9 + golden G1–G18 переезжают из спайков
```

## 1. Drift-таблицы `authz_*` (скелет; канон 06 §2.2) — `schema/authz_schema.dart`

Только для P5.3 (в спайки drift НЕ брать — риск R-11, PG напрямую через `postgres`).
ULID = `text()`. JSON-поля = `text().map(jsonConverter)`.

```dart
class AuthzRole extends Table {
  TextColumn get id => text()();                       // ULID
  TextColumn get key => text()();                      // 'builtin.accountant' / 'custom.<org>.<slug>'
  TextColumn get kind => textEnum<RoleKind>()();       // builtin | custom
  TextColumn get orgId => text().nullable()();         // NULL = builtin, глобальна, read-only для org
  TextColumn get title => text()();                    // JSON l10n
  TextColumn get clonedFromRoleId => text().nullable()();
  TextColumn get status => textEnum<RoleStatus>()();   // active | archived
  @override Set<Column> get primaryKey => {id};
}

class AuthzAbility extends Table {                     // каталог; строки — ТОЛЬКО регистрацией деклараций (06 §3.4)
  TextColumn get id => text()();
  TextColumn get key => text().unique()();             // 'fin.entry.post'
  TextColumn get source => text()();                   // core-модуль / 'plg_<key>'
  TextColumn get resourceType => text()();
  TextColumn get action => text()();
  TextColumn get sensitivity => textEnum<Sensitivity>()();
  TextColumn get riskClass => textEnum<RiskClass>()(); // low | high
  BoolColumn get aiForbidden => boolean()();           // RV-9: SDK автоприкрепляет guard actor_kind != 'ai'
  TextColumn get title => text()();                    // JSON
  TextColumn get status => textEnum<AbilityStatus>()();// active | orphaned (деактивация модуля ⇒ orphaned, НЕ delete)
}

class AuthzRoleAbility extends Table {
  TextColumn get roleId => text().references(AuthzRole, #id)();
  TextColumn get abilityId => text().references(AuthzAbility, #id)();
  TextColumn get conditionAxf => text().nullable()();  // NULL = безусловно; узкое per-role условие
}

class AuthzUserRole extends Table {
  TextColumn get orgId => text()();
  TextColumn get userId => text()();
  TextColumn get roleId => text()();
  DateTimeColumn get validFrom => dateTime()();        // [from, to) — конвенция 01 §1.1
  DateTimeColumn get validTo => dateTime().nullable()();// NULL = бессрочно; история НЕ удаляется
  TextColumn get grantedBy => text()();
  TextColumn get grantReason => text()();
}

class AuthzPolicy extends Table {
  TextColumn get id => text()();
  TextColumn get orgId => text().nullable()();          // NULL = поставляется SDK/модулем
  TextColumn get targetKind => textEnum<PolicyTargetKind>()(); // ability | role | resource_type
  TextColumn get targetKey => text()();
  TextColumn get conditionAxf => text()();
  TextColumn get effect => textEnum<PolicyEffect>()();  // allowIf | obligation — deny-правил НЕТ (06 §1.3)
  TextColumn get obligations => text().nullable()();    // JSON
  IntColumn get priority => integer()();                // ТОЛЬКО для детерминированной сортировки trace
  TextColumn get source => text()();
}

class AuthzDelegation extends Table {                   // append-only + revoke-полем (I2-класс)
  TextColumn get id => text()();
  TextColumn get orgId => text()();
  TextColumn get fromUserId => text()();
  TextColumn get toUserId => text()();
  TextColumn get scopeKind => textEnum<DelegationScope>()(); // role | ability | resource
  TextColumn get roleId => text().nullable()();
  TextColumn get abilityId => text().nullable()();
  TextColumn get resourceRef => text().nullable()();
  DateTimeColumn get expiresAt => dateTime()();         // NOT NULL — INV-AZ-5
  DateTimeColumn get grantedAt => dateTime()();
  TextColumn get reason => text()();
  DateTimeColumn get revokedAt => dateTime().nullable()();
  TextColumn get revokedBy => text().nullable()();
}

class AuthzResourceGrant extends Table {                // узкий ReBAC
  TextColumn get orgId => text()();
  TextColumn get subjectUserId => text()();
  TextColumn get edgeKind => textEnum<GrantEdge>()();   // owner_of | grant_on
  TextColumn get resourceType => text()();
  TextColumn get resourceId => text()();
  TextColumn get abilityId => text().nullable()();      // для grant_on
  TextColumn get grantedBy => text()();
  DateTimeColumn get validTo => dateTime().nullable()();
}

class AuthzSodRule extends Table {
  TextColumn get abilityAId => text()();
  TextColumn get abilityBId => text()();
  TextColumn get severity => textEnum<SodSeverity>()(); // block | warn
  TextColumn get scope => textEnum<SodScope>()();       // same-role | same-user
  TextColumn get rationale => text()();
  TextColumn get source => text()();
}

class AuthzRoleReview extends Table {                   // рецертификация 06 §7.6
  TextColumn get orgId => text()();
  TextColumn get roleId => text().nullable()();
  TextColumn get userRoleId => text().nullable()();
  TextColumn get reviewedBy => text()();
  DateTimeColumn get reviewedAt => dateTime()();
  TextColumn get verdict => textEnum<ReviewVerdict>()();// confirm | revoke
  DateTimeColumn get nextDue => dateTime()();
}

class AuthzReadAudit extends Table {                    // append-only; ОТДЕЛЬНО от sys_audit_record (06 §13.2)
  TextColumn get orgId => text()();
  TextColumn get userId => text()();
  TextColumn get actorKind => text()();
  TextColumn get initiatorUserId => text().nullable()();
  TextColumn get resourceType => text()();
  TextColumn get resourceId => text()();
  TextColumn get sensitivity => text()();
  DateTimeColumn get occurredAt => dateTime()();
  TextColumn get channel => text()();
}

class AuthzApproval extends Table {                     // состояние dualControl (RV-2 I7): PDP безсостоятелен
  TextColumn get orgId => text()();
  TextColumn get resourceType => text()();
  TextColumn get resourceId => text()();
  TextColumn get abilityId => text()();
  TextColumn get firstApproverId => text()();
  DateTimeColumn get firstApprovedAt => dateTime()();
  IntColumn get requiredCount => integer().withDefault(const Constant(2))();
  TextColumn get status => textEnum<ApprovalStatus>()();// pending | satisfied | void
  TextColumn get reason => text()();
}

class AuthzRulesVersion extends Table {                 // адресная инвалидация кэша PDP (06 §5.5, RV-2 I2)
  TextColumn get orgId => text()();
  TextColumn get subjectUserId => text().nullable()();  // NULL = org-счётчик (только глобальные policy-изменения)
  IntColumn get version => integer()();                 // монотонный
  DateTimeColumn get bumpedAt => dateTime()();
  TextColumn get cause => text()();
}
```

Write-deny команд НЕ здесь: они идут в `sys_audit_record` (`outcome=denied`, `authz_trace_ref`) —
таблица не в этом контексте.

## 2. Грань `Authz` — `axioma_contracts/lib/src/context/authz.dart` (06 §5.1, дословно)

Потребители зовут **грань из contracts, не пакет** — цикла нет (02 §2.4.9). В спайках эти же
типы лежат в `lib/model.dart` с теми же именами — подъём в эпик AZ без переписывания.

```dart
typedef AbilityKey = String;                   // 'fin.entry.post'

class Subject {
  final String id; final String orgId; final List<String> roleIds;
  final Map<String, Object?> attrs;            // cost_center, post_limit_minor, post_limit_currency, ...
}
class ResourceRef {
  final String type; final String? id;
  final String? orgId;                         // null = глобальный (tax.rule, ref_*, regc.package)
  final Map<String, Object?> attrs;            // state, amount_minor, currency, amount_in_functional_minor, created_by, ...
}
class AuthzContext {
  final String channel;                        // ui | api | mcp | sync | system
  final String actorKind;                      // user | ai | system | vendor (RV-2 I3)
  final int aiTier;                            // 0 для actor=user — НЕ null (иначе fail-closed гасит человека)
  final Map<String, Object?> attrs;            // now, device_kind, confirmation_present, ai_max_tier_for_action, ...
}

enum Effect { allow, deny }

sealed class Obligation { const Obligation(); String get kind; }
class ConfirmObligation extends Obligation { ... }        // kind = 'confirm'    — исполняет UI/palette
class AuditReadObligation extends Obligation { ... }      // kind = 'auditRead'  — repository-слой, ДО выдачи данных
class ReasonRequiredObligation extends Obligation { ... } // kind = 'reasonRequired' — command-bus
class DualControlObligation extends Obligation { ... }    // kind = 'dualControl' — command-bus + authz_approval

class Decision {
  final Effect effect;                         // allow | deny — третьего нет
  final List<Obligation> obligations;          // объединение идемпотентно
  final String reason;                         // allow | deny.cross_org | deny.no_such_ability | deny.no_ability | deny.condition
  final DecisionTrace trace;                   // INV-AZ-9: каждое allow несёт непустой trace
}
class DecisionTrace {
  final DecisionRef ref;                       // = authz_trace_ref в sys_audit_record
  final List<TraceLine> lines;                 // роли→ability→политика→предикат→вход; сортировка (priority, id)
  final List<String> warnings;                 // неизвестный атрибут = false + warning, НЕ исключение
  String hash();                               // детерминизм: два вызова → идентичный trace-hash
}

abstract interface class Authz {               // грань AxiomaContext
  Decision can(Subject subject, AbilityKey action, ResourceRef resource, AuthzContext ctx);
  List<Decision> canBatch(Subject s, List<(AbilityKey, ResourceRef)> pairs, AuthzContext ctx);
  AuthzExplanation explain(DecisionRef ref);   // governance: «почему разрешено/запрещено» (и MCP explain_access)
  Set<AbilityKey> effectiveAbilities(Subject s, AuthzContext ctx); // composition-gate/scopes
}
```

AXF-предикаты — сериализуемый AST, парсер строк НЕ писать (скоуп SP-UI-1):

```dart
sealed class AxfExpr {}                        // Eq, Ne, Le, And, Or, Not, Attr(path), Lit(v), Ternary
typedef CompiledPredicate = bool Function(AttrBag bag);   // компиляция в замыкание
// Валидатор при СОХРАНЕНИИ политики: Attr.path ∉ словаря §4.2 → ошибка (INV-AZ-7).
// На ВЫЧИСЛЕНИИ: атрибут из словаря, но отсутствует в bag → атом = false + warning. Никаких I/O; now — из ctx.
```

## 3. Алгоритм PDP `can()` (нормативный, 06 §5.2; deny-overrides по построению)

```dart
Decision can(Subject subject, AbilityKey action, ResourceRef resource, AuthzContext ctx) {
  // 0. Кросс-org — ДО каталога и политик (INV-AZ-2, жёсткий).
  //    resource.orgId == null (tax.rule, ref_*, regc.package) — шаг ПРОПУСКАЕТСЯ (RV-2 B1):
  //    НЕ писать `resource.orgId ?? '' != subject.orgId` — молча отклонит все справочники.
  if (resource.orgId != null && resource.orgId != subject.orgId) return deny('deny.cross_org');

  // 1. Каталог: нет ability ИЛИ status == orphaned → deny (защита от опечаток/отозванных модулей).
  final ability = catalog[action];
  if (ability == null || ability.orphaned) return deny('deny.no_such_ability');

  // 2. Источники права из СНАПШОТА: роли (user_role активные по [from,to) на now)
  //    + delegation-рёбра (now < expires_at по монотонному анкеру, !revoked)
  //    + resource_grant. Для КАЖДОГО delegation-ребра — рекурсивный РЕЦЕК делеганта:
  //    делегант потерял право «на сейчас» ⇒ ребро мёртвое (RV-2 I1, в том же вызове).
  //    Делегированная РОЛЬ разворачивается в её ТЕКУЩИЙ состав (не снапшот на момент делегирования).
  final sources = snapshot.effectiveAbilities[action] ?? const [];

  // 3. Нет источника → deny.
  if (sources.isEmpty) return deny('deny.no_ability');

  // 4. Условия: role_ability.condition_axf источника + все применимые authz_policy.
  //    Привязка по target_kind: ability → источники этой ability; role → источники этой роли;
  //    resource_type → ВСЕ источники типа (RV-2 I6 — не сужать до read).
  //    ЛЮБОЕ ложное allow-if гасит источник; без живого условия — выживает.
  //    Ошибка/неизвестный атрибут в предикате = false + warning (fail-closed, тотальность).
  final bag = AttrBag(subject: subject, resource: resource, ctx: ctx);
  final survivors = sources.where((s) => s.conditions.every((c) => c(bag)));

  // 5. Никто не выжил → deny.
  if (survivors.isEmpty) return deny('deny.condition');

  // 6. Obligations: объединение по всем применимым obligation-политикам с истинным условием,
  //    ИДЕМПОТЕНТНО (два источника confirm → одна obligation).
  //    Пример: confirm несёт условие `!context.confirmation_present` (RV-2 N1 — нет двойного запроса).
  final obligations = collectObligations(snapshot.obligationsIndex[action], bag);

  // 7. allow + obligations + trace (шаги 2–6 с версиями записей; строки сортированы (priority, id) —
  //    перестановочная инвариантность: порядок политик не влияет на effect/obligations).
  return allow(obligations, trace);
}
```

`canBatch(s, pairs, ctx)`: **один** снапшот-lookup + общий каркас AttrBag, цикл по парам.
НЕ вызывать `can()` N раз с пере-резолвом снапшота — бюджет 200 пар < 10 мс достигается
амортизацией. Горячий путь без аллокаций промежуточных списков; trace — лениво/из пула
(GC-паузы бьют p99 — брифинг §6.1).

## 4. Снапшот-кэш (06 §5.5; цель p99 < 1 мс на 50 ролей × 500 политик)

```dart
class CompiledSnapshot {                        // immutable, per (orgId, userId, rulesVersion)
  final Map<AbilityKey, List<SourceEntry>> effectiveAbilities;
  final Map<AbilityKey, List<(CompiledPredicate?, Obligation)>> obligationsIndex;
  final int version;
}
class SourceEntry {
  final SourceKind kind;                        // role | delegation | grant
  final String sourceId;
  final List<CompiledPredicate> conditions;     // role_ability.condition_axf + применимые policy;
}                                               // subject-константы свёрнуты при компиляции,
                                                // ресурсозависимое — вычисляется на can()

class RulesVersionIndex {                       // зеркало authz_rules_version; в спайке — in-memory Map
  int orgVersion(String orgId);                 // бьётся ТОЛЬКО глобальными policy-изменениями
  int subjectVersion(String orgId, String userId);
  // Адресная инвалидация (RV-2 I2, анти-кэш-шторм):
  //   изменение роли      → bump носителей этой роли
  //   делегирование       → bump делегата И делеганта (рецек-зависимость: снапшот делегата
  //                         зависит от rules_version делеганта)
  //   org-wide policy     → bump org-счётчика (все)
  void bumpSubjects(String orgId, Iterable<String> userIds, String cause);
  void bumpOrg(String orgId, String cause);
}

class SnapshotCache {
  CompiledSnapshot resolve(Subject s) {
    final v = max(idx.orgVersion(s.orgId), idx.subjectVersion(s.orgId, s.id));
    final hit = _map[(s.orgId, s.id)];
    return (hit != null && hit.version >= v) ? hit : _compile(s, v);  // p99 компиляции < 50 мс
  }
  void warmUp(Iterable<Subject> subjects);      // прогрев: активные сессии/пул после старта
}
```

Гарантия когерентности: мутация authz-данных → bump в той же транзакции → следующий `can()`
видит новую версию, смена ролей видна ≤ 1 транзакции (нет TTL-окна привилегий). Снапшоты
НЕзатронутых субъектов не перекомпилируются (тест P9 — счётчик компиляций). Offline-часы:
`expires_at` сравнивается с монотонным анкером лицензии/последнего sync — перевод часов назад
не воскрешает делегирование (INV-AZ-5).

## 5. RLS-компилятор (ADR-050; INV-AZ-6 — рукописный `CREATE POLICY` запрещён)

Пайплайн: `policy → нормализация предиката → PgPolicyStmt → канонический SQL → эталонный
дамп → CI-diff`. GUC-ключи канона: `axioma.org_id` / `axioma.user_id` (это и есть
«current_setting('app.org_id')-паттерн»; имена — по 06 §6.4, не менять).

```dart
class PgPolicyStmt {
  final String table; final String name;
  final PgCmd cmd;                              // SELECT | INSERT | UPDATE | DELETE | ALL
  final bool permissive;                        // false = RESTRICTIVE
  final String usingExpr; final String? withCheckExpr;
}

List<PgPolicyStmt> compileRls(Catalog catalog, List<Role> roles, List<Policy> policies) {
  final out = <PgPolicyStmt>[];
  for (final table in tenantTables) {           // реестр tenant-таблиц (в спайке 3–4 шт.)
    out.add(enableRls(table)); out.add(forceRls(table));   // FORCE — RV-2 I8, иначе owner обходит RLS молча
    out.add(tenantRestrictive(table));          // ⬇ ГЛАВНАЯ ловушка PG: tenant строго RESTRICTIVE (AND);
                                                //   PERMISSIVE-политики PG объединяет через OR —
                                                //   PERMISSIVE-tenant открыл бы кросс-org
    for (final action in [PgCmd.select, PgCmd.insert, PgCmd.update, PgCmd.delete]) {
      final scope = foldSources(sourcesFor(table.resourceType, action));
      // Свёртка (брифинг §5.1): scope = OR по всем источникам; среди дизъюнктов есть
      // БЕЗУСЛОВНЫЙ источник → весь scope = TRUE → политика НЕ генерится (остаётся tenant).
      // Правило корректности: RLS-allow ⊇ PDP-allow — расширять, НЕ сужать (иначе ложные отказы).
      if (scope != AxfTrue) out.add(permissivePolicy(table, action, renderScope(scope)));
    }
  }
  out.sortBy((s) => (s.table, s.name));         // детерминированный порядок — diff стабилен
  return out;
}
```

Эталонный SQL-шаблон (per tenant-таблица):

```sql
ALTER TABLE doc_document ENABLE ROW LEVEL SECURITY;
ALTER TABLE doc_document FORCE ROW LEVEL SECURITY;      -- без FORCE «вторая линия» молча выключена
-- 1) tenant-изоляция: RESTRICTIVE, всегда, USING + WITH CHECK (без WITH CHECK пройдёт INSERT чужого org_id)
CREATE POLICY axg_tenant ON doc_document AS RESTRICTIVE
  USING (org_id = current_setting('axioma.org_id', true))
  WITH CHECK (org_id = current_setting('axioma.org_id', true));
-- 2) resource-scope: PERMISSIVE (дизъюнкция источников), только если scope != TRUE
CREATE POLICY axg_scope_select ON doc_document AS PERMISSIVE FOR SELECT
  USING (created_by = current_setting('axioma.user_id', true) OR cost_center = '<из политики>');
```

`current_setting(..., true)` (missing_ok): нет настройки → NULL → строка невидима =
fail-closed, не ошибка запроса. Сессионный контекст: `SET LOCAL axioma.org_id = $1` внутри
транзакции (SET без LOCAL протекает через connection pool). Приложение подключается
не-owner-ролью `axioma_app`; superuser в runtime-цепочке запрещён.

**Компилируется** (06 §6.4): tenant-изоляция (всегда) + resource-scope по колонкам строки —
ownership (`created_by`), `cost_center`, статус (`state IN (...)`).
**НЕ компилируется — остаётся app-level (PDP)**: лимиты сумм с subject-атрибутами
(`post_limit_minor`, конверсия валют), `ai_tier`/AI-гейты, каналы (`context.channel`),
делегационная динамика (рецек делеганта), obligations (confirm/auditRead/reasonRequired/
dualControl), sensitivity-маскирование. Следствие (осознанное, RV-2 I8): кросс-org RLS режет
ТОЧНО; within-org RLS — суперсет PDP; SQLite-контур — RLS нет, PDP несёт всё (ADR-015).

CI-diff гейт (`bin/ci_diff.dart`): 1) компилятор → `expected.sql`; 2) применить на чистую
эталонную БД; 3) сравнить `pg_policy` (polname, polcmd, polpermissive, `pg_get_expr(polqual)`,
polwithcheck) эталона и живой БД — PG сам нормализует обе стороны (сырые строки НЕ сравнивать);
4) diff ≠ ∅ → exit 1. Diff двусторонний: рукописная политика ломает, удалённая сгенерированная — тоже.

## 6. PEP-мосты (эпик AZ, P5.3; в спайках НЕ реализуются) — где зовётся грань

Порядок в цепочке write-path (command-bus, 03 §7.1): `манифест-гейт модуля (статический,
дешевле) → PDP can() → obligations → handler`. Handler прав НЕ проверяет — custom-lint
запрещает `Authz` из domain-кода. PEP, не умеющий исполнить obligation, трактует её как deny
(fail-closed, contract-тест в `PluginContractTests`).

| PEP | Вызов | Ключевая механика |
|:---|:---|:---|
| 1. Command-bus middleware | `can()` с resource из типизированного target команды, ДО handler | deny → `PermissionFailure`; confirm-цикл RV-2 N1: 1-й вызов `confirmation_present=false` → allow+confirm → UI собирает подтверждение → 2-й вызов `=true` → obligation не эмитится; `dualControl` сверяет `first_approver_id != subject.id` по `authz_approval`; trace-ref → `sys_audit_record` (и на deny: `outcome=denied`) |
| 2. UI composition-gate | `canBatch()`/`effectiveAbilities()` на слиянии композиции (04 §5.1 шаг 2) | вклад без allow не рендерится (hide, не disable); порядок фильтров: PDP (может?) → персона (уместно?) → бюджет; персона никогда не расширяет права (INV-AZ-4) |
| 3. MCP tier-gate | subject = инициатор-человек, `actor_kind='ai'`; tier-матрица — политиками, не кодом | PEP кладёт `ai_tier=0` для actor=user (НЕ null); `ai_max_tier_for_action` резолвит PEP в скаляр; `explain_access` (Tier 0) рендерит `explain()` |
| 4. Read-audit | repository-слой исполняет `auditRead` ДО выдачи данных | запись в `authz_read_audit`; batch-чтения — одна запись со счётчиком (анти-шум) |

## 7. Тест-скелеты

### 7.1 Property-эквивалентность PDP↔RLS — `sp12_rls_compiler/test/equivalence_test.dart`

```dart
void main() {
  // Корпус: 2 org × ~500 строк/таблицу (owner/cost_center/state варьирует Random(seed));
  // ~40 субъектов-генератов. SP-12 использует ДВИЖОК SP-13 через path:-dependency —
  // эквивалентность меряется против того же PDP, что бенчмарк.
  test('R1: PDP.allow => RLS-visible; RLS-invisible => PDP.deny', () async {
    for (final subj in subjects) {
      final pdpAllowed = rows.where((r) =>
          pdp.can(subj, '${r.type}.read', r.asResourceRef(), ctx).effect == Effect.allow);
      final rlsVisible = await tx((s) async {                    // не-owner роль axioma_app
        await s.execute("SET LOCAL axioma.org_id = '${subj.orgId}'");
        await s.execute("SET LOCAL axioma.user_id = '${subj.id}'");
        return (await s.execute('SELECT id FROM ${table}')).idSet();
      });
      for (final r in pdpAllowed) { expect(rlsVisible, contains(r.id), reason: counterexample(subj, r)); }
      for (final r in rows.where((r) => !rlsVisible.contains(r.id))) {
        expect(pdp.can(subj, '${r.type}.read', r.asResourceRef(), ctx).effect, Effect.deny,
               reason: counterexample(subj, r));                 // минимальный контрпример + trace PDP
      }
    }
  });
  test('R2: кросс-org режется RLS даже при замоканном PDP-allow', () async { /* org A не видит строк org B */ });
  test('R8: RLS-allow ⊇ PDP-allow — вектор с лимитом суммы виден RLS при PDP.deny, это НЕ ошибка', () {});
}
```

### 7.2 Латентность — `sp13_pdp_latency/bin/bench.dart` (SP-13; критерии = вердикт спайка)

```dart
void main() {
  final ds = genDataset(seed: 0xA210);        // 50 ролей × 500 политик × 100 users × 10k решений; ~50/50 allow/deny
  cache.warmUp(ds.subjects); for (var i = 0; i < 2000; i++) { pdp.can(...); }   // JIT-прогрев
  final samples = <int>[];
  for (final d in ds.decisions) {             // p99 — по ИНДИВИДУАЛЬНЫМ сэмплам (benchmark_harness даёт
    final sw = Stopwatch()..start();          // только среднее по 10 — не годится)
    pdp.can(d.subject, d.action, d.resource, d.ctx);
    samples.add(sw.elapsedMicroseconds);
  }
  report(percentiles(samples));               // p50/p95/p99/max → results.json + REPORT.md
  // canBatch: 50 повторов × 200 пар, p99 пачки < 10 мс. Компиляция: 100 субъектов, p99 < 50 мс.
  // Адресная инвалидация: мутация роли #17 → перекомпилированы ТОЛЬКО её носители (счётчик), p99 остальных не деградирует.
  // Два прогона: dart run (JIT) и dart compile exe (AOT); критерий принимается по AOT.
}
```

Property-тесты P1–P9 (`test/property_test.dart`) и golden G1–G18 (`test/golden_test.dart` +
`golden_vectors.json`, формат `{subject, action, resource, context} → {effect, obligations[],
reason}`) — состав дословно из брифинга §7.1/§7.3, не сокращать. Генераторы: kiri_check 1.3.1;
не взлетит на Dart 3.12 — свой `Random(seed)` + фабрики, seed в лог (`glados` НЕ брать).

## 8. Как использовать (привязка к items)

- **P2.13 (SP-13 / SP-authz-2)**: создать `spikes/sp13_pdp_latency/` по дереву §0; типы §2,
  алгоритм §3, снапшот §4, бенч §7.2. DoD: P1–P9 + G1–G18 зелёные, p99-таблица AOT-колонкой
  в REPORT.md. Пороги не сошлись → вердикт «скорректирован» + профиль (аллокации раньше
  алгоритма) — эскалация в план, канон не править.
- **P2.12 (SP-12 / SP-authz-1)**: создать `spikes/sp12_rls_compiler/` (PDP-движок sp13 через
  `path:`); компилятор+рендер §5, тесты §7.1 + R3–R7 на `postgres:16` (docker). drift НЕ брать.
- **P5.3 (эпик AZ, IT-3)**: поднять типы/алгоритм спайков КАК ЕСТЬ в
  `axioma_contracts/lib/src/context/authz.dart` (грань §2) и `packages/axioma_authz/`
  (дерево §0); добавить Drift-схему §1, PEP-мосты §6, продуктовый RLS-пайплайн §5 в CI.
  Golden-файл переезжает без правок («права как тест»). AXF-evaluator — общий с `axioma_ui`
  (размещение shared-пакета — открытый вопрос 02 §8.5; дважды НЕ реализовывать).
- **Границы**: не писать парсер AXF (SP-UI-1); не делать deny-политик/иерархий ролей/полного
  ReBAC; не расширять атрибутный словарь 06 §4.2; строковые литералы прав — только константы каталога.
