# Последовательность улучшений

Это предложение для следующего плана, а не изменение закрытого ERP-IMPL. `plans/ACTIVE.md` и архив не менялись. Трудозатраты указаны в реестре; календарные сроки зависят от числа исполнителей и продуктовых интеграций. Большое переписывание SDK не требуется.

## 1. Сначала закрепить воспроизведение и быстрые исправления

| Изменение | Зачем | Критерий завершения |
|:--|:--|:--|
| AUD-10: вернуть FX-test в SQLite lane | Закрыть конкретную слепую зону CI | Искусственный failure FX делает workflow красным |
| AUD-06: queued только после durable receipt | Устранить ложное обещание сохранения offline-действия | Null/failing sink даёт explicit blocked; successful sink возвращает proposal identity |
| AUD-03: cleanup для всех startup failure exits | Не оставлять locks/connections после ошибки DI или migration | Ошибка любой стадии/context/scheduler освобождает ранее открытое; повторное открытие SQLite успешно |
| AUD-07: явное состояние отказавшего print job | Не блокировать остальные jobs необъяснимо | Revoked actor не превращается в вечный повтор первого job; соблюдена политика порядка |

Аудиторские probes специально описывают нынешний дефект и поэтому сейчас проходят. При переносе в owning tests нужно поменять ожидание на правильное поведение и получить RED на текущем коде. Не копировать их как вечные тесты желаемого результата.

## 2. Затем исправить рискованные интерфейсы

**AUD-05 — capability split.** Зафиксировать в ADR фактическую границу: host получает database/authority; plugin/user context получает ограниченный data object. Сначала найти реальные composition callers, затем убрать достижимость исходного database из restricted object graph. Разделение return type без изменения runtime-типа недостаточно. Проверить источники доступа через public repository fields.

**AUD-04 — lifecycle ownership.** Определить для каждого вида работы admission, overlap, drain timeout и recovery после timeout. В существующем scheduler вести активные futures; kernel закрывает resources после drain. `RuntimeAuthority.release()` сейчас отвергает активные операции — это полезный инвариант, требующий правильного порядка shutdown. Не ослаблять его ради упрощения остановки.

**AUD-01/02 — command completion contract.** Выбрать и испытать один atomic DB-command path на реальной БД. Прежде чем обобщать, пройти контрастные примеры: простой draft mutation, ledger posting с собственной транзакцией и external fiscal intent. Это три сценария, а не три версии authorization. Fingerprint и durable receipt должны иметь явную версию и правила возврата результата.

| Failure point | Ожидаемое поведение после исправления |
|:--|:--|
| До effect | Нет effect; retry безопасен |
| После mutation, до commit | Mutation/audit/receipt откатываются вместе для DB-команды |
| Commit успешен, ответ потерян | Повтор возвращает тот же receipt и не повторяет effect |
| Receipt найден, payload отличается | Explicit conflict |
| External effect отправлен, ответ неизвестен | Reconciliation/manual recovery; автоматический повтор не разрешён без доказательства |
| Shutdown при активной работе | Admission закрыт; работа дренируется либо явно фиксируется необходимость recovery |

Не стоит сразу делать общий TransactionManager для каждого пакета. Сначала использовать существующие transactional storage capabilities и durable jobs, затем определить минимальный общий interface по реально повторяющемуся поведению.

## 3. Сделать архитектурные обещания исполнимыми в CI

| Работа | Состав |
|:--|:--|
| AUD-09 | Export-aware lint; negative fixture через реэкспорт; явные исключения API |
| AUD-11 | Downstream selection; full fallback для shared root changes; тесты выбранной матрицы |
| AUD-12 | Current-HEAD coverage по H10; объединение relevant lanes; сохранение denominator |
| AUD-14 | Inventory supported/module/host/internal exports и обозримый host API diff |
| AUD-13 | Correlation propagation до financial audit, отдельный object ID |

Нужны одновременно проверки корректности и проверки того, что CI действительно исполняет нужные suites. Зелёная canary, проверяющая только inline barrel declaration, не доказывает охват reexports; зелёный unit lane не доказывает запуск tagged FX test.

## 4. Уменьшать data по одному настоящему interface

Порядок внутри AUD-08:

1. Разделить host/restricted access и устранить AUD-05.
2. Отделить durable jobs/authority от sync transport storage внутри `axioma_data`.
3. Выделить reporting implementation с небольшим внутренним storage interface.
4. Отделить привилегированные migration/ETL lifecycle операции от request-time repositories.
5. Повторно оценить общий facade; оставлять методы, нужные текущим host consumers.

Для каждого переноса: неизменная observable behavior, compile consumers, targeted SQLite/PG suites, проверка public exports и diff. Если перенос увеличивает число знаний у callers, уменьшить его scope. Общая core package count остаётся 16 до отдельного обоснованного решения.

## 5. Уход за документацией и условные оптимизации

AUD-15 можно делать малыми исправлениями параллельно основной работе: актуальный bootstrap, единая навигация на канон, удаление временных scaffold comments. AUD-16 естественно выполнить при следующем изменении разрешённых dependencies. AUD-17 запускать по измеримому росту regulatory history, предварительно сохранив workload/EXPLAIN/environment.

Отдельно перед первым release требуется реальный release/export/compat pipeline и внешние receipts. Это уже известные pending обязательства, перечисленные в [05-accepted-and-open.md](05-accepted-and-open.md); считать их новыми SDK-багами неправильно.

## 6. Что будет означать завершение улучшений

- Повтор после любого наблюдаемого command failure не создаёт второй effect без явно принятой политики.
- Restriction на data capability нельзя снять через её публичный граф объектов.
- Startup failures освобождают ресурсы; shutdown дожидается принятой работы или возвращает явный незавершённый исход.
- Каждому пользовательскому queued/success статусу соответствует durable evidence.
- Все актуальные tests попадают в lanes; changes запускают потребителей; принятая coverage-policy исполняется для текущего HEAD.
- Public/host interface и фактические exports согласованы; ответственность внутри data локализована.

Эти критерии измеряют поведение и стоимость безопасных изменений. Требования «ноль technical debt», фиксированного числа классов, 100% строкового покрытия всего SDK или перехода на микросервисы из текущих данных не следуют.
