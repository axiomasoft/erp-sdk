"""Counterexample to max() of independently incremented version counters."""
import json

org, subject = 10, 1
cached = max(org, subject)
subject += 1  # e.g. revoke a role, in the same transaction as the bump
legacy_hit = cached >= max(org, subject)
pair_hit = (10, 1) == (org, subject)
assert legacy_hit, "The literal research/24 algorithm should reproduce the stale hit"
assert not pair_hit, "Comparing both counters must invalidate the snapshot"
print(json.dumps({
    "before": {"org": 10, "subject": 1},
    "after": {"org": org, "subject": subject},
    "max_cache_hit_after_revoke": legacy_hit,
    "pair_cache_hit_after_revoke": pair_hit,
}, indent=2))
