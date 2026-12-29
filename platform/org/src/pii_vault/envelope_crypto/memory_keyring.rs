use super::*;

/// Thread-safe in-memory [`ExternalRetentionKeyringPort`] for deterministic unit & cloud-KMS
/// simulation tests (enforces exact same per-subject-slot custody & permanent revocation rules).
#[derive(Debug)]
pub struct InMemoryExternalRetentionKeyring {
    state: Mutex<InMemoryKeyringState>,
    slot_kek_info: Vec<u8>,
}

impl Default for InMemoryExternalRetentionKeyring {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Default)]
struct InMemoryKeyringState {
    buckets: BTreeMap<String, Zeroizing<[u8; 32]>>,
    subject_slots: BTreeMap<String, Zeroizing<[u8; 32]>>,
    revoked_slots: BTreeSet<String>,
}

impl std::fmt::Debug for InMemoryKeyringState {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("InMemoryKeyringState")
            .field("buckets", &self.buckets.len())
            .field("subject_slots", &self.subject_slots.len())
            .field("revoked_slots", &self.revoked_slots.len())
            .finish()
    }
}

fn slot_key_matches_subject_slot(canonical_key: &str, slot: &SubjectKeySlotRef) -> bool {
    let mut parts = canonical_key.splitn(4, ':');
    match (parts.next(), parts.next(), parts.next(), parts.next()) {
        (Some(org), Some(_bucket), Some(subject), Some(key_slot)) => {
            org == slot.org_id && subject == slot.subject_id && key_slot == slot.key_slot
        }
        _ => false,
    }
}

impl InMemoryExternalRetentionKeyring {
    /// Creates an empty in-memory external retention keyring using the default HKDF info label.
    #[must_use]
    pub fn new() -> Self {
        Self::with_slot_kek_info(PiiCryptoDomain::default().external_slot_kek_info)
    }

    /// Creates an empty in-memory keyring with an explicit HKDF `info` label.
    #[must_use]
    pub fn with_slot_kek_info(info: impl Into<String>) -> Self {
        Self {
            state: Mutex::new(InMemoryKeyringState::default()),
            slot_kek_info: info.into().into_bytes(),
        }
    }
}

fn derive_mem_slot_kek(
    bucket: &[u8; 32],
    slot_secret: &[u8; 32],
    slot: &SubjectKeySlotRef,
    info: &[u8],
) -> Result<Zeroizing<[u8; 32]>, RetentionKeyringError> {
    let mut ikm = Zeroizing::new([0u8; 64]);
    ikm[..32].copy_from_slice(bucket);
    ikm[32..].copy_from_slice(slot_secret);
    let canonical = slot.canonical_id();
    let hk = Hkdf::<Sha256>::new(Some(canonical.as_bytes()), &ikm[..]);
    let mut okm = Zeroizing::new([0u8; 32]);
    hk.expand(info, okm.as_mut())
        .map_err(|_| RetentionKeyringError::CorruptedPayload)?;
    Ok(okm)
}

impl ExternalRetentionKeyringPort for InMemoryExternalRetentionKeyring {
    fn get_or_create_bucket_key(
        &self,
        bucket_id: &str,
    ) -> Result<Zeroizing<[u8; 32]>, RetentionKeyringError> {
        let mut g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        if let Some(k) = g.buckets.get(bucket_id) {
            return Ok(Zeroizing::new(**k));
        }
        let mut k = Zeroizing::new([0u8; 32]);
        getrandom::fill(k.as_mut())
            .map_err(|e| RetentionKeyringError::RngFailure(e.to_string()))?;
        g.buckets.insert(bucket_id.to_owned(), Zeroizing::new(*k));
        Ok(k)
    }

    fn get_bucket_key(
        &self,
        bucket_id: &str,
    ) -> Result<Zeroizing<[u8; 32]>, RetentionKeyringError> {
        let g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        g.buckets
            .get(bucket_id)
            .map(|k| Zeroizing::new(**k))
            .ok_or_else(|| RetentionKeyringError::BucketShredded(bucket_id.to_owned()))
    }

