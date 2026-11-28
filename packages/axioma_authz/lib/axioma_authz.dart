/// Policy decision engine, typed storage and generated tenant RLS.
library;

export 'package:axioma_contracts/axioma_contracts.dart'
    show
        Authz,
        AuthzContext,
        AuthzExplanation,
        Decision,
        DecisionTrace,
        Effect,
        ExplanationNotFound,
        Obligation,
        ResourceRef,
        Subject,
        TraceLine;

export 'src/audit/audit.dart';
export 'src/audit/obligations.dart';
export 'src/pdp/decision.dart' show CanonicalDecisionTrace, TraceStore;
export 'src/pdp/pdp.dart';
export 'src/policy/attr_dictionary.dart';
export 'src/rls/rls_compiler.dart';
export 'src/roles/builtin_roles.dart';
export 'src/roles/role_repository.dart';
export 'src/schema/authz_schema.dart';
