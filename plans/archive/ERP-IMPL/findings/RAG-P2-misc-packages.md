---
type: rag-finding
plan: ERP-IMPL
verified: 2026-07-12
sources:
  - https://pub.dev/packages/kiri_check
  - https://pub.dev/packages/glados
  - https://pub.dev/packages/checks
  - https://github.com/MarcelGarus/glados
  - https://pub.dev/packages/sqlcipher_flutter_libs
  - https://drift.simonbinder.eu/platforms/encryption/
  - https://www.zetetic.net/sqlcipher/encrypting-plaintext-databases/
  - https://github.com/simolus3/drift/issues/3702
  - https://pub.dev/packages/cryptography
  - https://pub.dev/packages/cryptography_plus
  - https://github.com/emz-hanauer/dart-cryptography
  - https://pub.dev/documentation/cryptography/latest/cryptography.dart/DartEd25519-class.html
  - https://pub.dev/packages/dartastic_opentelemetry
  - https://pub.dev/packages/opentelemetry
  - https://opentelemetry.io/blog/2026/dart-flutter-opentelemetry/
  - https://github.com/open-telemetry/community/issues/2718
---

# RAG-P2: пакеты-мелочь (PBT / SQLCipher / Ed25519 / OTel)

Метод: Perplexity-синтез (4 запроса) + детерминированная перепроверка версий/дат через pub.dev (WebFetch). При расхождении **pub.dev считается истиной** (расхождения помечены в таблице).

## 1. Вердикты

| Факт | Вердикт | Источник | Дата проверки |
|:---|:---|:---|:---|
| `kiri_check` **1.3.1**, публикация ~5 мес назад (≈2026-02), publisher szktty.jp (verified), Apache-2.0, активно поддерживается | ✅ **Рекомендация как PBT-библиотека** | pub.dev/packages/kiri_check | 2026-07-12 |
| `kiri_check`: shrinking автоматический (value + минимизация command-последовательностей в stateful-слое `Behavior/Command`) | ✅ подтверждено (README + синтез) | pub.dev + Perplexity | 2026-07-12 |
| `glados` **1.1.7**, публикация ~2 года назад — заморожен, репо MarcelGarus/glados дремлет; API стабилен, shrinking хороший (QuickCheck-традиция, `Shrinkable<T>`) | ⚠️ Frozen-but-working. Fallback, не основной выбор | pub.dev/packages/glados, github | 2026-07-12 |
| `checks` — assertion/matcher-фреймворк (наследник `matcher`), **НЕ** property-based библиотека: нет генераторов/shrink | ✅ подтверждено | pub.dev/packages/checks | 2026-07-12 |
| `sqlcipher_flutter_libs` **0.7.0+eol** — **официально obsolete**: «Starting from version 0.7.0, this package no longer does anything»; миграция на `package:sqlite3` 3.x | ✅ **EOL подтверждён на pub.dev** (жёсткий факт) | pub.dev/packages/sqlcipher_flutter_libs | 2026-07-12 |
| Drift работает поверх SQLCipher, если нативная либа — SQLCipher: `open.overrideFor(...)` + `PRAGMA key` первой командой + `NativeDatabase.opened(raw)` | ✅ канонический паттерн из доков Drift | drift.simonbinder.eu/platforms/encryption | 2026-07-12 |
| Plaintext SQLite нельзя зашифровать in-place через `PRAGMA key`; только `ATTACH ... KEY` + `sqlcipher_export()` | ✅ подтверждено (Zetetic) | zetetic.net/sqlcipher/encrypting-plaintext-databases | 2026-07-12 |
| `cryptography` (dint.dev) **2.9.0**, ~7 мес назад; репо перенесено, CI мёртв — low-maintenance/frozen | ⚠️ не брать для нового кода | pub.dev/packages/cryptography | 2026-07-12 |
| `cryptography_plus` **3.0.0**, ~4 мес назад (⚠️ Perplexity говорил «7 дней назад» — pub.dev показывает 4 мес; верим pub), publisher emz-hanauer.com (verified), Apache-2.0 — поддерживаемый форк («Repository was moved to emz-hanauer/dart-cryptography due to lack of maintenance») | ✅ **Рекомендация для Ed25519** | pub.dev/packages/cryptography_plus | 2026-07-12 |
| Ed25519 pure Dart есть в обеих линиях (`DartEd25519`); производительность ~200 sign/verify в сек (VM) — для одной verify offline-lease на старте более чем достаточно | ✅ подтверждено | pub.dev docs (DartEd25519), cryptography_plus README | 2026-07-12 |
| **Официального OTel Dart SDK нет** (июль 2026): Dart — последний топ-15 язык без official SDK; SIG Dart/Flutter формируется, donation `dartastic_opentelemetry` **в процессе, не принят** (blog 2026-06-28 «Call for Contributors») | ✅ подтверждено — **UV-8 в силе** | opentelemetry.io/blog/2026/dart-flutter-opentelemetry | 2026-07-12 |
| `dartastic_opentelemetry` **0.9.5** stable (~2 мес назад) + prerelease **1.1.0-beta.7**; traces✓ metrics✓, logs — статус мутный (pub-описание упоминает, blog говорит «coming») | ⚠️ alpha/beta-черна, API может измениться при принятии donation | pub.dev/packages/dartastic_opentelemetry | 2026-07-12 |
| Workiva `opentelemetry` **0.18.11** (~4 мес назад): Traces=Beta, Metrics=Alpha, **Logs=Unimplemented**; не кандидат на donation — фактически legacy | ✅ подтверждено | pub.dev/packages/opentelemetry, github Workiva | 2026-07-12 |

