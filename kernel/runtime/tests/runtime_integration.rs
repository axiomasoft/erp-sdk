//! Comprehensive integration tests for `erp-sdk-runtime` (`Layer 1`).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::{Arc, Mutex};

use erp_sdk_authz::{CapabilitySet, PolicySnapshotProvider, ScopePolicySnapshot};
use erp_sdk_core::{
    AccessRequirement, ActorId, ActorKind, CommandReceiptId, CurrencyCode, EventEnvelope,
    EventKind, EventMetadata, ModuleDependency, ModuleEpochRecord, ModuleEpochStatus, ModuleId,
    ModuleLifecycleState, ModuleManifest, Money, NavigationItemDescriptor, OrgId, OutcomeState,
    ProblemDetails, SessionId, TenantCtx, TenantId, TrustTier, UiSlotContribution,
    UiSlotDeclaration,
};
use erp_sdk_ports::{
    AbilityDeclaration, AbilitySensitivity, AbilityWriteTier, BillingAccountRef,
    BillingChargeRequest, BillingPort, BoxFuture, Command, CommandHandler, ErpModule,
    EventPublisher, EventSubscriber, ModuleLifecycleCtx, ModuleRegistrar, QuotaMeteringPort,
    QuotaReservationRequest, QuotaSettlementRequest, TypedCommandAdapter, TypedCommandBusExt,
};
use erp_sdk_runtime::{
    AuthzScopeMiddleware, BoundaryValidationMiddleware, IdempotencyMiddleware, InMemoryBillingPort,
    InMemoryIdempotencyStore, InMemoryInboxPort, InMemoryOutboxPort, InMemoryQuotaMeteringPort,
    ModuleHost, OverrideSource, RuntimeConfig, ServiceContainer, TracingCommandMiddleware,
    block_on_sync,
};
use semver::Version;
use serde::{Deserialize, Serialize};
use serde_json::json;

struct StaticPolicy(ScopePolicySnapshot);

impl PolicySnapshotProvider for StaticPolicy {
    fn resolve_snapshot<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
    ) -> BoxFuture<'a, Result<ScopePolicySnapshot, ProblemDetails>> {
        let snap = self.0.clone();
        Box::pin(async move { Ok(snap) })
    }
}

fn sample_ctx(policy_epoch: u64, actor_kind: ActorKind) -> TenantCtx {
    TenantCtx {
        tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
        org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
        actor_id: ActorId::from_parts(1_700_000_000_000, 0, 1),
        actor_kind,
        session_id: SessionId::from_parts(1_700_000_000_000, 0, 1),
        active_role_id: "owner".to_owned(),
        policy_epoch,
        staff_epoch: 1,
        correlation_id: CommandReceiptId::from_parts(1_700_000_000_000, 0, 7),
        visible_direction_ids: String::new(),
        read_sensitive: false,
        operational_unit_id: None,
        scope_attrs: BTreeMap::new(),
    }
}

fn sample_snap(abilities: &[&str]) -> ScopePolicySnapshot {
    ScopePolicySnapshot {
        tenant_id: TenantId::from_parts(1_700_000_000_000, 0, 1),
        org_id: OrgId::from_parts(1_700_000_000_000, 0, 1),
        expected_policy_epoch: 3,
        expected_staff_epoch: 1,
        granted_abilities: CapabilitySet::from_keys(abilities.iter().copied()),
        active_entitlement_slots: BTreeSet::from(["conf:enterprise".to_owned()]),
        enabled_feature_flags: BTreeSet::new(),
        allowed_operational_units: BTreeSet::new(),
        active_contour: Some("cloud".to_owned()),
        human_proof_verified: true,
    }
}

struct LifecycleModule {
    manifest: ModuleManifest,
    log: Arc<Mutex<Vec<String>>>,
}

impl ErpModule for LifecycleModule {
    fn manifest(&self) -> &ModuleManifest {
        &self.manifest
    }

    fn register(&self, _r: &mut dyn ModuleRegistrar) -> Result<(), ProblemDetails> {
        if let Ok(mut g) = self.log.lock() {
            g.push(format!("register:{}", self.manifest.id));
        }
        Ok(())
    }

