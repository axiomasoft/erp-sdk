//! Snapshot-fenced grid session kernel (no lock held across storage reads).

use thiserror::Error;

/// Errors returned by [`GridSessionSnapshot`] epoch/watermark fencing.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum GridSessionError {
    /// Query epoch regressed or filters changed within the same epoch.
    #[error("stale epoch or changed filters")]
    StaleEpochOrFilters,
    /// Cursor watermark does not match the active snapshot watermark.
    #[error("snapshot mismatch")]
    SnapshotMismatch,
    /// A new epoch must start on the first page (without cursor).
    #[error("new epoch requires first page")]
    NewEpochRequiresFirstPage,
    /// Snapshot watermark changed between pages of the same epoch.
    #[error("snapshot changed")]
    SnapshotChanged,
}

/// Product-neutral snapshot fence state for windowed virtualized grids.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct GridSessionSnapshot {
    /// Active query epoch.
    pub epoch: u32,
    /// Canonical filter signature.
    pub filter_signature: String,
    /// Pinned storage watermark for this epoch.
    pub watermark: Option<i64>,
}

impl GridSessionSnapshot {
    /// Validates and advances the snapshot fence before issuing an async storage read.
    pub fn prepare_window(
        active: &mut Option<Self>,
        query_epoch: u32,
        filter_signature: &str,
        has_cursor: bool,
        cursor_watermark: Option<i64>,
    ) -> Result<(), GridSessionError> {
        if let Some(cur) = active.as_ref() {
            if query_epoch < cur.epoch
                || (query_epoch == cur.epoch && filter_signature != cur.filter_signature)
            {
                return Err(GridSessionError::StaleEpochOrFilters);
            }
            if query_epoch == cur.epoch && has_cursor && cursor_watermark != cur.watermark {
                return Err(GridSessionError::SnapshotMismatch);
            }
        }
        if active.as_ref().is_none_or(|a| query_epoch > a.epoch) {
            if has_cursor {
                return Err(GridSessionError::NewEpochRequiresFirstPage);
            }
            *active = Some(Self {
                epoch: query_epoch,
                filter_signature: filter_signature.to_owned(),
                watermark: None,
            });
        }
        Ok(())
    }

    /// Commits the storage-returned watermark after the async read finishes.
    pub fn commit_watermark(
        active: &mut Option<Self>,
        query_epoch: u32,
        pinned_watermark: i64,
    ) -> Result<(), GridSessionError> {
        let cur = active
            .as_mut()
            .filter(|a| a.epoch == query_epoch)
            .ok_or(GridSessionError::StaleEpochOrFilters)?;
        if cur.watermark.is_some_and(|w| w != pinned_watermark) {
            return Err(GridSessionError::SnapshotChanged);
        }
        cur.watermark = Some(pinned_watermark);
        Ok(())
    }
}