## 2. Cookbook для исполнителя

### 2.1 PBT: kiri_check — канон для P2.4 / P2.5 / P2.10

```yaml
# melos/корневой pubspec целевого спайка — dev_dependencies
dev_dependencies:
  test: ^1.25.0
  kiri_check: ^1.3.1   # НЕ glados (frozen 2 года), НЕ checks (это не PBT)
```

Шаблон property-теста «non-overlap интервалов» (инвариант I3/I4, §9.2) — стиль под supersede-линию SP-10. `forAll` сам генерирует и **автоматически shrink'ает** контрпример до минимального:

```dart
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';

/// §9.2 non-overlap: после ЛЮБОЙ последовательности supersede()
/// полуоткрытые интервалы [valid_from, valid_to) одной (entity, ext)
/// не пересекаются, линия непрерывна, открытый хвост ровно один.
void main() {
  property('supersede never creates overlapping/gapped intervals', () {
    forAll(
      // генератор: непустой список дней-смещений (дубликаты и неотсортированность — нарочно)
      list(integer(min: 0, max: 3650), minLength: 1, maxLength: 50),
      (offsets) {
        final timeline = Timeline.initial(epochDay(0));
        for (final o in offsets) {
          timeline.supersede(at: epochDay(o)); // тестируемая операция
        }
        final vs = [...timeline.versions]
          ..sort((a, b) => a.from.compareTo(b.from));
        for (var i = 0; i < vs.length - 1; i++) {
          expect(vs[i].to, isNotNull);
          // полуоткрытые: следующий начинается ровно там, где закрылся предыдущий
          expect(vs[i].to, vs[i + 1].from,
              reason: 'overlap/gap: ${vs[i]} vs ${vs[i + 1]} (input: $offsets)');
        }
        expect(vs.where((v) => v.to == null).length, 1,
            reason: 'ровно один открытый хвост');
      },
    );
  });
}
```

Тот же шаблон для P2.4 (округление): генератор `list(integer(min: 1, max: 10_000_000), ...)` сумм в minor units + ставка; property: `Σ per-line НДС − per-doc НДС| ≤ n` копеек и идемпотентность `round(round(x)) == round(x)`. Для P2.5: генератор JournalEntry-строк → `Reversal.of(entry)` → баланс пары строго 0.

