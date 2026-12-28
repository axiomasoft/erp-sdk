//! Versioned records and acyclic approval routing DAG with idempotent SLA escalation.

use std::collections::{BTreeMap, BTreeSet};

use erp_sdk_core::ProblemDetails;
use serde::{Deserialize, Serialize};

fn invalid(detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code("axioma.validation.invalid_payload", detail.into()).with_status(400)
}

fn conflict(code: &str, detail: impl Into<String>) -> ProblemDetails {
    ProblemDetails::from_code(code, detail.into()).with_status(409)
}

/// Monotonically versioned business record carrying an optional capability tag.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VersionedRecord {
    /// Record identifier (e.g. `ctr_...`, `doc_...`).
    pub record_id: String,
    /// Monotonic version number (starts at 1).
    pub version: u32,
    /// Effective timestamp in Unix epoch milliseconds.
    pub effective_from_ms: i64,
    /// Optional capability required to create new versions of this record.
    pub required_capability: Option<String>,
    /// Canonical terms digest or summary string.
    pub terms_digest: String,
}

impl VersionedRecord {
    /// Creates a validated record version.
    pub fn new(
        record_id: impl Into<String>,
        version: u32,
        effective_from_ms: i64,
        required_capability: Option<String>,
        terms_digest: impl Into<String>,
    ) -> Result<Self, ProblemDetails> {
        let record_id = record_id.into();
        let terms_digest = terms_digest.into();
        if record_id.trim().is_empty() || version == 0 || terms_digest.trim().is_empty() {
            return Err(invalid("versioned record fields must be valid"));
        }
        Ok(Self {
            record_id,
            version,
            effective_from_ms,
            required_capability,
            terms_digest,
        })
    }

    /// Creates the next monotonic version superseding `self` using checked arithmetic.
    pub fn next_version(
        &self,
        effective_from_ms: i64,
        required_capability: Option<String>,
        terms_digest: impl Into<String>,
    ) -> Result<Self, ProblemDetails> {
        let version = self
            .version
            .checked_add(1)
            .ok_or_else(|| conflict("axioma.workflow.version_overflow", "version overflow"))?;
        Self::new(
            self.record_id.clone(),
            version,
            effective_from_ms,
            required_capability,
            terms_digest,
        )
    }
}

/// Single step in an acyclic approval routing graph.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ApprovalNode {
    /// Unique node identifier within the graph.
    pub id: String,
    /// Role expected to approve this step.
    pub approver_role: String,
    /// SLA duration in milliseconds (strictly positive).
    pub sla_ms: i64,
    /// Downstream node identifiers for sequential/branching/parallel routing.
    pub next: Vec<String>,
    /// Optional escalation target role or queue.
    pub escalate_to: Option<String>,
}

/// Directed acyclic approval routing graph with SLA metadata.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ApprovalGraph {
    nodes: BTreeMap<String, ApprovalNode>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum VisitState {
    Visiting,
    Visited,
}

impl ApprovalGraph {
    /// Builds and validates an acyclic approval graph.
    /// Rejects empty graphs, duplicate IDs, non-positive SLAs, dangling edges, and cycles.
    pub fn new(nodes: Vec<ApprovalNode>) -> Result<Self, ProblemDetails> {
        if nodes.is_empty() {
            return Err(invalid("approval graph must not be empty"));
        }
        let mut map = BTreeMap::new();
        for node in nodes {
            if node.id.trim().is_empty() || node.approver_role.trim().is_empty() {
                return Err(invalid("approval node id and role must be non-empty"));
            }
            if node.sla_ms <= 0 {
                return Err(invalid("approval node sla_ms must be positive"));
            }
            if map.insert(node.id.clone(), node).is_some() {
                return Err(invalid("duplicate approval node id"));
            }
        }
        for node in map.values() {
            for target in &node.next {
                if !map.contains_key(target) {
                    return Err(invalid("approval graph edge targets unknown node"));
                }
            }
        }
        let graph = Self { nodes: map };
        graph.validate_acyclic()?;
        Ok(graph)
    }

    /// Looks up a node by identifier.
    #[must_use]
    pub fn node(&self, id: &str) -> Option<&ApprovalNode> {
        self.nodes.get(id)
    }

    /// Returns all nodes in deterministic identifier order.
    #[must_use]
    pub fn nodes(&self) -> Vec<&ApprovalNode> {
        self.nodes.values().collect()
    }

    /// Returns nodes whose upstream dependencies are all present in `completed` and that are not yet completed.
    #[must_use]
    pub fn ready_nodes(&self, completed: &BTreeSet<String>) -> Vec<&ApprovalNode> {
        let mut prerequisites: BTreeMap<&str, Vec<&str>> = self
            .nodes
            .keys()
            .map(|id| (id.as_str(), Vec::new()))
            .collect();
        for node in self.nodes.values() {
            for target in &node.next {
                if let Some(list) = prerequisites.get_mut(target.as_str()) {
                    list.push(node.id.as_str());
                }
            }
        }
        self.nodes
            .values()
            .filter(|node| {
                !completed.contains(node.id.as_str())
                    && prerequisites
                        .get(node.id.as_str())
                        .is_some_and(|reqs| reqs.iter().all(|req| completed.contains(*req)))
            })
            .collect()
    }

