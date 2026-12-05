/// 17th core SDK package integrating AgenTools L3 2-TX Co-Commit and MCP
/// descriptor synthesis on top of AxiomaDatabase and AxiomaAuthz.
library;

// Upstream agentools types expose `dynamic` JSON payload/extension fields.
// ignore: axioma_no_dynamic_public
export 'package:agentools/agentools.dart'
    show
        ActionEvent,
        ActionEventKind,
        ActionProfile,
        Actor,
        AppendResult,
        Canonicalizer,
        CommitAuthorizer,
        ConfirmationFailure,
        ConfirmationToken,
        DeduplicationPolicy,
        DeduplicationState,
        EventStore,
        EventStoreFailure,
        IdempotencyAcquisition,
        IdempotencyFailure,
        IdempotencyKey,
        IdempotencyLease,
        IdempotencyRequest,
        IdempotencyScope,
        IdempotencyStore,
        KeyId,
        KeyState,
        Proposal,
        ProposalState,
        SigningKey,
        SqlDialect,
        StoredResultDigest,
        StoredToolResult,
        TokenConsumeAdmission,
        TokenKeyProvider,
        TokenPurpose,
        ToolAnnotations,
        UncommittedEvent,
        VerificationKey;
export 'package:agentools_mcp_dart/agentools_mcp_dart.dart'
    show
        ForbiddenContextArgumentGuard,
        McpDartTransport,
        MrtrCallerContext,
        MrtrStateSealException,
        MrtrStateSealer,
        StatelessHttpHeaderGuard,
        StatelessHttpHeaderValidation,
        StatelessHttpResponse,
        StatelessMcpProtocol,
        StatelessMcpServerProfile,
        StatelessMcpValidationException;

export 'src/authz/axioma_pdp_commit_authorizer.dart';
export 'src/coordinator/axioma_tool_coordinator.dart';
export 'src/descriptor/axioma_descriptor_synthesizer.dart';
export 'src/persistence/axioma_sql_stores.dart';
export 'src/schema/agt_schema.dart';
