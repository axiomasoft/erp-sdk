//! Storage-independent `SemanticQuery` analytical planning engine (`#![forbid(unsafe_code)]`).
#![forbid(unsafe_code)]

/// Logical query plans, 2D pivot compilation, and query cost guards.
pub mod planner {
    pub mod expand_bifurcate_rollup;
    pub mod pivot_2d_compiler;
    pub mod query_cost_guard;
    pub mod semantic_query_v2;
}

/// Snapshot-consistent batch and tail merging.
pub mod rollup {
    pub mod lambda_tail_merger;
}
