//! Typed CQRS command/query traits, middleware hooks, and adapter helpers (`Layer 0`).

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::BoxFuture;
use crate::cqrs::{
    CommandBus, CommandEnvelope, CommandReceipt, QueryPage, QueryRequest, SemanticQuery,
};
use erp_sdk_core::{
    PageRequest, PageResponse, ProblemDetails, TenantCtx, canonicalize_jcs_value, scan_json_strict,
};

fn to_canonical_json_value<T: Serialize>(value: &T, label: &str) -> Result<Value, ProblemDetails> {
    let raw = serde_json::to_value(value).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("failed to serialize {label}: {e}"),
        )
        .with_status(400)
    })?;
    let canonical_jcs = canonicalize_jcs_value(&raw).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("failed to canonicalize {label}: {e}"),
        )
        .with_status(400)
    })?;
    scan_json_strict(canonical_jcs.as_bytes()).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("{label} violated strict I-JSON rules: {e}"),
        )
        .with_status(400)
    })?;
    serde_json::from_str(&canonical_jcs).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("failed to parse canonical {label}: {e}"),
        )
        .with_status(400)
    })
}

fn from_json_value<T: DeserializeOwned>(value: Value, label: &str) -> Result<T, ProblemDetails> {
    serde_json::from_value(value).map_err(|e| {
        ProblemDetails::from_code(
            "axioma.validation.invalid_payload",
            format!("failed to deserialize {label}: {e}"),
        )
        .with_status(400)
    })
}

/// Strongly-typed mutating command contract dispatched through [`CommandBus`].
pub trait Command: Serialize + DeserializeOwned + Send + Sync + 'static {
    /// Canonical command key (e.g. `"credit_limit.set"`).
    const KEY: &'static str;
    /// Optional ability key required before dispatch (`None` = handler/middleware decides).
    const REQUIRED_ABILITY: Option<&'static str> = None;
    /// Typed output returned on success.
    type Output: Serialize + DeserializeOwned + Send + Sync + 'static;
}

/// Handler executing a strongly-typed [`Command`].
pub trait CommandHandler<C: Command>: Send + Sync {
    /// Executes `cmd` inside `ctx` with the caller's `idempotency_key`.
    fn handle<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        idempotency_key: &'a str,
        cmd: C,
    ) -> BoxFuture<'a, Result<C::Output, ProblemDetails>>;
}

/// Object-safe erased command handler stored in modular command buses.
pub trait ErasedCommandHandler: Send + Sync {
    /// Canonical command key handled by this adapter.
    fn command_key(&self) -> &str;
    /// Optional ability key enforced by authz middleware.
    fn required_ability(&self) -> Option<&str>;
    /// Executes the command envelope inside `ctx`.
    fn handle_erased<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>>;
}

/// Adapts a typed [`CommandHandler`] into an [`ErasedCommandHandler`].
pub struct TypedCommandAdapter<C: Command, H: CommandHandler<C>> {
    handler: H,
    _marker: core::marker::PhantomData<fn() -> C>,
}

impl<C: Command, H: CommandHandler<C>> TypedCommandAdapter<C, H> {
    /// Wraps `handler` for registration inside a modular command bus.
    #[must_use]
    pub const fn new(handler: H) -> Self {
        Self {
            handler,
            _marker: core::marker::PhantomData,
        }
    }
}

impl<C: Command, H: CommandHandler<C>> ErasedCommandHandler for TypedCommandAdapter<C, H> {
    fn command_key(&self) -> &str {
        C::KEY
    }

    fn required_ability(&self) -> Option<&str> {
        C::REQUIRED_ABILITY
    }

    fn handle_erased<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>> {
        Box::pin(async move {
            let typed: C = from_json_value(cmd.payload, C::KEY)?;
            let output = self
                .handler
                .handle(ctx, &cmd.idempotency_key, typed)
                .await?;
            let data = to_canonical_json_value(&output, C::KEY)?;
            Ok(CommandReceipt {
                cmd_receipt_id: ctx.correlation_id.clone(),
                status_code: 200,
                data,
                idempotency_replayed: false,
            })
        })
    }
}

/// Continuation passed to [`CommandMiddleware`].
pub type NextCommand<'a> = Box<
    dyn FnOnce(
            &'a TenantCtx,
            CommandEnvelope,
        ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>>
        + Send
        + 'a,
>;

/// Transport-independent interceptor executed around [`CommandBus`] dispatch.
pub trait CommandMiddleware: Send + Sync {
    /// Intercepts `cmd` and either short-circuits with an error/receipt or calls `next(ctx, cmd)`.
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        cmd: CommandEnvelope,
        next: NextCommand<'a>,
    ) -> BoxFuture<'a, Result<CommandReceipt, ProblemDetails>>;
}

/// Strongly-typed read-only query contract executed through [`SemanticQuery`].
pub trait Query: Serialize + DeserializeOwned + Send + Sync + 'static {
    /// Canonical view/query key (e.g. `"credit_limit.get"`).
    const KEY: &'static str;
    /// Optional ability key required before execution.
    const REQUIRED_ABILITY: Option<&'static str> = None;
    /// Typed response payload returned on success.
    type Output: Serialize + DeserializeOwned + Send + Sync + 'static;
}

/// Handler executing a strongly-typed [`Query`].
pub trait QueryHandler<Q: Query>: Send + Sync {
    /// Executes `query` inside `ctx`.
    fn handle<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: Q,
    ) -> BoxFuture<'a, Result<Q::Output, ProblemDetails>>;
}

