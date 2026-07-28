---
type: rag-finding
plan: ERP-IMPL
cluster: SP-12 RLS-из-политик (P2.12, несущий)
verified: 2026-07-12
tool: perplexity-web (4 запроса) + WebFetch postgresql.org (верификация set_config)
sources:
  - https://www.postgresql.org/docs/current/ddl-rowsecurity.html
  - https://www.postgresql.org/docs/current/functions-admin.html
  - https://dba.stackexchange.com/questions/232789/postgres-row-level-security-policy-optimizes-poorly-compared-to-inline-version
  - https://www.bytebase.com/blog/postgres-row-level-security-footguns/
  - https://www.crunchydata.com/blog/row-level-security-for-tenants-in-postgres
  - https://www.pgedge.com/blog/it-depends-using-session-variables-in-postgres
  - https://www.osohq.com/post/authorization-logic-into-sql
  - https://www.osohq.com/docs/reference/sdks/local-authorization
  - https://learn.graphile.org/docs/PostgreSQL_Row_Level_Security_Infosheet.pdf
  - https://github.com/graphile/examples/blob/master/db/CONVENTIONS.md
  - https://supaexplorer.com/dev-notes/10-real-world-rls-patterns-for-supabase-with-policy-snippets.html
  - https://tomodahinata.com/en/blog/supabase-rls-production-multi-tenancy-patterns
  - https://tomodahinata.com/en/blog/postgresql-connection-pooling-pgbouncer-serverless-guide
  - https://cloak.software/blog/authorization-postgres-rls/
  - https://sigmoid.at/post/2021/09/23/postgresql_row_level_security/
  - https://dev.to/ashwin_sridhar_koto7/does-postgres-rls-actually-ruin-performance-lets-look-at-the-data-24jf
---

# RAG-P2: SP-12 RLS-из-политик — жатва 2026-07-12

## 1. Вердикты

| Факт | Вердикт | Источник | Дата |
|:--|:--|:--|:--|
| `set_config(name, value, is_local)`: **`is_local=true` = transaction-local** (SET LOCAL), `false` = session | ✅ CONFIRMED по офиц. докам. ⚠️ Синтез Perplexity в одном месте **инвертировал** параметр — не копировать из блогов, семантика ниже в Cookbook | postgresql.org/docs/current/functions-admin.html | 2026-07-12 |
| `current_setting(name, true)` (missing_ok) → **NULL** если GUC не задан; без второго параметра — ERROR `unrecognized configuration parameter` | ✅ CONFIRMED (офиц. доки) | postgresql.org functions-admin | 2026-07-12 |
| Пустая строка в GUC появляется ТОЛЬКО если её явно записали (`set_config(name,'',...)`); «missing GUC returns empty string» — миф. Но `''::uuid` падает → страховка `NULLIF(...,'')` обязательна | ✅ CONFIRMED | postgresql.org + pgedge.com | 2026-07-12 |
| `tenant_id = NULL` в USING → FALSE → **deny-by-default при незаданном контексте** (fail-closed) | ✅ CONFIRMED (SQL trivalent logic + практика Crunchy) | crunchydata.com RLS for tenants | 2026-07-12 |
| RLS-политика с коррелированным подзапросом планируется ХУЖЕ, чем тот же предикат инлайном в WHERE: планировщик не сворачивает константы в подзапрос политики | ✅ CONFIRMED (воспроизводимый кейс) | dba.stackexchange q/232789 | 2026-07-12 |
| Предикат вида `org_id = current_setting('app.org_id', true)::uuid` — планировщик трактует как константу, index scan по `(org_id)` работает | ✅ CONFIRMED (консенсус всех источников) | bytebase, crunchydata, sigmoid.at | 2026-07-12 |
| Helper-функция в USING блокирует index usage, ЕСЛИ она не инлайнится; инлайнится только `LANGUAGE sql STABLE` (не plpgsql) | ✅ CONFIRMED (практика; инлайнинг SQL-функций — документированное поведение PG) | bytebase footguns, sigmoid.at | 2026-07-12 |
| Не-LEAKPROOF функции в квалах под RLS не пушатся к функциональным индексам → внезапные seq scan (в т.ч. `lower()` не leakproof) | ✅ CONFIRMED | bytebase footguns, PG docs ddl-rowsecurity | 2026-07-12 |
| `FORCE ROW LEVEL SECURITY` распространяет RLS на владельца таблицы; без него owner молча обходит политики (в т.ч. в тестах/EXPLAIN — ложные планы и ложно-зелёные тесты) | ✅ CONFIRMED | PG docs ddl-rowsecurity | 2026-07-12 |
| PgBouncer `pool_mode=transaction` теряет session-GUC между транзакциями → единственный безопасный паттерн: `SET LOCAL`/`set_config(...,true)` внутри явной транзакции | ✅ CONFIRMED | pgedge, tomodahinata pgbouncer guide | 2026-07-12 |
| Готового off-the-shelf «ABAC-движок → CREATE POLICY» компилятора НЕТ: Oso компилирует политики в SQL-фильтры запросов (Local Authorization), но не в CREATE POLICY; Supabase/PostGraphile — ручные конвенции RLS | ✅ CONFIRMED (осмотр prior art) → собственный компилятор в SP-12 оправдан | osohq.com authorization-logic-into-sql, learn.graphile.org | 2026-07-12 |
| Zanzibar-to-SQL паттерн: relation-tuples таблица + `EXISTS`-предикат в USING — рабочий способ выразить ReBAC в RLS | ✅ CONFIRMED (паттерн), перф на больших membership — см. перф-правила | osohq, supaexplorer | 2026-07-12 |
| Дифференциальный тест «два пути»: baseline через BYPASSRLS-роль + фильтр PDP vs тот же запрос под RLS-ролью; сверка множеств PK | ✅ CONFIRMED как отраслевой паттерн (property-based + golden fixtures) | cloak.software, PG docs | 2026-07-12 |
| Permissive-политики комбинируются через OR, restrictive — через AND; permissive по умолчанию | ✅ CONFIRMED | PG docs ddl-rowsecurity | 2026-07-12 |
| Generic plan (prepared statements) не видит фактическое значение GUC при планировании → оценки селективности «средние»; для горячих таблиц — `plan_cache_mode=force_custom_plan` точечно | 🟡 PLAUSIBLE (механизм подтверждён, величина эффекта зависит от данных — замерить в спайке) | dba.stackexchange, bytebase | 2026-07-12 |