    fn boot<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let id = self.manifest.id.clone();
        let log = Arc::clone(&self.log);
        Box::pin(async move {
            if let Ok(mut g) = log.lock() {
                g.push(format!("boot:{id}"));
            }
            Ok(())
        })
    }

    fn shutdown<'a>(
        &'a self,
        _ctx: &'a ModuleLifecycleCtx,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let id = self.manifest.id.clone();
        let log = Arc::clone(&self.log);
        Box::pin(async move {
            if let Ok(mut g) = log.lock() {
                g.push(format!("shutdown:{id}"));
            }
            Ok(())
        })
    }
}

fn manifest_with_deps(id: &str, deps: &[(&str, &str)]) -> Result<ModuleManifest, ProblemDetails> {
    Ok(ModuleManifest {
        id: ModuleId::parse(id)?,
        name: id.to_owned(),
        version: "1.0.0".to_owned(),
        sdk_version_req: "^0.2.0".to_owned(),
        description: "test".to_owned(),
        trust_tier: TrustTier::FirstParty,
        dependencies: deps
            .iter()
            .map(|(d, req)| {
                Ok(ModuleDependency {
                    module_id: ModuleId::parse(d)?,
                    version_req: (*req).to_owned(),
                    optional: false,
                })
            })
            .collect::<Result<Vec<_>, ProblemDetails>>()?,
        capabilities: BTreeSet::new(),
        feature_flags: vec![],
        settings: vec![],
        declared_abilities: vec![],
        required_entitlement_slots: vec![],
    })
}

#[test]
fn lifecycle_toposort_cycle_rejection_and_uninstall_guard() -> Result<(), ProblemDetails> {
    let log = Arc::new(Mutex::new(Vec::new()));
    let mod_a = Arc::new(LifecycleModule {
        manifest: manifest_with_deps("core.alpha", &[])?,
        log: Arc::clone(&log),
    });
    let mod_b = Arc::new(LifecycleModule {
        manifest: manifest_with_deps("vendor.beta", &[("core.alpha", "^1.0.0")])?,
        log: Arc::clone(&log),
    });
    let host = ModuleHost::builder(Version::new(0, 2, 0))
        .with_module(mod_b)
        .with_module(mod_a)
        .build()?;
    block_on_sync(host.boot_all())?;
    block_on_sync(host.ready_all())?;
    assert_eq!(
        host.module_state(&ModuleId::parse("vendor.beta")?),
        Some(ModuleLifecycleState::Ready)
    );
    block_on_sync(host.shutdown_all())?;
    let events = log.lock().map(|g| g.clone()).unwrap_or_default();
    assert_eq!(
        events,
        vec![
            "register:core.alpha",
            "register:vendor.beta",
            "boot:core.alpha",
            "boot:vendor.beta",
            "shutdown:vendor.beta",
            "shutdown:core.alpha",
        ]
    );

    // Cannot uninstall alpha while beta depends on it.
    assert!(block_on_sync(host.uninstall(&ModuleId::parse("core.alpha")?)).is_err());
    block_on_sync(host.uninstall(&ModuleId::parse("vendor.beta")?))?;
    block_on_sync(host.uninstall(&ModuleId::parse("core.alpha")?))?;

    // Cycle rejected fail-closed.
    let cyc_a = Arc::new(LifecycleModule {
        manifest: manifest_with_deps("core.cyc_a", &[("core.cyc_b", "^1.0.0")])?,
        log: Arc::clone(&log),
    });
    let cyc_b = Arc::new(LifecycleModule {
        manifest: manifest_with_deps("core.cyc_b", &[("core.cyc_a", "^1.0.0")])?,
        log,
    });
    assert!(
        ModuleHost::builder(Version::new(0, 2, 0))
            .with_module(cyc_a)
            .with_module(cyc_b)
            .build()
            .is_err()
    );
    Ok(())
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct EchoCmd {
    value: String,
}

impl Command for EchoCmd {
    const KEY: &'static str = "demo.echo";
    const REQUIRED_ABILITY: Option<&'static str> = Some("demo.echo.write");
    type Output = String;
}

struct EchoHandler(Arc<Mutex<u32>>);

impl CommandHandler<EchoCmd> for EchoHandler {
    fn handle<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        _key: &'a str,
        cmd: EchoCmd,
    ) -> BoxFuture<'a, Result<String, ProblemDetails>> {
        let count = Arc::clone(&self.0);
        Box::pin(async move {
            if let Ok(mut c) = count.lock() {
                *c += 1;
            }
            Ok(format!("echo:{}", cmd.value))
        })
    }
}