/// Object-safe erased query handler stored in modular query buses.
pub trait ErasedQueryHandler: Send + Sync {
    /// Canonical view/query key handled by this adapter.
    fn view_key(&self) -> &str;
    /// Optional ability key enforced by authz middleware.
    fn required_ability(&self) -> Option<&str>;
    /// Executes the query request inside `ctx`.
    fn handle_erased<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>>;
}

/// Adapts a typed [`QueryHandler`] into an [`ErasedQueryHandler`].
pub struct TypedQueryAdapter<Q: Query, H: QueryHandler<Q>> {
    handler: H,
    _marker: core::marker::PhantomData<fn() -> Q>,
}

impl<Q: Query, H: QueryHandler<Q>> TypedQueryAdapter<Q, H> {
    /// Wraps `handler` for registration inside a modular query bus.
    #[must_use]
    pub const fn new(handler: H) -> Self {
        Self {
            handler,
            _marker: core::marker::PhantomData,
        }
    }
}

impl<Q: Query, H: QueryHandler<Q>> ErasedQueryHandler for TypedQueryAdapter<Q, H> {
    fn view_key(&self) -> &str {
        Q::KEY
    }

    fn required_ability(&self) -> Option<&str> {
        Q::REQUIRED_ABILITY
    }

    fn handle_erased<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>> {
        Box::pin(async move {
            let typed: Q = from_json_value(query.filters, Q::KEY)?;
            let output = self.handler.handle(ctx, typed).await?;
            let data = to_canonical_json_value(&output, Q::KEY)?;
            Ok(QueryPage {
                data,
                next_cursor: None,
            })
        })
    }
}

/// Continuation passed to [`QueryMiddleware`].
pub type NextQuery<'a> = Box<
    dyn FnOnce(&'a TenantCtx, QueryRequest) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>>
        + Send
        + 'a,
>;

/// Transport-independent interceptor executed around [`SemanticQuery`] execution.
pub trait QueryMiddleware: Send + Sync {
    /// Intercepts `query` and either short-circuits or delegates to `next(ctx, query)`.
    fn intercept<'a>(
        &'a self,
        ctx: &'a TenantCtx,
        query: QueryRequest,
        next: NextQuery<'a>,
    ) -> BoxFuture<'a, Result<QueryPage, ProblemDetails>>;
}

/// Extension trait adding ergonomic typed dispatch onto any [`CommandBus`].
pub trait TypedCommandBusExt: CommandBus {
    /// Serializes `cmd`, dispatches through [`CommandBus`], and decodes `(CommandReceipt, C::Output)`.
    fn dispatch_typed<'a, C: Command>(
        &'a self,
        ctx: &'a TenantCtx,
        idempotency_key: impl Into<String> + Send + 'a,
        cmd: C,
    ) -> BoxFuture<'a, Result<(CommandReceipt, C::Output), ProblemDetails>> {
        let key = idempotency_key.into();
        Box::pin(async move {
            let payload = to_canonical_json_value(&cmd, C::KEY)?;
            let receipt = self
                .dispatch(
                    ctx,
                    CommandEnvelope {
                        command_key: C::KEY.to_owned(),
                        idempotency_key: key,
                        payload,
                    },
                )
                .await?;
            let output: C::Output = from_json_value(receipt.data.clone(), C::KEY)?;
            Ok((receipt, output))
        })
    }
}

impl<T: CommandBus + ?Sized> TypedCommandBusExt for T {}

/// Paginated typed query wrapper carrying a [`PageRequest`] alongside typed filter `Q`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PagedQueryEnvelope<Q> {
    /// Typed query filter criteria.
    pub filter: Q,
    /// Pagination request parameters.
    pub page: PageRequest,
}

/// Extension trait adding ergonomic typed execution onto any [`SemanticQuery`].
pub trait TypedSemanticQueryExt: SemanticQuery {
    /// Serializes `query`, executes through [`SemanticQuery`], and decodes `Q::Output`.
    fn execute_typed<'a, Q: Query>(
        &'a self,
        ctx: &'a TenantCtx,
        query: Q,
    ) -> BoxFuture<'a, Result<Q::Output, ProblemDetails>> {
        Box::pin(async move {
            let filters = to_canonical_json_value(&query, Q::KEY)?;
            let page = self
                .execute(
                    ctx,
                    QueryRequest {
                        view_key: Q::KEY.to_owned(),
                        filters,
                        cursor: None,
                        limit: erp_sdk_core::DEFAULT_PAGE_LIMIT,
                    },
                )
                .await?;
            from_json_value(page.data, Q::KEY)
        })
    }

    /// Executes a paginated query and decodes a [`PageResponse<T>`].
    fn execute_paged<'a, Q, T>(
        &'a self,
        ctx: &'a TenantCtx,
        query: Q,
        page_req: PageRequest,
    ) -> BoxFuture<'a, Result<PageResponse<T>, ProblemDetails>>
    where
        Q: Query<Output = PageResponse<T>>,
        T: Serialize + DeserializeOwned + Send + Sync + 'static,
    {
        Box::pin(async move {
            page_req.validate(erp_sdk_core::MAX_PAGE_LIMIT)?;
            let filters = to_canonical_json_value(&query, Q::KEY)?;
            let cursor = page_req.cursor.as_ref().map(|c| c.as_str().to_owned());
            let page = self
                .execute(
                    ctx,
                    QueryRequest {
                        view_key: Q::KEY.to_owned(),
                        filters,
                        cursor,
                        limit: page_req.limit,
                    },
                )
                .await?;
            from_json_value(page.data, Q::KEY)
        })
    }
}

impl<T: SemanticQuery + ?Sized> TypedSemanticQueryExt for T {}
