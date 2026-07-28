---
type: implementation-brief
plan: erp
slice: SP-12/SP-13 (SP-authz-1 / SP-authz-2)
risk: high
target_repo: ~/projects/packages/axioma_erp_sdk
iteration: IT-1
canon:
  - 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/06_Roles_and_Access.md §2.2, §3, §4, §5, §6.4, §9, §10
  - 05-Projects/03-Packages/AxiomaErpSdk/plans/erp/00_MASTER_PLAN_V3.md §6 (стек-лок), §8 (SP-12/13), §9 (IT-1)
created: 2026-07-11
status: ready
---

# Implementation Brief — SP-12/SP-13: PDP `axioma_authz` (спайки IT-1)

> ⚠️ **Терминология.** PDP здесь = **Policy Decision Point** (точка принятия решений
> авторизации, канон `06_Roles_and_Access.md`), НЕ «pricing decision point / расчёт цен».
> Формулировка «расчёт цен» в постановке задачи — ошибка маркировки; канон плана erp
> однозначен: SP-12 = RLS-из-политик, SP-13 = латентность PDP `can()`. Ценообразования
> в этом срезе нет.

## 0. Что делаем, одним абзацем

Два спайка риска итерации IT-1 (каждый — отдельный PoC + mini-report «подтверждён /
скорректирован» в handoff):

- **SP-13 (SP-authz-2)** — доказать, что нормативный алгоритм PDP (06 §5.2) с
  compiled-snapshot-кэшем укладывается в бюджеты: `can()` **p99 < 1 мс** по прогретому
  снапшоту при **50 ролях × 500 политиках × 10k решений**; `canBatch()` **200 пар < 10 мс**;
  компиляция снапшота **< 50 мс**.
- **SP-12 (SP-authz-1)** — доказать, что PG RLS реально **компилируется** из тех же
  декларативных политик: компилятор policy→`CREATE POLICY` для tenant + ownership +
  cost_center предикатов; property-тест эквивалентности PDP↔RLS зелёный на PG;
  рукописная политика ломает CI-diff.

Это **spike-код, не продуктовый** (IT-1: «не трогать продуктовый код»). Дом:
`spikes/sp13_pdp_latency/` и `spikes/sp12_rls_compiler/` в репо `axioma_erp_sdk`
(отдельные Dart-пакеты, не в workspace-графе модулей). Результат спайков — вход эпика AZ
(IT-3), поэтому доменные типы писать так, чтобы их можно было поднять в
`axioma_contracts`/`axioma_authz` без переписывания (те же имена/сигнатуры, что 06 §5.1).

## 1. Инварианты (НЕ пересматривать — операционализируем)

Спайки обязаны демонстрировать соблюдение (полный текст — 06 §9):

| ID | Что обязана показать реализация спайка |
|:---|:---|
| INV-AZ-1 | deny-by-default тотально: нет ability в каталоге / нет источника / ошибка предиката → deny |
| INV-AZ-2 | `resource.org_id != subject.org_id → deny` ДО всех политик (шаг 0); в RLS кросс-org режется независимо от PDP |
| INV-AZ-5 | `expires_at NOT NULL`; истёкшее/отозванное делегирование = deny в том же вызове (без TTL-окна) |
| INV-AZ-6 | RLS только сгенерированный: ручной `CREATE POLICY` = fail CI-diff |
| INV-AZ-7 | атрибутный словарь конечен; deploy-атрибутов в политике нет — валидатор политик отклоняет атрибут вне словаря §4.2 |
| INV-AZ-9 | каждое allow несёт непустой trace |

Правило корректности RLS (06 §6.4): **RLS-allow ⊇ PDP-allow** — RLS консервативная
вторая линия, никогда не строже PDP. Некомпилируемое (лимиты сумм, ai_tier, каналы)
в RLS НЕ попадает.

## 2. Пины библиотек (Dart)

Базовый лок плана (00 §6) действует: Dart 3.12+, very_good_analysis 10.2, uuid 4.5.3 (v7),
decimal 3.2.4. Для спайков дополнительно:

