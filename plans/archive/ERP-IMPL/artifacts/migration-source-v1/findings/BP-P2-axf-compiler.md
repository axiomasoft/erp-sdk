---
type: blueprint
plan: ERP-IMPL
item: P2.21 (SP-UI-1 AXF-компилятор)
consumers: [P2.21, "P7.2 / эпик UI (axioma_ui/axf/)"]
verified: 2026-07-12
canon:
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §9 ADR-028 (AXF Format v1)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §2.4.9–2.4.16 (axioma_ui: axf/)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/02_Codebase_Architecture.md §8.5 (общий AXF-evaluator — RV-3, открыт)"
  - "05-Projects/03-Packages/AxiomaErpSdk/plans/erp/03_Developer_SDK_and_Module_Platform.md §4.1–4.4 (формат, рендерер, пример, конструктор-готовность)"
status: ready
---

# Blueprint: AXF-компилятор (спайк SP-UI-1)

Транскрипция замороженного канона в код-уровневую конкретику. Ничего не пересматривает.
Инварианты ADR-028: **6 примитивов** (screen/field/section/table/action/rule); YAML —
авторинг, канонический JSON — хранение (`ui_screen_def`, под подпись); выражения — пакет
`expressions` (expression-only) с **whitelist-контекстом**; merge-порядок
**EntitySchema → ext_field_def → AXF → user-оверлей**; **fallback** unknown-узлов (экран
живёт); `schemaVersion` с первого дня. Rules — только с **явными deps**. Побочные эффекты —
только `action` (ссылка на зарегистрированную команду, код в схеме запрещён).

---

## 1. Дерево спайка

Спайк — standalone Flutter-пакет в корне монорепо `axioma_erp_sdk` (репо создаётся P1.1–P1.3),
НЕ член публикуемого workspace (паттерн `spikes/sp*/` фазы P2).

```
spikes/sp_ui_1_axf/
├── pubspec.yaml                     # flutter, reactive_forms ^18.x, expressions, yaml; dev: flutter_test
├── analysis_options.yaml
├── assets/
│   ├── goods_receipt_min.axf.yaml   # эталонный экран (§8)
│   └── unknown_node.axf.yaml        # фикстура fallback (эталон + 1 unknown-узел)
├── lib/
│   ├── sp_ui_1_axf.dart             # barrel
│   └── src/
│       ├── model/
│       │   ├── axf_node.dart        # sealed AxfNode: 6 примитивов + AxfUnknown (§2, §4)
│       │   └── axf_issue.dart       # AxfIssue / AxfCompileResult / AxfCompileException
│       ├── canon/
│       │   ├── canonicalizer.dart   # YAML → канонический JSON (§3)
│       │   └── axf_schema.dart      # JSON Schema v1 (Dart-константа) + validateSchema()
│       ├── resolve/
│       │   ├── merge_layers.dart    # стабы EntityMeta/ExtFieldDef + MergeLayers (§5.3)
│       │   └── resolver.dart        # merge 4 слоёв → ResolvedScreen
│       ├── eval/                    # ЧИСТЫЙ Dart: без flutter/reactive_forms импортов —
│       │   ├── axf_evaluator.dart   #   кандидат на вынос в axioma_expr (02 §8.5 RV-3)
│       │   └── axf_scope.dart       # AxfEvalScope + чистые функции sum/round/lookup
│       ├── compile/
│       │   ├── form_builder.dart    # ResolvedScreen → FormGroup/FormArray + validators
│       │   ├── rules_binder.dart    # deps-граф → подписки; cycle-check compute-цепочек
│       │   └── compiler.dart        # AxfCompiler: оркестрация 5 стадий (§5)
│       └── render/
│           └── fallback.dart        # AxfUnknownPlaceholder + disabled-action (§7)
└── test/
    ├── canon_roundtrip_test.dart
    ├── validator_from_rule_test.dart
    ├── evaluator_whitelist_test.dart
    ├── rules_compute_test.dart
    └── unknown_fallback_test.dart
```

Версии: `reactive_forms` 18.x — канон 03 §4.2. `expressions` в Stack Lockfile 00 §6 не
пиннен → исполнитель пиннит через `dart pub info expressions` + context7 (дисциплина
`findings/P1-stack-lockfile-rag.md`), НЕ из памяти.