**Stateful-слой** (`import 'package:kiri_check/stateful_test.dart'`): `Behavior<Model, System>` + `Command`/`Action0` — генерирует последовательности операций и **shrink'ает саму последовательность** до минимальной падающей. Прямо ложится на P2.10 «конкурентные supersede никогда не создают пересечения» (модель = эталонная in-memory линия, система = Drift-таблица).

Подводные камни:
- Точные имена конфиг-параметров (seed, число прогонов, edge-case policy) на pub-странице не показаны — README заявляет «specify data ranges, increase/decrease trials, prioritize edge cases». Перед кодингом смотреть dartdoc: `https://pub.dev/documentation/kiri_check/latest/` (или context7). **CI требует фиксированный seed** — детерминизм прогона обязателен (§9.2 «детерминизм»), найти параметр и зафиксировать.
- Внутри `forAll` использовать обычные `expect` из `package:test` — совместимость нативная.
- Анти-подгонка §1: property должен падать на общем классе входов, не подгонять генератор под известный кейс.
- Fallback: если kiri_check упрётся (например, кастомный shrink композита) — `glados` 1.1.7 рабочий и с хорошим shrink (`any.*`, `ExploreConfig(seed:, numRuns:)`), но заморожен: брать только точечно.

### 2.2 SQLCipher + Drift (standalone at-rest, desktop Linux/Windows)

**Главное: `sqlcipher_flutter_libs` НЕ подключать — это EOL no-op с 0.7.0.** Канонический путь на `package:sqlite3` 3.x: сами грузим SQLCipher-библиотеку через `open.overrideFor`.

```dart
import 'dart:ffi';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

QueryExecutor openEncryptedDb(String path, String hexKey) {
  return LazyDatabase(() async {
    // ДО первого обращения к sqlite3 где-либо в процессе:
    open.overrideFor(OperatingSystem.linux,
        () => DynamicLibrary.open('libsqlcipher.so'));
    open.overrideFor(OperatingSystem.windows,
        () => DynamicLibrary.open('sqlcipher.dll'));

    final raw = sq.sqlite3.open(path);
    // PRAGMA key — СТРОГО первая команда на соединении.
    // hex-форма ключа (x'..64 hex..') обходит проблемы квотирования passphrase:
    raw.execute("PRAGMA key = \"x'$hexKey'\";");
    // fail-fast проверка, что в процессе именно SQLCipher, а не stock SQLite:
    final v = raw.select('PRAGMA cipher_version;');
    if (v.isEmpty) {
      raw.dispose();
      throw StateError('SQLCipher not loaded — stock SQLite in process');
    }
    return NativeDatabase.opened(raw);
  });
}
```

Подводные камни:
- **Одна SQLite-реализация на процесс.** Не смешивать stock-билд (`sqlite3_flutter_libs` / системный) и SQLCipher — два ABI в одном процессе ломают шифрование. У нас pure-Dart сервер/Shelf — проще: везде один override.
- `PRAGMA key` на plaintext-базе НЕ шифрует её (получишь «file is encrypted or is not a database» при следующем открытии stock-инструментом наоборот). Миграция plaintext→encrypted только экспортом:
  ```sql
  ATTACH DATABASE 'encrypted.db' AS encrypted KEY 'newkey';
  SELECT sqlcipher_export('encrypted');
  DETACH DATABASE encrypted;
  ```
- Дистрибуция: `libsqlcipher.so`/`sqlcipher.dll` шипуем рядом с бинарём (Windows: DLL рядом с EXE, 64-bit; Linux: rpath/`$ORIGIN` или системный пакет — версию фиксировать).
- Стандартный `sqlite3` CLI/DB-браузеры зашифрованную базу не откроют — для отладки нужен `sqlcipher` CLI, слинкованный с той же либой.
- Смена cipher-параметров (kdf iterations, page size) после создания = rekey/export, вне Drift-миграций.
- Перфоманс: page-level шифрование даёт измеримый оверхед на bulk insert/FTS — бенчить на volume-модели, не на игрушечных данных.