| Пакет | Пин | Зачем | Источник (проверено 2026-07-11) |
|:---|:---|:---|:---|
| `postgres` | `^3.5.12` | прямое соединение к PG для SP-12 (создание ролей/политик, прогон RLS-запросов под `SET LOCAL`) | https://pub.dev/packages/postgres (3.5.12, ~30 дней назад) |
| `benchmark_harness` | `^2.4.0` | базовый harness SP-13; **p99 меряем своим кодом** (§5.4 — harness отдаёт среднее по 10 вызовам, перцентилей нет) | https://pub.dev/packages/benchmark_harness (2.4.0, verified tools.dart.dev) |
| `test` | `^1.31.2` | тест-раннер | https://pub.dev/packages/test (1.31.2) |
| `kiri_check` | `^1.3.1` | property-based генераторы — унификация волны IT-1/IT-4: SP-10 §6 назначен прецедентом property-фреймворка (kiri_check, живой, 2026-01-26); `glados` НЕ брать (дормант >2 лет, unverified uploader — SP-10 §6, epic-T §1). Если kiri_check мешает (shrinking/интеграция) — fallback: свой seeded-генератор на `Random(seed)` + `test` (см. §7.2) | https://pub.dev/packages/kiri_check (1.3.1, 2026-01-26) |
| `drift` / `drift_postgres` | **НЕ брать в спайки** | SP-12 работает по `postgres` напрямую — риск R-11 (`drift_postgres` 1.3.1, 13 мес. без релиза, "SQLite-first") не тащим в PoC; drift появится в эпике AZ через `axioma_data` | https://pub.dev/packages/drift (2.34.1) / https://pub.dev/packages/drift_postgres (1.3.1) |
| `petitparser` | `^7.0.2` — **только если** понадобится строковая форма предикатов | в спайках предикаты собираются как Dart-AST (парсер AXF — скоуп SP-UI-1, не наш) | https://pub.dev/packages/petitparser (7.0.2) |

PostgreSQL: **16.x** в docker (официальный образ `postgres:16`), поднимается
docker-compose/сервис-контейнером CI. [UNVERIFIED: точный minor 16.x — взять текущий
стабильный образ, для спайка minor не критичен.]

## 3. Общая часть: мини-модель PDP (используется обоими спайками)

### 3.1 Типы (зеркало 06 §5.1 — имена не менять)

```dart
typedef AbilityKey = String;            // 'fin.entry.post'
class Subject { final String id; final String orgId; final List<String> roleIds;
                final Map<String, Object?> attrs; }   // cost_center, post_limit_minor, ...
class ResourceRef { final String type; final String? id; final String? orgId; // null = глобальный (tax.rule, ref_*)
                    final Map<String, Object?> attrs; } // state, amount_minor, created_by, cost_center, ...
class AuthzContext { final String channel; final String actorKind; final int aiTier; // 0 для user, НЕ null
                     final Map<String, Object?> attrs; }
enum Effect { allow, deny }
class Obligation { final String kind; }  // confirm | auditRead | reasonRequired | dualControl
class Decision { final Effect effect; final List<Obligation> obligations;
                 final String reason;    // deny.no_such_ability | deny.no_ability | deny.condition | deny.cross_org | allow
                 final DecisionTrace trace; }
```

### 3.2 Предикаты AXF-подмножества

В спайке НЕ пишем парсер. Предикат = сериализуемый AST:

```dart
sealed class AxfExpr {}                       // Eq, Ne, Le, And, Or, Not, Attr(path), Lit(v), Ternary
Object? eval(AxfExpr e, AttrBag bag);         // AttrBag = subject.* / resource.* / context.*
```

Правила evaluator'а (нормативно, 06 §5.2 «тотальность»):
- атрибут вне словаря §4.2 **при сохранении политики** = ошибка валидации (словарь —
  захардкоженный `Set<String>` допустимых путей);
- атрибут из словаря, но отсутствующий в bag **на вычислении** = атом → `false` +
  warning в trace. НЕ исключение, НЕ null-пропагация в allow;
- никаких I/O, `now` приходит в `context.attrs` (инжектируемые часы — тестируемость).

### 3.3 Compiled snapshot (06 §5.5)