#[test]
fn command_bus_enforces_boundary_authz_epoch_and_idempotency() -> Result<(), ProblemDetails> {
    let host = ModuleHost::builder(Version::new(0, 2, 0)).build()?;
    let bus = host.command_bus();
    let hits = Arc::new(Mutex::new(0u32));
    host.ability_registry()
        .write()
        .map_err(|_| ProblemDetails::from_code("axioma.infra.upstream_unavailable", "poison"))?
        .register_declaration(AbilityDeclaration {
            key: "demo.echo.write".to_owned(),
            module_id: ModuleId::parse("demo.mod")?,
            write_tier: AbilityWriteTier::CommitWrite,
            sensitivity: AbilitySensitivity::Internal,
            ai_forbidden: true,
            requires_human_proof: false,
            description: "echo".to_owned(),
        })?;
    bus.register_handler(
        Some(ModuleId::parse("demo.mod")?),
        Arc::new(TypedCommandAdapter::new(EchoHandler(Arc::clone(&hits)))),
    )?;
    bus.add_middleware(Arc::new(BoundaryValidationMiddleware));
    bus.add_middleware(Arc::new(AuthzScopeMiddleware::new(
        Arc::clone(&bus),
        host.ability_registry(),
        Arc::new(StaticPolicy(sample_snap(&["demo.echo.write"]))),
    )));
    bus.add_middleware(Arc::new(IdempotencyMiddleware::new(Arc::new(
        InMemoryIdempotencyStore::default(),
    ))));
    bus.add_middleware(Arc::new(TracingCommandMiddleware));

    let ctx = sample_ctx(3, ActorKind::Human);
    let (r1, out1) = block_on_sync(bus.dispatch_typed(
        &ctx,
        "idem_echo_key_0001",
        EchoCmd {
            value: "hi".to_owned(),
        },
    ))?;
    assert!(!r1.idempotency_replayed);
    assert_eq!(out1, "echo:hi");

    // Replay returns cached outcome without re-executing handler.
    let (r2, out2) = block_on_sync(bus.dispatch_typed(
        &ctx,
        "idem_echo_key_0001",
        EchoCmd {
            value: "hi".to_owned(),
        },
    ))?;
    assert!(r2.idempotency_replayed);
    assert_eq!(out2, "echo:hi");
    assert_eq!(hits.lock().map(|g| *g).unwrap_or(0), 1);

    // Same key with mutated payload -> 422.
    assert_eq!(
        block_on_sync(bus.dispatch_typed(
            &ctx,
            "idem_echo_key_0001",
            EchoCmd {
                value: "evil".to_owned(),
            },
        ))
        .err()
        .map(|e| e.status),
        Some(422)
    );

    // Stale policy_epoch -> 409.
    let stale_ctx = sample_ctx(2, ActorKind::Human);
    assert_eq!(
        block_on_sync(bus.dispatch_typed(
            &stale_ctx,
            "idem_echo_key_0002",
            EchoCmd {
                value: "hi".to_owned(),
            },
        ))
        .err()
        .map(|e| e.status),
        Some(409)
    );

    // AI actor on ai_forbidden -> 403.
    let ai_ctx = sample_ctx(3, ActorKind::Ai);
    assert_eq!(
        block_on_sync(bus.dispatch_typed(
            &ai_ctx,
            "idem_echo_key_0003",
            EchoCmd {
                value: "hi".to_owned(),
            },
        ))
        .err()
        .map(|e| e.status),
        Some(403)
    );
    Ok(())
}

struct CountingSub {
    patterns: Vec<String>,
    count: Arc<Mutex<u32>>,
}

impl EventSubscriber for CountingSub {
    fn subscriber_id(&self) -> &str {
        "counting.sub"
    }

    fn topic_patterns(&self) -> &[String] {
        &self.patterns
    }

    fn on_event<'a>(
        &'a self,
        _ctx: &'a TenantCtx,
        _event: &'a EventEnvelope,
    ) -> BoxFuture<'a, Result<(), ProblemDetails>> {
        let count = Arc::clone(&self.count);
        Box::pin(async move {
            if let Ok(mut g) = count.lock() {
                *g += 1;
            }
            Ok(())
        })
    }
}