### 2.3 Ed25519 offline-lease verify (ADR-018, C-LIC/D82)

```yaml
dependencies:
  cryptography_plus: ^3.0.0   # maintained fork; НЕ cryptography (dint.dev, frozen)
```

```dart
import 'package:cryptography_plus/cryptography_plus.dart';

/// Проверка подписи lease-файла. Pure Dart (DartEd25519) —
/// детерминированно на server/desktop/mobile, без platform-API.
Future<bool> verifyLease({
  required List<int> leasePayload,    // канонические байты lease (не re-serialize!)
  required List<int> signatureBytes,  // 64 байта Ed25519
  required List<int> publisherKey,    // 32 байта, вшит в бинарь/конфиг
}) async {
  final ed25519 = DartEd25519();
  final publicKey = SimplePublicKey(publisherKey, type: KeyPairType.ed25519);
  return ed25519.verify(
    leasePayload,
    signature: Signature(signatureBytes, publicKey: publicKey),
  );
}

// Серверная сторона (генерация/подпись lease) — для полноты:
// final keyPair = await DartEd25519().newKeyPair();
// final sig = await DartEd25519().sign(payload, keyPair: keyPair);
```

Подводные камни:
- Подписывать **канонические байты** (детерминированная сериализация lease), verify — те же байты с диска, не пере-сериализованный объект.
- ~200 verify/сек pure Dart в VM — одна проверка на старте/renewal ничего не стоит; не гонять verify в hot-path.
- `cryptography_plus` 3.0.0 — **major bump** относительно 2.x-линии оригинала: перед кодингом свериться с changelog/dartdoc на переименования (снippет выше — API 2.x-стиля, который форк по заявлению сохранил; см. §4).
- Экзотические standalone-пакеты (`ed25519_dart` и пр.) не брать: сами авторы предупреждают «not tested for security requirements».

### 2.4 OTel — вердикт одной строкой

**Официального OTel Dart SDK на 2026-07 нет (SIG только формируется, donation dartastic не принят, Workiva без logs) — прямой биндинг в ядро не берём; абстракция `ObservabilitySink` (P2.22) остаётся единственным контрактом, OTLP-экспорт позже — тонким адаптером на `dartastic_opentelemetry` за sink'ом.**

## 3. Что это меняет для плана

| Item | Что учесть |
|:---|:---|
| **P2.4** (SP-4 rounding property) | PBT = `kiri_check ^1.3.1` в dev_dependencies спайка. «fast-check-стиль» из Code Guidance ложится на `property()/forAll()` 1-в-1. Генераторы: `integer(min:, max:)` в minor units + `list(...)`. Зафиксировать seed для CI-детерминизма (имя параметра — см. dartdoc, §4). |
| **P2.5** (SP-5 reversal) | Тот же стек: property «entry+reversal ⇒ баланс 0» на генераторе JournalEntry-строк; shrink даст минимальную ломающую проводку. |
| **P2.10** (SP-10 temporal, несущий) | Value-property non-overlap — сниппет §2.1 как каркас. Для «конкурентные supersede никогда не создают пересечения» рассмотреть stateful-слой kiri_check (`Behavior/Command`, `stateful_test.dart`) — shrink последовательностей операций из коробки. Гонять на SQLite И PG (паритет — блокирующий IT-1). |
| **P2.22** (SP-27 ObservabilitySink) + **P4.1** (`axioma_utils` obs/-сублой) | Вердикт §2.4 подтверждает дизайн: sink-абстракция без OTel-зависимости. В ядро НЕ тащить ни `dartastic_opentelemetry` (alpha/beta, API сменится при donation), ни Workiva `opentelemetry` (logs unimplemented, legacy). Поле для будущего адаптера — за интерфейсом. |
| **P4.3** (`axioma_core` licensing/, C-LIC offline Ed25519-lease D82) | Библиотека = `cryptography_plus ^3.0.0` (`DartEd25519`), сниппет §2.3. НЕ `cryptography` (frozen). Перед кодингом — 5-минутная сверка API 3.0.0 (§4). |
| **Standalone at-rest (SQLCipher)** | Явного item-якоря в ERP-IMPL нет (grep `at-rest/encrypt` по плану пуст — тема живёт в каноне `13 §…`/deploy D28). Для storage-исполнителя: путь §2.2 (sqlite3 3.x + overrideFor), `sqlcipher_flutter_libs` — EOL, в pubspec не появляться. Паритет-нюанс: SQLCipher шифрует только SQLite-профиль; PG at-rest — другими средствами (диск/pgcrypto), на бит-в-бит паритет SQL-семантики SQLCipher не влияет (шифрование ниже SQL-слоя), но CI-паритет гонять и на нешифрованном SQLite тоже (одинаковый SQL-план). |