    fn shred_bucket(&self, bucket_id: &str) -> Result<(), RetentionKeyringError> {
        let mut g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        let _ = g.buckets.remove(bucket_id);
        Ok(())
    }

    fn get_or_create_subject_slot_key(
        &self,
        slot: &SubjectKeySlotRef,
    ) -> Result<Zeroizing<[u8; 32]>, RetentionKeyringError> {
        let mut g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        let canonical = slot.canonical_id();
        let identity = slot.subject_slot_identity();
        if g.revoked_slots.contains(&canonical) || g.revoked_slots.contains(&identity) {
            return Err(RetentionKeyringError::SubjectSlotRevoked(canonical));
        }
        let bname = slot.org_bucket_key();
        let bucket = if let Some(b) = g.buckets.get(&bname) {
            Zeroizing::new(**b)
        } else {
            let mut b = Zeroizing::new([0u8; 32]);
            getrandom::fill(b.as_mut())
                .map_err(|e| RetentionKeyringError::RngFailure(e.to_string()))?;
            g.buckets.insert(bname, Zeroizing::new(*b));
            b
        };
        let slot_secret = if let Some(s) = g.subject_slots.get(&canonical) {
            Zeroizing::new(**s)
        } else {
            let mut s = Zeroizing::new([0u8; 32]);
            getrandom::fill(s.as_mut())
                .map_err(|e| RetentionKeyringError::RngFailure(e.to_string()))?;
            g.subject_slots.insert(canonical, Zeroizing::new(*s));
            s
        };
        derive_mem_slot_kek(&bucket, &slot_secret, slot, &self.slot_kek_info)
    }

    fn get_subject_slot_key(
        &self,
        slot: &SubjectKeySlotRef,
    ) -> Result<Zeroizing<[u8; 32]>, RetentionKeyringError> {
        let g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        let canonical = slot.canonical_id();
        let identity = slot.subject_slot_identity();
        if g.revoked_slots.contains(&canonical) || g.revoked_slots.contains(&identity) {
            return Err(RetentionKeyringError::SubjectSlotRevoked(canonical));
        }
        let bname = slot.org_bucket_key();
        let bucket = g
            .buckets
            .get(&bname)
            .ok_or(RetentionKeyringError::BucketShredded(bname))?;
        let slot_secret = g
            .subject_slots
            .get(&canonical)
            .ok_or(RetentionKeyringError::SubjectSlotMissing(canonical))?;
        derive_mem_slot_kek(bucket, slot_secret, slot, &self.slot_kek_info)
    }

    fn revoke_subject_slot(&self, slot: &SubjectKeySlotRef) -> Result<(), RetentionKeyringError> {
        let mut g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        let canonical = slot.canonical_id();
        let identity = slot.subject_slot_identity();
        let matching_keys: Vec<String> = g
            .subject_slots
            .keys()
            .filter(|k| slot_key_matches_subject_slot(k, slot))
            .cloned()
            .collect();
        for k in matching_keys {
            let _ = g.subject_slots.remove(&k);
        }
        g.revoked_slots.insert(canonical);
        g.revoked_slots.insert(identity);
        Ok(())
    }

    fn is_subject_slot_revoked(
        &self,
        slot: &SubjectKeySlotRef,
    ) -> Result<bool, RetentionKeyringError> {
        let g = self
            .state
            .lock()
            .map_err(|_| RetentionKeyringError::Io("keyring lock poisoned".to_owned()))?;
        Ok(g.revoked_slots.contains(&slot.canonical_id())
            || g.revoked_slots.contains(&slot.subject_slot_identity()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn debug_output_never_contains_key_bytes() {
        let keyring = InMemoryExternalRetentionKeyring::new();
        let key = keyring.get_or_create_bucket_key("2026-Q4").unwrap();
        let printed = format!("{keyring:?} {keyring:#?}");
        assert!(!printed.contains(&format!("{:?}", *key)));
        assert!(!printed.contains(&hex::encode(*key)));
        assert!(printed.contains("buckets: 1"));
    }
}
