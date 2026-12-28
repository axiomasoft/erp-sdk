//! Immutable manifests and artifact references used by document sealing.
use crate::dual_db_ddl_generator::{
    DialectScope, LogicalType as T, MutabilityPolicy, NamedConstraint, RlsConfig, SchemaNamespace,
    SyncClass, TableSpec, ix, opt, req,
};
use crate::schemas::SchemaModule;

/// Organization-scoped WORM records. Artifact contents remain in the custody port.
pub struct ArchiveSealSchema;

impl SchemaModule for ArchiveSealSchema {
    fn module_id(&self) -> &'static str {
        "core.archive_seal"
    }

    fn namespace(&self) -> SchemaNamespace {
        SchemaNamespace::Core
    }

    fn tables(&self) -> Vec<TableSpec> {
        let manifest = TableSpec {
            schema: "public",
            name: "doc_archive_manifest",
            columns: vec![
                req("org_id", T::PrefixedUlid),
                req("id", T::PrefixedUlid),
                req("document_id", T::PrefixedUlid),
                req("manifest_jcs", T::SignedJcsText),
                req("manifest_blake3", T::CanonicalText).with_check("length(manifest_blake3) = 64"),
                opt("retain_until", T::BusinessDate),
                req("created_at_ms", T::UnixEpochMsI64),
            ],
            primary_key: vec!["org_id", "id"],
            mutability: MutabilityPolicy::AppendOnlyWorm,
            rls: RlsConfig::tenant(),
            indexes: vec![ix("idx_archive_document", vec!["org_id", "document_id"])],
            sync_class: SyncClass::ClassALedgerWorm,
            dialect_scope: DialectScope::DualDb,
            constraints: vec![NamedConstraint::dual(
                "fk_archive_org",
                "FOREIGN KEY (org_id) REFERENCES core_organization (id) ON DELETE RESTRICT",
            )],
        };
        let artifact = TableSpec {
            name: "doc_archive_artifact",
            columns: vec![
                req("org_id", T::PrefixedUlid),
                req("id", T::PrefixedUlid),
                req("manifest_id", T::PrefixedUlid),
                req("filename", T::CanonicalText),
                req("blob_ref", T::CanonicalText),
                req("sha256_hex", T::CanonicalText).with_check("length(sha256_hex) = 64"),
                req("size_bytes", T::UnixEpochMsI64).with_check("size_bytes > 0"),
            ],
            indexes: vec![ix(
                "idx_archive_artifact_manifest",
                vec!["org_id", "manifest_id"],
            )],
            constraints: vec![
                NamedConstraint::dual(
                    "fk_archive_manifest",
                    "FOREIGN KEY (org_id, manifest_id) REFERENCES doc_archive_manifest (org_id, id) ON DELETE RESTRICT",
                ),
                NamedConstraint::dual(
                    "chk_archive_blob_ref",
                    "CHECK (blob_ref = 'vault://sha256/' || sha256_hex)",
                ),
            ],
            ..manifest.clone()
        };
        vec![manifest, artifact]
    }
}