---

## 2. JSON Schema шести примитивов (v1, минимум полей)

Хранится как Dart-константа в `canon/axf_schema.dart`; валидация — стадия 2 пайплайна.
Draft 2020-12. Unknown-ключи внутри известного узла схемой НЕ запрещаются
(`additionalProperties: true` — forward-compat, компилятор их игнорирует с warning).

```json
{
  "$id": "axioma://axf/v1",
  "type": "object",
  "required": ["axf", "screen", "layout"],
  "properties": {
    "axf": { "const": 1 },
    "screen": { "$ref": "#/$defs/screen" },
    "layout": { "type": "array", "items": { "$ref": "#/$defs/layoutNode" } },
    "rules": { "type": "array", "items": { "$ref": "#/$defs/rule" } },
    "actions": { "type": "array", "items": { "$ref": "#/$defs/action" } }
  },
  "$defs": {
    "ltext": { "type": "object", "minProperties": 1,
               "patternProperties": { "^[a-z]{2}$": { "type": "string" } } },
    "id":    { "type": "string", "pattern": "^[a-z][a-z0-9_.]*$" },

    "screen": {
      "type": "object", "required": ["id", "kind", "entity", "title"],
      "properties": {
        "id": { "$ref": "#/$defs/id" },
        "kind": { "enum": ["form", "list", "board", "dashboard"] },
        "entity": { "type": "string" },
        "title": { "$ref": "#/$defs/ltext" } } },

    "field": {
      "type": "object", "required": ["id", "bind", "widget"],
      "properties": {
        "id": { "$ref": "#/$defs/id" }, "bind": { "type": "string" },
        "widget": { "type": "string" },
        "label": { "$ref": "#/$defs/ltext" },
        "required": { "type": "boolean", "default": false },
        "readonly": { "type": "boolean", "default": false },
        "min": { "type": "number" }, "max": { "type": "number" },
        "pattern": { "type": "string" },
        "rules": { "type": "array", "items": { "$ref": "#/$defs/id" } },
        "compute": { "$ref": "#/$defs/id" },
        "refEntity": { "type": "string" }, "refFilter": { "type": "string" } } },

    "section": {
      "type": "object", "required": ["id"],
      "properties": {
        "id": { "$ref": "#/$defs/id" },
        "variant": { "enum": ["group", "tabs", "page", "slot"], "default": "group" },
        "columns": { "type": "integer", "minimum": 1, "default": 1 },
        "title": { "$ref": "#/$defs/ltext" },
        "children": { "type": "array", "items": { "$ref": "#/$defs/layoutNode" },
                      "default": [] } } },

    "table": {
      "type": "object", "required": ["id", "bind", "columns"],
      "properties": {
        "id": { "$ref": "#/$defs/id" }, "bind": { "type": "string" },
        "columns": { "type": "array", "minItems": 1, "items": { "$ref": "#/$defs/field" } },
        "footer": { "type": "array", "items": { "type": "object",
                    "required": ["label", "expr"],
                    "properties": { "label": { "$ref": "#/$defs/ltext" },
                                    "expr": { "type": "string" } } } },
        "inlineEdit": { "type": "boolean", "default": true } } },

    "action": {
      "type": "object", "required": ["id", "command"],
      "properties": {
        "id": { "$ref": "#/$defs/id" },
        "command": { "$ref": "#/$defs/id" },
        "role": { "enum": ["normal", "primary", "danger"], "default": "normal" },
        "confirm": { "$ref": "#/$defs/ltext" },
        "enabledIf": { "type": "string" },
        "onSuccess": { "type": "array", "items": { "type": "object",
                       "required": ["do"],
                       "properties": { "do": { "enum": ["notify", "close", "navigate"] },
                                       "message": { "$ref": "#/$defs/ltext" } } } } } },

    "rule": {
      "type": "object", "required": ["id", "deps"],
      "properties": {
        "id": { "$ref": "#/$defs/id" },
        "deps": { "type": "array", "minItems": 1,
                  "items": { "type": "string", "pattern": "^(record|row)\\.[a-z0-9_]+$" } },
        "scope": { "$ref": "#/$defs/id" },
        "visibleIf": { "type": "string" }, "readonlyIf": { "type": "string" },
        "requiredIf": { "type": "string" }, "compute": { "type": "string" } },
      "oneOf": [ { "required": ["visibleIf"] }, { "required": ["readonlyIf"] },
                 { "required": ["requiredIf"] }, { "required": ["compute"] } ] },

    "layoutNode": { "type": "object", "minProperties": 1, "maxProperties": 1 }
  }
}
```