#[test]
fn event_bus_mirrors_outbox_and_deduplicates_inbox() -> Result<(), ProblemDetails> {
    let host = ModuleHost::builder(Version::new(0, 2, 0)).build()?;
    let bus = host.event_bus();
    let outbox = Arc::new(InMemoryOutboxPort::default());
    bus.set_outbox(Arc::clone(&outbox) as _);
    bus.set_inbox(Arc::new(InMemoryInboxPort::default()));

    let count = Arc::new(Mutex::new(0u32));
    bus.register_subscriber(
        None,
        Arc::new(CountingSub {
            patterns: vec!["orders.*".to_owned()],
            count: Arc::clone(&count),
        }),
    )?;

    let ctx = sample_ctx(3, ActorKind::Human);
    let meta = EventMetadata::from_tenant_ctx(
        &ctx,
        "orders.created",
        1,
        EventKind::Integration,
        "vendor.orders",
        1_700_000_000_000,
    )
    .with_idempotency_key("evt_dedup_key_0001");
    let env = EventEnvelope::new_from_typed(meta, &json!({"id": "ord_1"}))?;

    block_on_sync(bus.publish(&ctx, env.clone()))?;
    block_on_sync(bus.publish(&ctx, env))?;
    assert_eq!(count.lock().map(|g| *g).unwrap_or(0), 1);
    assert_eq!(outbox.events().len(), 2);
    Ok(())
}

#[test]
fn ui_registry_di_overrides_billing_and_quota_work_end_to_end() -> Result<(), ProblemDetails> {
    let host = ModuleHost::builder(Version::new(0, 2, 0))
        .with_config(RuntimeConfig {
            service_overrides: BTreeMap::from([("greeter".to_owned(), "strict".to_owned())]),
            ..RuntimeConfig::default()
        })
        .with_slot_declaration(UiSlotDeclaration {
            slot_id: "nav.sidebar.after".to_owned(),
            description: "First-party only sidebar".to_owned(),
            allow_third_party: false,
            deprecated: false,
            fallback_slot_id: None,
            max_contributions: 0,
        })
        .with_slot_declaration(UiSlotDeclaration {
            slot_id: "doc.extra".to_owned(),
            description: "Fallback slot".to_owned(),
            allow_third_party: true,
            deprecated: false,
            fallback_slot_id: None,
            max_contributions: 5,
        })
        .build()?;

    let ui = host.ui_registry();
    let third_party = ModuleId::parse("vendor.ext")?;
    // Third-party denied on nav.sidebar.after.
    assert_eq!(
        ui.register_slot_contribution(UiSlotContribution {
            id: "bad".to_owned(),
            module_id: third_party.clone(),
            slot_id: "nav.sidebar.after".to_owned(),
            trust_tier: TrustTier::Community,
            priority: 10,
            title: "Hack".to_owned(),
            ui_schema: json!({"component": "AfSection"}),
            access: AccessRequirement::authenticated(),
        })
        .err()
        .map(|e| e.status),
        Some(403)
    );
    ui.register_slot_contribution(UiSlotContribution {
        id: "ok".to_owned(),
        module_id: third_party.clone(),
        slot_id: "doc.extra".to_owned(),
        trust_tier: TrustTier::Verified,
        priority: 10,
        title: "Credit".to_owned(),
        ui_schema: json!({"component": "AfSection"}),
        access: AccessRequirement::require_ability("credit.read"),
    })?;
    ui.register_nav_item(NavigationItemDescriptor {
        id: "nav_credit".to_owned(),
        module_id: third_party.clone(),
        group_id: "treasury".to_owned(),
        title: "Credit".to_owned(),
        route_path: "/treasury/credit".to_owned(),
        icon: None,
        order: 1,
        access: AccessRequirement::require_ability("credit.read"),
    })?;

    let ctx = sample_ctx(3, ActorKind::Human);
    assert_eq!(
        ui.resolve_slot("doc.extra", &ctx, &sample_snap(&["credit.read"]))
            .len(),
        1
    );
    assert!(
        ui.resolve_slot("doc.extra", &ctx, &sample_snap(&[]))
            .is_empty()
    );

    // Sticky kill-switch removes slot immediately.
    ui.apply_module_epoch(ModuleEpochRecord {
        module_id: third_party.clone(),
        generation: 2,
        status: ModuleEpochStatus::SecurityRevoked,
    })?;
    ui.apply_module_epoch(ModuleEpochRecord {
        module_id: third_party,
        generation: 99,
        status: ModuleEpochStatus::Active,
    })?;
    assert!(
        ui.resolve_slot("doc.extra", &ctx, &sample_snap(&["credit.read"]))
            .is_empty()
    );

    // DI override precedence: Config > Module > Default.
    let di: Arc<ServiceContainer> = host.services();
    di.register_named::<String>(
        "greeter",
        "default",
        OverrideSource::Default,
        Arc::new("default".to_owned()),
    )?;
    di.register_named::<String>(
        "greeter",
        "strict",
        OverrideSource::Module(ModuleId::parse("vendor.strict")?),
        Arc::new("strict-impl".to_owned()),
    )?;
    assert_eq!(
        di.resolve::<String>().as_deref().map(String::as_str),
        Some("strict-impl")
    );

    // Billing unknown-outcome reconciliation.
    let billing = InMemoryBillingPort::default();
    billing.inject_unknown_outcome_for("chg_idem_key_00001");
    let chg = block_on_sync(billing.record_charge(
        &ctx,
        BillingChargeRequest {
            account: BillingAccountRef {
                account_id: "acc_1".to_owned(),
                external_ref: None,
            },
            idempotency_key: "chg_idem_key_00001".to_owned(),
            amount: Money::new(50_000, CurrencyCode::RUB).map_err(|e| {
                ProblemDetails::from_code("axioma.validation.invalid_payload", e.to_string())
            })?,
            line_code: "addon".to_owned(),
            description: "addon charge".to_owned(),
            metadata: BTreeMap::new(),
        },
    ))?;
    assert_eq!(chg.outcome, OutcomeState::UnknownOutcome);
    billing.confirm_charge("chg_idem_key_00001", "chg_ext_1");
    let looked = block_on_sync(billing.lookup_charge_outcome(&ctx, "chg_idem_key_00001"))?;
    assert_eq!(looked.map(|r| r.outcome), Some(OutcomeState::Confirmed));

    // Quota reserve/commit with checked arithmetic.
    let quota = InMemoryQuotaMeteringPort::default();
    quota.set_limit("ai.credits", 100);
    let rsv = block_on_sync(quota.reserve(
        &ctx,
        QuotaReservationRequest {
            quota_key: "ai.credits".to_owned(),
            idempotency_key: "qta_idem_key_00001".to_owned(),
            amount: 40,
            ttl_secs: 60,
        },
    ))?;
    let bal = block_on_sync(quota.commit(
        &ctx,
        QuotaSettlementRequest {
            reservation_id: rsv.reservation_id,
            actual_consumed: 25,
        },
    ))?;
    assert_eq!(bal.consumed, 25);
    assert_eq!(bal.reserved, 0);
    assert_eq!(bal.available, 75);
    Ok(())
}