```
Snapshot per (orgId, userId, rulesVersion):
  effectiveAbilities: Map<AbilityKey, List<SourceEntry>>
    SourceEntry = { kind: role|delegation|grant, sourceId,
                    conditions: List<CompiledPredicate> }  // role_ability.condition_axf + применимые policy
  obligationsIndex: Map<AbilityKey, List<(CompiledPredicate?, Obligation)>>
  version: int
```

Компиляция: раскрыть роли (активные по `[valid_from, valid_to)` на `now`) + живые
делегирования (рекурсивная проверка делеганта — §4 шаг 2) + resource_grants; привязать
политики к источникам по `target_kind` (ability / role / resource_type — семантика
06 §5.2 шаг 4); предикаты «скомпилировать» в замыкания `bool Function(AttrBag)`.
Ресурсозависимые условия вычисляются на вызове `can()`, subject-константы — сворачиваются
при компиляции.

Инвалидация — **адресная** (RV-2 I2): `authz_rules_version` держит per-subject счётчик +
org-счётчик (только глобальные policy-изменения). В спайке моделируется in-memory
`Map<(org, subject?), int>`; тест кэш-когерентности — §7.1.

## 4. SP-13 — алгоритм `can()` (нормативный псевдокод; зеркало 06 §5.2)

```
Decision can(subject, action, resource, ctx):
  0. if resource.orgId != null && resource.orgId != subject.orgId:
       return deny('deny.cross_org')                       # ДО каталога и политик, INV-AZ-2
     # resource.orgId == null (tax.rule, ref_*, regc.package) — шаг 0 ПРОПУСКАЕТСЯ (RV-2 B1)
  1. if action ∉ каталог abilities (или ability.status == orphaned):
       return deny('deny.no_such_ability')
  2. sources = snapshot.effectiveAbilities[action]          # роли + делегирования + grants
     # делегирования: ребро живо (now < expires_at, !revoked) И делегант ВСЁ ЕЩЁ обладает
     # правом на «сейчас» — рекурсивный рецек (RV-2 I1); делегированная РОЛЬ разворачивается
     # в её ТЕКУЩИЙ состав
  3. if sources.isEmpty: return deny('deny.no_ability')
  4. survivors = [s for s in sources
                  if all(cond(bag) == true for cond in s.conditions)]
     # ЛЮБОЕ ложное allow-if гасит источник; источник без условий — выживает;
     # ошибка/неизвестный атрибут в предикате = false + warning (fail-closed)
  5. if survivors.isEmpty: return deny('deny.condition')
  6. obligations = union(идемпотентно, по всем применимым obligation-политикам,
                         чей предикат-условие == true)      # напр. confirm при !ctx.confirmation_present
  7. return allow(obligations, trace: шаги 2–6 с версиями записей,
                  строки отсортированы по (priority, id))   # перестановочная инвариантность
```

Свойства, которые обязаны выполняться по построению (проверяются тестами §7.1):
deny-overrides (нет allow, перекрывающего шаги 0–1); перестановочная инвариантность
(порядок политик не влияет на effect/obligations); тотальность (исключений на валидных
входах нет).

`canBatch(subject, pairs, ctx)`: один снапшот-lookup, общий AttrBag-каркас, цикл по парам.
НЕ вызывать `can()` в лоб N раз с пере-резолвом снапшота — бюджет 200 пар < 10 мс
достигается амортизацией.

### 4.1 Генератор бенчмарк-датасета (детерминированный, seed фиксирован)

```
seed = 0xA210            # в mini-report указать; повторный прогон бит-в-бит
50 ролей: builtin-подобные (8 шт. из 06 §7.1 как золотое ядро) + 42 синтетических
  (5–40 abilities каждая, 30% role_ability с condition_axf)
каталог abilities: ~400 ключей по таксономии §3.1–3.2 (fin.*, doc.*, party.*, plg_*)
500 политик: target_kind ∈ {ability: 60%, role: 25%, resource_type: 15%};
  effect ∈ {allow-if: 70%, obligation: 30%}; предикаты — из библиотеки §4.3
  (статусный гейт, лимит суммы, cost_center, ownership, ai-гейт, канал)
субъекты: 100 users × (1–4 роли), 10% с делегированиями (глубина 1), 5% с grants
решения: 10k случайных (subject, action, resource, ctx); ~50% ожидаемых deny
  (метрика меряется на смеси allow/deny — deny часто дешевле, нельзя мерить только его)
```

