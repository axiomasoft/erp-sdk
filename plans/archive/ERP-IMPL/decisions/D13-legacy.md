---
id: D13
date: 2026-07-27
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

**Репо волны = существующий `~/projects/packages/erp-sdk`** (`github.com/axiomasoft/erp-sdk`, приватный), а НЕ создаваемый с нуля `axioma_erp_sdk` (уточняет D1: предпосылка «репо не существует» отпала). Репо уже держит `docs/` + `plans/` в двустороннем синке с vault (`brain sync`, frontmatter `repo:`). Следствия: P1.1 сводится к каркасу монорепо ВНУТРИ существующего репо (`git init` не нужен, remote есть); имя Dart-workspace остаётся `axioma_erp_sdk` (ADR-002 — имя пакета ≠ имя репо); Home=brain сохраняется до exec-старта (D12 — полоса design-only). RAG:— (repo-grounded: `git -C ~/projects/packages/erp-sdk remote -v`; `.projects.json`; `brain status`). **Consequences:** уточняет D1 — платим тем, что все формулировки «создать репо / `git init`» становятся ЛОЖНЫМИ и обязаны быть догнаны в каждом носителе; догнано в Meta `Repository`, §1 Context, P1.1 (Intent/Scope/Files/Rules), `BP-P1-repo-skeleton.md`; **пропущенные при D13 `phases/P1.md` Phase Context и строка Phase Status P1.1 исправлены `finish` 2026-07-27 (D22)**. Второй расход: репо уже несёт `docs/`+`plans/` под `brain sync` — P1.1 обязан их не трогать, иначе синк ломается

## Почему

Репо создано владельцем 2026-07-27 и подключено к синку; создавать второе монорепо = раздвоение дома кода и потеря уже синканого канона `docs/`
