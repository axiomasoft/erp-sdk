---
type: rag-finding
plan: ERP-IMPL
cluster: UI-стек (SP-14/SP-15)
verified: 2026-07-12
sources:
  - https://www.syncfusion.com/products/communitylicense
  - https://www.syncfusion.com/forums/180143/variable-height-rows-very-slow-with-1k-rows-unusable-with-10k-rows
  - https://pub.dev/packages/syncfusion_flutter_datagrid
  - https://pub.dev/packages/trina_grid
  - https://pub.dev/packages/fl_chart
  - https://www.designtokens.org/TR/2025.10/
  - https://github.com/style-dictionary/style-dictionary (docs via context7)
  - https://github.com/3lVv0w/style-dictionary-flutter
---

# RAG-жатва: UI-стек (SP-14 grid/charts adapter, SP-15 DTCG-токены)

## 1. Вердикты

| Факт | Вердикт | Источник | Дата проверки |
|:---|:---|:---|:---|
| Syncfusion Community License: <$1M годовой валовой выручки И ≤5 разработчиков И ≤10 сотрудников всего | ✅ ПОДТВЕРЖДЕНО (официальная страница, дословно: "Companies and individuals with less than $1 million USD in annual gross revenue, 5 or fewer developers, and 10 or fewer total employees") | syncfusion.com/products/communitylicense | 2026-07-12 |
| Syncfusion Community: доп. условие — организация НИКОГДА не привлекала >$3M внешнего капитала (VC/PE), «ever», не за год | ✅ ПОДТВЕРЖДЕНО | syncfusion.com/products/communitylicense | 2026-07-12 |
| Syncfusion Community: коммерческое использование разрешено; лицензия действует пока критерии выполняются, при превышении — обязателен платный апгрейд | ✅ ПОДТВЕРЖДЕНО | syncfusion.com/products/communitylicense | 2026-07-12 |
| **Solo-dev (Axioma) проходит Community License** — 1 dev, 0 сотрудников сверх, выручка <$1M, капитал не привлекался | ✅ ВЕРДИКТ: ПРОХОДИМ (см. риски в §2.1) | вывод из критериев выше | 2026-07-12 |
| syncfusion_flutter_datagrid: v34.1.30, опубликован ~2026-07-09 («3 days ago»), verified publisher Syncfusion, платформы incl. Linux, лицензия проприетарная (commercial/community key) | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/syncfusion_flutter_datagrid | 2026-07-12 |
| SfDataGrid держит 100k строк при **фиксированной rowHeight** — «extremely good» scrolling (user report); виртуализация строк = viewport + buffer поверх sliver-модели | ✅ ПОДТВЕРЖДЕНО (форум Syncfusion, user report) | syncfusion.com/forums/180143 | 2026-07-12 |
| Variable-height rows (`onQueryRowHeight`) деградировали ~O(N²) до фикса в v20.4.53; текущая 34.x фикс содержит давно | ✅ ПОДТВЕРЖДЕНО | syncfusion.com/forums/180143 | 2026-07-12 |
| Linux-специфичных публичных бенчмарков SfDataGrid 2024–2026 НЕТ; паритет с Windows — вывод из платформо-агностичной Flutter/Skia-модели | ⚠️ КОСВЕННО (нет прямого источника) | синтез Perplexity 2026-07-12 | 2026-07-12 |
| trina_grid: v2.2.2 (~2026-05-15, «58 days ago»), MIT, verified publisher trinavo.com, платформы incl. Linux; официально заявлен как maintained-продолжение PlutoGrid («I continued the development after the original package PlutoGrid was no longer being maintained») | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/trina_grid | 2026-07-12 |
| trina_grid тянет зависимости: `pdf`, `rxdart`, **`shadcn_ui`** — тяжёлый хвост для fallback-адаптера | ✅ ПОДТВЕРЖДЕНО (pub.dev deps) | pub.dev/packages/trina_grid | 2026-07-12 |
| fl_chart: v1.2.0 (~март 2026, «4 months ago»), MIT, verified publisher flchart.dev, 7.17k likes, 1.58M downloads — здоровый проект | ✅ ПОДТВЕРЖДЕНО | pub.dev/packages/fl_chart | 2026-07-12 |
| DTCG: первая **стабильная** версия спеки = **2025.10**, три модуля: Format, Color, **Resolver**; заявлена production-ready (Community Group report, не W3C Standards Track) | ✅ ПОДТВЕРЖДЕНО | designtokens.org/TR/2025.10/ | 2026-07-12 |
| Style Dictionary v4 принимает DTCG-синтаксис (`$value`/`$type`), есть предопределённый формат `flutter/class.dart` (Dart-класс со static const) | ✅ ПОДТВЕРЖДЕНО (context7, официальные доки) | style-dictionary docs | 2026-07-12 |
| Готового зрелого тула «DTCG JSON → полный Flutter ThemeData/ColorScheme» НЕТ; консенсус экосистемы: Style Dictionary как парсер/резолвер + свой Dart-эмиттер | ✅ ПОДТВЕРЖДЕНО (сходятся 3 источника: SD docs, style-dictionary-flutter, статьи 2026) | синтез Perplexity 2026-07-12 | 2026-07-12 |

