import 'package:axioma_assistant/axioma_assistant.dart';

TraceBundle fixture({
  int total = 125000,
  int base = 100000,
  int rate = 200000000,
  int tax = 20000,
  List<String> sources = const ['invoice-line-a'],
  AccessReason reason = AccessReason.allowed,
  bool masked = false,
  bool filtered = true,
  Map<String, SourceEntry>? visible,
}) => TraceBundle(
  org: 'org-a',
  semantic: SemanticTrace(
    org: 'org-a',
    traceId: 'semantic-a',
    total: Fact(total, sources),
    masked: masked,
    filtered: filtered,
  ),
  calculation: CalculationTrace(
    org: 'org-a',
    traceId: 'calc-a',
    ruleVersion: 'rule-v7',
    legalSource: 'legal-synthetic',
    factsHash: 'fixture-hash',
    base: Fact(base, sources),
    rate: Fact(rate, sources),
    tax: Fact(tax, sources),
  ),
  authorization: AuthorizationTrace('org-a', 'authz-a', reason),
  visibleEntries:
      visible ??
      {'invoice-line-a': const SourceEntry('invoice-line-a', 'org-a')},
);
