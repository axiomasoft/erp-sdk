//! Platform Anti-Decay CI Suite for Axioma ERP SDK (`crates/ci`, `#![forbid(unsafe_code)]`):
//! - Kahn topological DAG & `deny.toml` supply-chain policy check (`dag_gate`)
//! - Clean Core boundary & token ban (`clean_core_gate`)
//! - RFC 8785 JCS 440-vector conformance & canonical artifact verification (`jcs_gate`).

#![forbid(unsafe_code)]

pub mod clean_core_gate;
pub mod dag_gate;
pub mod jcs_gate;

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Exit code emitted on invalid CLI arguments or malformed DAG configuration.
pub const EXIT_INVALID_CLI_OR_DAG: i32 = 2;

/// Single static-analysis violation emitted by `axioma-ci`.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub struct LintHit {
    /// 1-based source line number where the violation occurs.
    pub line: u32,
    /// Relative path from the scanned root (forward-slash normalized).
    pub relative_file: String,
    /// Stable rule code (e.g. `L08`, `L09`).
    pub rule_code: String,
    /// Human-readable diagnostic message.
    #[serde(skip_serializing_if = "String::is_empty", default)]
    pub message: String,
}

/// Structured error returned by all fail-closed `axioma-ci` gates.
#[derive(Debug, Error)]
pub enum CiError {
    /// Filesystem I/O failure (fail-closed).
    #[error("I/O error at `{path}`: {source}")]
    Io {
        /// File or directory path involved.
        path: String,
        /// Underlying OS I/O error.
        #[source]
        source: std::io::Error,
    },

    /// Invalid UTF-8 file contents (fail-closed).
    #[error("non-UTF-8 file `{path}`: {detail}")]
    Utf8 {
        /// Path of the non-UTF-8 file.
        path: String,
        /// Error description.
        detail: String,
    },

    /// TOML manifest parse error (`Cargo.toml` / `deny.toml`).
    #[error("TOML parse error in `{path}`: {detail}")]
    TomlParse {
        /// Path of the TOML file.
        path: String,
        /// Parser detail.
        detail: String,
    },

    /// JSON parse or canonicalization failure.
    #[error("JSON error in `{path}`: {detail}")]
    Json {
        /// Path or context.
        path: String,
        /// Parser/canonicalizer detail.
        detail: String,
    },

    /// RFC 8785 JCS conformance gate failure.
    #[error("JCS gate failed: {0}")]
    Jcs(String),

    /// Invalid CLI arguments or DAG failure (`EXIT 2`).
    #[error("invalid CLI or DAG configuration: {0}")]
    InvalidArgs(String),

    /// General CI gate violation (`EXIT 1`).
    #[error("CI gate failed: {0}")]
    Gate(String),
}

impl CiError {
    /// Returns the canonical process exit code for this error.
    #[must_use]
    pub const fn exit_code(&self) -> i32 {
        match self {
            Self::InvalidArgs(_) => EXIT_INVALID_CLI_OR_DAG,
            _ => 1,
        }
    }
}

/// Normalizes a path relative to `base` using `/` separators.
pub fn relative_slash_path(base: &Path, path: &Path) -> Result<String, CiError> {
    let rel = path.strip_prefix(base).map_err(|_| {
        CiError::Gate(format!(
            "path `{}` is outside base `{}`",
            path.display(),
            base.display()
        ))
    })?;
    Ok(rel
        .components()
        .map(|c| c.as_os_str().to_string_lossy().into_owned())
        .collect::<Vec<_>>()
        .join("/"))
}

/// Discovers the workspace root from `AXIOMA_REPO_DIR`, current dir, or `CARGO_MANIFEST_DIR`.
pub fn discover_repo_root() -> Result<PathBuf, CiError> {
    let is_root = |p: &Path| {
        p.join("Cargo.toml").is_file() && (p.join("kernel").is_dir() || p.join("crates").is_dir())
    };
    if let Ok(env_dir) = std::env::var("AXIOMA_REPO_DIR")
        && !env_dir.trim().is_empty()
    {
        let p = PathBuf::from(env_dir);
        if is_root(&p) {
            return Ok(p);
        }
    }
    let cwd = std::env::current_dir().map_err(|e| CiError::Io {
        path: ".".to_owned(),
        source: e,
    })?;
    let mut cur = cwd.as_path();
    loop {
        if is_root(cur) {
            return Ok(cur.to_path_buf());
        }
        match cur.parent() {
            Some(parent) => cur = parent,
            None => break,
        }
    }
    let fallback = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    if is_root(&fallback) {
        return fallback.canonicalize().map_err(|e| CiError::Io {
            path: fallback.display().to_string(),
            source: e,
        });
    }
    Err(CiError::Gate(
        "unable to locate workspace root containing Cargo.toml and kernel/ or crates/".to_owned(),
    ))
}

/// Reads a UTF-8 file fail-closed.
pub fn read_utf8_file(path: &Path) -> Result<String, CiError> {
    let bytes = std::fs::read(path).map_err(|e| CiError::Io {
        path: path.display().to_string(),
        source: e,
    })?;
    String::from_utf8(bytes).map_err(|e| CiError::Utf8 {
        path: path.display().to_string(),
        detail: e.to_string(),
    })
}

/// Sorts lint hits canonically by `(rule_code, relative_file, line, message)`.
pub fn sort_hits(hits: &mut [LintHit]) {
    hits.sort_by(|a, b| {
        a.rule_code
            .cmp(&b.rule_code)
            .then_with(|| a.relative_file.cmp(&b.relative_file))
            .then_with(|| a.line.cmp(&b.line))
            .then_with(|| a.message.cmp(&b.message))
    });
}

/// Crate identifier.
pub const CRATE_NAME: &str = "erp-sdk-ci";