### 4.2 Методика замера (ловушки — §6.1)

1. Прогрев: скомпилировать снапшоты всех субъектов, прогнать 2k решений вхолостую (JIT).
2. Мерить `Stopwatch.elapsedMicroseconds` **на каждый одиночный `can()`** (не среднее
   по пачке), собрать все 10k сэмплов → отсортировать → p50/p95/p99/max в отчёт.
3. Два прогона: JIT (`dart run`) и **AOT** (`dart compile exe`) — продуктовый контур
   standalone работает AOT; в mini-report обе колонки, критерий принимается по AOT.
4. `canBatch`: 50 повторов по 200 пар, p99 длительности пачки.
5. Компиляция снапшота: 100 субъектов, p99 < 50 мс каждый.
6. Отчёт — таблица в `spikes/sp13_pdp_latency/REPORT.md` + машинный `results.json`.

## 5. SP-12 — компилятор policy→RLS

### 5.1 Компилируемое подмножество (06 §6.4, нормативно)

| Класс | RLS-предикат | Всегда/опц. |
|:---|:---|:---|
| Tenant-изоляция | `org_id = current_setting('axioma.org_id', true)::text` (тип к схеме: ULID = text) | **всегда**, на каждой tenant-таблице |
| Ownership | `created_by = current_setting('axioma.user_id', true)::text` | если у subject НЕТ ни одного источника ability шире ownership |
| cost_center | `cost_center = <значение из компилируемой политики>` | аналогично |
| Статус | `state IN (...)` | из статусного гейта, если единственный источник — условный |

**Некомпилируемое** (лимиты сумм с subject-атрибутами, `ai_tier`, каналы,
делегационная динамика) — в RLS не попадает; строка остаётся видимой (RLS-allow ⊇
PDP-allow), точное решение — PDP.

Ключевое упрощение спайка (честное, зафиксировать в mini-report): RLS в v1 — это
**tenant-изоляция точно + грубый resource-scope**. Если хотя бы один источник права
субъекта на тип безусловен (напр. роль accountant читает все `doc.document` org) —
resource-scope предикат на этот тип для этого субъекта НЕ генерится (иначе RLS стала бы
строже PDP → ложные отказы). Правило свёртки: `RLS_scope(type) = OR по всем источникам`
→ если среди дизъюнктов есть безусловный, весь scope = `true` (остаётся только tenant).

### 5.2 Схема генерации (PERMISSIVE/RESTRICTIVE — главная ловушка PG)

PG объединяет несколько **PERMISSIVE**-политик через **OR** — если tenant-изоляция и
resource-scope обе PERMISSIVE, scope-политика **откроет кросс-org** (`OR`!). Норматив:

```sql
-- 1) tenant: RESTRICTIVE (AND-семантика, режет всегда)
CREATE POLICY axg_tenant ON doc_document AS RESTRICTIVE
  USING (org_id = current_setting('axioma.org_id', true));
-- 2) resource-scope: PERMISSIVE (дизъюнкция источников)
CREATE POLICY axg_scope_read ON doc_document AS PERMISSIVE FOR SELECT
  USING (created_by = current_setting('axioma.user_id', true) OR <...>);
-- 3) обвязка (per table):
ALTER TABLE doc_document ENABLE ROW LEVEL SECURITY;
ALTER TABLE doc_document FORCE ROW LEVEL SECURITY;   -- RV-2 I8: без FORCE owner обходит RLS
```

Приложение подключается **не-owner ролью** (`axioma_app`), суперпользователь в
runtime-цепочке запрещён. `current_setting(..., true)` (missing_ok) — отсутствие
настройки даёт NULL → сравнение NULL = NULL → строка невидима = **fail-closed**, а не
ошибка всего запроса. Сессионный контекст: `SET LOCAL axioma.org_id = $1` внутри
транзакции (транзакционность — чтобы pooling не протекал контекстом между запросами).

### 5.3 Пайплайн компилятора (псевдокод)