---

## 2. Cookbook для исполнителя

### 2.1 Лицензия Syncfusion — что фиксировать и как не споткнуться

Вердикт: **Community License проходим** (solo-dev, критерии §1). Что сделать в коде/доках:

1. Ключ регистрировать НЕ нужно для Flutter-пакетов — Syncfusion Flutter не требует runtime license key начиная с v18.2 (регистрация ключа осталась в других платформах). **[UNVERIFIED деталь — проверить в README пакета при имплементации; если `SyncfusionLicense.registerLicense()` понадобится — ключ берётся из аккаунта syncfusion.com]**
2. Обязательно зафиксировать в `docs/` проекта (compliance-заметка):
   - дата получения Community License, аккаунт;
   - **стоп-правило из канона:** триггеры пересмотра = выручка → $1M ИЛИ 6-й разработчик ИЛИ 11-й сотрудник ИЛИ раунд >$3M суммарно за всю историю. Любой триггер → переключение адаптера на fallback ИЛИ покупка коммерческой лицензии ДО релиза следующей версии.
3. Pinning в pubspec: Syncfusion релизит мажоры пачкой (34.x сейчас), все syncfusion_flutter_* пакеты должны быть **одной версии**:

```yaml
# pubspec.yaml (пакет-адаптер, например ax_ui_heavy_syncfusion)
dependencies:
  syncfusion_flutter_datagrid: ^34.1.30
  syncfusion_flutter_charts: ^34.1.30   # держать в lockstep с datagrid
  syncfusion_flutter_core: ^34.1.30     # транзитивная, но лучше явно
```

### 2.2 SfDataGrid: конфигурация под 100k строк (Linux desktop)

Правила, подтверждённые форумом/доками — sonnet копирует, не изобретает:

- **ФИКСИРОВАННАЯ высота строк.** `rowHeight` константой. НЕ использовать `onQueryRowHeight` на больших датасетах (исторический O(N²), после фикса всё равно дорого — intrinsic height считается на виджетах).
- **НИКОГДА** не оборачивать грид в `SingleChildScrollView` + `shrinkWrapRows: true` — это отключает виртуализацию, все высоты считаются заранее (user report: 5-сек фриз на 10k строках).
- `DataGridSource`: строки — **предпостроенный** `List<DataGridRow>`; в `buildRow` никаких лукапов/трансформаций, только маппинг в готовые ячейки.
- Ячейки — плоские: `Container` + `Text`, без `Opacity`/`ClipRRect`/blur (compositing per-cell убивает фреймрейт).
- Замерять только в **release/profile**, не debug; на Linux убедиться, что нет software-rendering fallback (`flutter run --release`, проверить лог на «Using software rendering»).

```dart
// Паттерн: DataGridSource под большой датасет
class LedgerDataSource extends DataGridSource {
  LedgerDataSource(List<LedgerEntry> entries) {
    _rows = entries
        .map((e) => DataGridRow(cells: [
              DataGridCell<String>(columnName: 'doc', value: e.docNumber),
              DataGridCell<int>(columnName: 'amountMinor', value: e.amountMinor),
              DataGridCell<String>(columnName: 'date', value: e.dateIso),
            ]))
        .toList(growable: false); // построить ОДИН раз, не в buildRow
  }
  late final List<DataGridRow> _rows;

  @override
  List<DataGridRow> get rows => _rows;

  @override
  DataGridRowAdapter buildRow(DataGridRow row) => DataGridRowAdapter(
        cells: row.getCells().map((c) => Container(
              alignment: c.columnName == 'amountMinor'
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(_format(c)), // дешёвый формат, без Intl-парсинга на лету
            )).toList(growable: false),
      );
}

// Виджет: фиксированная высота — ключ к 100k
SfDataGrid(
  source: source,
  rowHeight: 40,            // КОНСТАНТА. Не onQueryRowHeight.
  headerRowHeight: 44,
  columnWidthMode: ColumnWidthMode.none, // auto-fit ходит по всем строкам — не для 100k
  columns: [...],
)
```

