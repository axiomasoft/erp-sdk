---
id: D9
date: 2026-07-12
status: accepted
item: ''
items: []
supersedes: []
superseded_by: null
---
## Решение

Stack Lockfile (00 §6) сверен RAG на дату bootstrap (`findings/P1-stack-lockfile-rag.md`, perplexity-web LIVE): в основном актуален (Flutter 3.44 / drift 1.3.x / melos 7.x подтверждены), но **🔴 mcp_dart 2.2.0 (Lockfile) ↔ 0.6.1 (RAG stable)** — несущее расхождение → OQ-1, разрешается P1.2 сверкой `dart pub info` (не из памяти). riverpod→3.3.2, drift→2.34.1 — minor-дельты к пиннингу. RAG:✅ 2026-07-12

## Почему

Lockfile датирован ~5 недель назад; версии дрейфуют, P1.2 пиннит их — верификация load-bearing (verify-claims: library/stack currency)
