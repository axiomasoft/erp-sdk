# SDK export inventory

Все 21 пакет имеют source inventory. `packages/axioma_*` — API доверенного host;
пять `contracts/*` — module SDK, дополнительно проверяемый semantic
`dart_apitool` baseline в `tools/api_baselines`. `src/` является implementation
detail: поддерживается только то, что явно достигается из entrypoint вне `src/`.
В частности, internal persistence ports/factories `axioma_data` не экспортируются.
Каждый JSON содержит audience, все entrypoints, имена, происхождение и публичные
сигнатуры. `axioma_ui/axf/*` учитываются как самостоятельные public entrypoints.

```bash
cd tools/axioma_lints
dart pub get --enforce-lockfile
dart run bin/api_inventory.dart          # fail при delta; candidates в build/host_api
dart run bin/api_inventory.dart --write  # после review намеренного API изменения
```

CI не обновляет baseline автоматически. При изменении оцениваются потребители,
совместимость, migration note, версия lane и новые поведенческие проверки.
Первый снимок фиксирует результат исполнения аудита от 2026-10-08; это private
host migration, не заявление о совместимости с ранее выпущенными продуктами.

Inventory — синтаксический контроль экспортов с transitive `show`/`hide`, parts
и объединением conditional alternatives. Явно типизированные тела не включаются;
inferred members и const initializers остаются видимыми. Third-party exports
содержат URI/filters и контролируются вместе с lockfile. Изменение inherited
member в отдельно импортированной базовой библиотеке требует consumer analysis:
этот снимок не заменяет semantic ABI extractor. Разрешённое export namespace
дополнительно проверяется `no_dynamic_public`, включая inherited signatures.

Разделение capabilities и снятые host backlinks: ADR-108/110. Command completion
и новая схема receipt: ADR-109. Финансовый audit принимает отдельный correlation
root; offline assistant возвращает durable proposal ID.
