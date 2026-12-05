part of '../axioma_database.dart';

final class _FinanceDialect {
  _FinanceDialect(this.db);
  final StorageDatabase db;

  static const _maxMagnitude = 999999999999999;

  static const _extraWormTables = {
    'fin_dimension_set',
    'fin_dimension_set_entry',
    'fin_journal_corr_pair',
    'fin_settlement_batch',
    'fin_settlement_leg',
    'fin_entry_seal',
  };

  bool _hasColumn(SchemaTable table, String name) =>
      table.columns.any((c) => c.name == name);

  Iterable<String> constraints(SchemaTable table) sync* {
    final isPg = db.executor.dialect == SqlDialect.postgres;
    switch (table.financePolicy) {
      case FinanceTablePolicy.line:
        yield "CHECK (side IN ('debit', 'credit'))";
        if (_hasColumn(table, 'is_red_storno')) {
          yield 'CHECK (line_no BETWEEN 1 AND 9000)';
          yield 'CHECK (amount_minor BETWEEN -$_maxMagnitude '
              'AND $_maxMagnitude)';
          yield 'CHECK (base_amount_minor BETWEEN -$_maxMagnitude '
              'AND $_maxMagnitude)';
          yield 'CHECK (nu_amount_minor BETWEEN -$_maxMagnitude '
              'AND $_maxMagnitude)';
          yield 'CHECK (qty_micro BETWEEN -$_maxMagnitude '
              'AND $_maxMagnitude)';
          final falsePred = isPg ? 'NOT is_red_storno' : 'is_red_storno = 0';
          final truePred = isPg ? 'is_red_storno' : 'is_red_storno = 1';
          yield 'CHECK (($falsePred '
              'AND amount_minor >= 0 AND base_amount_minor >= 0 '
              'AND nu_amount_minor >= 0 AND qty_micro >= 0 '
              'AND (amount_minor > 0 OR base_amount_minor > 0 '
              'OR nu_amount_minor > 0 OR qty_micro > 0)) '
              'OR ($truePred '
              'AND amount_minor <= 0 AND base_amount_minor <= 0 '
              'AND nu_amount_minor <= 0 AND qty_micro <= 0 '
              'AND (amount_minor < 0 OR base_amount_minor < 0 '
              'OR nu_amount_minor < 0 OR qty_micro < 0)))';
          yield 'CHECK (pbu18_origin IS NULL OR '
              "pbu18_origin IN ('pnl_99', 'oci_83', 'equity_84'))";
          yield 'CHECK (tax_diff_code IS NULL OR tax_diff_code IN ('
              " 'PERM_ART270_NONDED', 'PERM_ART264_CAP_EXCESS', "
              "'PERM_ART54_PRIOR_YEAR_RATE', 'PERM_ART251_EXEMPT', "
              "'PERM_ART251_INCOME_EXEMPT_NEG', 'STRUCT_VAT_EXTRACTION', "
              "'TEMP_CARRYING_DIFF', 'TEMP_LOSS_283', "
              "'RATE_CHANGE_REMEASURE'))";
        } else {
          yield 'CHECK (amount_minor > 0 AND base_amount_minor > 0)';
        }
      case FinanceTablePolicy.entry:
        yield 'CHECK (sequence > 0 AND group_count > 0 AND '
            'classification_version > 0)';
        if (_hasColumn(table, 'posting_period')) {
          yield 'UNIQUE ("org_id", "id", "book_code")';
          yield 'CHECK (posting_period = substr(occurred_on, 1, 7))';
          yield "CHECK (storno_mode IN ('red_negative', 'counter_entry'))";
          yield 'CHECK (storno_scope IS NULL OR '
              "storno_scope IN ('full', 'partial'))";
          yield 'CHECK (vat_sheet_kind IS NULL OR '
              "vat_sheet_kind IN ('main', 'additional_sheet'))";
          yield 'CHECK (recon_bridge_code IN ('
              " 'IDENTICAL', 'VAT_EXTRACTION_BRIDGE', 'TIMING_ACCRUAL_DIFF', "
              "'VALUATION_POLICY_DIFF', 'SCOPE_MGMT_ONLY', "
              "'TAX_NON_DEDUCTIBLE_PERM', 'CURRENT_PROFIT_TAX', "
              "'TAX_TEMPORARY_DIFF', 'INTERCOMPANY_ELIMINATION', "
              "'PRIOR_PERIOD_RESTATEMENT_84'))";
        }
      case FinanceTablePolicy.group:
        yield 'CHECK (sequence > 0)';
      case FinanceTablePolicy.period:
        yield "CHECK (kind IN ('soft', 'hard', 'bfo_approved_sealed'))";
      case null:
        break;
    }

    if (table.name == 'fin_account_version' &&
        _hasColumn(table, 'account_class')) {
      yield "CHECK (account_class IN ('balance', 'off_balance'))";
      yield "CHECK (account_kind IN ('active', 'passive', 'active_passive', "
          "'off_balance', 'off_balance_bridge'))";
      yield "CHECK (fx_reval_mode IN ('none', 'monetary_spot', "
          "'monetary_deferred_nu', 'contract_driven', "
          "'net_foreign_investment', 'non_monetary_historical', 'suspense'))";
    } else if (table.name == 'fin_period_lock') {
      yield "CHECK (lock_status IN ('OPEN', 'SOFT_CLOSED', 'HARD_CLOSED', "
          "'BFO_APPROVED_SEALED'))";
      yield 'CHECK (lock_epoch >= 1)';
    } else if (table.name == 'tax_period_lock') {
      yield "CHECK (lock_status IN ('OPEN', 'DECLARATION_FILED', "
          "'CAMERAL_CLOSED_SEALED'))";
      yield 'CHECK (lock_epoch >= 1)';
    } else if (table.name == 'fin_open_item') {
      yield "CHECK (status IN ('OPEN', 'CLEARED', 'WRITTEN_OFF', 'CANCELLED'))";
      yield "CHECK (status = 'OPEN' OR (open_amount_minor = 0 AND "
          'open_vat_minor = 0 AND open_bu_base_minor = 0 AND '
          'open_nu_base_minor = 0))';
    } else if (table.name == 'fin_settlement_batch') {
      yield "CHECK (batch_kind IN ('CLEARING', 'TRIPARTITE_NETTING', "
          "'UKD_ADJUSTMENT', 'UNALLOCATION', 'WRITE_OFF'))";
      yield "CHECK (settlement_mode IN ('direct_on_pay', 'clearing_entry', "
          "'retro_reclass', 'tripartite_410gk', 'unallocation_storno'))";
    } else if (table.name == 'fin_settlement_leg') {
      yield "CHECK (leg_role IN ('DEBIT_OBLIGATION', 'CREDIT_SETTLEMENT'))";
    }
  }