## 2. Cookbook для исполнителя

### 2.1 Шаблон генерируемой политики (target IR компилятора)

Каждая единица генерации = (table, command) → одна политика. Канонический вид:

```sql
-- Прелюдия per-table (генерируется один раз на таблицу):
ALTER TABLE doc_item ENABLE ROW LEVEL SECURITY;
ALTER TABLE doc_item FORCE ROW LEVEL SECURITY;  -- ОБЯЗАТЕЛЬНО: app-роль владеет таблицами → без FORCE owner обходит RLS

-- Deny-by-default даёт сам PG: RLS enabled + ни одна политика не совпала = 0 строк.
-- Компилятор НЕ генерирует "allow all" заглушек.

-- Шаблон SELECT-политики (простой org-предикат — быстрый путь):
CREATE POLICY az_doc_item_select ON doc_item
  FOR SELECT
  TO axioma_app                                   -- всегда явный TO <app-role>
  USING (
    org_id = NULLIF(current_setting('app.org_id', true), '')::uuid
  );

-- Шаблон INSERT (только WITH CHECK):
CREATE POLICY az_doc_item_insert ON doc_item
  FOR INSERT TO axioma_app
  WITH CHECK (
    org_id = NULLIF(current_setting('app.org_id', true), '')::uuid
  );

-- Шаблон UPDATE (USING = видимость старой строки, WITH CHECK = валидность новой):
CREATE POLICY az_doc_item_update ON doc_item
  FOR UPDATE TO axioma_app
  USING     (org_id = NULLIF(current_setting('app.org_id', true), '')::uuid)
  WITH CHECK (org_id = NULLIF(current_setting('app.org_id', true), '')::uuid);

-- Шаблон DELETE (только USING):
CREATE POLICY az_doc_item_delete ON doc_item
  FOR DELETE TO axioma_app
  USING (org_id = NULLIF(current_setting('app.org_id', true), '')::uuid);
```

