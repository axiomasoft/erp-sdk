-- Synthetic prerequisite probe. All objects and the role roll back together.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE erp_p55_spec_probe NOSUPERUSER NOBYPASSRLS NOLOGIN;
CREATE SCHEMA erp_p55_spec_probe;
CREATE TABLE erp_p55_spec_probe.docs (id text PRIMARY KEY, org_id text NOT NULL);
INSERT INTO erp_p55_spec_probe.docs VALUES ('own', 'org-a'), ('foreign', 'org-b');
GRANT USAGE ON SCHEMA erp_p55_spec_probe TO erp_p55_spec_probe;
GRANT SELECT, INSERT, UPDATE ON erp_p55_spec_probe.docs TO erp_p55_spec_probe;
ALTER TABLE erp_p55_spec_probe.docs ENABLE ROW LEVEL SECURITY;
ALTER TABLE erp_p55_spec_probe.docs FORCE ROW LEVEL SECURITY;
CREATE POLICY axg_tenant ON erp_p55_spec_probe.docs AS RESTRICTIVE
  TO erp_p55_spec_probe
  USING (org_id = current_setting('axioma.org_id', true))
  WITH CHECK (org_id = current_setting('axioma.org_id', true));
SELECT set_config('axioma.org_id', 'org-a', true);
SET LOCAL ROLE erp_p55_spec_probe;
SELECT 'restrictive_only' AS probe, count(*) AS visible FROM erp_p55_spec_probe.docs;
DO $$ BEGIN
  IF (SELECT count(*) FROM erp_p55_spec_probe.docs) <> 0 THEN
    RAISE EXCEPTION 'Expected default deny with restrictive-only policy';
  END IF;
END $$;
RESET ROLE;
CREATE POLICY axg_scope_all ON erp_p55_spec_probe.docs AS PERMISSIVE
  TO erp_p55_spec_probe USING (true) WITH CHECK (true);
SET LOCAL ROLE erp_p55_spec_probe;
SELECT 'permissive_true_plus_tenant' AS probe, array_agg(id) AS visible
  FROM erp_p55_spec_probe.docs;
DO $$ BEGIN
  IF (SELECT array_agg(id) FROM erp_p55_spec_probe.docs) <> ARRAY['own']::text[] THEN
    RAISE EXCEPTION 'Expected exactly own-org row';
  END IF;
END $$;
RESET ROLE;
DROP POLICY axg_tenant ON erp_p55_spec_probe.docs;
-- Literal mutation M3 from research/24: omit WITH CHECK, retain FOR ALL/USING.
CREATE POLICY axg_tenant ON erp_p55_spec_probe.docs AS RESTRICTIVE
  TO erp_p55_spec_probe
  USING (org_id = current_setting('axioma.org_id', true));
SET LOCAL ROLE erp_p55_spec_probe;
DO $$ BEGIN
  BEGIN
    INSERT INTO erp_p55_spec_probe.docs VALUES ('m3-insert', 'org-b');
    RAISE EXCEPTION 'M3 unexpectedly permitted cross-org INSERT';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'M3 omission: cross-org INSERT still denied, SQLSTATE 42501';
  END;
  BEGIN
    UPDATE erp_p55_spec_probe.docs SET org_id = 'org-b' WHERE id = 'own';
    RAISE EXCEPTION 'M3 unexpectedly permitted cross-org UPDATE';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'M3 omission: cross-org UPDATE still denied, SQLSTATE 42501';
  END;
END $$;
RESET ROLE;
-- Effective weakening: an explicit TRUE overrides the USING fallback.
ALTER POLICY axg_tenant ON erp_p55_spec_probe.docs WITH CHECK (true);
SET LOCAL ROLE erp_p55_spec_probe;
INSERT INTO erp_p55_spec_probe.docs VALUES ('weakened-insert', 'org-b');
RESET ROLE;
SELECT 'explicit_true_weakening' AS probe, count(*) AS inserted
  FROM erp_p55_spec_probe.docs WHERE id = 'weakened-insert';
ROLLBACK;
