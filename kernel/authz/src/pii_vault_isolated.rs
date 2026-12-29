//! Conversation-scoped reverse mapping. Only completed responses may be restored.

use std::collections::BTreeMap;
use std::time::{Duration, Instant};

use erp_sdk_core::{PrefixedUlid, ProblemDetails};

use crate::PiiScrubber;

/// Default placeholder emitted when an unknown or truncated surrogate token is encountered.
pub const DEFAULT_REDACTED_PLACEHOLDER: &str = "[REDACTED]";

/// A dictionary for exactly one conversation. No recursive substitution of literals.
pub type Surrogates = BTreeMap<String, String>;

/// Restore a buffered reply in one pass using [`DEFAULT_REDACTED_PLACEHOLDER`].
/// Unknown tokens never reach another dictionary.
#[must_use]
pub fn unscrub(answer: &str, entries: Option<&Surrogates>) -> String {
    unscrub_with_placeholder(answer, entries, DEFAULT_REDACTED_PLACEHOLDER)
}

/// Restore a buffered reply in one pass using a caller-supplied placeholder string.
#[must_use]
pub fn unscrub_with_placeholder(
    answer: &str,
    entries: Option<&Surrogates>,
    placeholder: &str,
) -> String {
    let mut rest = answer;
    let mut out = String::with_capacity(answer.len());
    while let Some((before, tail)) = rest.split_once("[[") {
        out.push_str(before);
        let Some(end) = tail.find("]]") else {
            out.push_str(placeholder);
            return out;
        };
        let token = &rest[before.len()..before.len() + end + 4];
        out.push_str(
            entries
                .and_then(|m| m.get(token))
                .map_or(placeholder, String::as_str),
        );
        rest = &tail[end + 2..];
    }
    out.push_str(rest);
    out
}

/// Server-side ephemeral vault. No persistent or chat database handle.
pub struct EphemeralVault {
    conversations: BTreeMap<String, (Instant, Surrogates)>,
    placeholder: String,
    ttl: Duration,
}

impl Default for EphemeralVault {
    fn default() -> Self {
        Self::new(DEFAULT_REDACTED_PLACEHOLDER)
    }
}

impl EphemeralVault {
    /// Creates an ephemeral vault with the specified redaction placeholder and 900s TTL.
    #[must_use]
    pub fn new(placeholder: impl Into<String>) -> Self {
        Self {
            conversations: BTreeMap::new(),
            placeholder: placeholder.into(),
            ttl: Duration::from_secs(900),
        }
    }

    /// Overrides the conversation entry TTL.
    #[must_use]
    pub const fn with_ttl(mut self, ttl: Duration) -> Self {
        self.ttl = ttl;
        self
    }

    /// Discard expired conversations before every access and on the host's expiry sweep.
    pub fn purge(&mut self, now: Instant) {
        let ttl = self.ttl;
        self.conversations
            .retain(|_, (created, _)| now.saturating_duration_since(*created) < ttl);
    }

    /// Save a scrubber snapshot without rebinding a previously issued placeholder.
    pub fn save(
        &mut self,
        conversation: &PrefixedUlid,
        scrubber: &PiiScrubber,
        now: Instant,
    ) -> Result<(), ProblemDetails> {
        self.purge(now);
        let (_, entries) = self
            .conversations
            .entry(conversation.to_string())
            .or_insert_with(|| (now, BTreeMap::new()));
        if scrubber
            .surrogates()
            .any(|(token, value)| entries.get(token).is_some_and(|v| v != value))
        {
            return Err(ProblemDetails::from_code(
                "axioma.conflict.revision_mismatch",
                "Placeholder already bound",
            )
            .with_status(409));
        }
        entries.extend(
            scrubber
                .surrogates()
                .map(|(k, v)| (k.to_owned(), v.to_owned())),
        );
        Ok(())
    }

    /// Resolve only in this conversation after the full reply has arrived.
    pub fn restore(&mut self, conversation: &PrefixedUlid, answer: &str, now: Instant) -> String {
        self.purge(now);
        unscrub_with_placeholder(
            answer,
            self.conversations
                .get(conversation.as_str())
                .map(|(_, m)| m),
            &self.placeholder,
        )
    }
}
