# P7.8 SDK review

Self-review against item scope/D71, normative manifest and public-contract boundary.
Not an independent reviewer or a provider-attested Task admission.

Repaired findings:

- API baseline equality alone did not reject invalid API calls in a module.
  Added package_config binding to the reviewed public SDK, semantic analysis of lib,
  and a nonexistent-method negative test. Unknown host and tampered API models fail.
- Declaration equality depended on JSON/YAML map order. Reused
  DeepCollectionEquality; reordered declarations pass, permission changes and
  untyped command handlers fail.
- Empty plugins need not throw on no-op registration after revoke. Contract kit
  checks absence of resources and allows no-op; real revoked accesses deny.
- Passed UTC modified timestamp to ZipEncoder, removing timezone dependence.
- Negative probes select undeclared keys, avoiding valid Object repository bindings
  or legitimate subscription declarations.

Verified boundaries: no public contracts import private core; old context adapters
compile without the new optional interface; future lanes and host profile/product
cases fail; refresh removes contributions, retries cleanup and preserves data;
fake retained handles deny after revoke. Archive rejects unsafe paths, symlinks,
typical credentials, binaries and oversized sources.

Limits preserved: no OS sandbox; headless fake is not a financial/tax/SQL engine;
AXF/migration hooks require actual owning-layer validation. Local source checks
are not full RegHub moderation/CVE/signing. Product N-1 builds/security-worker shutdown,
marketplace/billing and all external outcomes remain deferred. Whole-plan admission
is not claimed fresh. No push/upload/payment/deploy or donor repo changes.