- Деньги: в ячейку отдавать уже отформатированную строку из int minor units (форматирование — на этапе построения `_rows` или через дешёвый кэш), НЕ создавать `NumberFormat` в `buildRow`.

### 2.3 Адаптер: контракт поверх Syncfusion/fallback

Канон (SP-14): тяжёлые виджеты за адаптером. Практические следствия из жатвы:

- Контракт грида в `ax_ui_contracts` НЕ должен экспонировать variable row height (fallback trina_grid тоже фикс-высотный по умолчанию, а у Syncfusion это перф-яма) — фиксированная `rowHeight` прямо в контракте.
- trina_grid тянет `shadcn_ui`, `pdf`, `rxdart` → fallback-реализацию держать в **отдельном пакете** (`ax_ui_heavy_trina`), не в contracts и не рядом с Syncfusion-реализацией, иначе оба дерева зависимостей приедут всем.
- fl_chart API (v1.x): `LineChart(LineChartData(...))`, `BarChart(BarChartData(...))` — деклативные immutable data-классы; маппинг из контракта тривиален. Syncfusion charts — `SfCartesianChart(series: [...])`. Контракт чартов проектировать от данных (série = список точек + тип), не от виджетов.

### 2.4 DTCG → Flutter пайплайн (SP-15)

**Рекомендация: Style Dictionary v4/v5 как парсер+резолвер, СВОЙ Dart-эмиттер (custom format) для ColorScheme/AxTokens.** Стоковый `flutter/class.dart` генерит только плоский класс static const — годится для примитивов, НЕ годится для трёхслойной семантики канона (нужны `ThemeExtension`, `ColorScheme`, светлая/тёмная). Community-обёртки (style-dictionary-flutter от 3lVv0w) — one-man, в прод-ядро не тянуть.

Токены — нативный DTCG 2025.10 (`$value`/`$type`), SD v4+ его ест напрямую:

```json
// tokens/core/color.json — слой 1 (примитивы)
{
  "color": {
    "$type": "color",
    "brand": { "500": { "$value": "#2E6BE6" }, "700": { "$value": "#1D49A6" } },
    "neutral": { "0": { "$value": "#FFFFFF" }, "900": { "$value": "#111318" } }
  }
}
```

```json
// tokens/semantic/light.json — слой 2 (семантика, алиасы)
{
  "sys": {
    "$type": "color",
    "primary":      { "$value": "{color.brand.500}" },
    "onPrimary":    { "$value": "{color.neutral.0}" },
    "surface":      { "$value": "{color.neutral.0}" },
    "onSurface":    { "$value": "{color.neutral.900}" }
  }
}
```

```js
// sd.config.mjs — SD как резолвер, свой формат как эмиттер
import StyleDictionary from 'style-dictionary';

StyleDictionary.registerFormat({
  name: 'flutter/ax-theme.dart',
  format: ({ dictionary }) => {
    const c = Object.fromEntries(
      dictionary.allTokens.map(t => [t.name, t.$value ?? t.value]));
    const hex = v => `Color(0xFF${v.replace('#','').toUpperCase()})`;
    return `// GENERATED — do not edit. Source: DTCG tokens.
import 'package:flutter/material.dart';

ColorScheme axLightColorScheme() => const ColorScheme.light(
  primary: ${hex(c['sysPrimary'])},
  onPrimary: ${hex(c['sysOnPrimary'])},
  surface: ${hex(c['sysSurface'])},
  onSurface: ${hex(c['sysOnSurface'])},
);
`;
  },
});

export default {
  source: ['tokens/core/*.json', 'tokens/semantic/light.json'],
  platforms: {
    flutter: {
      transformGroup: 'flutter', // состав группы — см. §4 [UNVERIFIED]
      buildPath: 'lib/src/generated/',
      files: [{ destination: 'ax_theme.g.dart', format: 'flutter/ax-theme.dart' }],
    },
  },
};
```

Запуск: `npx style-dictionary build --config sd.config.mjs` (Node-дев-зависимость только в tooling-пакете, НЕ в SDK-рантайме).

