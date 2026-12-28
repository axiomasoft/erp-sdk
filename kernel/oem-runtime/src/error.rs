//! Structured RFC 9457 / FFI boundary errors for OEM callers.

/// Structured RFC 9457 / FFI boundary error returned to polyglot OEM callers.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error, uniffi::Error)]
pub enum OemFfiError {
    /// RFC 9457 problem with actionable `hint`.
    #[error("[{code}] {title}: {detail}")]
    Problem {
        /// HTTP status (`400..=599`).
        status: u16,
        /// Machine code (`axioma.<domain>.<reason>`).
        code: String,
        /// RFC 9457 URN.
        type_uri: String,
        /// Summary.
        title: String,
        /// Detail.
        detail: String,
        /// Remediation hint.
        hint: String,
        /// Retryable flag.
        retryable: bool,
        /// Resource URI.
        instance: String,
    },
    /// Invalid prefixed ULID.
    #[error("invalid prefixed ULID `{value}`")]
    InvalidUlid {
        /// Raw input.
        value: String,
        /// Expected format.
        expected_prefix: String,
    },
    /// Invalid ISO 4217 currency code.
    #[error("invalid ISO-4217 currency `{value}`")]
    InvalidCurrency {
        /// Raw input.
        value: String,
    },
    /// UnitOfWork already finalized or expired.
    #[error("unit of work already finalized or expired")]
    TransactionClosed,
    /// Internal runtime error.
    #[error("OEM runtime error: {message}")]
    Runtime {
        /// Diagnostic message.
        message: String,
    },
}

/// Constructs an RFC 9457 [`OemFfiError::Problem`].
#[must_use]
pub fn problem(status: u16, code: &str, detail: impl Into<String>, hint: &str) -> OemFfiError {
    let tail = code
        .strip_prefix("axioma.")
        .unwrap_or(code)
        .replace(['.', '_'], ":");
    OemFfiError::Problem {
        status,
        code: code.into(),
        type_uri: format!("urn:axioma:problem:{tail}"),
        title: code.into(),
        detail: detail.into(),
        hint: hint.into(),
        retryable: false,
        instance: "urn:axioma:oem".into(),
    }
}

/// Constructs a 422 validation [`OemFfiError::Problem`].
#[must_use]
pub fn err422(code: &str, detail: impl Into<String>) -> OemFfiError {
    problem(
        422,
        code,
        detail,
        "Fix invalid monetary, rate, or domain input.",
    )
}
