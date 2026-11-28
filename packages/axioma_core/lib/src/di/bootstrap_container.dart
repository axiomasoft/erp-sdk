import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/src/context/context_scope.dart';
import 'package:axioma_core/src/di/providers.dart';
import 'package:axioma_core/src/profiles/deploy_profile.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:riverpod/riverpod.dart';

/// Creates the one root container owned by a process lifecycle.
ProviderContainer createBootstrapContainer({
  required DeployProfile profile,
  List<Override> productOverrides = const [],
}) => ProviderContainer(
  overrides: [
    deployProfileProvider.overrideWithValue(profile),
    ...productOverrides,
  ],
);

/// Creates a long-lived tenant child container over the process root.
ProviderContainer orgScope(
  ProviderContainer root,
  OrgId orgId, {
  String? sessionId,
}) => ProviderContainer(
  parent: root,
  overrides: [
    contextScopeProvider.overrideWithValue(
      ContextScope.org(orgId, sessionId: sessionId),
    ),
  ],
);