```
compileRls(catalog, roles, policies) -> List<PgPolicyStmt>:
  for table in tenantTables:                        # реестр таблиц спайка: 3–4 шт.
    emit(enableRls, forceRls, tenantRestrictive)
    for action in {SELECT, INSERT, UPDATE, DELETE}:
      scope = fold(sources on resource_type(table), action)   # §5.1 свёртка
      if scope != TRUE: emit(permissivePolicy(action, scope))
  order: детерминированный (table, policyName) — diff стабилен
render -> канонический SQL-текст (один формат пробелов/кавычек)
```

### 5.4 CI-diff гейт (INV-AZ-6)

```
1. компилятор → expected.sql (канонизированный)
2. живая БД → SELECT polname, polcmd, polpermissive, pg_get_expr(polqual, polrelid), ...
   FROM pg_policy JOIN pg_class ... WHERE relname IN (tenantTables)
   → канонизировать тем же рендером
3. diff != ∅ → exit 1
Тест гейта: руками `CREATE POLICY hand_made ...` → пайплайн обязан упасть;
удалить сгенерированную политику → тоже упасть (diff двусторонний).
```

⚠️ Канонизация: `pg_get_expr` возвращает нормализованный PG-текст (скобки, регистры,
явные касты) — сравнивать НЕ сырые строки компилятора, а «политика-объект»
(name, cmd, permissive, roles, качественно-нормализованный предикат). Проще всего:
применить expected.sql на чистую схему в отдельной БД и сравнить `pg_policy` двух БД —
PG сам нормализует обе стороны.

### 5.5 Property-тест эквивалентности (критерий спайка)

```
∀ (subject, row) из генеративного корпуса:
   PDP.allow(subject, '<type>.read', row)  ⇒  row ∈ RLS-SELECT(subject)
   row ∉ RLS-SELECT(subject)               ⇒  PDP.deny(subject, ...)
кросс-org: row.org_id != subject.org_id ⇒ row ∉ RLS-SELECT независимо от PDP
```

Реализация: засеять 2 org × ~500 строк на таблицу (owner/cost_center/state
варьируются генератором с фиксированным seed); для каждого из ~40 сгенерированных
субъектов: (а) прогнать PDP по всем строкам in-memory; (б) под `SET LOCAL axioma.*`
выбрать `SELECT id FROM t` не-owner ролью; (в) проверить включения. Несовпадение —
печатать минимальный контрпример (subject, row, оба вердикта, trace PDP).

## 6. Известные ловушки (обязательны к учёту; где ломались предыдущие реализации)

### 6.1 SP-13 / бенчмарк
- `benchmark_harness` отдаёт **среднее по 10 вызовам** — p99 из него не извлечь;
  перцентили только по индивидуальным сэмплам (свой harness, §4.2).
- JIT-прогрев: первые сотни вызовов до оптимизации в 10–100× медленнее — без прогрева
  p99 фиктивен. AOT-прогон обязателен (продовый режим).
- GC-паузы попадают в хвост: не аллоцировать в горячем пути (`can()` по снапшоту не
  должен создавать промежуточных списков; trace — лениво/из пула; Decision без
  вложенных копий). Если p99 не сходится при p50 << 1 мс — смотреть аллокации
  (`dart --observe` / devtools memory), а не «оптимизировать алгоритм».
- Мерить смесь allow/deny (~50/50): deny на шаге 0–1 — O(1) и дёшев, лукавая выборка
  «в основном deny» даст ложное p99.
- `Stopwatch` тикает микросекундами — для суб-миллисекундных замеров ок, но не мерить
  наносекундные фрагменты по отдельности.

### 6.2 Семантика PDP (где реализации ошибаются)
- **Шаг 0 и глобальные ресурсы**: `resource.org_id == null` (tax.rule, ref_*,
  regc.package) шаг 0 ПРОПУСКАЕТ. Реализация «`org_id ?? '' != subject.orgId` → deny»
  молча отклонит чтение любого справочника всем (RV-2 B1).
- **`ai_tier` для человека = 0, не null**: null в предикате `context.ai_tier <= 1`
  = false (fail-closed) → ai-гейт погасит ЧЕЛОВЕКА. PEP всегда кладёт 0 для actor=user.
- **Делегант-рецек (RV-2 I1)**: живость ребра ≠ живость права. Отзыв роли у делеганта
  обязан гасить делегата **в том же вызове**, без отзыва самого ребра. В снапшоте
  делегата — зависимость от rules_version делеганта (инвалидация метит обоих).