Пост-schema проверки в `validateSchema` (не выражаются JSON Schema): все `field.rules[]` и
`field.compute` ссылаются на существующие `rule.id`; row-scoped rule (`deps: row.*`) обязан
иметь `scope` = id table-узла; `≤1 action с role: primary` (04 §6.2); уникальность всех `id`.

---

## 3. YAML → JSON канонизация

`canonicalize()` — единственный вход. Канон = то, что ложится в `ui_screen_def` и под
подпись ⇒ байтовая детерминированность.

1. **Вход** — YAML 1.2 core schema. Anchors/aliases/custom-теги/нестроковые ключи →
   `AxfCompileException` (одна подпись = одно представление).
2. **Sugar-ключи разворачиваются в типизированные узлы** (03 §4.4-2: типизированные узлы,
   не markup): `field:` → `{"type":"field",…}`; `section:` → `{"type":"section","variant":"group",…}`;
   `tabs:` → `variant:"tabs"` (children = только page-секции); `page:` → `variant:"page"`;
   `slot:` → `variant:"slot"` (children пусты — контент материализует resolver);
   `table:`, `rule:`, `action:` → одноимённые типы. Неизвестный sugar-ключ → `{"type":"<ключ>"}`
   с сохранением payload как есть (fallback, §7).
3. **Нормативный порядок ключей.** Документ: `axf, screen, layout, rules, actions`. Узел:
   `type, id`, затем нормативный список по типу (порядок полей = порядок в §2), затем
   unknown-ключи в алфавитном порядке.
4. **Дефолты материализуются** (`required:false`, `readonly:false`, `columns:1`,
   `variant:"group"`, `role:"normal"`, `inlineEdit:true`): эволюция дефолтов не меняет
   подписанный канон.
5. **Локализованные строки**: ключи локалей сортируются (`en` < `ru`).
6. **Порядок списков**: `layout`/`children`/`columns` — авторский (значим);
   `rules` и `actions` — сортировка по `id` (порядок не семантичен, детерминизм подписи).
7. **Строки-выражения** (`visibleIf/…/compute/enabledIf/refFilter/footer.expr`) — опаковые
   помеченные строки (03 §4.4-4): канонизация их НЕ трогает, десугаринг — в evaluator (§6).
8. **Энкодинг**: компактный `jsonEncode` по порядку LinkedHashMap; `canonEncode(canonicalize(x))`
   — чистая функция, идемпотентная на своём выходе (тест §9.1).

```dart
// canon/canonicalizer.dart
typedef AxfJson = Map<String, Object?>;
AxfJson canonicalize(String yamlSource);   // бросает AxfCompileException (битый YAML/anchors)
String canonEncode(AxfJson canon);         // компактный JSON, байтово стабильный
```

---

## 4. Модель узлов (`model/axf_node.dart`)

