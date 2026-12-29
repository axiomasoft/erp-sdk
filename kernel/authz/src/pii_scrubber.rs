//! Streaming `PiiScrubber` (chunk-boundary safe) combining an Aho-Corasick session literal
//! dictionary with any vertical/jurisdiction [`PiiPatternDetector`].

use std::collections::BTreeMap;

use aho_corasick::{AhoCorasick, MatchKind};
use erp_sdk_core::{ProblemDetails, SessionId};
use serde::{Deserialize, Serialize};

use crate::spi::{DetectedPiiSpan, NoopPiiPatternDetector, PiiPatternDetector};

/// Returns the greatest valid UTF-8 character boundary `<= index`.
#[must_use]
pub fn floor_char_boundary(s: &str, index: usize) -> usize {
    if index >= s.len() {
        return s.len();
    }
    let mut i = index;
    while i > 0 && !s.is_char_boundary(i) {
        i -= 1;
    }
    i
}

/// Plaintext vault contents for session-local reversible token restoration.
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SessionDictionary {
    session_id: SessionId,
    known_literals: Vec<String>,
    reverse_map: BTreeMap<String, String>,
    counters: BTreeMap<String, u32>,
}

/// Scrubbed output paired with replacement count.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScrubbedOutput {
    /// Text with every detected literal/structured PII span replaced by reversible tokens.
    pub text: String,
    /// Total spans redacted in this call.
    pub replacements: usize,
}

/// Session-local reversible PII scrubber (never shared across sessions).
#[derive(Clone)]
pub struct PiiScrubber {
    dictionary: SessionDictionary,
    name_matcher: Option<AhoCorasick>,
    max_name_bytes: usize,
    forward_map: BTreeMap<String, String>,
}

impl PiiScrubber {
    /// Creates a new session-scoped scrubber seeded with known sensitive literals (e.g. names).
    pub fn new(session_id: SessionId, known_literals: &[String]) -> Result<Self, ProblemDetails> {
        let mut cleaned: Vec<String> = known_literals
            .iter()
            .map(|s| s.trim().to_owned())
            .filter(|s| s.len() >= 2)
            .collect();
        cleaned.sort();
        cleaned.dedup();
        let max_name_bytes = cleaned.iter().map(String::len).max().unwrap_or(0);
        let name_matcher = if cleaned.is_empty() {
            None
        } else {
            let ac = AhoCorasick::builder()
                .match_kind(MatchKind::LeftmostLongest)
                .build(&cleaned)
                .map_err(|e| {
                    ProblemDetails::from_code(
                        "axioma.validation.invalid_payload",
                        format!("failed to compile PII literal matcher: {e}"),
                    )
                })?;
            Some(ac)
        };
        Ok(Self {
            dictionary: SessionDictionary {
                session_id,
                known_literals: cleaned,
                reverse_map: BTreeMap::new(),
                counters: BTreeMap::new(),
            },
            name_matcher,
            max_name_bytes,
            forward_map: BTreeMap::new(),
        })
    }