Правила маппинга ABAC-подмножества → SQL:
- `subject.org == resource.org_id` → `org_id = NULLIF(current_setting('app.org_id', true), '')::uuid`;
- `subject.id == resource.owner_id` → `owner_id = NULLIF(current_setting('app.subject_id', true), '')::uuid`;
- атрибут-флаг → `COALESCE(current_setting('app.<flag>', true), 'false') = 'true'`;
- OR-ветки правила («owner OR admin») → **отдельные PERMISSIVE-политики** (PG сам OR-ит), а не один гигантский предикат;
- глобальные инварианты («org активна») → одна `AS RESTRICTIVE` политика на таблицу (AND поверх всех permissive);
- membership/ReBAC-правило → `EXISTS`-подзапрос строго по шаблону (см. перф-правила 2.5):
```sql
USING (
  EXISTS (
    SELECT 1 FROM authz_grant g
    WHERE g.resource_id = doc_item.id
      AND g.subject_id  = NULLIF(current_setting('app.subject_id', true), '')::uuid
      AND g.ability     = 'doc.read'
  )
)
```
- имя политики детерминировано: `az_<table>_<cmd>[_<rule_slug>]` — это ключ diff-гейта.

Хелперы: если нужны (повторяемость выражения), — ТОЛЬКО инлайнящиеся:
```sql
CREATE FUNCTION app_current_org() RETURNS uuid
LANGUAGE sql STABLE                       -- НЕ plpgsql: plpgsql не инлайнится → ломает index scan
AS $$ SELECT NULLIF(current_setting('app.org_id', true), '')::uuid $$;
```

### 2.2 Session-var паттерн (пул соединений)

**Точная семантика (верифицировано по postgresql.org, Perplexity-блоги врут в обе стороны):**
- `set_config('app.org_id', $v, true)` = `SET LOCAL` = **до конца текущей транзакции**;
- `set_config('app.org_id', $v, false)` = `SET` = до конца сессии (ЗАПРЕЩЕНО с пулом: PgBouncer transaction-mode перемешивает сессии между клиентами);
- `current_setting('app.org_id', true)` → NULL если не задан (fail-closed через `x = NULL → FALSE`);
- `current_setting('app.org_id')` без missing_ok → ERROR — использовать только в тестах, где «нет контекста» = баг.

Канонический unit-of-work (Dart, пакет `postgres`; в спайке — прямое соединение):

```dart
Future<T> withOrgContext<T>(
  Connection conn, {
  required String orgId,
  required String subjectId,
  required Future<T> Function(Session) action,
}) {
  return conn.runTx((tx) async {
    // is_local: true → SET LOCAL → умирает на COMMIT/ROLLBACK. Единственно верно под пулом.
    await tx.execute(
      r"SELECT set_config('app.org_id', $1, true), set_config('app.subject_id', $2, true)",
      parameters: [orgId, subjectId],
    );
    return action(tx);
  });
}
```

Подводные камни:
- `SET LOCAL` вне транзакции — no-op c WARNING: контекст молча не установится → deny всех строк. Всегда внутри `runTx`.
- Значения GUC — только текст; передавать через bind-параметры `set_config`, НЕ интерполировать в `SET LOCAL x = '...'` (SET не принимает bind-параметры — ещё одна причина предпочесть set_config).
- Тестовое подключение суперюзером/владельцем без FORCE RLS видит всё → ложно-зелёные тесты. Спайк держит ДВЕ роли: `axioma_app` (NOSUPERUSER, NOBYPASSRLS, не владелец) и `axioma_admin` (baseline/сидинг).
- EXPLAIN под суперюзером не показывает RLS-фильтры — перф-проверки только под `axioma_app`.

### 2.3 Property-тест эквивалентности PDP ↔ RLS

Архитектура «два пути, один оракул» (PDP — канон, RLS — зеркало; расхождение в ЛЮБУЮ сторону = красный):

```
gen World  = {orgs, subjects×roles, resources (в т.ч. cross-org, orphan, edge)}
gen Query  = базовый SELECT без auth-предикатов (например SELECT id FROM t)
для каждой пары (subject, table):
  path A (PDP):  rows_admin = SELECT id под axioma_admin (BYPASSRLS/owner)
                 allowedA   = rows_admin.where((r) => pdp.can(subject, 'read', r))
  path B (RLS):  в tx: set_config('app.org_id'/..., true) → SELECT id под axioma_app
                 allowedB   = результат как Set<Uuid>
assert setEquals(allowedA, allowedB)   // равенство МНОЖЕСТВ PK, после сортировки/нормализации
```

Скелет на Dart (`package:test` + свой генератор; glados/чистый random — на выбор исполнителя):