```dart
typedef LocalizedText = Map<String, String>;

sealed class AxfNode {
  const AxfNode({required this.id});
  final String id;                              // стабильный opaque ID (03 §4.4-1)
  AxfJson toCanonJson();
}

enum AxfScreenKind { form, list, board, dashboard }
enum AxfSectionVariant { group, tabs, page, slot }
enum AxfActionRole { normal, primary, danger }  // intent-роль, НЕ visual-проп (D-04.3)
enum AxfRuleKind { visibleIf, readonlyIf, requiredIf, compute }

final class AxfScreen extends AxfNode {
  final AxfScreenKind kind; final String entity; final LocalizedText title;
  final int schemaVersion;                      // корневой `axf:`
  final List<AxfNode> layout; final List<AxfRule> rules; final List<AxfAction> actions;
}

final class AxfField extends AxfNode {
  final String bind; final String widget;       // строка: каталог виджетов — вне спайка
  final LocalizedText? label;                   // null ⇒ label из merge-слоёв (§5.3)
  final bool required, readonly;
  final num? min; final num? max; final String? pattern;
  final List<String> ruleRefs; final String? compute;
  final String? refEntity; final String? refFilter;
}

final class AxfSection extends AxfNode {
  final AxfSectionVariant variant; final int columns;
  final LocalizedText? title; final List<AxfNode> children;
}

final class AxfTableFooter { final LocalizedText label; final String expr; }

final class AxfTable extends AxfNode {
  final String bind;                            // one2many → FormArray
  final List<AxfField> columns; final List<AxfTableFooter> footer; final bool inlineEdit;
}

final class AxfOnSuccess { final String doKind; final LocalizedText? message; }

final class AxfAction extends AxfNode {
  final String command;                         // FQ-id зарегистрированной команды
  final AxfActionRole role; final LocalizedText? confirm;
  final String? enabledIf; final List<AxfOnSuccess> onSuccess;
}

final class AxfRule extends AxfNode {
  final List<String> deps;                      // явные deps — ADR-028
  final String? scope;                          // id table-узла для row-scope
  final AxfRuleKind kind; final String expr;    // ровно один kind (oneOf §2)
}

final class AxfUnknown extends AxfNode {        // fallback-узел (§7)
  final String rawType; final AxfJson raw;      // payload сохраняется (forward-compat)
}
```

---

## 5. Пайплайн компилятора (5 стадий)

```dart
// compile/compiler.dart
class AxfCompiler {
  AxfCompiler({required this.evaluator, required this.registeredCommands, this.onWarning});
  final AxfEvaluator evaluator;
  final Set<String> registeredCommands;         // спайк: Set; ядро: command registry
  final void Function(AxfIssue)? onWarning;     // телеметрия-хук fallback'ов

  /// parse → schema-validate → resolve → build FormGroup → bind rules.
  /// Unknown-узлы НИКОГДА не бросают (warnings). Бросает AxfCompileException
  /// только на structural errors: битый YAML, schema-violation severity error,
  /// цикл compute-графа, whitelist-нарушение в выражении, axf > 1.
  AxfCompileResult compile(String yamlSource, MergeLayers layers);
}

class AxfCompileResult {
  final AxfJson canonJson;      // канон → ui_screen_def / подпись
  final ResolvedScreen screen;  // после merge 4 слоёв
  final FormGroup form;         // reactive_forms 18.x
  final RulesGraph rules;       // живой deps-граф (dispose()!)
  final List<AxfIssue> issues;  // warnings: unknown-узлы, игнор-ключи, overlay-нарушения
}
```

### 5.1 Стадии и сигнатуры

```dart
AxfJson canonicalize(String yamlSource);                                  // 1 (§3)
List<AxfIssue> validateSchema(AxfJson canon);                             // 2 (§2)
AxfScreen decodeScreen(AxfJson canon, {required void Function(AxfIssue) onIssue}); // 2b
ResolvedScreen resolve(AxfScreen axf, MergeLayers layers);                // 3 (§5.3)
FormGroup buildFormGroup(ResolvedScreen screen);                          // 4 (§5.4)
RulesGraph bindRules(ResolvedScreen screen, FormGroup form, AxfEvaluator eval); // 5 (§5.5)
```

Стадия 2 дополнительно линтует ВСЕ строки-выражения статически:
`evaluator.lint(expr)` (§6) — whitelist-нарушение обнаруживается при компиляции, не в рантайме.

### 5.2 Merge-слои (стабы; реальные типы придут из axioma_data/01 §5)

```dart
// resolve/merge_layers.dart
class FieldMeta {                               // стаб поля EntitySchema
  final String name; final String widget; final LocalizedText label;
  final bool required; final num? min; final num? max; final String? pattern;
}
class EntityMeta { final String entity; final Map<String, FieldMeta> fields; }
class ExtFieldDef { final String entity; final FieldMeta meta; final int sortOrder; }

class MergeLayers {
  final EntityMeta entity;                      // слой 1: EntitySchema
  final List<ExtFieldDef> extFields;            // слой 2: ext_field_def
  /* слой 3 = сам AXF */
  final AxfJson? userOverlay;                   // слой 4: только представление
}
```