  Future<void> protect(Iterable<SchemaTable> tables) async {
    final tableList = tables.toList();
    final byName = {for (final t in tableList) t.name: t};
    final financial = tableList.where((t) => t.financePolicy != null).toList();
    final wormTables = [
      ...financial,
      for (final t in tableList)
        if (t.financePolicy == null && _extraWormTables.contains(t.name)) t,
    ];
    if (financial.isNotEmpty) await _protectDocuments();
    for (final table in wormTables) {
      final name = db._dialectAdapter.quote(table.name);
      if (db.executor.dialect == SqlDialect.sqlite) {
        for (final op in ['UPDATE', 'DELETE']) {
          await db.customStatement(
            'CREATE TRIGGER IF NOT EXISTS '
            '${table.name}_immutable_${op.toLowerCase()} '
            'BEFORE $op ON $name BEGIN SELECT RAISE(ABORT, '
            "'Financial records are append-only'); END",
          );
        }
      } else {
        await db.customStatement(
          'CREATE OR REPLACE FUNCTION '
          'axioma_fin_immutable() RETURNS trigger LANGUAGE '
          "plpgsql AS 'BEGIN RAISE EXCEPTION ''ERR_WORM_IMMUTABLE: Financial "
          "records are append-only''; END'",
        );
        await db.customStatement(
          'DROP TRIGGER IF EXISTS fin_immutable ON $name',
        );
        await db.customStatement(
          'CREATE TRIGGER fin_immutable BEFORE UPDATE OR '
          'DELETE ON $name FOR EACH ROW EXECUTE FUNCTION '
          'axioma_fin_immutable()',
        );
        await db.customStatement(
          'DROP TRIGGER IF EXISTS fin_immutable_trunc ON $name',
        );
        await db.customStatement(
          'CREATE TRIGGER fin_immutable_trunc BEFORE TRUNCATE ON $name '
          'FOR EACH STATEMENT EXECUTE FUNCTION axioma_fin_immutable()',
        );
        if (db.runtimeRole != null) {
          await db.customStatement(
            'REVOKE UPDATE, DELETE ON $name FROM '
            '${db._dialectAdapter.quote(db.runtimeRole!)}',
          );
        }
      }
    }

    final hasExtended =
        byName.containsKey('fin_account_version') &&
        byName.containsKey('fin_journal_entry') &&
        byName.containsKey('fin_journal_line') &&
        _hasColumn(byName['fin_journal_line']!, 'is_red_storno') &&
        byName.containsKey('fin_storno_ceiling') &&
        byName.containsKey('fin_entry_seal') &&
        byName.containsKey('fin_journal_corr_pair');

    // Compatible read views (`fin_posting_line` & `fin_settlement_allocation`).
    if (hasExtended) {
      await db.customStatement('DROP INDEX IF EXISTS "fin_entry_reversal"');
      if (db.executor.dialect == SqlDialect.sqlite) {
        await db.customStatement(
          'CREATE VIEW IF NOT EXISTS "fin_posting_line" '
          'AS SELECT * FROM "fin_journal_line"',
        );
      } else {
        await db.customStatement(r'''
DO $$
DECLARE
  v_con text;
  v_has_trg boolean;
  v_force_rls boolean;
  v_offset bigint;
BEGIN
  FOR v_con IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%amount_minor > 0%'
      AND pg_get_constraintdef(oid) LIKE '%base_amount_minor > 0%'
      AND pg_get_constraintdef(oid) NOT LIKE '%is_red_storno%'
  LOOP
    EXECUTE format(
      'ALTER TABLE public.fin_journal_line DROP CONSTRAINT %I',
      v_con
    );
  END LOOP;

  SELECT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'public.fin_journal_line'::regclass
      AND tgname = 'fin_immutable'
      AND NOT tgisinternal
  ) INTO v_has_trg;
  SELECT relforcerowsecurity
    INTO v_force_rls
    FROM pg_class
    WHERE oid = 'public.fin_journal_line'::regclass;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_line" NO FORCE ROW LEVEL SECURITY;
  END IF;
  IF EXISTS (
    SELECT 1 FROM public."fin_journal_line"
    WHERE "line_no" < 1 OR "line_no" > 9000
  ) THEN
    IF v_has_trg THEN
      ALTER TABLE public."fin_journal_line" DISABLE TRIGGER fin_immutable;
    END IF;
    SELECT LEAST(0, COALESCE(MIN("line_no"), 0)) - 1000000
      INTO v_offset
      FROM public."fin_journal_line";
    WITH affected AS (
      SELECT DISTINCT "org_id", "entry_id"
      FROM public."fin_journal_line"
      WHERE "line_no" < 1 OR "line_no" > 9000
    ),
    numbered AS (
      SELECT l."org_id", l."id",
             ROW_NUMBER() OVER (
               PARTITION BY l."org_id", l."entry_id"
               ORDER BY l."line_no", l."id"
             ) AS rn
      FROM public."fin_journal_line" l
      JOIN affected a
        ON a."org_id" = l."org_id" AND a."entry_id" = l."entry_id"
    )
    UPDATE public."fin_journal_line" AS target
      SET "line_no" = v_offset - n.rn
      FROM numbered n
      WHERE target."org_id" = n."org_id" AND target."id" = n."id";
    UPDATE public."fin_journal_line"
      SET "line_no" = v_offset - "line_no"
      WHERE "line_no" < v_offset;
    IF v_has_trg THEN
      ALTER TABLE public."fin_journal_line" ENABLE TRIGGER fin_immutable;
    END IF;
  END IF;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_line" FORCE ROW LEVEL SECURITY;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%line_no%'
      AND pg_get_constraintdef(oid) LIKE '%9000%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_line_no_chk"
      CHECK (line_no BETWEEN 1 AND 9000);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%amount_minor%'
      AND pg_get_constraintdef(oid) LIKE '%999999999999999%'
      AND pg_get_constraintdef(oid) NOT LIKE '%base_amount_minor%'
      AND pg_get_constraintdef(oid) NOT LIKE '%nu_amount_minor%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_amount_minor_chk"
      CHECK (amount_minor BETWEEN -999999999999999 AND 999999999999999);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%base_amount_minor%'
      AND pg_get_constraintdef(oid) LIKE '%999999999999999%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_base_amount_minor_chk"
      CHECK (base_amount_minor BETWEEN -999999999999999 AND 999999999999999);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%nu_amount_minor%'
      AND pg_get_constraintdef(oid) LIKE '%999999999999999%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_nu_amount_minor_chk"
      CHECK (nu_amount_minor BETWEEN -999999999999999 AND 999999999999999);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%qty_micro%'
      AND pg_get_constraintdef(oid) LIKE '%999999999999999%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_qty_micro_chk"
      CHECK (qty_micro BETWEEN -999999999999999 AND 999999999999999);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%is_red_storno%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_red_storno_sign_chk"
      CHECK ((NOT is_red_storno
        AND amount_minor >= 0 AND base_amount_minor >= 0
        AND nu_amount_minor >= 0 AND qty_micro >= 0
        AND (amount_minor > 0 OR base_amount_minor > 0
          OR nu_amount_minor > 0 OR qty_micro > 0))
        OR (is_red_storno
        AND amount_minor <= 0 AND base_amount_minor <= 0
        AND nu_amount_minor <= 0 AND qty_micro <= 0
        AND (amount_minor < 0 OR base_amount_minor < 0
          OR nu_amount_minor < 0 OR qty_micro < 0)));
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%pbu18_origin%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_pbu18_origin_chk"
      CHECK (pbu18_origin IS NULL OR
        pbu18_origin IN ('pnl_99', 'oci_83', 'equity_84'));
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_line'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%tax_diff_code%'
  ) THEN
    ALTER TABLE public."fin_journal_line"
      ADD CONSTRAINT "fin_journal_line_tax_diff_code_chk"
      CHECK (tax_diff_code IS NULL OR tax_diff_code IN (
        'PERM_ART270_NONDED', 'PERM_ART264_CAP_EXCESS',
        'PERM_ART54_PRIOR_YEAR_RATE', 'PERM_ART251_EXEMPT',
        'PERM_ART251_INCOME_EXEMPT_NEG', 'STRUCT_VAT_EXTRACTION',
        'TEMP_CARRYING_DIFF', 'TEMP_LOSS_283',
        'RATE_CHANGE_REMEASURE'));
  END IF;
END $$''');
        await db.customStatement(r'''
DO $$
DECLARE
  v_has_trg boolean;
  v_force_rls boolean;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgrelid = 'public.fin_journal_entry'::regclass
      AND tgname = 'fin_immutable'
      AND NOT tgisinternal
  ) INTO v_has_trg;
  SELECT relforcerowsecurity
    INTO v_force_rls
    FROM pg_class
    WHERE oid = 'public.fin_journal_entry'::regclass;
  IF v_has_trg THEN
    ALTER TABLE public."fin_journal_entry" DISABLE TRIGGER fin_immutable;
  END IF;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" NO FORCE ROW LEVEL SECURITY;
  END IF;
  UPDATE public."fin_journal_entry"
    SET "posting_period" = substr("occurred_on", 1, 7)
    WHERE "posting_period" = '' AND length("occurred_on") >= 7;
  IF v_force_rls THEN
    ALTER TABLE public."fin_journal_entry" FORCE ROW LEVEL SECURITY;
  END IF;
  IF v_has_trg THEN
    ALTER TABLE public."fin_journal_entry" ENABLE TRIGGER fin_immutable;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.fin_journal_entry'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%posting_period%'
      AND pg_get_constraintdef(oid) LIKE '%occurred_on%'
  ) THEN
    ALTER TABLE public."fin_journal_entry"
      ADD CONSTRAINT "fin_journal_entry_posting_period_chk"
      CHECK (posting_period = substr(occurred_on, 1, 7));
  END IF;
END $$''');
        await db.customStatement(
          'CREATE UNIQUE INDEX IF NOT EXISTS '
          '"fin_journal_entry_org_id_book_uq" '
          'ON public."fin_journal_entry" ("org_id", "id", "book_code")',
        );
        await db.customStatement(
          'CREATE OR REPLACE VIEW "fin_posting_line" '
          'WITH (security_invoker = true) '
          'AS SELECT * FROM public."fin_journal_line"',
        );
      }
    }
    if (byName.containsKey('fin_settlement_batch') &&
        byName.containsKey('fin_settlement_leg')) {
      const viewSelect =
          'SELECT l.id, l.created_at, l.org_id, l.batch_id, b.batch_kind, '
          'b.settlement_mode, b.effective_date, b.journal_entry_id, '
          'l.open_item_id, l.leg_role, l.delta_amount_minor, '
          'l.delta_bu_base_minor, l.delta_nu_base_minor, l.delta_vat_minor '
          'FROM "fin_settlement_leg" l '
          'JOIN "fin_settlement_batch" b '
          'ON b.org_id = l.org_id AND b.id = l.batch_id';
      if (db.executor.dialect == SqlDialect.sqlite) {
        await db.customStatement(
          'CREATE VIEW IF NOT EXISTS "fin_settlement_allocation" AS '
          '$viewSelect',
        );
      } else {
        await db.customStatement(
          'CREATE OR REPLACE VIEW "fin_settlement_allocation" '
          'WITH (security_invoker = true) AS $viewSelect',
        );
      }
    }

    if (db.executor.dialect == SqlDialect.sqlite) {
      if (hasExtended) {
        await _installSqliteExtendedTriggers();
      }
      return;
    }

    if (!financial.any((t) => t.financePolicy == FinanceTablePolicy.entry)) {
      return;
    }
    const guardRole = defaultGuardRole;
    final guard = db._dialectAdapter.quote(guardRole);
    await db.customStatement(
      r'DO $$ BEGIN '
      'CREATE ROLE $guard NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE '
      'NOREPLICATION NOBYPASSRLS; '
      r'EXCEPTION WHEN duplicate_object OR unique_violation THEN NULL; END $$',
    );
    await db.customStatement('GRANT USAGE ON SCHEMA public TO $guard');
    await db.customStatement(
      'GRANT SELECT ON TABLE public."fin_journal_entry", '
      'public."fin_journal_line", public."fin_posting_group" TO $guard',
    );
    if (hasExtended) {
      await db.customStatement(
        'GRANT SELECT ON TABLE public."fin_account_version", '
        'public."fin_journal_corr_pair", public."fin_entry_seal" TO $guard',
      );
      await db.customStatement(
        'GRANT SELECT, INSERT, UPDATE ON TABLE public."fin_storno_ceiling" '
        'TO $guard',
      );
      if (byName.containsKey('fin_period_lock')) {
        await db.customStatement(
          'GRANT SELECT, INSERT, UPDATE ON TABLE public."fin_period_lock" '
          'TO $guard',
        );
      }
      if (byName.containsKey('tax_period_lock')) {
        await db.customStatement(
          'GRANT SELECT ON TABLE public."tax_period_lock" TO $guard',
        );
      }
      await db.customStatement(
        'REVOKE INSERT, UPDATE, DELETE ON TABLE public."fin_storno_ceiling" '
        'FROM PUBLIC, ${db._dialectAdapter.quote(defaultAppRole)}',
      );
      if (db.runtimeRole != null) {
        await db.customStatement(
          'REVOKE INSERT, UPDATE, DELETE ON TABLE public."fin_storno_ceiling" '
          'FROM ${db._dialectAdapter.quote(db.runtimeRole!)}',
        );
      }
    }
    await db.customStatement(r'''
CREATE OR REPLACE FUNCTION axioma_fin_append_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE own_tx boolean;
BEGIN
  SELECT xmin::text::numeric >=
    mod(pg_current_xact_id()::text::numeric,4294967296)
    AND pg_xact_status((pg_current_xact_id()::text::numeric -
      mod(pg_current_xact_id()::text::numeric,4294967296) +
      xmin::text::numeric)::text::xid8) = 'in progress'
    INTO own_tx FROM public.fin_journal_entry
    WHERE org_id=NEW.org_id AND id=NEW.entry_id;
  IF own_tx IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'Cannot extend a committed entry';
  END IF;
  RETURN NEW;
END $$''');
    await db.customStatement(
      'ALTER FUNCTION axioma_fin_append_guard() OWNER TO $guard',
    );
    for (final table in ['fin_journal_line', 'fin_posting_group']) {
      await db.customStatement('DROP TRIGGER IF EXISTS fin_append ON "$table"');
      await db.customStatement(
        'CREATE TRIGGER fin_append BEFORE INSERT ON "$table" '
        'FOR EACH ROW EXECUTE FUNCTION axioma_fin_append_guard()',
      );
    }
    if (hasExtended) {
      await db.customStatement(r'''
CREATE OR REPLACE FUNCTION axioma_fin_balance() RETURNS trigger LANGUAGE
plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  v_entry_id text;
  v_org_id text;
  v_entry RECORD;
  v_line_count bigint;
  v_book_mismatch bigint;
  v_synthetic_count bigint;
  v_sens_true bigint;
  v_sens_false bigint;
  v_bal_dr numeric;
  v_bal_cr numeric;
  v_off_dr numeric;
  v_off_cr numeric;
  v_storno_abs numeric;
  v_orig_abs numeric;
  v_pair_count bigint;
  v_pair_sum numeric;
BEGIN
  IF TG_TABLE_NAME = 'fin_journal_entry' THEN
    v_entry_id := NEW.id;
  ELSE
    v_entry_id := NEW.entry_id;
  END IF;
  v_org_id := NEW.org_id;
  SELECT id, book_code, entry_kind, storno_scope, reversal_of_id
    INTO v_entry FROM public.fin_journal_entry
    WHERE org_id = v_org_id AND id = v_entry_id;
  SELECT
    COUNT(*),
    COUNT(*) FILTER (WHERE l.book_code <> v_entry.book_code),
    COUNT(*) FILTER (WHERE NOT av.is_postable),
    COUNT(*) FILTER (WHERE l.is_sensitive_entry),
    COUNT(*) FILTER (WHERE NOT l.is_sensitive_entry),
    COALESCE(SUM(l.base_amount_minor::numeric) FILTER (WHERE av.account_class = 'balance' AND l.side = 'debit'), 0),
    COALESCE(SUM(l.base_amount_minor::numeric) FILTER (WHERE av.account_class = 'balance' AND l.side = 'credit'), 0),
    COALESCE(SUM(l.base_amount_minor::numeric) FILTER (WHERE av.account_class = 'off_balance' AND l.side = 'debit'), 0),
    COALESCE(SUM(l.base_amount_minor::numeric) FILTER (WHERE av.account_class = 'off_balance' AND l.side = 'credit'), 0),
    COALESCE(SUM(ABS(l.base_amount_minor::numeric)), 0)
  INTO v_line_count, v_book_mismatch, v_synthetic_count, v_sens_true, v_sens_false,
       v_bal_dr, v_bal_cr, v_off_dr, v_off_cr, v_storno_abs
  FROM public.fin_journal_line l
  JOIN public.fin_account_version av ON av.org_id = l.org_id AND av.id = l.account_version_id
  WHERE l.org_id = v_org_id AND l.entry_id = v_entry_id;
  IF v_line_count < 2 THEN
    RAISE EXCEPTION 'ERR_LEDGER_MIN_LINES: Unbalanced financial entry %', v_entry_id USING ERRCODE = '23514';
  END IF;
  IF v_book_mismatch > 0 THEN
    RAISE EXCEPTION 'ERR_LEDGER_BOOK_MISMATCH: entry %', v_entry_id USING ERRCODE = '23514';
  END IF;
  IF v_synthetic_count > 0 THEN
    RAISE EXCEPTION 'SYNTHETIC_ACCOUNT_POSTING: entry %', v_entry_id USING ERRCODE = '23514';
  END IF;
  IF v_sens_true > 0 AND v_sens_false > 0 THEN
    RAISE EXCEPTION 'ERR_SENSITIVE_ASYMMETRY: entry %', v_entry_id USING ERRCODE = '23514';
  END IF;
  IF v_bal_dr <> v_bal_cr THEN
    RAISE EXCEPTION 'ERR_I1A_BALANCE_MISMATCH: entry % Dr=% <> Cr=%', v_entry_id, v_bal_dr, v_bal_cr USING ERRCODE = '23514';
  END IF;
  IF v_off_dr <> v_off_cr THEN
    RAISE EXCEPTION 'ERR_I1B_OFFBALANCE_MISMATCH: entry % Dr=% <> Cr=%', v_entry_id, v_off_dr, v_off_cr USING ERRCODE = '23514';
  END IF;
  IF ABS(v_bal_dr) > 9223372036854775807 OR ABS(v_off_dr) > 9223372036854775807 THEN
    RAISE EXCEPTION 'Unbalanced financial entry overflow %', v_entry_id USING ERRCODE = '23514';
  END IF;
  IF v_entry.entry_kind = 'storno' AND v_entry.storno_scope = 'full' THEN
    IF EXISTS (
      SELECT 1
      FROM public.fin_journal_line o
      LEFT JOIN public.fin_storno_ceiling c
        ON c.org_id = o.org_id AND c.orig_line_id = o.id
      WHERE o.org_id = v_org_id AND o.entry_id = v_entry.reversal_of_id
        AND (
          COALESCE(c.cum_amount_minor, 0) <> ABS(o.amount_minor)
          OR COALESCE(c.cum_base_minor, 0) <> ABS(o.base_amount_minor)
          OR COALESCE(c.cum_nu_minor, 0) <> ABS(o.nu_amount_minor)
          OR COALESCE(c.cum_qty_micro, 0) <> ABS(o.qty_micro)
        )
    ) THEN
      RAISE EXCEPTION 'ERR_FULL_STORNO_INCOMPLETE: storno % leaves remaining amount/base/nu/qty on original %', v_entry_id, v_entry.reversal_of_id USING ERRCODE = '23514';
    END IF;
  END IF;
  SELECT COUNT(*), COALESCE(SUM(p.base_amount_minor::numeric), 0)
    INTO v_pair_count, v_pair_sum
    FROM public.fin_journal_corr_pair p
    WHERE p.org_id = v_org_id AND p.entry_id = v_entry_id;
  IF v_pair_count > 0 THEN
    IF v_pair_sum <> (v_bal_dr + v_off_dr) THEN
      RAISE EXCEPTION 'ERR_CORR_PAIR_SUM_MISMATCH: entry % pair % <> debit %', v_entry_id, v_pair_sum, (v_bal_dr + v_off_dr) USING ERRCODE = '23514';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM public.fin_journal_line l
      WHERE l.org_id = v_org_id AND l.entry_id = v_entry_id
        AND l.base_amount_minor::numeric <> COALESCE((
          SELECT SUM(p.base_amount_minor::numeric)
          FROM public.fin_journal_corr_pair p
          WHERE p.org_id = l.org_id AND p.entry_id = l.entry_id
            AND ((l.side = 'debit' AND p.debit_line_id = l.id)
              OR (l.side = 'credit' AND p.credit_line_id = l.id))
        ), 0)
    ) THEN
      RAISE EXCEPTION 'ERR_CORR_PAIR_SUM_MISMATCH: entry % has line not fully covered by corr_pairs', v_entry_id USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NULL;
END $$''');
      await db.customStatement(r'''
CREATE OR REPLACE FUNCTION axioma_fin_storno_i3() RETURNS trigger LANGUAGE
plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
  v_entry RECORD;
  v_av RECORD;
  v_orig RECORD;
  v_cum_amt bigint;
  v_cum_base bigint;
  v_cum_nu bigint;
  v_cum_qty bigint;
BEGIN
  SELECT id, entry_kind, storno_mode, reversal_of_id, occurred_on
    INTO v_entry FROM public.fin_journal_entry
    WHERE org_id = NEW.org_id AND id = NEW.entry_id;
  SELECT id, valid_from, valid_to
    INTO v_av FROM public.fin_account_version
    WHERE org_id = NEW.org_id AND id = NEW.account_version_id;
  IF NEW.storno_of_line_id IS NULL THEN
    IF v_entry.entry_kind = 'storno' THEN
      RAISE EXCEPTION 'I3_STORNO_LINE_MISSING_TARGET: line %', NEW.id USING ERRCODE = '23514';
    END IF;
    IF v_entry.occurred_on < v_av.valid_from
       OR (v_av.valid_to IS NOT NULL AND v_entry.occurred_on >= v_av.valid_to) THEN
      RAISE EXCEPTION 'ERR_ACCOUNT_VERSION_OUT_OF_RANGE: occurred_on %', v_entry.occurred_on USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;
  SELECT id, entry_id, book_code, side, account_version_id, currency,
         party_id, contract_id, direction_id, article_id, dimension_set_id,
         is_sensitive_entry, is_red_storno,
         amount_minor, base_amount_minor, nu_amount_minor, qty_micro
    INTO v_orig FROM public.fin_journal_line
    WHERE org_id = NEW.org_id AND id = NEW.storno_of_line_id;
  IF NOT FOUND OR v_orig.is_red_storno THEN
    RAISE EXCEPTION 'I3_INVALID_STORNO_TARGET: line % -> %', NEW.id, NEW.storno_of_line_id USING ERRCODE = '23514';
  END IF;
  IF v_entry.entry_kind = 'storno' AND v_orig.entry_id <> v_entry.reversal_of_id THEN
    RAISE EXCEPTION 'I3_STORNO_HEADER_LINE_MISMATCH: % <> %', v_orig.entry_id, v_entry.reversal_of_id USING ERRCODE = '23514';
  END IF;
  IF NEW.book_code <> v_orig.book_code THEN
    RAISE EXCEPTION 'I3_STORNO_BOOK_MISMATCH: % <> %', NEW.book_code, v_orig.book_code USING ERRCODE = '23514';
  END IF;
  IF NEW.currency <> v_orig.currency
     OR NEW.is_sensitive_entry <> v_orig.is_sensitive_entry
     OR NEW.party_id IS DISTINCT FROM v_orig.party_id
     OR NEW.contract_id IS DISTINCT FROM v_orig.contract_id
     OR NEW.direction_id IS DISTINCT FROM v_orig.direction_id
     OR NEW.article_id IS DISTINCT FROM v_orig.article_id
     OR NEW.dimension_set_id IS DISTINCT FROM v_orig.dimension_set_id THEN
    RAISE EXCEPTION 'I3_STORNO_ANALYTIC_MUTATION: line % -> %', NEW.id, v_orig.id USING ERRCODE = '23514';
  END IF;
  IF NEW.is_red_storno THEN
    IF NEW.side <> v_orig.side OR NEW.account_version_id <> v_orig.account_version_id THEN
      RAISE EXCEPTION 'I3_RED_STORNO_SIDE_MUTATION: line %', NEW.id USING ERRCODE = '23514';
    END IF;
  ELSE
    IF v_entry.entry_kind <> 'storno' OR v_entry.storno_mode <> 'counter_entry'
       OR NEW.side = v_orig.side OR NEW.account_version_id <> v_orig.account_version_id THEN
      RAISE EXCEPTION 'I3_COUNTER_ENTRY_SIDE_VIOLATION: line %', NEW.id USING ERRCODE = '23514';
    END IF;
  END IF;
  INSERT INTO public.fin_storno_ceiling (
    id, created_at, org_id, orig_line_id, book_code,
    cum_amount_minor, cum_base_minor, cum_nu_minor, cum_qty_micro, updated_at
  ) VALUES (
    NEW.id, NEW.created_at, NEW.org_id, v_orig.id, NEW.book_code,
    ABS(NEW.amount_minor), ABS(NEW.base_amount_minor), ABS(NEW.nu_amount_minor), ABS(NEW.qty_micro), NEW.created_at
  )
  ON CONFLICT (org_id, orig_line_id) DO UPDATE SET
    cum_amount_minor = public.fin_storno_ceiling.cum_amount_minor + EXCLUDED.cum_amount_minor,
    cum_base_minor   = public.fin_storno_ceiling.cum_base_minor   + EXCLUDED.cum_base_minor,
    cum_nu_minor     = public.fin_storno_ceiling.cum_nu_minor     + EXCLUDED.cum_nu_minor,
    cum_qty_micro    = public.fin_storno_ceiling.cum_qty_micro    + EXCLUDED.cum_qty_micro,
    updated_at       = EXCLUDED.updated_at
  RETURNING cum_amount_minor, cum_base_minor, cum_nu_minor, cum_qty_micro
  INTO v_cum_amt, v_cum_base, v_cum_nu, v_cum_qty;
  IF v_cum_base > ABS(v_orig.base_amount_minor)
     OR v_cum_amt > ABS(v_orig.amount_minor)
     OR v_cum_nu > ABS(v_orig.nu_amount_minor)
     OR v_cum_qty > ABS(v_orig.qty_micro) THEN
    RAISE EXCEPTION 'I3_STORNO_OVERFLOW: line % -> %', NEW.id, v_orig.id USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$''');
      await db.customStatement(
        'ALTER FUNCTION axioma_fin_storno_i3() OWNER TO $guard',
      );
      await db.customStatement(
        'DROP TRIGGER IF EXISTS fin_storno_i3 ON "fin_journal_line"',
      );
      await db.customStatement(
        'CREATE TRIGGER fin_storno_i3 AFTER INSERT ON "fin_journal_line" '
        'FOR EACH ROW EXECUTE FUNCTION axioma_fin_storno_i3()',
      );
    } else {
      await db.customStatement(r'''
CREATE OR REPLACE FUNCTION axioma_fin_balance() RETURNS trigger LANGUAGE
plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE entry text; tenant text; n bigint; d numeric; c numeric;
BEGIN
  IF TG_TABLE_NAME = 'fin_journal_entry' THEN
    entry := NEW.id;
  ELSE
    entry := NEW.entry_id;
  END IF;
  tenant := NEW.org_id;
  SELECT COUNT(*), COALESCE(SUM(CASE WHEN side='debit' THEN
base_amount_minor::numeric ELSE 0 END),0), COALESCE(SUM(CASE WHEN
side='credit' THEN base_amount_minor::numeric ELSE 0 END),0)
    INTO n,d,c FROM public.fin_journal_line
    WHERE org_id=tenant AND entry_id=entry;
  IF n < 2 OR d <> c OR d > 9223372036854775807 THEN RAISE EXCEPTION
'Unbalanced financial entry'; END IF;
  RETURN NULL;
END $$''');
    }
    await db.customStatement(
      'ALTER FUNCTION axioma_fin_balance() OWNER TO $guard',
    );
    for (final name in ['fin_journal_entry', 'fin_journal_line']) {
      await db.customStatement('DROP TRIGGER IF EXISTS fin_balance ON "$name"');
      await db.customStatement(
        'CREATE CONSTRAINT TRIGGER fin_balance AFTER '
        'INSERT ON "$name" DEFERRABLE INITIALLY DEFERRED '
        'FOR EACH ROW EXECUTE FUNCTION '
        'axioma_fin_balance()',
      );
    }
  }