#[test]
fn runtime_requirements_are_checked_before_any_registration()
-> Result<(), Box<dyn std::error::Error>> {
    let version = Version::parse(erp_sdk_runtime::SDK_VERSION)?;
    let requirement = semver::VersionReq::parse(erp_sdk_runtime::DEFAULT_SDK_REQUIREMENT)?;
    assert!(requirement.matches(&version));
    assert!(!requirement.matches(&Version::new(version.major, version.minor + 1, 0)));
    let host = erp_sdk_runtime::ModuleHostBuilder::default().build()?;
    assert_eq!(host.sdk_version(), &version);
    let log = Arc::new(Mutex::new(Vec::new()));
    let make = |id, range: &str| -> Result<Arc<dyn ErpModule>, ProblemDetails> {
        let mut manifest = manifest_with_deps(id, &[])?;
        manifest.sdk_version_req = range.to_owned();
        Ok(Arc::new(LifecycleModule {
            manifest,
            log: log.clone(),
        }))
    };
    let legacy = make("vendor.legacy", ">=0.1.0, <1.0.0")?;
    let future = make("vendor.future", ">=99")?;
    let result = host.register_batch(vec![legacy.clone(), future]);
    assert!(matches!(result, Err(problem) if problem.status == 422));
    assert!(log.lock().map_err(|_| "poisoned")?.is_empty());
    host.register_batch(vec![legacy])?;
    assert_eq!(log.lock().map_err(|_| "poisoned")?.len(), 1);
    Ok(())
}