### 5.3 Resolver — merge EntitySchema → ext_field_def → AXF → user-оверлей

Канон 03 §4.1: AXF не дублирует типы/валидацию сущности, **только переопределяет
представление**. Псевдокод:

```
resolve(axf, layers):
  base = layers.entity.fields                       # слой 1
  for ext in layers.extFields: base[ext.meta.name] = ext.meta   # слой 2 (add/override)
  for field in walkFields(axf.layout):              # слой 3
    meta = base[field.bind]
    if meta == null: issue(warning, 'unbound field'); meta = пусто
    r.widget   = field.widget                       # представление — от AXF
    r.label    = field.label ?? meta.label
    r.required = meta.required || field.required    # валидация ТОЛЬКО ужесточается
    r.min      = maxOrNull(meta.min, field.min)
    r.max      = minOrNull(meta.max, field.max)
    r.pattern  = field.pattern ?? meta.pattern
  # слот ext_fields: авто-материализация extFields, отсутствующих в layout (сорт sortOrder)
  for section where variant == slot && id == 'ext_fields':
    section.children = extFields.notIn(layout).map(toResolvedField)
  # слой 4 — user-оверлей: карта nodeId → {label?, order?, hiddenByDefault?}
  for (nodeId, patch) in layers.userOverlay ?? {}:
    if patch затрагивает bind/validation/command/widget:
      issue(warning, 'overlay violation'); skip key   # оверлей ≠ правка схемы (03 §4.4)
    else apply(patch)
  return ResolvedScreen(...)
```

```dart
class ResolvedField {                           // поле после merge
  final AxfField axf; final FieldMeta? meta;
  final String widget; final LocalizedText label;
  final bool required; final num? min; final num? max; final String? pattern;
}
class ResolvedScreen {
  final AxfScreen source; final List<AxfNode> layout;   // AxfField заменены на Resolved
  final Map<String, ResolvedField> fieldsByBind;
  final List<AxfTable> tables; final List<AxfRule> rules; final List<AxfAction> actions;
}
```

### 5.4 FormBuilder — ResolvedScreen → reactive_forms

```
buildFormGroup(screen):
  controls = {}
  for f in screen.fieldsByBind.values (top-level):
    controls[f.bind] = FormControl<dynamic>(
        validators: _validators(f), disabled: f.axf.readonly)
  for t in screen.tables:
    controls[t.bind] = FormArray([])            # строка данных → вложенный FormGroup
  return FormGroup(controls)                    #   по t.columns (та же _validators)

_validators(f): [
  if (f.required) Validators.required,
  if (f.min != null) Validators.min(f.min),
  if (f.max != null) Validators.max(f.max),
  if (f.pattern != null) Validators.pattern(f.pattern) ]
```

Доменная валидация — в command handler (single source of truth — домен, 03 §4.2);
здесь только локальная required/min/max/pattern из merge-меты. `requiredIf` — динамический
(§5.5), статический `Validators.required` от него не ставится.

### 5.5 RulesBinder — deps-граф

```
bindRules(screen, form, eval):
  # узлы = rules; рёбра: dep-контрол → rule; compute-rule → целевой контрол (field.compute)
  toposort(compute-цепочки); цикл → AxfCompileException('rule cycle: a→b→a')
  for rule in screen.rules:
    if rule.scope == null:                      # record-scope
      streams = rule.deps.map(d => form.control(stripRecord(d)).valueChanges)
      subscribe(merge(streams) + initial tick, () => _apply(rule, form, row: null))
    else:                                       # row-scope: на КАЖДУЮ строку FormArray
      onRowAdded(form.array(rule.scope), rowGroup =>
        subscribe(rule.deps.map(d => rowGroup.control(stripRow(d)).valueChanges),
                  () => _apply(rule, form, row: rowGroup)))

_apply(rule, form, row):
  v = eval.eval(rule.expr, scopeOf(form, row))  # §6
  switch rule.kind:
    visibleIf  → state.visible[ruleTargets(rule)] = (v == true)   # UI-state поверх формы
    readonlyIf → v == true ? ctrl.markAsDisabled() : ctrl.markAsEnabled()
    requiredIf → ctrl.setValidators([...static, if (v == true) Validators.required]);
                 ctrl.updateValueAndValidity()
    compute    → ctrl.updateValue(v)            # каскады законны: цикл исключён топосортом

class RulesGraph {
  Stream<Map<String, bool>> get visibility;     # nodeId → visible (рендер подписывается)
  void dispose();                               # снять все подписки
}
```