    /// Reconstructs a scrubber from a persisted [`SessionDictionary`].
    pub fn from_dictionary(dictionary: SessionDictionary) -> Result<Self, ProblemDetails> {
        let mut scrubber = Self::new(dictionary.session_id.clone(), &dictionary.known_literals)?;
        for (token, raw) in &dictionary.reverse_map {
            if token.is_empty()
                || scrubber
                    .forward_map
                    .insert(raw.clone(), token.clone())
                    .is_some()
            {
                return Err(ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "ambiguous PII session dictionary",
                ));
            }
        }
        scrubber.dictionary.reverse_map = dictionary.reverse_map;
        scrubber.dictionary.counters = dictionary.counters;
        Ok(scrubber)
    }

    /// Exports the session dictionary for encrypted persistence.
    #[must_use]
    pub const fn dictionary(&self) -> &SessionDictionary {
        &self.dictionary
    }

    /// Owning session identifier.
    #[must_use]
    pub const fn session_id(&self) -> &SessionId {
        &self.dictionary.session_id
    }

    /// Iterates over all `(token, plaintext)` surrogate bindings recorded in this session.
    pub fn surrogates(&self) -> impl Iterator<Item = (&str, &str)> {
        self.dictionary
            .reverse_map
            .iter()
            .map(|(k, v)| (k.as_str(), v.as_str()))
    }

    /// Scrubs `input` using only session dictionary literals (no country-specific regexes).
    pub fn scrub(&mut self, input: &str) -> ScrubbedOutput {
        self.scrub_with_detector(input, &NoopPiiPatternDetector)
    }

    /// Scrubs `input` using both session dictionary literals and the supplied [`PiiPatternDetector`].
    pub fn scrub_with_detector(
        &mut self,
        input: &str,
        detector: &dyn PiiPatternDetector,
    ) -> ScrubbedOutput {
        let spans = self.detect(input, detector);
        self.replace_spans(input, &spans)
    }

    fn detect(&self, input: &str, detector: &dyn PiiPatternDetector) -> Vec<DetectedPiiSpan> {
        let mut spans: Vec<DetectedPiiSpan> = detector.detect_spans(input);
        if let Some(ac) = &self.name_matcher {
            for m in ac.find_iter(input) {
                spans.push(DetectedPiiSpan {
                    start: m.start(),
                    end: m.end(),
                    tag_name: "PERSON",
                });
            }
        }
        spans.retain(|span| {
            span.start < span.end
                && input.is_char_boundary(span.start)
                && input.is_char_boundary(span.end)
        });
        spans.sort_by(|a, b| a.start.cmp(&b.start).then_with(|| b.end.cmp(&a.end)));
        // A detector and a dictionary literal can overlap. Redact their union
        // so neither the tail nor the prefix of a sensitive span is exposed.
        spans.dedup_by(|next, prev| {
            if next.start >= prev.end {
                return false;
            }
            prev.end = prev.end.max(next.end);
            true
        });
        spans
    }

    fn replace_spans(&mut self, input: &str, spans: &[DetectedPiiSpan]) -> ScrubbedOutput {
        let mut out = String::with_capacity(input.len());
        let mut cursor = 0usize;
        for span in spans {
            out.push_str(&input[cursor..span.start]);
            let raw = &input[span.start..span.end];
            let token = self.intern_token(span.tag_name, raw);
            out.push_str(&token);
            cursor = span.end;
        }
        out.push_str(&input[cursor..]);
        ScrubbedOutput {
            text: out,
            replacements: spans.len(),
        }
    }

    /// Reverses session tokens back to original literals iff `session_id` matches the owner.
    ///
    /// Replacement is a single left-to-right pass over the original text. Raw values are
    /// copied verbatim, so a literal that happens to contain another token is not expanded.
    pub fn restore(&self, session_id: &SessionId, text: &str) -> Result<String, ProblemDetails> {
        if session_id != &self.dictionary.session_id {
            return Err(ProblemDetails::from_code(
                "axioma.auth.permission_denied",
                "cross-session PII token restore denied",
            ));
        }
        let reverse = &self.dictionary.reverse_map;
        if reverse.is_empty() {
            return Ok(text.to_owned());
        }
        let matcher = AhoCorasick::builder()
            .match_kind(MatchKind::LeftmostLongest)
            .build(reverse.keys())
            .map_err(|_| {
                ProblemDetails::from_code(
                    "axioma.validation.invalid_payload",
                    "invalid PII session dictionary",
                )
            })?;
        let replacements: Vec<_> = reverse.values().collect();
        Ok(matcher.replace_all(text, &replacements))
    }

    fn intern_token(&mut self, tag_name: &str, raw: &str) -> String {
        if let Some(existing) = self.forward_map.get(raw) {
            return existing.clone();
        }
        let counter = self
            .dictionary
            .counters
            .entry(tag_name.to_owned())
            .or_insert(0);
        *counter = counter.saturating_add(1);
        let token = format!("[{tag_name}_{counter}]");
        self.forward_map.insert(raw.to_owned(), token.clone());
        self.dictionary
            .reverse_map
            .insert(token.clone(), raw.to_owned());
        token
    }

    fn lookback_bytes(&self) -> usize {
        self.max_name_bytes.max(64)
    }
}

/// Chunk-boundary-safe streaming wrapper around [`PiiScrubber`].
pub struct StreamingPiiScrubber<'a> {
    scrubber: &'a mut PiiScrubber,
    detector: &'a dyn PiiPatternDetector,
    pending: String,
}

impl<'a> StreamingPiiScrubber<'a> {
    /// Creates a streaming scrubber using `detector`.
    pub fn new(scrubber: &'a mut PiiScrubber, detector: &'a dyn PiiPatternDetector) -> Self {
        Self {
            scrubber,
            detector,
            pending: String::new(),
        }
    }

    /// Pushes an arbitrary UTF-8 chunk and returns the safely scrubbed prefix.
    pub fn push_chunk(&mut self, chunk: &str) -> String {
        self.pending.push_str(chunk);
        let lookback = self.scrubber.lookback_bytes();
        if self.pending.len() <= lookback {
            return String::new();
        }
        let mut cut = floor_char_boundary(&self.pending, self.pending.len() - lookback);
        while cut > 0
            && !self.pending[..cut]
                .chars()
                .next_back()
                .is_some_and(char::is_whitespace)
        {
            cut = floor_char_boundary(&self.pending, cut - 1);
        }
        if cut == 0 {
            return String::new();
        }
        // Whitespace can occur inside a name. Inspect the buffered tail before
        // committing any bytes, and keep a crossing span for the next chunk.
        let spans = self.scrubber.detect(&self.pending, self.detector);
        let count = spans.partition_point(|span| span.end <= cut);
        if let Some(span) = spans.get(count) {
            cut = cut.min(span.start);
        }
        let head = self
            .scrubber
            .replace_spans(&self.pending[..cut], &spans[..count]);
        self.pending.drain(..cut);
        head.text
    }

