/// Write tier of an ability (ADR-010). Fixed on the tool, not per call.
enum ToolTier {
  readOnly(0),
  draft(1),
  operational(2),
  standingPreAuth(3);

  const ToolTier(this.level);
  final int level;
}