---

## 6. Whitelist-evaluator (`eval/` — чистый Dart, без Flutter)

Пакет `expressions` (expression-only, без statements — ADR-028). Контекст — **закрытый
список**, произвольный код невозможен по построению: в eval-контекст попадают ТОЛЬКО поля
`AxfEvalScope` и три чистые функции. `eval/` не импортирует flutter/reactive_forms —
это кандидат на общий пакет с `axioma_authz` (02 §8.5, RV-3; решение — ADR-раунд #2).

```dart
// eval/axf_scope.dart
class AxfEvalScope {
  final Map<String, Object?> record;            // значения формы (record.*)
  final Map<String, Object?>? row;              // строка таблицы (row.*), null вне scope
  final Map<String, Object?> user;              // снапшот {id, roles} — read-only
  final DateTime today;                         // env.today
  final List<Map<String, Object?>> Function(String bind)? tableRows; // для sum
  final Object? Function(String entity, Object? id, String field)? lookupFn; // стаб
}

// eval/axf_evaluator.dart
class AxfEvaluator {
  static const allowedRoots = {'record', 'row', 'user', 'env'};
  static const allowedFunctions = {'sum', 'round', 'lookup'};

  /// Статический линт (стадия 2): парсит и обходит AST.
  /// Ошибка если: корневой идентификатор ∉ allowedRoots ∪ allowedFunctions;
  /// вызов функции ∉ allowedFunctions; member-access не на whitelist-корне.
  List<AxfIssue> lint(String source, {required String at});

  /// Рантайм. Кэширует Expression.parse по source.
  Object? eval(String source, AxfEvalScope scope);
}
```

Реализация `eval`: `ExpressionEvaluator(memberAccessors: [MemberAccessor.mapAccessor])`
(member-access только по Map — рефлексии по объектам нет); контекст:

```dart
final context = <String, Object?>{
  'record': scope.record,
  if (scope.row != null) 'row': scope.row,
  'user': scope.user,
  'env': {'today': scope.today},
  'sum': _sum(scope), 'round': _round, 'lookup': _lookup(scope),
};
```

Десугаринг агрегатов — в evaluator (канон-строку не трогаем, §3-7): перед parse
`sum(lines[].amount)` переписывается regex'ом `(\w+)\[\]\.(\w+)` → `sum('lines','amount')`;
`_sum(scope)` = `(String bind, String col) => scope.tableRows!(bind).fold(0, (a, r) => a + (r[col] ?? 0))`.
`_round(num v, int d)` — чистая; `_lookup` — через `scope.lookupFn` (в спайке Map-фикстура).

**Пример** — rule «visible: amount > 1000»:

```yaml
rules:
  - rule: { id: show_approval, deps: [record.amount],
            visibleIf: "record.amount > 1000" }
```

```dart
final v = evaluator.eval('record.amount > 1000',
    AxfEvalScope(record: {'amount': 1500}, user: const {}, today: DateTime.now()));
// v == true → RulesGraph: visibility['approval'] = true (поле с rules:[show_approval])
```

А `evaluator.lint("system.exit(1)")` и `lint("record.amount > secret")` → error-issue на
стадии 2 (`system`, `secret` ∉ allowedRoots) — компиляция падает ДО рантайма.

---

## 7. Fallback unknown-узлов (03 §4.2, урок Shopify Shop app: экран живёт)

| Ситуация | Поведение | Краш? |
|:---|:---|:---|
| Неизвестный тип узла в layout | `decodeScreen` → `AxfUnknown(rawType, raw)` в дереве + `AxfIssue(warning)` через onWarning; FormControl не создаётся; рендер → `AxfUnknownPlaceholder` | НЕТ |
| Неизвестный `widget` у field | контрол создаётся (bind известен, данные не теряются); рендер = read-only text + warning | НЕТ |
| `action.command` ∉ registeredCommands | кнопка рендерится **disabled** + warning | НЕТ |
| Unknown-ключ внутри известного узла | сохраняется в каноне (§3-3), компилятором игнорируется + warning | НЕТ |
| `axf:` > 1 (schemaVersion выше поддерживаемой) | `AxfCompileException` — решение о fallback-экране у шелла, вне спайка | исключение, не краш UI |

```dart
// render/fallback.dart
class AxfUnknownPlaceholder extends StatelessWidget {
  const AxfUnknownPlaceholder({super.key, required this.node});
  final AxfUnknown node;
  // Рамка + иконка + «Элемент "{node.rawType}" недоступен в этой версии приложения».
  // Телеметрия НЕ здесь — она в decodeScreen (ровно 1 warning на узел, не на rebuild).
}
```

---

## 8. Эталонный AXF-экран (`assets/goods_receipt_min.axf.yaml`)

Урезанный канон-пример 03 §4.3; покрывает compute, visibleIf (amount > 1000), table+footer.

```yaml
axf: 1
screen:
  id: sp_ui.goods_receipt_min
  kind: form
  entity: plg_wms_goods_receipt
  title: { ru: "Приёмка (мин)", en: "Goods Receipt (min)" }
layout:
  - section:
      id: header
      columns: 2
      children:
        - field: { id: date, bind: doc_date, widget: date, required: true }
        - field: { id: amount, bind: amount, widget: money, readonly: true, compute: total_amount }
        - field: { id: approval, bind: approval_note, widget: text, rules: [show_approval] }
  - table:
      id: lines
      bind: lines
      columns:
        - field: { id: qty, bind: qty, widget: quantity, min: 0.001 }
        - field: { id: price, bind: price, widget: money }
        - field: { id: line_amount, bind: amount, widget: money, readonly: true, compute: line_amount }
      footer: [ { label: { ru: "Итого" }, expr: "sum(lines[].amount)" } ]
rules:
  - rule: { id: line_amount, scope: lines, deps: [row.qty, row.price], compute: "round(row.qty * row.price, 2)" }
  - rule: { id: total_amount, deps: [record.lines], compute: "sum(lines[].amount)" }
  - rule: { id: show_approval, deps: [record.amount], visibleIf: "record.amount > 1000" }
actions:
  - action: { id: save, command: core.saveDocument }
  - action: { id: post, command: plg_wms.postGoodsReceipt, role: primary, enabledIf: "record.status == 'draft'" }
```

`unknown_node.axf.yaml` = тот же файл + в `layout.header.children` добавлен узел
`- barcode_scanner: { id: scan1, device: cam }` (тип вне 6 примитивов).

---

## 9. Тест-скелеты

```dart
// test/canon_roundtrip_test.dart
void main() {
  final src = File('assets/goods_receipt_min.axf.yaml').readAsStringSync();
  test('канон — фикспойнт: encode∘canonicalize идемпотентен', () {
    final canon = canonicalize(src);
    final bytes1 = canonEncode(canon);
    final reparsed = jsonDecode(bytes1) as Map<String, Object?>;
    expect(canonEncode(_recanon(reparsed)), bytes1);       // байтовая идентичность
  });
  test('дефолты материализованы, порядок ключей нормативный', () {
    final canon = canonicalize(src);
    final field = _findNode(canon, 'qty');
    expect(field['required'], false);                       // дефолт в каноне
    expect((field.keys.toList()..), containsAllInOrder(['type', 'id', 'bind', 'widget']));
  });
  test('anchors/aliases → AxfCompileException', () {
    expect(() => canonicalize('axf: 1\na: &x 1\nb: *x'), throwsA(isA<AxfCompileException>()));
  });
}

// test/validator_from_rule_test.dart
void main() {
  late AxfCompileResult r;
  setUp(() => r = AxfCompiler(evaluator: AxfEvaluator(),
      registeredCommands: {'core.saveDocument', 'plg_wms.postGoodsReceipt'})
      .compile(goldenYaml, fakeLayers()));            // ТОЛЬКО публичный compile — анти-подгонка
  test('required из AXF → Validators.required', () {
    r.form.control('doc_date').value = null;
    expect(r.form.control('doc_date').invalid, isTrue);
  });
  test('min: 0.001 у строки таблицы', () {
    final row = addRow(r.form.array('lines'), {'qty': 0.0, 'price': 10});
    expect(row.control('qty').invalid, isTrue);
    row.control('qty').value = 1.0;
    expect(row.control('qty').valid, isTrue);
  });
  test('merge не ослабляет валидацию EntityMeta', () {
    // fakeLayers: EntityMeta.doc_date.required=true, AXF required=false → итог required
  });
}

// test/evaluator_whitelist_test.dart
void main() {
  final e = AxfEvaluator();
  test('record.amount > 1000', () {
    expect(e.eval('record.amount > 1000', scope(record: {'amount': 1500})), isTrue);
    expect(e.eval('record.amount > 1000', scope(record: {'amount': 999})), isFalse);
  });
  test('lint: не-whitelist корень / функция → error', () {
    expect(e.lint('secret_var + 1', at: 'r1'), isNotEmpty);
    expect(e.lint('exec("rm -rf")', at: 'r2'), isNotEmpty);
    expect(e.lint('record.amount > 1000', at: 'r3'), isEmpty);
  });
  test('чистые функции: round/sum-десугаринг', () {
    expect(e.eval('round(1.005 * 2, 2)', scope()), 2.01);
    expect(e.eval('sum(lines[].amount)', scope(tables: {'lines': [{'amount': 2}, {'amount': 3}]})), 5);
  });
}

// test/rules_compute_test.dart — row-compute qty*price → amount; total_amount каскадом
// test/unknown_fallback_test.dart
void main() {
  test('unknown-узел: компиляция НЕ бросает, warning есть, форма живёт', () {
    final warnings = <AxfIssue>[];
    final r = AxfCompiler(evaluator: AxfEvaluator(), registeredCommands: cmds,
        onWarning: warnings.add).compile(unknownYaml, fakeLayers());
    expect(r.screen.layout.wholeTree.whereType<AxfUnknown>(), hasLength(1));
    expect(warnings.where((i) => i.code == 'unknown_node'), hasLength(1));
    expect(r.form.contains('doc_date'), isTrue);            // известные поля не потеряны
  });
  test('незарегистрированный command → disabled, не ошибка', () { /* action.command мимо Set */ });
  test('axf: 2 → AxfCompileException', () { /* schemaVersion выше поддерживаемой */ });
}
```

---

## 10. Как использовать

**P2.21 (исполнитель спайка):** создать `spikes/sp_ui_1_axf/` по дереву §1 (после того как
P1.1–P1.3 создали репо); реализовать стадии §3–§7 по сигнатурам; эталон §8 — в assets;
тесты §9 зелёные. Анти-подгонка (P2 §1): golden-экран проходит ТОЛЬКО через публичный
`AxfCompiler.compile`, без спец-веток под фикстуру. DoD = Validation P2.21: экран
компилируется в FormGroup; rules вычисляются на whitelist; unknown-узел → fallback без
краша; mini-report с вердиктом «подтверждён/скорректирован» → Phase Handoff P2;
расхождения с ADR-028 → `open-questions.md`.

**P7.2 / эпик UI (перенос в `packages/axioma_ui/lib/src/axf/`):** `model/`, `canon/`,
`resolve/`, `compile/` переезжают структурно как есть (парсер, компилятор → FormGroup,
rules-движок — ровно состав `axioma_ui/axf/` из 02 §2.4); `render/fallback.dart` — в
каталог виджетов. **`eval/` держать чистым Dart** — его размещение решает ADR-раунд #2
(02 §8.5: кандидат `axioma_expr`/utils; общий с ABAC-предикатами `axioma_authz`, D42 —
не дублировать). Стабы `EntityMeta`/`ExtFieldDef` заменяются реальными типами axioma_data
(01 §5) — интерфейс `MergeLayers` спроектирован под эту замену.

**Границы спайка** (Scope Excluded P2.21): каталог ~25 виджетов, токены/темы (SP-15),
композиция оболочки/слоты хост-экранов — НЕ здесь. `widget` в модели — строка, маппинг в
семантический каталог — эпик UI.