- **Делегированная роль = ТЕКУЩИЙ состав**: снапшотить состав роли на момент
  делегирования — ошибка; состав меняется → делегированный набор меняется.
- **`target_kind: resource_type` гасит ВСЕ ability типа** (RV-2 I6) — не сужать
  до «только read». Семантику привязки политики к источникам не «улучшать».
- **Obligations идемпотентны**: два источника с `confirm` → одна obligation в Decision.
- **`confirm`-цикл без двойного запроса** (RV-2 N1): obligation-policy `confirm` несёт
  условие `!context.confirmation_present`; на повторном вызове с
  `confirmation_present=true` obligation не эмитится. В спайке — golden-вектор.
- **Часы назад не воскрешают делегирование** (INV-AZ-5/06 §5.5): сравнение
  `expires_at` — с монотонным анкером, не с wall-clock. В спайке часы инжектируются →
  тест «перевод назад» тривиален.
- **Кэш-шторм** (RV-2 I2): org-широкая инвалидация на любую authz-мутацию убивает
  p99 на busy-тенанте. Только адресная (изменённая роль → её носители; делегирование →
  делегат+делегант; org-политика → все). Часть критерия SP-13: бенч-сценарий
  «мутация роли #17 → инвалидированы только её носители, p99 остальных не деградирует».

### 6.3 SP-12 / PG RLS
- **PERMISSIVE OR-ловушка** — §5.2. Tenant строго RESTRICTIVE. Это ошибка №1 всех
  самодельных RLS-схем.
- **FORCE ROW LEVEL SECURITY** — без него owner таблицы обходит RLS молча (вторая
  линия «выключена», RV-2 I8). Проверять contract-тестом: под owner-ролью без FORCE
  тест обязан ПАДАТЬ (демонстрация), с FORCE — строки режутся.
- **`current_setting` без `missing_ok`** бросает ошибку на всю сессию/запрос;
  с `true` → NULL → невидимость (fail-closed). Использовать двухаргументную форму.
- **Connection pooling**: `SET` (без LOCAL) протекает через пул на чужой запрос —
  только `SET LOCAL` в транзакции.
- **RLS и INSERT/UPDATE**: `USING` фильтрует видимость, `WITH CHECK` — записываемое.
  Для tenant-политики обязателен и `WITH CHECK` (иначе вставка чужого org_id пройдёт).
- **Строгость наоборот**: RLS строже PDP = ложные отказы, диагностируемые хуже утечек
  (канон §6.4). Свёртка источников (§5.1) обязана расширять, не сужать.
- **Сравнение SQL-текстов в diff**: `pg_get_expr` нормализует — сравнивать через
  «применить на эталонную БД и сравнить каталоги» (§5.4), не строки.

## 7. Тест-оракулы (обязаны существовать; спайк без них не принимается)

### 7.1 Property-тесты SP-13 (подмножество 06 §10.1, in-memory)

| # | Свойство | Оракул |
|:---|:---|:---|
| P1 | Deny-by-default | ∀ (subject, ability∉каталог) → `deny.no_such_ability`; ∀ ability без источника → `deny.no_ability` |
| P2 | Детерминизм | `can()` дважды на одном входе → идентичные Decision и trace-hash |
| P3 | Перестановочность | random-пермутация списка политик/ролей → effect и obligations не меняются (trace — только порядок строк) |
| P4 | Кросс-org | ∀ генерируемая комбинация ролей/grants: ресурс чужого org → deny; глобальный (org_id=null) — НЕ отклоняется шагом 0 |
| P5 | Делегирование | grant→expire/revoke → deny в следующем вызове; отзыв права у делеганта → deny у делегата; перевод часов назад → не воскрешает |
| P6 | Монотонность отзыва | удаление любого источника не превращает чей-то deny в allow |
| P7 | Fail-closed | предикат с отсутствующим/битым атрибутом → атом false + warning в trace, исключений нет (fuzz по AttrBag) |
| P8 | Trace-полнота | ∀ allow: trace содержит источник (роль/делегирование/grant) и все прошедшие условия |
| P9 | Кэш-когерентность | ∀ мутация: следующий `can()` видит новую версию; снапшоты незатронутых субъектов НЕ инвалидированы (счётчик компиляций) |

