# AI tool guardrails

Version: `it7-ai/1`. Owner: trusted AI tool host. Producers: authenticated human
request + model proposal; consumers: CommandBus/SemanticQuery. Норматив — этот файл,
основания [09](../../plans/erp/09_AI_Orchestration_UX.md), v2 §10, ADR-010.

## Execution boundary

Tool registry declares schema version, permission, tier, side effects и compensating
procedure. Proposal → validated → current PDP/obligations → confirmed if required
→ executed → durable audit; missing gate → denied. Read analytics только
SemanticQuery с тем же human principal. No raw SQL/repository или ORM exposure.
Untrusted prompt/document/tool result не меняет org/initiator/permissions/registry.
AI host binds verified human session; устройство не human initiator.

Tier gate и money-exclusion из 09 обязательны: финансовое утверждение остаётся
human command, AI может приготовить draft. Confirmation привязана к action,
resource revision, args hash, org/actor и expiry; revision change/expired session
→ deny и новое подтверждение. Компенсация финансов = authorized reversal,
не удаление строки. Audit хранит prompt-context fingerprint/args hash/result hash,
actor/org/correlation под PDP, а не raw prompt в telemetry/support.
Bounded turn/tool budget и timeout configured host'ом; исчерпание → stop proposal,
не unrestricted retry. Offline fallback явно показан и не увеличивает tier.

## Acceptance

Tool host: malicious org B в tool result не меняет org A; confirmation revision 3
при resource 4 denied; expired session denied; forbidden money action не handler;
human/MCP SemanticRequest даёт равный allow/deny. P7.2 runtime — отдельный receipt.