Версии для lockfile (все проверены на pub.dev 2026-07-12): `kiri_check 1.3.1`, `glados 1.1.7` (fallback), `cryptography_plus 3.0.0`, `sqlcipher_flutter_libs` — ЗАПРЕЩЁН (0.7.0+eol no-op), `dartastic_opentelemetry 0.9.5` / `1.1.0-beta.7` (НЕ подключать в ядро), Workiva `opentelemetry 0.18.11` (не брать).

## 4. [UNVERIFIED]-остатки

| # | Что не проверено | Как проверить позже |
|:---|:---|:---|
| 1 | Точные имена конфиг-параметров kiri_check (seed / max examples / edge-case policy) — pub-страница синтаксис не показывает | dartdoc `pub.dev/documentation/kiri_check/latest/` или context7 (`szktty/kiri_check`) — не тратит Perplexity-окно; сделать при первом property-тесте P2.4 |
| 2 | Качество shrink kiri_check на сложных композитах (вложенные записи, date-интервалы) — заявлено, но не продемонстрировано на pub-странице | Смоук на P2.4: намеренно сломать инвариант, убедиться что контрпример минимизируется; если нет — fallback glados |
| 3 | `cryptography_plus` 3.0.0 = major bump: сохранены ли имена `DartEd25519`/`SimplePublicKey`/`Signature` без переименований (форк заявляет совместимость, но по 2.x-линии) | `pub.dev/documentation/cryptography_plus/latest/` + CHANGELOG на pub.dev перед P4.3; сниппет §2.3 скорректировать по факту |
| 4 | Источник готовых бинарей SQLCipher под Linux/Windows (community builds vs собирать самим vs distro-пакеты) — не проверялся | На этапе storage-item: Zetetic community edition, `libsqlcipher-dev` в целевых дистрибутивах, версии зафиксировать в build-доке |
| 5 | Logs-сигнал в `dartastic_opentelemetry` 1.1.0-beta.7 (pub-описание упоминает logs, blog 2026-06-28 говорит «coming») | Неважно при sink-архитектуре; перепроверить при решении делать OTLP-адаптер (после принятия donation/SIG) |
| 6 | Лицензия glados (не зафиксирована в этой жатве) | pub.dev/packages/glados/license — только если fallback реально понадобится |
| 7 | Perplexity-расхождения, разрешённые в пользу pub.dev: «kiri_check 1.3.0» (факт: 1.3.1), «cryptography_plus 7 дней назад» (факт: ~4 мес), «dartastic 1.0.2-alpha» (факт: stable 0.9.5, pre 1.1.0-beta.7) | Закрыто — детерминированные версии из pub.dev в §3 |

## Adversarial verify (2026-07-12)

Независимая перепроверка несущих утверждений (WebFetch pub.dev/GitHub/drift-docs + Perplexity иначе сформулированными запросами).