### 7.2 Генераторы

kiri_check 1.3.1 (прецедент SP-10 §6, унификация волны) — если работает на Dart 3.12; иначе свой мини-генератор:
`Random(seed)` + фабрики (роль/политика/субъект/ресурс) + shrink не обязателен для
спайка (при падении печатать seed и полный вход — воспроизводимость важнее shrink).
Seed каждого прогона — в лог; CI гоняет фиксированный seed + один случайный.

### 7.3 Golden-векторы (матрица «права как тест»; файл `golden_vectors.json` + тест-раннер)

Формат вектора: `{subject, action, resource, context} → {effect, obligations[], reason}`.
Обязательный минимум (builtin-роли 06 §7.1 × ключевые сценарии):

| # | Вектор | Ожидание |
|:---|:---|:---|
| G1 | accountant, `fin.entry.post`, amount 50_000 ≤ лимит 100_000, same currency | allow |
| G2 | accountant, `fin.entry.post`, amount 150_000 > лимит | `deny.condition` |
| G3 | accountant **без заданного лимита**, `fin.entry.post` | `deny.condition` (RV-2 N4: незаданный лимит = deny, не unlimited) |
| G4 | employee, `doc.draft.read`, `created_by == subject.id` | allow |
| G5 | employee, `doc.draft.read`, чужой draft | `deny.condition` |
| G6 | любой субъект, любой ресурс чужого org | `deny.cross_org` (до политик) |
| G7 | любой субъект, `tax.rule.read` (org_id=null) при наличии ability | allow (шаг 0 пропущен) |
| G8 | actor=ai tier 1, `doc.draft.create` (state=draft) | allow |
| G9 | actor=ai tier 2, `fin.entry.post`, `confirmation_present=false` | allow + obligation `confirm` |
| G10 | actor=ai tier 2, тот же вызов, `confirmation_present=true` | allow, obligations пусты (RV-2 N1) |
| G11 | actor=ai любой tier, ability c `ai_forbidden=true` (`payment.execute`) | deny (auto-guard `context.actor_kind != 'ai'`) |
| G12 | actor=user, политика ai-гейта присутствует, `ai_tier=0` | allow (ai_tier=0, не null — человек не гасится) |
| G13 | делегат по истёкшему делегированию | `deny.no_ability` |
| G14 | делегат жив, но у делеганта отозвана роль | `deny.no_ability` (рецек делеганта) |
| G15 | instance_admin, `doc.document.read` данных org | deny (ярус ≠ данные org) |
| G16 | auditor, `party.party.read` sensitive | allow + obligation `auditRead` |
| G17 | chief_accountant, `fin.period.reopen` | allow + obligation `reasonRequired` |
| G18 | ability `orphaned` (модуль деактивирован) | `deny.no_such_ability` |

Golden-файл версионируется со спайком; при подъёме в эпик AZ переезжает как есть
(«права как тест», 06 §10.1).

### 7.4 Тесты SP-12 (на PG, docker)

| # | Тест | Оракул |
|:---|:---|:---|
| R1 | Эквивалентность (property, §5.5) | `PDP.allow ⇒ RLS.allow` и `RLS.deny ⇒ PDP.deny` на всём корпусе; контрпример печатается минимальным |
| R2 | Кросс-org режется RLS всегда | субъект org A не видит ни одной строки org B прямым SELECT, даже при «сломанном» (замоканном allow) PDP |
| R3 | CI-diff: ручная политика | `CREATE POLICY hand_made` → гейт падает |
| R4 | CI-diff: удалённая политика | DROP сгенерированной → гейт падает |
| R5 | FORCE RLS | под owner-ролью строки режутся (FORCE), контроль-прогон без FORCE демонстрирует обход |
| R6 | Fail-closed контекст | без `SET LOCAL axioma.org_id` SELECT возвращает 0 строк, не ошибку |
| R7 | WITH CHECK | INSERT строки с чужим `org_id` под app-ролью отклоняется |
| R8 | RLS-allow ⊇ PDP-allow | направленность: существует вектор, где RLS видит строку, а PDP → deny (лимит суммы) — тест фиксирует, что это НЕ считается ошибкой эквивалентности |

