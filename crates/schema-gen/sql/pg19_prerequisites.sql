-- Install once per database before the default schema migration. The host
-- provisions the five PgRoleNames::AXIOMA_DEFAULT roles and the migration user.
-- Based on the v1 paired RLS procedure and temporal supersession contract.
BEGIN;
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE SCHEMA IF NOT EXISTS axioma;
GRANT USAGE ON SCHEMA axioma TO axioma_app, axioma_ledger_guard, axioma_owner;

CREATE OR REPLACE FUNCTION axioma.current_tenant_id() RETURNS TEXT LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT NULLIF(current_setting('axioma.tenant_id', true), '') COLLATE "C"; $$;
CREATE OR REPLACE FUNCTION axioma.current_org_id() RETURNS TEXT LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT NULLIF(current_setting('axioma.org_id', true), '') COLLATE "C"; $$;
CREATE OR REPLACE FUNCTION axioma.current_actor_id() RETURNS TEXT LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT NULLIF(current_setting('axioma.actor_id', true), '') COLLATE "C"; $$;
CREATE OR REPLACE FUNCTION axioma.current_active_persona() RETURNS TEXT LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT NULLIF(current_setting('axioma.active_persona', true), '') COLLATE "C"; $$;
CREATE OR REPLACE FUNCTION axioma.visible_direction_ids() RETURNS TEXT[] LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT COALESCE(ARRAY(SELECT btrim(tok) COLLATE "C" FROM unnest(string_to_array( COALESCE(current_setting('axioma.visible_direction_ids', true), ''), ',')) AS tok WHERE btrim(tok) <> ''), ARRAY[]::TEXT[]); $$;
CREATE OR REPLACE FUNCTION axioma.scope_all_directions() RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT ('*' COLLATE "C") = ANY(axioma.visible_direction_ids()); $$;
CREATE OR REPLACE FUNCTION axioma.direction_allowed( p_direction_id TEXT) RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT CASE WHEN p_direction_id IS NULL THEN TRUE WHEN axioma.scope_all_directions() THEN TRUE ELSE (p_direction_id COLLATE "C") = ANY(axioma.visible_direction_ids()) END; $$;
CREATE OR REPLACE FUNCTION axioma.can_read_sensitive() RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT COALESCE(NULLIF(btrim(current_setting('axioma.read_sensitive', true)), ''), 'false') = 'true'; $$;
CREATE OR REPLACE FUNCTION axioma.is_sandbox() RETURNS BOOLEAN LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT COALESCE(NULLIF(btrim(current_setting('axioma.sandbox', true)), ''), 'false') = 'true'; $$;
CREATE OR REPLACE FUNCTION axioma.current_placement_epoch() RETURNS BIGINT LANGUAGE sql STABLE PARALLEL SAFE AS $$ SELECT CASE WHEN COALESCE(NULLIF(btrim(current_setting('axioma.placement_epoch', true)), ''), '0') ~ '^[0-9]{1,18}$' THEN COALESCE(NULLIF(btrim(current_setting('axioma.placement_epoch', true)), ''), '0')::BIGINT ELSE 0::BIGINT END; $$;
CREATE OR REPLACE FUNCTION axioma.is_valid_iso_date(p_val TEXT) RETURNS BOOLEAN LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$ SELECT CASE WHEN p_val !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' THEN FALSE ELSE (WITH parts AS ( SELECT substring(p_val, 1, 4)::INTEGER AS y, substring(p_val, 6, 2)::INTEGER AS m, substring(p_val, 9, 2)::INTEGER AS d) SELECT CASE WHEN y < 1900 OR y > 2999 THEN FALSE WHEN m IN (4, 6, 9, 11) AND d > 30 THEN FALSE WHEN m = 2 AND d > CASE WHEN (y % 4 = 0 AND y % 100 <> 0) OR (y % 400 = 0) THEN 29 ELSE 28 END THEN FALSE ELSE TRUE END FROM parts) END; $$;
CREATE OR REPLACE FUNCTION axioma.parse_iso_date(p_val TEXT) RETURNS DATE LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE AS $$ SELECT make_date( substring(p_val, 1, 4)::INTEGER, substring(p_val, 6, 2)::INTEGER, substring(p_val, 9, 2)::INTEGER); $$;