- Альтернатива без Node: свой Dart-скрипт `tool/gen_tokens.dart`, читающий DTCG JSON напрямую (`dart:convert`) — резолв алиасов `{a.b.c}` пишется в ~30 строк. **Плюс** для монорепо: единый тулчейн Dart, нет node_modules. **Минус**: резолвер DTCG 2025.10 (модуль Resolver — модификаторы/темы) придётся реализовывать самим по мере надобности. Для 3-слойной схемы канона с двумя темами достаточно простого alias-резолва → **свой Dart-codegen допустим и даже предпочтителен**, SD брать только если появятся Tokens-Studio-экспорты или мультиплатформенные выходы (CSS для веб-админки).
- Contrast-lint (WCAG AA из канона): считать по токен-парам (`sys.primary`/`sys.onPrimary` и т.д.) на этапе codegen — упавший контраст = build error. Формула relative luminance WCAG 2.x, порог 4.5:1 (текст) / 3:1 (large text/UI). Это тривиально в своём Dart-генераторе и неудобно в стоковом SD → ещё аргумент за свой codegen.

```dart
// Контраст WCAG в codegen (tool/gen_tokens.dart)
double _lum(int argb) {
  double ch(int v) {
    final s = v / 255.0;
    return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4).toDouble();
  }
  return 0.2126 * ch((argb >> 16) & 0xFF) +
         0.7152 * ch((argb >> 8) & 0xFF) +
         0.0722 * ch(argb & 0xFF);
}
double contrast(int a, int b) {
  final l1 = _lum(a), l2 = _lum(b);
  final hi = max(l1, l2), lo = min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}
// assert(contrast(sysPrimary, sysOnPrimary) >= 4.5) — иначе exitCode = 1
```

### 2.5 Версии для лока (проверено pub.dev 2026-07-12)

| Пакет | Версия | Дата публикации | Лицензия | Linux |
|:---|:---|:---|:---|:---|
| syncfusion_flutter_datagrid | 34.1.30 | ~2026-07-09 | проприетарная (commercial/community) | ✅ |
| trina_grid | 2.2.2 | ~2026-05-15 | MIT | ✅ |
| fl_chart | 1.2.0 | ~2026-03 | MIT | ✅ |

---

## 3. Что это меняет для плана

| Item | Следствие |
|:---|:---|
| **UV-1 (Syncfusion лицензия)** | **ЗАКРЫТ ЗЕЛЁНЫМ.** Критерии официальные: <$1M выручка, ≤5 dev, ≤10 сотрудников, ≤$3M капитала ever. Solo-dev проходит. Стоп-правило канона переформулировать в конкретные триггеры (§2.1 п.2) и положить compliance-заметку в docs. Дефолт Syncfusion остаётся в силе. |
| **P2.14 (grid/charts adapter)** | Контракт грида: фиксированная rowHeight в контракте (перф-требование Syncfusion И упрощение fallback). Реализации в раздельных пакетах: `..._syncfusion` (34.1.30, все syncfusion-пакеты lockstep) и `..._trina` (2.2.2 + fl_chart 1.2.0). trina_grid тащит shadcn_ui/pdf/rxdart — изолировать. Перф-целевая: 100k строк со scrolling без jank на Linux release — достижимо, паттерн §2.2 в ТЗ item'а. Приёмочный тест: profile-run на 100k синтетических строк. |
| **P2.15 (DTCG-токены, codegen)** | Спека DTCG стабильна (2025.10, модули Format/Color/Resolver) — формат source-of-truth фиксируем на 2025.10 без страха переделки. Готового тула DTCG→ThemeData нет → **писать свой Dart-codegen** (`tool/gen_tokens.dart`): alias-резолв + эмит ColorScheme/AxTokens(ThemeExtension) + встроенный WCAG-lint (§2.4). Style Dictionary НЕ вводить в тулчейн сейчас (Node-зависимость без выгоды); пересмотреть при появлении веб-таргета. |
| **P7.2 (UI polish/темы)** | Contrast-lint как build-гейт уже в P2.15 — в P7.2 остаётся только визуальная сверка. Тёмная тема = второй semantic-слой DTCG (`semantic/dark.json`), генератор обязан эмитить обе ColorScheme из одного прогона. |

---

## 4. [UNVERIFIED]-остатки