```dart
test('PDP == RLS visibility (property)', () async {
  final rnd = Random(42); // фиксированный seed → воспроизводимость; seed печатать при фейле
  for (var i = 0; i < 200; i++) {
    final world = WorldGen(rnd).generate(); // orgs: 2..5, subjects: 3..10, rows: 20..200
    await seedAsAdmin(adminConn, world);
    for (final subject in world.subjects) {
      for (final table in kRlsTables) {
        final all = await adminConn.execute('SELECT id, org_id, owner_id FROM $table');
        final viaPdp = all.where((r) => pdp.can(subject, Ability.read, resourceOf(table, r)))
                          .map((r) => r[0] as String).toSet();
        final viaRls = await withOrgContext(appConn,
          orgId: subject.orgId, subjectId: subject.id,
          action: (tx) async => (await tx.execute('SELECT id FROM $table'))
                                  .map((r) => r[0] as String).toSet());
        expect(viaRls, equals(viaPdp),
          reason: 'seed=42 iter=$i subject=${subject.id} table=$table');
      }
    }
    await truncateAll(adminConn); // мир на итерацию; tx-rollback-изоляция быстрее, но RLS-путь требует commit-видимости сидов
  }
});
```

Обязательные направленные кейсы (сверх random — ловят классику расхождений):
1. subject без контекста (GUC не выставлен) → RLS: 0 строк; PDP: deny → совпадение по deny-by-default;
2. cross-org строка (org_id чужой) → deny с обеих сторон;
3. пустая строка в GUC (`set_config('app.org_id','',true)`) → NULLIF-страховка → 0 строк, не ERROR;
4. write-path: INSERT/UPDATE, которые PDP запрещает → под RLS ловим `42501 new row violates row-level security policy`, маппим в deny; PDP-allow → операция проходит. Property: allow/deny совпадает для сгенерированных мутаций;
5. UPDATE, перемещающий строку в чужой org (USING проходит, WITH CHECK — нет) → deny обеих сторон;
6. время/окружение: если политика зависит от времени — прокидывать логическое время ТОЖЕ через GUC (`app.now`), чтобы оба пути считали от одного T.

### 2.4 CI-diff-гейт (ручная политика ломает CI)

Механика двух дампов (аналогично токен-codegen гейту):

```
spikes/sp12_rls/
  policies/generated.sql      # эталон: вывод компилятора, коммитится
  tool/compile_policies.dart  # политики (YAML/Dart DSL) → generated.sql, ДЕТЕРМИНИРОВАННО
  tool/dump_live_policies.sh  # живая БД → канонический дамп
```

Детерминизм эмиссии: политики сортируются `(tablename, cmd, policyname)`, без timestamp'ов, стабильный pretty-print — иначе diff шумит.

Дамп живого состояния — из каталога `pg_policies` (канонический источник; `qual`/`with_check` там уже нормализованы парсером PG — ручная правка форматирования тоже поймается):

```bash
psql "$DB" -At -F $'\t' -c "
  SELECT schemaname, tablename, policyname, permissive, roles, cmd,
         COALESCE(qual, ''), COALESCE(with_check, '')
  FROM pg_policies
  ORDER BY schemaname, tablename, cmd, policyname
" > /tmp/live_policies.tsv
```

Гейт в CI (двойная проверка):
```bash
# 1) Спека → SQL воспроизводим: перегенерировать и сверить с закоммиченным эталоном
dart run tool/compile_policies.dart --out /tmp/regen.sql
diff -u policies/generated.sql /tmp/regen.sql        # дрейф спеки/компилятора

# 2) БД == эталон: применить эталон к чистой БД, снять pg_policies, сверить со снапшотом
psql "$DB" -f policies/generated.sql
./tool/dump_live_policies.sh > /tmp/live.tsv
diff -u policies/expected_pg_policies.tsv /tmp/live.tsv   # ручной CREATE/ALTER/DROP POLICY мимо компилятора → красный
```
Важно: сравнивать дамп-с-дампом (оба через pg_policies), а не сырой SQL с дампом — PG нормализует выражения (скобки, касты), сырой текст не совпадёт байт-в-байт.
Дополнительный сторож в рантайме спайка: тест «нет посторонних политик» — `SELECT count(*) FROM pg_policies WHERE policyname NOT LIKE 'az\_%'` == 0.

### 2.5 Перф-правила: что НЕЛЬЗЯ класть в USING