    /// Flushes any remaining buffered tail at end-of-stream.
    pub fn finish(mut self) -> String {
        if self.pending.is_empty() {
            return String::new();
        }
        let tail = std::mem::take(&mut self.pending);
        self.scrubber.scrub_with_detector(&tail, self.detector).text
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TestCardDetector;
    impl PiiPatternDetector for TestCardDetector {
        fn detect_spans(&self, text: &str) -> Vec<DetectedPiiSpan> {
            let mut spans = Vec::new();
            let needle = "4111-1111-1111-1111";
            let mut offset = 0;
            while let Some(pos) = text[offset..].find(needle) {
                let start = offset + pos;
                let end = start + needle.len();
                spans.push(DetectedPiiSpan {
                    start,
                    end,
                    tag_name: "CARD_PAN",
                });
                offset = end;
            }
            spans
        }
    }

    #[test]
    fn scrubber_handles_streaming_chunk_boundaries_and_session_isolation()
    -> Result<(), ProblemDetails> {
        let s1 = SessionId::generate();
        let s2 = SessionId::generate();
        let mut scrubber = PiiScrubber::new(s1.clone(), &["Alice Mercer".to_owned()])?;
        let mut stream = StreamingPiiScrubber::new(&mut scrubber, &TestCardDetector);
        let mut out = String::new();
        for part in [
            "Employee Ali",
            "ce Mercer card 4111-11",
            "11-1111-1111 approved.",
        ] {
            out.push_str(&stream.push_chunk(part));
        }
        out.push_str(&stream.finish());
        assert!(!out.contains("Alice Mercer"));
        assert!(!out.contains("4111-1111-1111-1111"));
        assert_eq!(
            scrubber.restore(&s1, &out)?,
            "Employee Alice Mercer card 4111-1111-1111-1111 approved."
        );
        assert!(scrubber.restore(&s2, &out).is_err());
        Ok(())
    }

    /// A literal whose text is itself a later token must restore as that literal.
    /// Sequential `str::replace` over the reverse map re-expands the inserted raw value.
    #[test]
    fn restore_does_not_expand_tokens_embedded_in_replaced_plaintext() -> Result<(), ProblemDetails>
    {
        struct TwoNeedleDetector;
        impl PiiPatternDetector for TwoNeedleDetector {
            fn detect_spans(&self, text: &str) -> Vec<DetectedPiiSpan> {
                let mut spans = Vec::new();
                for (needle, tag) in [("[Z_1]", "M"), ("SECRET", "Z")] {
                    let mut offset = 0usize;
                    while let Some(pos) = text[offset..].find(needle) {
                        let start = offset + pos;
                        let end = start + needle.len();
                        spans.push(DetectedPiiSpan {
                            start,
                            end,
                            tag_name: tag,
                        });
                        offset = end;
                    }
                }
                spans
            }
        }

        let session = SessionId::generate();
        let mut scrubber = PiiScrubber::new(session.clone(), &[])?;
        let detector = TwoNeedleDetector;
        let literal = scrubber.scrub_with_detector("[Z_1]", &detector);
        assert_eq!(literal.text, "[M_1]");
        let secret = scrubber.scrub_with_detector("SECRET", &detector);
        assert_eq!(secret.text, "[Z_1]");
        assert_eq!(scrubber.restore(&session, "[M_1]")?, "[Z_1]");
        assert_eq!(scrubber.restore(&session, "[Z_1]")?, "SECRET");
        Ok(())
    }

    #[test]
    fn streaming_flush_never_splits_a_multiword_literal() -> Result<(), ProblemDetails> {
        let id = SessionId::generate();
        let mut scrubber = PiiScrubber::new(id.clone(), &["Alice Mercer".into()])?;
        let input = format!("Привет Alice Mercer {}", "x".repeat(57));
        let mut stream = StreamingPiiScrubber::new(&mut scrubber, &NoopPiiPatternDetector);
        let mut out = stream.push_chunk(&input);
        assert_eq!(out, "Привет ");
        out.push_str(&stream.finish());
        assert!(!out.contains("Alice") && !out.contains("Mercer"));
        assert_eq!(scrubber.restore(&id, &out)?, input);
        Ok(())
    }

    #[test]
    fn overlapping_literal_and_detector_are_redacted_together() -> Result<(), ProblemDetails> {
        let id = SessionId::generate();
        let mut scrubber = PiiScrubber::new(id.clone(), &["ID 4111".into()])?;
        let input = "ID 4111-1111-1111-1111";
        let result = scrubber.scrub_with_detector(input, &TestCardDetector);
        assert_eq!(result.text, "[PERSON_1]");
        assert_eq!(scrubber.restore(&id, &result.text)?, input);
        Ok(())
    }
}
