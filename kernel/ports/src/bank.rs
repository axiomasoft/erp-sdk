//! Universal bank connection and statement settlement primitives.

use erp_sdk_core::PrefixedUlid;
use serde::{Deserialize, Serialize};

/// Bank connection identifier (`pay_...` or prefixed ULID).
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct BankConnectionId(pub PrefixedUlid);

/// Settlement status of a bank statement transaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum BankStatementEntryStatus {
    /// Intraday unconfirmed hold.
    PendingHold,
    /// Settled / posted operational day entry.
    PostedSettled,
}
