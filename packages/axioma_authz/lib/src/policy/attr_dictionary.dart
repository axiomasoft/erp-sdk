/// Closed policy attribute vocabulary (06 §4.2).
const attributes = {
  'subject.id',
  'subject.roles',
  'subject.org.ai_tier3_enabled',
  'subject.org.sod_enforcement',
  'subject.org_id',
  'subject.cost_center',
  'subject.post_limit_minor',
  'subject.post_limit_currency',
  'resource.type',
  'resource.id',
  'resource.org_id',
  'resource.state',
  'resource.party_id',
  'resource.period',
  'resource.ext',
  'resource.created_by',
  'resource.cost_center',
  'resource.amount_minor',
  'resource.currency',
  'resource.amount_in_functional_minor',
  'resource.sensitivity',
  'context.channel',
  'context.actor_kind',
  'context.ai_tier',
  'context.now',
  'context.device_kind',
  'context.confirmation_present',
  'context.ai_max_tier_for_action',
};

/// Extends the closed vocabulary with host-declared profile/extension fields.
Set<String> policyAttributes(Iterable<String> declared) {
  final extra = declared.toSet();
  if (extra.any(
    (p) =>
        !(p.startsWith('resource.ext.') ||
            (p.startsWith('subject.') && !p.startsWith('subject.org.'))),
  )) {
    throw ArgumentError('Only declared profile and resource extension fields');
  }
  return Set.unmodifiable({...attributes, ...extra});
}