| Запрещено | Почему | Что вместо |
|:--|:--|:--|
| Коррелированный подзапрос там, где хватает колонки-предиката | Планировщик не сворачивает константы внешнего WHERE в подзапрос политики → nested loop per row (dba.SE 232789) | `org_id = <GUC-каст>` + денормализованный org_id на каждой RLS-таблице |
| plpgsql-хелперы / любые не-инлайнящиеся функции | Блокируют predicate pushdown и index scan | `LANGUAGE sql STABLE` (инлайнится) или прямое выражение |
| VOLATILE-функции | Оценка per-row, нет кэширования | STABLE/IMMUTABLE only; `current_setting` — STABLE, ок |
| Функциональные индексы с не-LEAKPROOF функциями в предикате | Под RLS планировщик их не использует → seq scan | Прямые btree-предикаты; leakproof-обёртки — только осознанно |
| Несколько политик с тяжёлыми OR-предикатами на горячем пути | Каждая permissive OR-ится → суммарная стоимость per row | Простой org-предикат отдельно; сложные ветки — на редких таблицах |
| EXISTS по membership без индекса | seq scan membership per row | Обязательный индекс `authz_grant(subject_id, ability, resource_id)`; EXISTS с равенствами (semi-join) |
| Логика ролей/делегирования/SoD внутри USING | Взрыв сложности плана + generic-plan деградация | Это работа PDP (write-path через can()); RLS — только видимость строк |

Плюс: `EXPLAIN (ANALYZE, VERBOSE)` в спайке гонять под `axioma_app`; замер до/после включения RLS на 100k строк — mini-report SP-12 должен содержать дельту.

## 3. Что это меняет для плана

**P2.12 (SP-12, спайк):**
- Компилятор строит именно шаблоны §2.1 (политика = (table,cmd), OR-ветки = отдельные permissive, deny-by-default от самого PG — не генерировать allow-заглушки). `FORCE ROW LEVEL SECURITY` — в прелюдию каждой таблицы, иначе property-тест ложно-зелёный под owner-ролью.
- Двух-ролевой harness (`axioma_app` / `axioma_admin`) — заложить в scaffold спайка сразу; это же требование к CI-джобе (PG-сервис с двумя ролями).
- Session-var канон: `set_config(..., is_local: true)` внутри явной транзакции; в brief/спайке зафиксировать как инвариант — блоги путают полярность is_local, у sonnet без этой заметки высокая вероятность скопировать инверсию.
- CI-diff-гейт строить на `pg_policies`-дампе (двухшаговая сверка §2.4), не на текстовом diff сырого SQL — PG нормализует выражения.
- Prior art подтверждает: готового компилятора нет, Oso ближайший (SQL-фильтры, не CREATE POLICY) — «строим своё» в mini-report обосновано, ссылка на osohq authorization-logic-into-sql.
- Направленные кейсы 1–6 из §2.3 — включить в property-suite как обязательные regression-фикстуры (не полагаться только на random).

**P2.13 (SP-13, PDP-латентность):** RLS не участвует в hot-path `can()` — но контекст-объект (subject_id/org_id/логическое время) обязан быть ЕДИНЫМ для PDP-снапшота и GUC-набора, иначе эквивалентность SP-12 недоказуема при временны́х политиках. Если бенч SP-13 гоняет PG-запросы через prepared statements — помнить про generic plan + GUC (замеры под `plan_cache_mode=auto` и `force_custom_plan` при аномалиях).

**P5.3 (эпик AZ, AZ6 компилятор + AZ7 property-тесты):** промышленная версия наследует из спайка: детерминированную эмиссию (сортировка + стабильный pretty-print), нейминг `az_*` как ключ гейта, рантайм-сторож «нет чужих политик», restrictive-политики для глобальных инвариантов. Ограничение подмножества (только инлайнящиеся предикаты + индексированный EXISTS) — кандидат в ADR при эпике AZ: сложные правила НЕ компилируются в RLS, а остаются в PDP (RLS = tenant/видимость, PDP = полные права) — это и есть консенсус-паттерн 2025–2026.

## 4. [UNVERIFIED]-остатки

| Что не проверено | Почему | Как проверить позже |
|:--|:--|:--|
| Величина деградации generic plan с GUC-предикатом на реальных объёмах | Источники подтверждают механизм, но не цифры; зависит от распределения | Замер в SP-12 на 100k строк: prepared vs simple query, `plan_cache_mode` варианты — 30 минут внутри спайка |
| Точная версия PG, с которой `pg_policies.qual` нормализуется стабильно между minor-версиями | Не искал (низкий риск: формат ruleutils стабилен в пределах major) | Прогнать дамп на пиннутой major-версии PG из Stack Lockfile; зафиксировать major в CI-image |
| Поведение Drift/`postgres`-драйвера с `runTx` + `SET LOCAL` (нет ли автокоммита между execute) | context7 по drift не опрашивал — окно потратил на 4 несущих запроса | context7 `drift`/`postgres` docs при exec P2.12: транзакционные гарантии `runTx`; либо интеграционный smoke-тест первым шагом спайка |
| Перф EXISTS-политик на membership > 1M строк | Все источники — малые/средние объёмы | Отдельный замер в SP-17-стиле harness, если ReBAC-правила войдут в подмножество компилятора |
| Лицензии Oso/OpenFGA как референс-кода | Не смотрели (используем только паттерны, не код) | Если решим заимствовать код — dependency-audit при эпике AZ |
| [UNVERIFIED] Утверждение Perplexity «RLS-предикаты не benefit от outer WHERE simplifications как отдельная filter stage» — механизм правдоподобен, но первоисточник в цитатах не показан | Синтез без прямой ссылки | EXPLAIN-эксперимент в спайке: политика-подзапрос vs инлайн на одинаковых данных (повтор кейса dba.SE 232789) |

