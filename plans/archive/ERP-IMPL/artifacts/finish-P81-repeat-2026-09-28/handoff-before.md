# HANDOFF — 2026-09-28 — after P8

**Sources of truth:** findings/2026-09-28-design-audit-D72.md, artifacts/design-audit-D72/checks.json, artifacts/design-audit-D72/design-gate.json, artifacts/design-audit-D72/delivery.json, decisions/D72-finish-after-sdk.md, roadmap.md.

**Next:** task:plan-design ERP-IMPL finish

| Параметр | Значение |
|:--|:--|
| Batch | P8.1 — после admission |
| Model | gpt-6-sol |
| Thinking | high |
| Context | continue-root |
| Суть | Повторная пересверка стека; N1 устранить до исполнения. |

После выполнения условия:

```text
# НЕ раньше: отдельный admission P8.1, нормализация Inputs/Files Layout v2 и dry render PASS.
$ task:plan-run ERP-IMPL P8.1
```

**Done:** design audit GREEN для fingerprint `127beb1e7fa8d5ab4f4d1dff7b8d43097053082e987829937841a0735b735b11`; 8 фаз/64 items/49 admissions, 47 log hashes проверены. D70/D71 и пять исторических исключений D72 рассмотрены явно. Product code, spec и канон сохранены.

**Repeat preparation:** N1 исправлен; dry render PASS, raw lint ровно пять исторических D72 labels, новых ошибок 0. D73 сохраняет историю и разрешает отдельный attempt=2. Инструкции подготовки: artifacts/P8.1-repeat-2026-09-28/preparation.md. Текущий fingerprint требует нового finish и GREEN design audit перед plan-run.

**Remaining:** исходный запрос на повтор P8.1 сохраняется; его старый bundle даёт unresolvable_entry (N1), Files называют legacy phase paths. Исправить при отдельном admission повторной пересверки; исторический результат 2026-07-27 не подтверждает факты на новую дату. Аудит не переоткрывает P8 и не запускает successor.

**Open risks:** внешняя приёмка P7.4–P7.8, D16/D64/D68/D70/D71 и OQ-3 сохраняются; actual builds/hardware/soak/restore, SP-21/X5/AiFina и platform donors deferred/unaccepted. Raw lint показывает пять принятых по D72 missing labels; исторические allow и route P7.8 не утверждаются.

**Workspace:** чужие изменения и Layout v2 migration сохранены; HEAD не менялся. Предыдущий handoff — artifacts/design-audit-D72/handoff-before.md. Проверены дизайн и сохранённые evidence; продуктовые тесты и внешние действия не выполнялись.