CREATE OR REPLACE PROCEDURE axioma.install_paired_force_rls(
  p_schema_name TEXT,
  p_table_name TEXT,
  p_org_column TEXT DEFAULT 'org_id',
  p_direction_column TEXT DEFAULT NULL,
  p_sensitive_column TEXT DEFAULT NULL,
  p_worm_append_only BOOLEAN DEFAULT FALSE,
  p_allow_delete BOOLEAN DEFAULT FALSE,
  p_allow_in_sandbox BOOLEAN DEFAULT FALSE
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_fqn TEXT := format('%I.%I', p_schema_name, p_table_name);
  v_org_col TEXT := format('%I', p_org_column);
  v_dir_predicate TEXT := 'TRUE';
  v_sens_predicate TEXT := 'TRUE';
  v_sandbox_write_ok TEXT := 'NOT (SELECT axioma.is_sandbox())';
  v_select_using TEXT;
  v_insert_check TEXT;
  v_update_using TEXT;
  v_update_check TEXT;
  v_delete_using TEXT;
BEGIN
  IF p_direction_column IS NOT NULL THEN
    v_dir_predicate := format(
      '(%I IS NULL OR (SELECT axioma.scope_all_directions()) OR %I = ANY ((SELECT axioma.visible_direction_ids())::TEXT[]))',
      p_direction_column, p_direction_column
    );
  END IF;
  IF p_sensitive_column IS NOT NULL THEN
    v_sens_predicate := format(
      '(NOT %I OR (SELECT axioma.can_read_sensitive()))',
      p_sensitive_column
    );
  END IF;
  IF p_allow_in_sandbox THEN
    v_sandbox_write_ok := 'TRUE';
  END IF;
  v_sandbox_write_ok := v_sandbox_write_ok ||
    ' AND COALESCE((SELECT axioma.current_active_persona()), '''') NOT IN (''external_auditor'', ''builtin.auditor'')';
  EXECUTE format('ALTER TABLE %s OWNER TO axioma_owner', v_fqn);
  EXECUTE format('REVOKE ALL ON TABLE %s FROM PUBLIC, axioma_app, axioma_ledger_guard, axioma_runtime, axioma_worker', v_fqn);
  IF p_worm_append_only THEN
    EXECUTE format('GRANT SELECT, INSERT ON TABLE %s TO "axioma_app"', v_fqn);
    EXECUTE format('GRANT SELECT ON TABLE %s TO "axioma_ledger_guard"', v_fqn);
  ELSE
    EXECUTE format('GRANT SELECT, INSERT, UPDATE ON TABLE %s TO axioma_app', v_fqn);
    IF p_allow_delete THEN
      EXECUTE format('GRANT DELETE ON TABLE %s TO axioma_app', v_fqn);
    END IF;
    EXECUTE format('GRANT SELECT, INSERT, UPDATE ON TABLE %s TO "axioma_ledger_guard"', v_fqn);
  END IF;
  EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', v_fqn);
  EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS bootstrap_scope_all ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS tenant_scope ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_tenant ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_select ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_insert ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_update ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_scope_delete ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_guard_tenant ON %s', v_fqn);
  EXECUTE format('DROP POLICY IF EXISTS axg_guard_scope ON %s', v_fqn);
  EXECUTE format(
    'CREATE POLICY axg_tenant ON %s AS RESTRICTIVE FOR ALL TO "axioma_app" '
    'USING (%s = (SELECT axioma.current_org_id())) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col, v_org_col
  );
  v_select_using := format(
    '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s',
    v_dir_predicate, v_sens_predicate
  );
  v_insert_check := format(
    '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s AND %s',
    v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
  );
  IF p_worm_append_only THEN
    v_update_using := 'FALSE';
    v_update_check := 'FALSE';
    v_delete_using := 'FALSE';
  ELSE
    v_update_using := format(
      '(SELECT axioma.current_actor_id()) IS NOT NULL AND %s AND %s AND %s',
      v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
    );
    v_update_check := format(
      '%s = (SELECT axioma.current_org_id()) AND %s AND %s AND %s',
      v_org_col, v_sandbox_write_ok, v_dir_predicate, v_sens_predicate
    );
    IF p_allow_delete THEN
      v_delete_using := v_update_using;
    ELSE
      v_delete_using := 'FALSE';
    END IF;
  END IF;
  EXECUTE format('CREATE POLICY axg_scope_select ON %s AS PERMISSIVE FOR SELECT TO "axioma_app" USING (%s)', v_fqn, v_select_using);
  EXECUTE format('CREATE POLICY axg_scope_insert ON %s AS PERMISSIVE FOR INSERT TO "axioma_app" WITH CHECK (%s)', v_fqn, v_insert_check);
  EXECUTE format('CREATE POLICY axg_scope_update ON %s AS PERMISSIVE FOR UPDATE TO "axioma_app" USING (%s) WITH CHECK (%s)', v_fqn, v_update_using, v_update_check);
  EXECUTE format('CREATE POLICY axg_scope_delete ON %s AS PERMISSIVE FOR DELETE TO "axioma_app" USING (%s)', v_fqn, v_delete_using);
  EXECUTE format(
    'CREATE POLICY axg_guard_tenant ON %s AS RESTRICTIVE FOR ALL TO "axioma_ledger_guard" '
    'USING (%s = (SELECT axioma.current_org_id())) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col, v_org_col
  );
  EXECUTE format(
    'CREATE POLICY axg_guard_scope ON %s AS PERMISSIVE FOR ALL TO "axioma_ledger_guard" '
    'USING ((SELECT axioma.current_org_id()) IS NOT NULL) '
    'WITH CHECK (%s = (SELECT axioma.current_org_id()))',
    v_fqn, v_org_col
  );
END;
$$;

CREATE OR REPLACE FUNCTION axioma.fn_worm_append_only_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Immutable operation on %.%', TG_TABLE_SCHEMA, TG_TABLE_NAME USING ERRCODE = '55000';
END;
$$;

CREATE OR REPLACE FUNCTION axioma.fn_guard_shared_global_row_immutable()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.org_id IS NULL OR (TG_OP = 'UPDATE' AND NEW.org_id IS DISTINCT FROM OLD.org_id) THEN
    RAISE EXCEPTION 'Immutable shared row or owner on %.%', TG_TABLE_SCHEMA, TG_TABLE_NAME USING ERRCODE = '55000';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION axioma.fn_enforce_temporal_supersede_only()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.superseded_by_id IS NOT NULL OR NEW.superseded_by_id IS NULL OR NEW.superseded_at IS NULL
     OR OLD.id = NEW.superseded_by_id
     OR (to_jsonb(OLD) - 'superseded_by_id' - 'superseded_at')
        <> (to_jsonb(NEW) - 'superseded_by_id' - 'superseded_at') THEN
    RAISE EXCEPTION 'Invalid supersession on %.%', TG_TABLE_SCHEMA, TG_TABLE_NAME USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$$;
COMMIT;