## Adversarial verify (2026-07-12)

Независимая перепроверка 5 несущих утверждений (WebFetch первичных источников + иначе сформулированные Perplexity-запросы). Все 5 выдержали попытку опровержения.

| № | Утверждение (кратко) | Вердикт | Источник |
|:--|:--|:--|:--|
| 1 | `set_config(..., is_local=true)` = transaction-local; `false` = session | ✅ ПОДТВЕРЖДЕНО. Дословно из доков: «If is_local is true, the new value will only apply during the current transaction… for the rest of the current session, use false». Плюс `current_setting(name, true)` → NULL при отсутствии GUC | postgresql.org/docs/current/functions-admin.html (WebFetch 2026-07-12) |
| 2 | RLS-политика с подзапросом планируется хуже инлайн-предиката; простой GUC-каст сохраняет index scan | ✅ ПОДТВЕРЖДЕНО независимым первичным источником: Tom Lane, pgsql-hackers 2016-10-25 — «we implement RLS by turning the reference to t1 into a sub-SELECT, and the planner's recursive invocation of subquery_planner produces only a seqscan path» (index scan → seq scan в его примере). dba.SE 232789 напрямую недоступен (WebFetch блокирован), но механизм подтверждён core-разработчиком | postgresql.org/message-id/8185.1477432701@sss.pgh.pa.us (WebFetch 2026-07-12) |
| 3 | Без FORCE RLS владелец таблицы обходит политики → нужен двух-ролевой harness | ✅ ПОДТВЕРЖДЕНО. Доки: «Table owners normally bypass row security as well, though a table owner can choose to be subject to row security with ALTER TABLE … FORCE ROW LEVEL SECURITY». Superuser/BYPASSRLS обходят ВСЕГДА (FORCE их не ловит) → app-роль обязана быть NOSUPERUSER+NOBYPASSRLS, не только «не владелец» | postgresql.org/docs/current/ddl-rowsecurity.html (WebFetch 2026-07-12) |
| 4 | PgBouncer transaction pooling теряет session-GUC → set_config(...,true) внутри явной транзакции | ✅ ПОДТВЕРЖДЕНО первичным источником (не блогом): официальные доки PgBouncer — SET/RESET помечены «Never» для transaction pooling; «transaction pooling breaks client expectations of the server by design» | pgbouncer.org/features.html (WebFetch 2026-07-12) |
| 5 | Готового ABAC→CREATE POLICY компилятора нет; Oso → SQL-фильтры запросов, не политики | ✅ ПОДТВЕРЖДЕНО. Oso-пост: Polar компилируется в query fragments / WHERE-фильтры (DNF-представление → ORM/SQL-фильтры), НЕ в CREATE POLICY. Независимый поиск (OpenFGA/SpiceDB/Cerbos/Permit.io/Casbin/ZenStack, 2025–2026): все — app-layer check API, компилятора DSL→RLS нет. Нюанс: у Permit.io есть гайд «Postgres RLS Implementation Guide» с примерами сгенерированного вида SQL — но это концептуальный гайд, не продукт-кодоген; упомянуть в mini-report как ближайший prior art рядом с Oso | osohq.com/post/authorization-logic-into-sql (WebFetch) + perplexity-web независимый запрос (2026-07-12) |

Поправки к нюансам (не опровержения):
- К №3: FORCE RLS решает только owner-обход; superuser и BYPASSRLS-роли не ловятся никогда — требование NOSUPERUSER+NOBYPASSRLS к `axioma_app` (уже учтено в §2.2) несущее, не опциональное.
- К №5: в обоснование «строим своё» добавить Permit.io RLS guide как второй prior-art референс (конвенции, не компилятор).