| Что не проверено | Почему | Как проверить позже |
|:---|:---|:---|
| Нужен ли runtime license key для syncfusion_flutter_* (регистрация `registerLicense()`) | Не запрашивал отдельно; по памяти — не нужен с v18.2, но это [UNVERIFIED] | README пакета на pub.dev / docs help.syncfusion.com «license key» раздел Flutter; проверить при первом `flutter run` — нет watermark/exception = не нужен |
| Точный состав предопределённого `transformGroup: 'flutter'` в Style Dictionary (какие transforms внутри: color/hex8flutter, size/flutter/remToDouble и т.п.) | context7 quota exceeded на уточняющем запросе | https://styledictionary.com/reference/hooks/transform-groups/predefined/ ; неактуально при выборе своего Dart-codegen (рекомендация §3) |
| Linux-специфичные бенчмарки SfDataGrid | Публичных нет (2024–2026) — только платформо-агностичные user reports | Собственный profile-бенчмарк в P2.14: 100k строк, `flutter run --profile`, DevTools frame chart; порог: raster+UI < 16ms/frame при скролле |
| Перф trina_grid на 100k строк (для fallback) | Не искал отдельно — окно тратил на дефолт | GitHub issues trina_grid по «performance»/«large dataset»; либо тот же profile-бенчмарк на адаптере |
| Совместимость `intl` пинов: syncfusion_flutter_datagrid требует `intl ^0.20.2`, trina_grid тоже тянет intl (версия не зафиксирована) | pub.dev-выжимка не дала constraint trina_grid по intl | `dart pub deps` в спайке P2.14; конфликт intl — классическая яма Flutter-монорепо, заложить в ТЗ проверку `dart pub get` обеих реализаций в workspace |
| DTCG Resolver-модуль: финальная семантика modifiers/themes (для мульти-темности сверх light/dark) | Спека стабильна, но tooling-имплементации неровные (прямой вывод синтеза) | designtokens.org/TR/2025.10/resolver — читать при расширении тем сверх light/dark |

---

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений: прямой WebFetch первичных страниц + переформулированные Perplexity-запросы. Ни одно утверждение не опровергнуто.

| № | Утверждение (кратко) | Вердикт | Источник |
|:--|:---|:---|:---|
| 1 | Community License: <$1M выручка, ≤5 dev, ≤10 сотрудников, «never received more than $3,000,000 USD» внешнего капитала (ever); коммерческое использование разрешено; при потере eligibility — платный апгрейд | ✅ ПОДТВЕРЖДЕНО (дословные цитаты со страницы) | WebFetch syncfusion.com/products/communitylicense, 2026-07-12 |
| 2 | Solo-dev/bootstrapped без VC проходит Community License, UV-1 зелёный | ✅ ПОДТВЕРЖДЕНО (независимый переформулированный запрос: single-dev bootstrapped компания eligible; исключение — только tax-funded/гос. организации, к Axioma не применимо) | Perplexity (иная формулировка) + syncfusion.com/products/communitylicense + github.com/syncfusion/flutter-examples LICENSE, 2026-07-12 |
| 3 | 100k строк smooth при фикс. rowHeight; onQueryRowHeight был O(N²)-ямой, фикс в v20.4.53; shrinkWrapRows считает все высоты заранее (= отключает виртуализацию, многосекундный фриз) | ✅ ПОДТВЕРЖДЕНО (форум: user report «even 100k rows … fast and works great», OP описал пересчёт высот всех строк на каждый скролл; changelog 20.4.53 от 2023-03-07 дословно: «The scrolling performance is improved when autofitting the rows using onQueryRowHeight callback with large collection of rows»; про shrinkWrapRows нюанс — Syncfusion сам предлагал его как временный workaround, но с оговоркой про upfront-расчёт всех высот и фризы, что и есть отключение виртуализации) | WebFetch syncfusion.com/forums/180143 + pub.dev/packages/syncfusion_flutter_datagrid/changelog, 2026-07-12 |
| 4 | syncfusion_flutter_datagrid v34.1.30, publish 2026-07-09, verified publisher syncfusion.com, Linux поддержан, лицензия commercial/community (pub.dev показывает «unknown», README требует лицензию); datagrid пинит syncfusion_flutter_core ^34.1.30 → lockstep-версии обоснован | ✅ ПОДТВЕРЖДЕНО (changelog даёт точную дату 07/09/2026; lockstep — прямого требования на странице нет, но dependency-пин ^34.1.30 на core его подтверждает как практику) | WebFetch pub.dev/packages/syncfusion_flutter_datagrid (+/changelog), 2026-07-12 |
| 5 | trina_grid v2.2.2 («58 days ago» ≈ 2026-05-15), MIT, verified publisher trinavo.com, «maintained and enhanced version of the original PlutoGrid», активен; deps включают shadcn_ui + pdf + rxdart (также collection/intl/path); Linux поддержан → изоляция fallback в отдельный пакет обоснована | ✅ ПОДТВЕРЖДЕНО | WebFetch pub.dev/packages/trina_grid, 2026-07-12 |
