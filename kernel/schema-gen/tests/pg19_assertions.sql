SELECT count(*) AS baseline_tables, count(*) FILTER (WHERE relrowsecurity AND relforcerowsecurity) AS forced
FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r';

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_class
    WHERE relnamespace = 'public'::regnamespace AND relkind = 'r'
      AND relname NOT IN ('ref_currency', 'core_user', 'authz_ability')
      AND (NOT relrowsecurity OR NOT relforcerowsecurity
           OR relowner <> 'axioma_owner'::regrole)
  ) THEN RAISE EXCEPTION 'Missing owner or forced RLS'; END IF;
END;
$$;

INSERT INTO authz_role (id, org_id, created_at, version, key, kind, title, status) VALUES
  ('rol_01J00000000000000000000001', NULL, 1, 1, 'global', 'test', 'Shared', 'ACTIVE'),
  ('rol_01J00000000000000000000002', 'org_01J00000000000000000000001', 1, 1, 'local', 'test', 'Local', 'ACTIVE'),
  ('rol_01J00000000000000000000003', 'org_01J00000000000000000000002', 1, 1, 'other', 'test', 'Other', 'ACTIVE');
INSERT INTO sync_tenant_seq (tenant_id, genesis_id, cas_salt_enc, updated_at) VALUES
  ('ten_01J00000000000000000000001', 'one', 'a', 1),
  ('ten_01J00000000000000000000002', 'two', 'b', 1);

-- Check the triggers independently of RLS.
DO $$
BEGIN
  BEGIN
    UPDATE authz_role SET title = 'changed' WHERE key = 'global';
    RAISE EXCEPTION 'Modified a global record';
  EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
  END;
  BEGIN
    UPDATE authz_role SET org_id = NULL WHERE key = 'local';
    RAISE EXCEPTION 'Reassigned a local record';
  EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
  END;
  BEGIN
    DELETE FROM authz_read_audit;
    RAISE EXCEPTION 'WORM statement trigger failed';
  EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
  END;
END;
$$;

BEGIN;
SET LOCAL ROLE axioma_app;
DO $$
BEGIN
  IF EXISTS (SELECT FROM authz_role) OR EXISTS (SELECT FROM sync_tenant_seq)
    THEN RAISE EXCEPTION 'Rows visible before session setup'; END IF;
END;
$$;
SET LOCAL axioma.actor_id = 'usr_01J00000000000000000000001';
SET LOCAL axioma.org_id = 'org_01J00000000000000000000001';
SET LOCAL axioma.tenant_id = 'ten_01J00000000000000000000001';
SET LOCAL axioma.active_persona = 'operator';
DO $$
BEGIN
  IF (SELECT array_agg(key ORDER BY key) FROM authz_role) IS DISTINCT FROM ARRAY['global', 'local']
    THEN RAISE EXCEPTION 'Unexpected shared catalog visibility'; END IF;
  IF (SELECT array_agg(genesis_id) FROM sync_tenant_seq) IS DISTINCT FROM ARRAY['one']
    THEN RAISE EXCEPTION 'Unexpected tenant visibility'; END IF;
  IF has_table_privilege('authz_role', 'DELETE') THEN RAISE EXCEPTION 'Unexpected delete grant'; END IF;
  UPDATE authz_role SET title = 'new' WHERE key = 'local';
  IF NOT FOUND THEN RAISE EXCEPTION 'Local change failed'; END IF;
  UPDATE authz_role SET title = 'changed' WHERE key IN ('global', 'other');
  IF FOUND THEN RAISE EXCEPTION 'Updated global or foreign role'; END IF;
  INSERT INTO core_membership (id, org_id, created_at, user_id, role)
    VALUES ('mem_01J00000000000000000000001', axioma.current_org_id(), 1, axioma.current_actor_id(), 'test');
  BEGIN
    INSERT INTO core_membership (id, org_id, created_at, user_id, role)
      VALUES ('mem_01J00000000000000000000002', 'org_01J00000000000000000000002', 1, axioma.current_actor_id(), 'test');
    RAISE EXCEPTION 'Inserted a foreign membership';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;
SET LOCAL axioma.active_persona = 'external_auditor';
DO $$
BEGIN
  UPDATE core_membership SET role = 'changed';
  IF FOUND THEN RAISE EXCEPTION 'Auditor modified membership'; END IF;
END;
$$;
ROLLBACK;

-- A new version must be linked without modifying the original data.
INSERT INTO core_organization (id, created_at, name, country_jurisdiction_id, functional_currency, org_kind, placement_epoch, write_fence_state, settings)
VALUES ('org_01J00000000000000000000001', 1, 'Local', 'XX', 'XXX', 'LEGAL_ENTITY', 1, 'ACTIVE', '{}');
INSERT INTO reg_period_pack_pins (id, org_id, jurisdiction_code, pack_family, pack_id, pack_semver, pinned_pack_sha256, valid_from, recorded_at)
VALUES ('pin_01J00000000000000000000001', 'org_01J00000000000000000000001', 'XX', 'test', 'one', '1', repeat('a',64), '2026-01-01', 1);
DO $$
BEGIN
  BEGIN
    UPDATE reg_period_pack_pins SET superseded_by_id = id, superseded_at = 2;
    RAISE EXCEPTION 'Self-supersession accepted';
  EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
  END;
  BEGIN
    UPDATE reg_period_pack_pins SET pack_id = 'changed', superseded_by_id = 'pin_01J00000000000000000000002', superseded_at = 2;
    RAISE EXCEPTION 'Changed historical data';
  EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
  END;
  UPDATE reg_period_pack_pins SET superseded_by_id = 'pin_01J00000000000000000000002', superseded_at = 2;
  INSERT INTO reg_period_pack_pins (id, org_id, jurisdiction_code, pack_family, pack_id, pack_semver, pinned_pack_sha256, valid_from, recorded_at)
    VALUES ('pin_01J00000000000000000000002', 'org_01J00000000000000000000001', 'XX', 'test', 'two', '2', repeat('b',64), '2026-01-01', 2);
END;
$$;

BEGIN;
SET LOCAL ROLE axioma_app;
SET LOCAL axioma.actor_id = 'usr_01J00000000000000000000001';
SET LOCAL axioma.org_id = 'org_01J00000000000000000000001';
SET LOCAL axioma.tenant_id = 'ten_01J00000000000000000000001';
SET LOCAL axioma.active_persona = 'operator';
INSERT INTO doc_archive_manifest (org_id,id,document_id,manifest_jcs,manifest_blake3,created_at_ms)
VALUES (axioma.current_org_id(),'arm_01J00000000000000000000001','doc_01J00000000000000000000001','{}',repeat('1',64),1);
INSERT INTO doc_archive_artifact (org_id,id,manifest_id,filename,blob_ref,sha256_hex,size_bytes)
VALUES (axioma.current_org_id(),'art_01J00000000000000000000001','arm_01J00000000000000000000001','item.txt',
        'vault://sha256/' || repeat('2',64),repeat('2',64),1);
DO $$
BEGIN
  IF has_table_privilege('doc_archive_manifest', 'UPDATE,DELETE') OR has_table_privilege('doc_archive_artifact', 'UPDATE,DELETE')
    THEN RAISE EXCEPTION 'Archive mutation grants'; END IF;
END;
$$;
SET LOCAL axioma.org_id = 'org_01J00000000000000000000002';
DO $$
BEGIN
  IF EXISTS (SELECT FROM doc_archive_artifact) OR EXISTS (SELECT FROM doc_archive_manifest)
    THEN RAISE EXCEPTION 'Foreign archive visible'; END IF;
END;
$$;
ROLLBACK;
