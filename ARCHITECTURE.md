# SDK Pyramid Architecture (`erp-sdk` → `aifina-sdk` / `airesto-sdk` → products)

See the full normative specification in [docs/sdk-pyramid.md](docs/sdk-pyramid.md) and the migration blueprint for `airesto` / `airesto-sdk` in [docs/airesto-migration.md](docs/airesto-migration.md).

## Strict Acyclic DAG

```text
Layer 1: axiomasoft/erp-sdk (product- & jurisdiction-agnostic)
  crates/core      -> erp-sdk-core      (Money, IDs, pagination, fencing, event, module, ui_ext)
  crates/ports     -> erp-sdk-ports     (0 runtime/DB/HTTP deps: CQRS, events, inbox, fencing, integrations, module)
  crates/authz     -> erp-sdk-authz     (PDP, CapabilitySet, ModularAbilityRegistry, ScopeGuard, ZeroTtlVersionedCache)
  crates/runtime   -> erp-sdk-runtime   (ModuleHost, ServiceContainer, Modular*Bus, UiExtensionRegistry, InMemory*)
  crates/studio    -> erp-sdk-studio    (UiSchemaV2, AxiomaIrBundle with parameterized allowed_worlds)
  crates/api       -> erp-sdk-api       (Axum 9-barrier HTTP/WS/MCP kernel)
        ▲
Layer 2: Product SDKs (zero DB/PG/server/product deps)
  axiomasoft/aifina-sdk  (aifina-sdk, aifina-sdk-testing, aifina-sdk-contracts, aifina-sdk-client, aifina-sdk-kit)
  axiomasoft/airesto-sdk (symmetric blueprint documented in docs/airesto-migration.md)
        ▲
Layer 3: Host Products & External Modules
  axiomasoft/aifina  (dogfoods erp-sdk-* + aifina-sdk + aifina-sdk-testing)
  axiomasoft/airesto (lockstep upgrade path; 0 breaking changes in Layer 1)
```

Dependencies point strictly upward. `erp-sdk` never depends on `aifina`, `airesto`, `billium`, `tariffler`, or any country pack.