  Future<void> _installSqliteExtendedTriggers() async {
    for (final trg in const [
      'trg_sqlite_fin_line_no_post_after_seal',
      'trg_sqlite_fin_line_version_range',
      'trg_sqlite_fin_journal_line_storno_ceiling_i3',
      'trg_sqlite_fin_entry_seal_i1',
    ]) {
      await db.customStatement('DROP TRIGGER IF EXISTS "$trg"');
    }
    await db.customStatement('''
CREATE TRIGGER trg_sqlite_fin_line_no_post_after_seal
BEFORE INSERT ON "fin_journal_line"
FOR EACH ROW
WHEN EXISTS (
  SELECT 1 FROM "fin_entry_seal" s
  WHERE s.org_id = NEW.org_id AND s.entry_id = NEW.entry_id
)
BEGIN
  SELECT RAISE(ABORT, 'Cannot extend a sealed entry');
END''');

    await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS trg_sqlite_fin_line_version_range
AFTER INSERT ON "fin_journal_line"
FOR EACH ROW
WHEN NEW.storno_of_line_id IS NULL
BEGIN
  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_entry" e
    WHERE e.org_id = NEW.org_id AND e.id = NEW.entry_id AND e.entry_kind = 'storno'
  ) THEN RAISE(ABORT, 'I3_STORNO_LINE_MISSING_TARGET') END;
  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_entry" e
    JOIN "fin_account_version" av
      ON av.org_id = NEW.org_id AND av.id = NEW.account_version_id
    WHERE e.org_id = NEW.org_id AND e.id = NEW.entry_id
      AND (e.occurred_on < av.valid_from OR (av.valid_to IS NOT NULL AND e.occurred_on >= av.valid_to))
  ) THEN RAISE(ABORT, 'ERR_ACCOUNT_VERSION_OUT_OF_RANGE') END;