| # | Утверждение (кратко) | Вердикт | Источник |
|:---|:---|:---|:---|
| 1 | kiri_check 1.3.1, ~5 мес (релиз 2026-01-26), szktty.jp, Apache-2.0, stateful + shrinking — рекомендованная PBT | ✅ ПОДТВЕРЖДЕНО. Версия/дата/publisher/лицензия/stateful — pub.dev + github. Нюанс: shrinking в README/pub-описании НЕ заявлен явно; подтверждён независимо статьями автора (zenn.dev/szktty: вывод «Shrunk example to… / Minimal failing example», shrink последовательностей в stateful — «три фазы»). Смоук-проверка shrink (UV-2) остаётся в силе | pub.dev/packages/kiri_check, github.com/szktty/kiri-check, zenn.dev/szktty/articles/create-property-based-testing-library (2026-07-12) |
| 2 | glados 1.1.7 ~2 года без обновлений — fallback; checks — assertion-фреймворк, не PBT | ✅ ПОДТВЕРЖДЕНО. glados 1.1.7 «released 2 years ago» (pub.dev). checks 0.3.1, labs.dart.dev: «a library for expressing test expectations», без генераторов/shrink | pub.dev/packages/glados, pub.dev/packages/checks (2026-07-12) |
| 3 | sqlcipher_flutter_libs 0.7.0+eol obsolete/no-op; канон SQLCipher+Drift = sqlite3 3.x + open.overrideFor(libsqlcipher) + PRAGMA key + NativeDatabase.opened + cipher_version | ⚠️ ЧАСТИЧНО ОПРОВЕРГНУТО. EOL-половина ✅ («Starting from version 0.7.0 … no longer does anything», pub.dev). «Канонический путь»-половина ❌: ТЕКУЩАЯ страница drift docs рекомендует **SQLite3MultipleCiphers через build hooks sqlite3 3.x** (`hooks.user_defines.sqlite3.source: sqlite3mc`), `PRAGMA key` в `setup:` у `NativeDatabase.createInBackground`, проверка `PRAGMA cipher` (не `cipher_version`); про SQLCipher прямо сказано «no longer supported with a straightforward setup» — существующие SQLCipher-базы открывать через `PRAGMA cipher='sqlcipher'; PRAGMA legacy=4;` перед key. `open.overrideFor(libsqlcipher)`/`NativeDatabase.opened` в текущих доках отсутствуют — это legacy-паттерн эпохи sqlite3 2.x. **Сниппет §2.2 и строка таблицы §1 требуют переписывания под sqlite3mc-hooks** | drift.simonbinder.eu/platforms/encryption/ (fetch 2026-07-12), Perplexity cross-check (drift 2.32 changelog) |
| 4 | cryptography (dint.dev) 2.9.0 low-maintenance/frozen; форк cryptography_plus 3.0.0 (emz-hanauer.com, ~4 мес), DartEd25519 ~200 ops/s VM — выбор для P4.3 | ✅ ПОДТВЕРЖДЕНО с уточнением. Форк/версия/publisher/Ed25519 ✅; перф-цифра подтверждена дословно: «around 200 (signatures or verifications) per second in VM and about 50 in browsers» (pub.dev docs cryptography_plus). Уточнение: «frozen» преувеличено — у оригинала burst-релизы 2.8.0/2.8.1/2.9.0 ~7 мес назад ПОСЛЕ 2-летней паузы (2.7.0), явного maintenance-mode-нота в репо dint-dev нет; «lack of maintenance» — формулировка форка. Выбор cryptography_plus для P4.3 не меняется (у оригинала история 2-летних пауз, форк свежее) | pub.dev/packages/cryptography/versions, pub.dev/packages/cryptography_plus, github.com/dint-dev/cryptography (2026-07-12) |

**Действие для исполнителя:** до использования §2.2 — переписать под канон drift ≥2.32 (sqlite3mc build hooks); старый overrideFor-путь применять только как осознанный legacy-вариант вне драйв-доков.