    /// Rejects any directed cycle using 3-color depth-first search.
    pub fn validate_acyclic(&self) -> Result<(), ProblemDetails> {
        let mut state: BTreeMap<&str, VisitState> = BTreeMap::new();
        for id in self.nodes.keys() {
            if !state.contains_key(id.as_str()) {
                self.dfs(id.as_str(), &mut state)?;
            }
        }
        Ok(())
    }

    fn dfs<'a>(
        &'a self,
        current: &'a str,
        state: &mut BTreeMap<&'a str, VisitState>,
    ) -> Result<(), ProblemDetails> {
        state.insert(current, VisitState::Visiting);
        if let Some(node) = self.nodes.get(current) {
            for next in &node.next {
                match state.get(next.as_str()).copied() {
                    Some(VisitState::Visiting) => {
                        return Err(ProblemDetails::from_code(
                            "axioma.workflow.approval_cycle",
                            "Approval routing graph contains a cycle",
                        )
                        .with_status(422));
                    }
                    Some(VisitState::Visited) => {}
                    None => self.dfs(next.as_str(), state)?,
                }
            }
        }
        state.insert(current, VisitState::Visited);
        Ok(())
    }
}

/// Lifecycle state of a single approval step.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StepState {
    /// Waiting for approval, rejection, or SLA expiration.
    Pending,
    /// Approved and closed.
    Completed,
    /// Escalated after SLA expiration.
    Escalated,
    /// Explicitly rejected.
    Rejected,
}

/// Result of attempting a completion, rejection, or SLA timer transition.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransitionOutcome {
    /// Step transitioned to completed.
    Completed,
    /// Step transitioned to escalated.
    Escalated,
    /// Step transitioned to rejected.
    Rejected,
    /// No state transition occurred (idempotent no-op).
    NoOp,
}

/// Recorded SLA escalation event.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EscalationEvent {
    /// Target record identifier.
    pub record_id: String,
    /// Record version number.
    pub version: u32,
    /// Node identifier that exceeded its SLA.
    pub node_id: String,
    /// Target role or queue receiving the escalation.
    pub target: String,
    /// Timestamp when the escalation fired (Unix epoch ms).
    pub fired_at_ms: i64,
}

/// Stateful approval runner enforcing at-most-one escalation per node
/// under concurrent completion and repeated SLA timer firings.
#[derive(Debug, Clone)]
pub struct ApprovalInstance {
    record: VersionedRecord,
    graph: ApprovalGraph,
    started_at_ms: i64,
    step_states: BTreeMap<String, StepState>,
    escalations: Vec<EscalationEvent>,
}

impl ApprovalInstance {
    /// Starts a new approval workflow instance for a versioned record.
    #[must_use]
    pub fn new(record: VersionedRecord, graph: ApprovalGraph, started_at_ms: i64) -> Self {
        let step_states = graph
            .nodes
            .keys()
            .map(|id| (id.clone(), StepState::Pending))
            .collect();
        Self {
            record,
            graph,
            started_at_ms,
            step_states,
            escalations: Vec::new(),
        }
    }

    /// Completes a pending approval step. Repeated completions are idempotent no-ops.
    pub fn complete_step(&mut self, node_id: &str) -> Result<TransitionOutcome, ProblemDetails> {
        let state = self
            .step_states
            .get_mut(node_id)
            .ok_or_else(|| invalid("unknown approval node"))?;
        match *state {
            StepState::Pending => {
                *state = StepState::Completed;
                Ok(TransitionOutcome::Completed)
            }
            StepState::Completed | StepState::Escalated | StepState::Rejected => {
                Ok(TransitionOutcome::NoOp)
            }
        }
    }

    /// Rejects a pending approval step.
    pub fn reject_step(&mut self, node_id: &str) -> Result<TransitionOutcome, ProblemDetails> {
        let state = self
            .step_states
            .get_mut(node_id)
            .ok_or_else(|| invalid("unknown approval node"))?;
        match *state {
            StepState::Pending => {
                *state = StepState::Rejected;
                Ok(TransitionOutcome::Rejected)
            }
            StepState::Completed | StepState::Escalated | StepState::Rejected => {
                Ok(TransitionOutcome::NoOp)
            }
        }
    }