### 7.5 Бенчмарк-оракулы SP-13 (критерии «подтверждён»)

| Метрика | Порог | Метод |
|:---|:---|:---|
| `can()` p99, прогретый снапшот, AOT | **< 1 мс** | 10k решений, 50 ролей × 500 политик, §4.1–4.2 |
| `canBatch()` 200 пар | **< 10 мс** p99 | 50 повторов |
| Компиляция снапшота | **< 50 мс** p99 | 100 субъектов |
| Адресная инвалидация | мутация роли инвалидирует только носителей | счётчик перекомпиляций + p99 остальных не деградирует |

Пороги не проходят → спайк = «скорректирован»: в mini-report — профиль (где время),
варианты (плоский bitmap abilities / интернирование ключей / предвычисление
resource-независимых условий) и предложение правки бюджета ТОЛЬКО как эскалация
в план (инварианты и бюджеты канона самим спайком не правятся).

## 8. Структура спайков в репо

```
spikes/
  sp13_pdp_latency/
    pubspec.yaml            # test, benchmark_harness, kiri_check (опц.)
    lib/model.dart          # типы §3.1 (зеркало 06 §5.1)
    lib/axf.dart            # AST + evaluator §3.2 + словарь атрибутов §4.2
    lib/snapshot.dart       # компилятор снапшота + адресная инвалидация
    lib/pdp.dart            # can()/canBatch() — алгоритм §4
    lib/gen.dart            # seeded-генераторы датасета §4.1
    bin/bench.dart          # harness с перцентилями §4.2 → results.json
    test/property_test.dart # P1–P9
    test/golden_test.dart   # G1–G18 (golden_vectors.json)
    REPORT.md               # mini-report: вердикт подтверждён/скорректирован + числа
  sp12_rls_compiler/
    pubspec.yaml            # postgres ^3.5.12, test
    lib/compiler.dart       # policy → PgPolicyStmt §5.3
    lib/render.dart         # канонический SQL + diff-модель §5.4
    bin/ci_diff.dart        # гейт: exit 1 при расхождении
    docker-compose.yaml     # postgres:16
    test/equivalence_test.dart  # R1–R2 (переиспользует lib SP-13 через path-dependency)
    test/ci_diff_test.dart      # R3–R5
    test/failclosed_test.dart   # R6–R7
    REPORT.md
```

SP-12 переиспользует PDP-модель SP-13 через `path:`-зависимость — эквивалентность
меряется против ТОГО ЖЕ движка, что бенчмарк (иначе спайки доказывают разные вещи).

## 9. Definition of Done (свод; из 00 §9 IT-1 + 06 §10.2)

- [ ] SP-13: p99-таблица (§7.5) в REPORT.md, AOT-колонкой; критерии либо зелёные, либо
      вердикт «скорректирован» с профилем и предложением (эскалация, не правка канона).
- [ ] SP-13: P1–P9 и G1–G18 зелёные (`dart test`), seed'ы залогированы.
- [ ] SP-12: property-тест эквивалентности PDP↔RLS зелёный на PG (docker).
- [ ] SP-12: ручная политика ломает CI-diff (R3/R4 зелёные).
- [ ] Оба REPORT.md несут вердикт «подтверждён/скорректирован» + конфликты с планом
      (если найдены) — для handoff.
- [ ] Продуктовый код (модули `axioma_*`) не тронут; спайки не в workspace-графе.
- [ ] Никаких строковых литералов прав вне констант каталога спайка (дисциплина §3.4
      репетируется уже здесь).

## 10. Что НЕ делать (за границей среза)

- Не писать парсер AXF из строк (SP-UI-1) — только AST-evaluator.
- Не тащить drift/drift_postgres в спайки (R-11; PG — напрямую через `postgres`).
- Не реализовывать PEP-мосты (command-bus/composition-gate/MCP) — это эпик AZ (IT-3).
- Не делать deny-политик/иерархию ролей/полный ReBAC — их нет by design (06 §1.3).
- Не изобретать вторую таксономию действий и не расширять атрибутный словарь §4.2.
- Не пересматривать бюджеты p99 и инварианты INV-AZ-* — при недостижимости порога
  фиксировать в mini-report как эскалацию.
