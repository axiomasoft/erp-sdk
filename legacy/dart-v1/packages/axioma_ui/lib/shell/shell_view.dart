import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_ui/slots/composition.dart';
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Product localized text and host-rendered regions; no plugin render tree.
final class ShellLabels {
  /// Creates a shell labels from host inputs.
  const ShellLabels({
    required this.askAi,
    required this.offline,
    required this.stale,
    required this.sync,
    required this.organization,
    required this.administration,
    required this.home,
  });

  /// Localized command-palette label.
  final String askAi;

  /// Localized network outage message.
  final String offline;

  /// Localized content freshness warning.
  final String stale;

  /// Localized synchronization label.
  final String sync;

  /// Localized organization selection label.
  final String organization;

  /// Localized instance administration label.
  final String administration;

  /// Localized persona home label.
  final String home;
}

/// One workspace for all capability profiles. Runtime signals update regions
/// continuously; persona and PDP-filtered contributions are supplied by host.
final class AxiomaShell extends StatelessWidget {
  /// Creates a axioma shell from host inputs.
  const AxiomaShell({
    required this.capabilities,
    required this.runtime,
    required this.layout,
    required this.labels,
    required this.contributionLabels,
    required this.workspace,
    required this.onNavigate,
    required this.onAskAi,
    super.key,
    this.organizationSwitcher,
    this.instanceAdministration,
    this.notifications,
    this.aiBanner = 'cloud-enhanced',
  });

  /// Structural and entitlement snapshot selected by the product.
  final ShellCapabilities capabilities;

  /// Reactive connectivity, backlog and freshness state.
  final ValueListenable<ShellRuntimeState> runtime;

  /// PDP-filtered deterministic placement references.
  final ComposedLayout layout;

  /// Product-localized shell labels.
  final ShellLabels labels;

  /// Product-localized labels keyed by contribution ID.
  final Map<String, String> contributionLabels;

  /// The sole current work surface; navigation replaces this context.
  final Widget workspace;

  /// Host navigation callback that rechecks current authorization.
  final ValueChanged<String> onNavigate;

  /// Opens the host command palette/assistant surface.
  final VoidCallback onAskAi;

  /// Host-owned organization selector, visible only with multiOrg.
  final Widget? organizationSwitcher;

  /// Host-owned instance admin region, gated by capabilities.
  final Widget? instanceAdministration;

  /// Host notification region implementing the IT7 notification contract.
  final Widget? notifications;

  /// Current explicit assistant capability level.
  final String aiBanner;
  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<ShellRuntimeState>(
    valueListenable: runtime,
    builder: (context, state, _) => Scaffold(
      appBar: AppBar(
        title: Text(labels.home),
        actions: [
          if (capabilities.multiOrg && organizationSwitcher != null)
            Semantics(label: labels.organization, child: organizationSwitcher),
          ?notifications,
          TextButton(onPressed: onAskAi, child: Text(labels.askAi)),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Semantics(
                  container: true,
                  label: labels.home,
                  child: SizedBox(
                    width: Theme.of(
                      context,
                    ).extension<AxTokens>()!.navigationWidth,
                    child: ListView(
                      children: [
                        for (final contributions in layout.slots.values)
                          for (final c in contributions.where(
                            (c) => c.target == ContributionTarget.nav,
                          ))
                            ListTile(
                              title: Text(contributionLabels[c.id] ?? ''),
                              onTap: () => onNavigate(c.artifactId),
                            ),
                        if (capabilities.instanceAdmin &&
                            instanceAdministration != null)
                          instanceAdministration!,
                      ],
                    ),
                  ),
                ),
                Expanded(child: workspace),
              ],
            ),
          ),
          Semantics(
            liveRegion: true,
            child: Text(state.connected ? aiBanner : 'offline-limited'),
          ),
          if (capabilities.remoteSync)
            Text('${labels.sync}: ${state.syncBacklog}'),
          if (capabilities.remoteSync && !state.connected) Text(labels.offline),
          if (state.contentStaleness > Duration.zero) Text(labels.stale),
        ],
      ),
    ),
  );
}