    /// Fires the SLA timer for a node at `now_ms`.
    /// Uses checked deadline addition and produces strictly one escalation per node.
    pub fn fire_sla_timer(
        &mut self,
        node_id: &str,
        now_ms: i64,
    ) -> Result<TransitionOutcome, ProblemDetails> {
        let node = self
            .graph
            .node(node_id)
            .ok_or_else(|| invalid("unknown approval node"))?;
        let deadline = self
            .started_at_ms
            .checked_add(node.sla_ms)
            .ok_or_else(|| invalid("approval SLA deadline overflow"))?;
        if now_ms < deadline {
            return Ok(TransitionOutcome::NoOp);
        }
        let state = self
            .step_states
            .get_mut(node_id)
            .ok_or_else(|| invalid("unknown approval node"))?;
        match *state {
            StepState::Pending => {
                *state = StepState::Escalated;
                let target = node
                    .escalate_to
                    .clone()
                    .unwrap_or_else(|| node.approver_role.clone());
                self.escalations.push(EscalationEvent {
                    record_id: self.record.record_id.clone(),
                    version: self.record.version,
                    node_id: node_id.to_owned(),
                    target,
                    fired_at_ms: now_ms,
                });
                Ok(TransitionOutcome::Escalated)
            }
            StepState::Completed | StepState::Escalated | StepState::Rejected => {
                Ok(TransitionOutcome::NoOp)
            }
        }
    }

    /// Returns `true` iff every node in the approval graph has reached `StepState::Completed`.
    #[must_use]
    pub fn is_fully_approved(&self) -> bool {
        self.step_states
            .values()
            .all(|state| *state == StepState::Completed)
    }

    /// Current state of a step.
    #[must_use]
    pub fn step_state(&self, node_id: &str) -> Option<StepState> {
        self.step_states.get(node_id).copied()
    }

    /// Recorded escalations (at most one per node).
    #[must_use]
    pub fn escalations(&self) -> &[EscalationEvent] {
        &self.escalations
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};
    use std::thread;

    fn node(id: &str, sla_ms: i64, next: &[&str], escalate_to: Option<&str>) -> ApprovalNode {
        ApprovalNode {
            id: id.to_owned(),
            approver_role: format!("role:{id}"),
            sla_ms,
            next: next.iter().map(|s| (*s).to_owned()).collect(),
            escalate_to: escalate_to.map(str::to_owned),
        }
    }

    #[test]
    fn rejects_cycles_and_tracks_ready_nodes() -> Result<(), Box<dyn std::error::Error>> {
        let cycle = ApprovalGraph::new(vec![
            node("a", 1_000, &["b"], None),
            node("b", 1_000, &["a"], None),
        ]);
        assert_eq!(
            cycle.err().ok_or("expected cycle rejection")?.code.as_str(),
            "axioma.workflow.approval_cycle"
        );

        let graph = ApprovalGraph::new(vec![
            node("manager", 3_000, &["cfo"], None),
            node("cfo", 5_000, &[], Some("ceo")),
        ])?;
        let mut completed = BTreeSet::new();
        assert_eq!(
            graph
                .ready_nodes(&completed)
                .iter()
                .map(|n| n.id.as_str())
                .collect::<Vec<_>>(),
            vec!["manager"]
        );
        completed.insert("manager".to_owned());
        assert_eq!(
            graph
                .ready_nodes(&completed)
                .iter()
                .map(|n| n.id.as_str())
                .collect::<Vec<_>>(),
            vec!["cfo"]
        );
        Ok(())
    }

    #[test]
    fn sla_escalation_is_checked_and_idempotent() -> Result<(), Box<dyn std::error::Error>> {
        let graph = ApprovalGraph::new(vec![node("legal", 5_000, &[], Some("cfo"))])?;
        let record = VersionedRecord::new("ctr_1", 1, 0, None, "sha256:x")?;

        let mut overflow_inst = ApprovalInstance::new(record.clone(), graph.clone(), i64::MAX - 10);
        assert!(overflow_inst.fire_sla_timer("legal", i64::MAX).is_err());

        let shared = Arc::new(Mutex::new(ApprovalInstance::new(record, graph, 0)));
        let s1 = Arc::clone(&shared);
        let s2 = Arc::clone(&shared);
        let s3 = Arc::clone(&shared);

        let t1 = thread::spawn(move || {
            s1.lock()
                .ok()
                .and_then(|mut g| g.complete_step("legal").ok())
        });
        let t2 = thread::spawn(move || {
            s2.lock()
                .ok()
                .and_then(|mut g| g.fire_sla_timer("legal", 6_000).ok())
        });
        let t3 = thread::spawn(move || {
            s3.lock()
                .ok()
                .and_then(|mut g| g.fire_sla_timer("legal", 7_000).ok())
        });

        let outcomes = [
            t1.join().map_err(|_| "t1")?,
            t2.join().map_err(|_| "t2")?,
            t3.join().map_err(|_| "t3")?,
        ];
        let esc_count = outcomes
            .iter()
            .filter(|o| **o == Some(TransitionOutcome::Escalated))
            .count();
        assert!(esc_count <= 1);
        let final_len = shared
            .lock()
            .map_err(|_| "lock poisoned")?
            .escalations()
            .len();
        assert_eq!(final_len, esc_count);
        Ok(())
    }
}
