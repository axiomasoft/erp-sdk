//! Crash-safe `deliver()` finite-state machine over [`DeliveryStore`] and [`EgressPort`].

use std::collections::BTreeMap;
use std::future::Future;

use axioma_core::{OrgId, PrefixedUlid, ProblemDetails};
use axioma_ports::{EgressHttpMethod, EgressPort, EgressRequest, FileCustodyPort};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::{conflict, invalid};

/// TLS-pinned operator ingress endpoint.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DeliveryEndpoint {
    /// Allowlisted HTTPS URI of the destination gateway.
    pub uri: String,
    /// Expected 64-hex-digit SHA-256 SPKI pin.
    pub pin: String,
}

impl DeliveryEndpoint {
    /// Validates HTTPS scheme and 64-hex-digit SPKI pin.
    pub fn validate(&self) -> Result<(), ProblemDetails> {
        if !is_bounded_https_uri(&self.uri)
            || self.pin.len() != 64
            || !self.pin.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return Err(invalid(
                "delivery endpoint requires https URI and 64-hex SPKI pin",
            ));
        }
        Ok(())
    }

    /// Builds a pinned [`EgressRequest`] for `body`.
    pub fn request(
        &self,
        org_id: &OrgId,
        connector_key: &str,
        effect_key: &str,
        body: Vec<u8>,
    ) -> Result<EgressRequest, ProblemDetails> {
        self.validate()?;
        let mut headers = BTreeMap::new();
        headers.insert("Idempotency-Key".to_owned(), effect_key.to_owned());
        Ok(EgressRequest {
            org_id: org_id.clone(),
            connector_key: connector_key.to_owned(),
            method: EgressHttpMethod::Post,
            target_uri: self.uri.clone(),
            headers,
            body_bytes: Some(body),
            enforce_draft_only_payload_guard: false,
            tls_pin_sha256: Some(self.pin.clone()),
        })
    }
}

/// HTTPS URI with a non-empty host and no userinfo, whitespace, controls, or backslash.
fn is_bounded_https_uri(uri: &str) -> bool {
    if uri.len() > 2048 {
        return false;
    }
    let Some(rest) = uri.strip_prefix("https://") else {
        return false;
    };
    if rest.is_empty()
        || rest
            .bytes()
            .any(|b| b <= 0x20 || b == 0x7f || b == b'\\' || b == b'@')
    {
        return false;
    }
    let host = match rest.split(['/', '?', '#']).next() {
        Some(host) => host,
        None => return false,
    };
    !host.is_empty() && !host.starts_with(':') && !host.starts_with('.')
}

#[cfg(test)]
mod tests {
    use super::*;

    fn endpoint(uri: &str) -> DeliveryEndpoint {
        DeliveryEndpoint {
            uri: uri.to_owned(),
            pin: "a".repeat(64),
        }
    }

    #[test]
    fn delivery_endpoint_rejects_prefix_only_and_userinfo_uris() {
        assert!(
            endpoint("https://gateway.example.org/submit")
                .validate()
                .is_ok()
        );
        assert!(endpoint("https://").validate().is_err());
        assert!(
            endpoint("https://user:secret@gateway.example.org/submit")
                .validate()
                .is_err()
        );
        assert!(
            endpoint("https://gateway.example.org/submit\nhttp://127.0.0.1/")
                .validate()
                .is_err()
        );
        assert!(
            endpoint("http://gateway.example.org/submit")
                .validate()
                .is_err()
        );
    }
}

/// Claim result returned only after the writer transaction has committed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DeliveryClaim {
    /// Single winning claim owns the outbound network call with `payload`.
    Send(String),
    /// A previous send has an uncertain outcome; caller must reconcile via lookup.
    Lookup,
    /// Delivery receipt is already durably acknowledged.
    Complete,
}

/// Durable store backing the crash-safe `deliver()` FSM.
pub trait DeliveryStore {
    /// Atomically reserves or inspects the delivery state for `(org, key)`.
    fn claim(
        &self,
        org: &OrgId,
        key: &PrefixedUlid,
    ) -> impl Future<Output = Result<DeliveryClaim, ProblemDetails>> + Send;

    /// Durably records the operator receipt for `(org, key)`.
    fn acknowledge(
        &self,
        org: &OrgId,
        key: &PrefixedUlid,
        receipt_bytes: &[u8],
    ) -> impl Future<Output = Result<(), ProblemDetails>> + Send;
}

/// Executes one crash-safe delivery step:
/// - `Complete`: returns empty immediately (idempotent)
/// - `Lookup`: reconciles an uncertain prior send via `EgressPort::lookup_delivery_receipt`
/// - `Send(body)`: sends via `EgressPort::send_signed_or_pinned_request`
///
/// Optionally persists the raw receipt into `custody` before calling `store.acknowledge`.
pub async fn deliver(
    store: &impl DeliveryStore,
    org: &OrgId,
    key: &PrefixedUlid,
    connector_key: &str,
    endpoint: &DeliveryEndpoint,
    egress: &dyn EgressPort,
    custody: Option<&dyn FileCustodyPort>,
) -> Result<Vec<u8>, ProblemDetails> {
    endpoint.validate()?;
    let response = match store.claim(org, key).await? {
        DeliveryClaim::Complete => return Ok(Vec::new()),
        DeliveryClaim::Lookup => egress
            .lookup_delivery_receipt(org, key.as_str())
            .await?
            .ok_or_else(|| conflict("pending operator receipt"))?,
        DeliveryClaim::Send(body) => {
            let req = endpoint.request(org, connector_key, key.as_str(), body.into_bytes())?;
            egress.send_signed_or_pinned_request(&req).await?
        }
    };
    if !(200..300).contains(&response.status_code) {
        return Err(conflict(format!(
            "delivery rejected with status {}",
            response.status_code
        )));
    }
    if let Some(cas) = custody {
        let sha = hex::encode(Sha256::digest(&response.body_bytes));
        cas.put_immutable_blob(
            org,
            &response.body_bytes,
            "application/json",
            &format!("delivery-receipt:{}:{sha}", key.as_str()),
        )
        .await?;
    }
    store.acknowledge(org, key, &response.body_bytes).await?;
    Ok(response.body_bytes)
}
