part of '../axioma_database.dart';

final class _FinanceDialect {
  _FinanceDialect(this.db);
  final StorageDatabase db;
  Iterable<String> constraints(SchemaTable table) sync* {
    switch (table.financePolicy) {
      case FinanceTablePolicy.line:
        yield "CHECK (side IN ('debit', 'credit'))";
        yield 'CHECK (amount_minor > 0 AND base_amount_minor > 0)';
      case FinanceTablePolicy.entry:
        yield 'CHECK (sequence > 0 AND group_count > 0 AND '
            'classification_version > 0)';
      case FinanceTablePolicy.group:
        yield 'CHECK (sequence > 0)';
      case FinanceTablePolicy.period:
        yield "CHECK (kind IN ('soft', 'hard'))";
      case null:
        break;
    }
  }

  Future<void> protect(Iterable<SchemaTable> tables) async {
    final financial = tables.where((t) => t.financePolicy != null).toList();
    if (financial.isNotEmpty) await _protectDocuments();
    for (final table in financial) {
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
    if (db.executor.dialect != SqlDialect.postgres ||
        !financial.any((t) => t.financePolicy == FinanceTablePolicy.entry)) {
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