END''');

    await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS trg_sqlite_fin_journal_line_storno_ceiling_i3
AFTER INSERT ON "fin_journal_line"
FOR EACH ROW
WHEN NEW.storno_of_line_id IS NOT NULL
BEGIN
  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM "fin_journal_line" o
    WHERE o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id AND o.is_red_storno = 0
  ) THEN RAISE(ABORT, 'I3_INVALID_STORNO_TARGET') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_entry" e
    JOIN "fin_journal_line" o ON o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id
    WHERE e.org_id = NEW.org_id AND e.id = NEW.entry_id
      AND e.entry_kind = 'storno' AND o.entry_id <> e.reversal_of_id
  ) THEN RAISE(ABORT, 'I3_STORNO_HEADER_LINE_MISMATCH') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_line" o
    WHERE o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id AND NEW.book_code <> o.book_code
  ) THEN RAISE(ABORT, 'I3_STORNO_BOOK_MISMATCH') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_line" o
    WHERE o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id
      AND (
        NEW.currency <> o.currency
        OR NEW.is_sensitive_entry <> o.is_sensitive_entry
        OR NEW.party_id IS NOT o.party_id
        OR NEW.contract_id IS NOT o.contract_id
        OR NEW.direction_id IS NOT o.direction_id
        OR NEW.article_id IS NOT o.article_id
        OR NEW.dimension_set_id IS NOT o.dimension_set_id
      )
  ) THEN RAISE(ABORT, 'I3_STORNO_ANALYTIC_MUTATION') END;

  SELECT CASE WHEN NEW.is_red_storno = 1 AND EXISTS (
    SELECT 1 FROM "fin_journal_line" o
    WHERE o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id
      AND (NEW.side <> o.side OR NEW.account_version_id <> o.account_version_id)
  ) THEN RAISE(ABORT, 'I3_RED_STORNO_SIDE_MUTATION') END;

  SELECT CASE WHEN NEW.is_red_storno = 0 AND EXISTS (
    SELECT 1 FROM "fin_journal_entry" e
    JOIN "fin_journal_line" o ON o.org_id = NEW.org_id AND o.id = NEW.storno_of_line_id
    WHERE e.org_id = NEW.org_id AND e.id = NEW.entry_id
      AND (e.entry_kind <> 'storno' OR e.storno_mode <> 'counter_entry'
           OR NEW.side = o.side OR NEW.account_version_id <> o.account_version_id)
  ) THEN RAISE(ABORT, 'I3_COUNTER_ENTRY_SIDE_VIOLATION') END;

  INSERT INTO "fin_storno_ceiling" (
    id, created_at, org_id, orig_line_id, book_code,
    cum_amount_minor, cum_base_minor, cum_nu_minor, cum_qty_micro, updated_at
  ) VALUES (
    NEW.id, NEW.created_at, NEW.org_id, NEW.storno_of_line_id, NEW.book_code,
    ABS(NEW.amount_minor), ABS(NEW.base_amount_minor), ABS(NEW.nu_amount_minor), ABS(NEW.qty_micro), NEW.created_at
  )
  ON CONFLICT (org_id, orig_line_id) DO UPDATE SET
    cum_amount_minor = cum_amount_minor + excluded.cum_amount_minor,
    cum_base_minor   = cum_base_minor   + excluded.cum_base_minor,
    cum_nu_minor     = cum_nu_minor     + excluded.cum_nu_minor,
    cum_qty_micro    = cum_qty_micro    + excluded.cum_qty_micro,
    updated_at       = excluded.updated_at;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_storno_ceiling" c
    JOIN "fin_journal_line" o ON o.org_id = c.org_id AND o.id = c.orig_line_id
    WHERE c.org_id = NEW.org_id AND c.orig_line_id = NEW.storno_of_line_id
      AND (
        c.cum_amount_minor > ABS(o.amount_minor)
        OR c.cum_base_minor > ABS(o.base_amount_minor)
        OR c.cum_nu_minor > ABS(o.nu_amount_minor)
        OR c.cum_qty_micro > ABS(o.qty_micro)
      )
  ) THEN RAISE(ABORT, 'I3_STORNO_OVERFLOW') END;
END''');

    await db.customStatement('''
CREATE TRIGGER IF NOT EXISTS trg_sqlite_fin_entry_seal_i1
BEFORE INSERT ON "fin_entry_seal"
FOR EACH ROW
BEGIN
  SELECT CASE WHEN (
    SELECT COUNT(*) FROM "fin_journal_line" l
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
  ) < 2 THEN RAISE(ABORT, 'ERR_LEDGER_MIN_LINES') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_line" l
    JOIN "fin_journal_entry" e ON e.org_id = l.org_id AND e.id = l.entry_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND l.book_code <> e.book_code
  ) THEN RAISE(ABORT, 'ERR_LEDGER_BOOK_MISMATCH') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_line" l
    JOIN "fin_account_version" av ON av.org_id = l.org_id AND av.id = l.account_version_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND av.is_postable = 0
  ) THEN RAISE(ABORT, 'SYNTHETIC_ACCOUNT_POSTING') END;

  SELECT CASE WHEN (
    SELECT COUNT(*) FROM "fin_journal_line" l
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id AND l.is_sensitive_entry = 1
  ) > 0 AND (
    SELECT COUNT(*) FROM "fin_journal_line" l
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id AND l.is_sensitive_entry = 0
  ) > 0 THEN RAISE(ABORT, 'ERR_SENSITIVE_ASYMMETRY') END;

  SELECT CASE WHEN COALESCE((
    SELECT SUM(l.base_amount_minor) FROM "fin_journal_line" l
    JOIN "fin_account_version" av ON av.org_id = l.org_id AND av.id = l.account_version_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND av.account_class = 'balance' AND l.side = 'debit'
  ), 0) <> COALESCE((
    SELECT SUM(l.base_amount_minor) FROM "fin_journal_line" l
    JOIN "fin_account_version" av ON av.org_id = l.org_id AND av.id = l.account_version_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND av.account_class = 'balance' AND l.side = 'credit'
  ), 0) THEN RAISE(ABORT, 'ERR_I1A_BALANCE_MISMATCH') END;

  SELECT CASE WHEN COALESCE((
    SELECT SUM(l.base_amount_minor) FROM "fin_journal_line" l
    JOIN "fin_account_version" av ON av.org_id = l.org_id AND av.id = l.account_version_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND av.account_class = 'off_balance' AND l.side = 'debit'
  ), 0) <> COALESCE((
    SELECT SUM(l.base_amount_minor) FROM "fin_journal_line" l
    JOIN "fin_account_version" av ON av.org_id = l.org_id AND av.id = l.account_version_id
    WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
      AND av.account_class = 'off_balance' AND l.side = 'credit'
  ), 0) THEN RAISE(ABORT, 'ERR_I1B_OFFBALANCE_MISMATCH') END;

  SELECT CASE WHEN EXISTS (
    SELECT 1 FROM "fin_journal_entry" e
    JOIN "fin_journal_line" o
      ON o.org_id = e.org_id AND o.entry_id = e.reversal_of_id
    LEFT JOIN "fin_storno_ceiling" c
      ON c.org_id = o.org_id AND c.orig_line_id = o.id
    WHERE e.org_id = NEW.org_id AND e.id = NEW.entry_id
      AND e.entry_kind = 'storno' AND e.storno_scope = 'full'
      AND (
        COALESCE(c.cum_amount_minor, 0) <> ABS(o.amount_minor)
        OR COALESCE(c.cum_base_minor, 0) <> ABS(o.base_amount_minor)
        OR COALESCE(c.cum_nu_minor, 0) <> ABS(o.nu_amount_minor)
        OR COALESCE(c.cum_qty_micro, 0) <> ABS(o.qty_micro)
      )
  ) THEN RAISE(ABORT, 'ERR_FULL_STORNO_INCOMPLETE') END;

  SELECT CASE WHEN (
    SELECT COUNT(*) FROM "fin_journal_corr_pair" p
    WHERE p.org_id = NEW.org_id AND p.entry_id = NEW.entry_id
  ) > 0 AND (
    COALESCE((
      SELECT SUM(p.base_amount_minor) FROM "fin_journal_corr_pair" p
      WHERE p.org_id = NEW.org_id AND p.entry_id = NEW.entry_id
    ), 0) <> COALESCE((
      SELECT SUM(l.base_amount_minor) FROM "fin_journal_line" l
      WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id AND l.side = 'debit'
    ), 0)
    OR EXISTS (
      SELECT 1 FROM "fin_journal_line" l
      WHERE l.org_id = NEW.org_id AND l.entry_id = NEW.entry_id
        AND l.base_amount_minor <> COALESCE((
          SELECT SUM(p.base_amount_minor) FROM "fin_journal_corr_pair" p
          WHERE p.org_id = l.org_id AND p.entry_id = l.entry_id
            AND ((l.side = 'debit' AND p.debit_line_id = l.id)
              OR (l.side = 'credit' AND p.credit_line_id = l.id))
        ), 0)
    )
  ) THEN RAISE(ABORT, 'ERR_CORR_PAIR_SUM_MISMATCH') END;
END''');
  }

  Future<void> verify(Iterable<SchemaTable> tables) async {
    final catalog = tables.toList();
    final finance = catalog.where((t) => t.financePolicy != null).toList();
    if (finance.isEmpty) return;
    Future<void> trigger(
      String table,
      String name, {
      bool deferred = false,
    }) async {
      final result = await db
          .customSelect(
            'SELECT tgdeferrable AND tginitdeferred AS '
            'deferred FROM pg_trigger '
            r'WHERE tgrelid=$1::regclass AND tgname=$2 AND '
            "tgenabled IN ('O','A')",
            variables: [Variable<String>(table), Variable<String>(name)],
          )
          .get();
      if (result.length != 1 ||
          (deferred && !result.single.read<bool>('deferred'))) {
        throw StateError('Deployed financial protection missing: $table/$name');
      }
    }

    for (final t in finance) {
      await trigger(t.name, 'fin_immutable');
      await trigger(t.name, 'fin_immutable_trunc');
      if (t.financePolicy == FinanceTablePolicy.entry ||
          t.financePolicy == FinanceTablePolicy.line) {
        await trigger(t.name, 'fin_balance', deferred: true);
      }
      if (t.financePolicy == FinanceTablePolicy.line ||
          t.financePolicy == FinanceTablePolicy.group) {
        await trigger(t.name, 'fin_append');
      }
    }
    await trigger('doc_document', 'fin_doc_guard');
    await trigger('doc_line', 'fin_doc_guard');
    if (finance.any((t) => t.financePolicy == FinanceTablePolicy.entry)) {
      for (final fn in ['axioma_fin_append_guard', 'axioma_fin_balance']) {
        final proc = await db
            .customSelect(
              r'SELECT prosecdef AND pg_get_userbyid(proowner) = $1 AS guarded '
              r'FROM pg_proc WHERE proname = $2',
              variables: [
                const Variable<String>(defaultGuardRole),
                Variable<String>(fn),
              ],
            )
            .get();
        if (proc.length != 1 || !proc.single.read<bool>('guarded')) {
          throw StateError(
            'Deployed financial trigger function lacks guard owner: $fn',
          );
        }
      }
    }
  }

  Future<void> _protectDocuments() async {
    if (db.executor.dialect == SqlDialect.sqlite) {
      for (final op in ['UPDATE', 'DELETE']) {
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS fin_doc_${op.toLowerCase()} '
          "BEFORE $op ON doc_document WHEN OLD.status='posted' BEGIN "
          "SELECT RAISE(ABORT, 'Posted document is immutable'); END",
        );
      }
      for (final op in ['INSERT', 'UPDATE', 'DELETE']) {
        final refs = op == 'INSERT'
            ? ['NEW']
            : op == 'DELETE'
            ? ['OLD']
            : ['NEW', 'OLD'];
        final predicate = refs
            .map(
              (r) =>
                  'EXISTS (SELECT 1 FROM doc_document WHERE '
                  'org_id=$r.org_id AND id=$r.document_id AND '
                  "status='posted')",
            )
            .join(' OR ');
        await db.customStatement(
          'CREATE TRIGGER IF NOT EXISTS fin_doc_line_${op.toLowerCase()} '
          'BEFORE $op ON doc_line WHEN $predicate BEGIN '
          "SELECT RAISE(ABORT, 'Posted document lines are immutable'); END",
        );
      }
    } else {
      await db.customStatement(r'''




CREATE OR REPLACE FUNCTION axioma_fin_doc_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE state text;
BEGIN
  IF TG_TABLE_NAME='doc_document' THEN
    IF OLD.status='posted' THEN
      RAISE EXCEPTION 'Posted document is immutable';
    END IF;
  ELSE
    IF TG_OP <> 'INSERT' THEN
      SELECT status INTO state FROM doc_document
        WHERE org_id=OLD.org_id AND id=OLD.document_id FOR UPDATE;
      IF state='posted' THEN RAISE EXCEPTION 'Posted lines immutable'; END IF;
    END IF;
    IF TG_OP <> 'DELETE' THEN
      SELECT status INTO state FROM doc_document
        WHERE org_id=NEW.org_id AND id=NEW.document_id FOR UPDATE;
      IF state='posted' THEN RAISE EXCEPTION 'Posted lines immutable'; END IF;
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$''');
      for (final table in ['doc_document', 'doc_line']) {
        await db.customStatement(
          'DROP TRIGGER IF EXISTS fin_doc_guard ON "$table"',
        );
        final ops = table == 'doc_line'
            ? 'INSERT OR UPDATE OR DELETE'
            : 'UPDATE OR DELETE';
        await db.customStatement(
          'CREATE TRIGGER fin_doc_guard BEFORE $ops ON '
          '"$table" FOR EACH ROW EXECUTE FUNCTION '
          'axioma_fin_doc_guard()',
        );
      }
    }
  }
}
