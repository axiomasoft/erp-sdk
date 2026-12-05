part of '../db/axioma_database.dart';

/// Exception thrown when a commit or plugin execution violates the durable
/// `plg_module_epoch` fence or kill switch.
final class ModuleEpochFenceException implements Exception {
  /// Creates a stale epoch / kill-switched fence exception.
  const ModuleEpochFenceException({
    required this.moduleId,
    required this.expectedEpoch,
    required this.actualEpoch,
    required this.killSwitched,
    this.reason,
  });

  /// Conflicting module identifier.
  final String moduleId;

  /// Caller's bound expected epoch.
  final int expectedEpoch;

  /// Current durable epoch in `plg_module_epoch`.
  final int actualEpoch;

  /// True when module was explicitly kill-switched.
  final bool killSwitched;

  /// Optional non-sensitive reason code.
  final String? reason;

  @override
  String toString() =>
      'ModuleEpochFenceException($moduleId expected=$expectedEpoch '
      'actual=$actualEpoch killSwitched=$killSwitched)';
}

/// Active transactional SQL capability bound to a single tenant [OrgId].
final class AgentoolsSqlSession {
  AgentoolsSqlSession._(this._db, this.orgId);

  final StorageDatabase _db;

  /// Immutable tenant bound to this transaction.
  final OrgId orgId;

  /// True when backed by PostgreSQL (`$1, $2` parameters + FORCE RLS).
  bool get isPostgres => _db.executor.dialect == SqlDialect.postgres;

  static List<Variable<Object>> _bindVariables(List<Object?> params) => [
    for (final value in params) _toVariable(value),
  ];

  static Variable<Object> _toVariable(Object? value) => switch (value) {
    null => const Variable<String>(null),
    final String s => Variable<String>(s),
    final int i => Variable<int>(i),
    final bool b => Variable<bool>(b),
    final Uint8List bytes => Variable<Uint8List>(bytes),
    final BigInt big => Variable<BigInt>(big),
    _ => Variable<String>(value.toString()),
  };

  /// Executes a parameterized `SELECT` (or DML with `RETURNING`) statement
  /// returning unmodifiable row maps, enforcing SQLite tenant isolation.
  Future<List<Map<String, Object?>>> query(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    final scoped = _scopeSql(sql, params, allowSelect: true);
    final rows = await _db
        .customSelect(scoped.sql, variables: _bindVariables(scoped.params))
        .get();
    return [
      for (final row in rows) Map<String, Object?>.unmodifiable(row.data),
    ];
  }

  /// Executes a parameterized DML statement (`INSERT`, `UPDATE`, `DELETE`)
  /// returning affected row count, enforcing SQLite tenant isolation.
  Future<int> execute(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    final scoped = _scopeSql(sql, params, allowSelect: false);
    return _db.customUpdate(
      scoped.sql,
      variables: _bindVariables(scoped.params),
    );
  }

  ({String sql, List<Object?> params}) _scopeSql(
    String sql,
    List<Object?> params, {
    required bool allowSelect,
  }) {
    final trimmed = sql.trim();
    if (trimmed.isEmpty) {
      throw StateError('Empty SQL in AgentoolsSqlSession');
    }
    if (_hasMultiStatementOrComment(trimmed)) {
      throw StateError(
        'Comments or multi-statement SQL forbidden in AgentoolsSqlSession',
      );
    }
    final upper = trimmed.toUpperCase();
    final firstWord = RegExp('^[A-Z]+').firstMatch(upper)?.group(0) ?? '';
    if (!allowSelect && firstWord == 'SELECT') {
      throw StateError('SELECT must use AgentoolsSqlSession.query');
    }
    if (!const {'SELECT', 'INSERT', 'UPDATE', 'DELETE'}.contains(firstWord)) {
      throw StateError(
        'Unsupported SQL verb $firstWord in AgentoolsSqlSession',
      );
    }
    if (isPostgres) {
      if (firstWord == 'INSERT') {
        _verifyInsertOrgId(trimmed, params);
      }
      return (sql: trimmed, params: params);
    }
    return switch (firstWord) {
      'SELECT' => _scopeSqliteSelect(trimmed, params),
      'INSERT' => _scopeSqliteInsert(trimmed, params),
      'UPDATE' => _scopeSqliteUpdate(trimmed, params),
      'DELETE' => _scopeSqliteDelete(trimmed, params),
      _ => throw StateError('Unsupported SQL verb $firstWord'),
    };
  }

  static bool _hasMultiStatementOrComment(String sql) {
    var inSingle = false;
    var inDouble = false;
    for (var i = 0; i < sql.length; i++) {
      final ch = sql[i];
      if (!inDouble && ch == "'") {
        if (inSingle && i + 1 < sql.length && sql[i + 1] == "'") {
          i++;
          continue;
        }
        inSingle = !inSingle;
        continue;
      }
      if (!inSingle && ch == '"') {
        inDouble = !inDouble;
        continue;
      }
      if (!inSingle && !inDouble) {
        if (ch == ';') return true;
        if (ch == '-' && i + 1 < sql.length && sql[i + 1] == '-') return true;
        if (ch == '/' && i + 1 < sql.length && sql[i + 1] == '*') return true;
      }
    }
    return inSingle || inDouble;
  }

  /// Scans outside quotes to find top-level keyword/placeholder positions.
  static List<({String text, int start, int end, bool isKeyword, bool isParam})>
  _tokenizeOutsideQuotes(String sql) {
    final tokens =
        <({String text, int start, int end, bool isKeyword, bool isParam})>[];
    var i = 0;
    while (i < sql.length) {
      final ch = sql[i];
      if (ch == "'") {
        i++;
        while (i < sql.length) {
          if (sql[i] == "'") {
            if (i + 1 < sql.length && sql[i + 1] == "'") {
              i += 2;
              continue;
            }
            i++;
            break;
          }
          i++;
        }
        continue;
      }
      if (ch == '"') {
        final start = i;
        i++;
        while (i < sql.length) {
          if (sql[i] == '"') {
            if (i + 1 < sql.length && sql[i + 1] == '"') {
              i += 2;
              continue;
            }
            i++;
            break;
          }
          i++;
        }
        tokens.add((
          text: sql.substring(start, i),
          start: start,
          end: i,
          isKeyword: false,
          isParam: false,
        ));
        continue;
      }
      if (ch == '?') {
        tokens.add((
          text: '?',
          start: i,
          end: i + 1,
          isKeyword: false,
          isParam: true,
        ));
        i++;
        continue;
      }
      if (ch == r'$' &&
          i + 1 < sql.length &&
          RegExp(r'[0-9]').hasMatch(sql[i + 1])) {
        final m = RegExp(r'^\$[0-9]+').firstMatch(sql.substring(i))!;
        tokens.add((
          text: m.group(0)!,
          start: i,
          end: i + m.group(0)!.length,
          isKeyword: false,
          isParam: true,
        ));
        i += m.group(0)!.length;
        continue;
      }
      if (RegExp(r'[A-Za-z_]').hasMatch(ch)) {
        final m = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*').firstMatch(sql.substring(i))!;
        final word = m.group(0)!;
        tokens.add((
          text: word,
          start: i,
          end: i + word.length,
          isKeyword: true,
          isParam: false,
        ));
        i += word.length;
        continue;
      }
      if (ch == '(' || ch == ')' || ch == ',') {
        tokens.add((
          text: ch,
          start: i,
          end: i + 1,
          isKeyword: false,
          isParam: false,
        ));
      }
      i++;
    }
    return tokens;
  }

  static String _unquoteIdent(String raw) =>
      raw.startsWith('"') && raw.endsWith('"') && raw.length >= 2
      ? raw.substring(1, raw.length - 1)
      : raw;

  static const Set<String> _legacyTenantTables = {
    'ai_pending_action',
    'ai_pending_action_journal',
  };

  static const Set<String> _fromTerminatorKeywords = {
    'WHERE',
    'GROUP',
    'HAVING',
    'WINDOW',
    'ORDER',
    'LIMIT',
    'OFFSET',
    'UNION',
    'INTERSECT',
    'EXCEPT',
    'FOR',
    'RETURNING',
    'VALUES',
    'SET',
  };

  static const Set<String> _sqlClauseKeywords = {
    ..._fromTerminatorKeywords,
    'JOIN',
    'INNER',
    'LEFT',
    'RIGHT',
    'FULL',
    'CROSS',
    'NATURAL',
    'ON',
    'USING',
    'AND',
    'OR',
  };

  final Set<String> _verifiedLegacyPhysicalTables = <String>{};

  void _assertAllowedTable(String tableName) {
    if (!_db._catalog.containsKey(tableName) &&
        !_verifiedLegacyPhysicalTables.contains(tableName)) {
      throw StateError(
        'Table "$tableName" not in database catalog for AgentoolsSqlSession',
      );
    }
  }

  /// Returns `true` when [tableName] is registered in this database catalog.
  bool hasTable(String tableName) => _db._catalog.containsKey(tableName);

  /// Returns `true` when [tableName] is in the catalog or physically present
  /// in the underlying database (such as legacy upgrade tables).
  Future<bool> hasPhysicalTable(String tableName) async {
    if (_db._catalog.containsKey(tableName)) return true;
    if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(tableName)) {
      return false;
    }
    final rows = await _db
        .customSelect(
          isPostgres
              ? 'SELECT 1 FROM pg_catalog.pg_tables '
                    r'WHERE schemaname = current_schema() AND tablename = $1 '
                    'LIMIT 1'
              : "SELECT 1 FROM sqlite_master WHERE type = 'table' "
                    'AND name = ? LIMIT 1',
          variables: [Variable<String>(tableName)],
        )
        .get();
    final exists = rows.isNotEmpty;
    if (exists && _legacyTenantTables.contains(tableName)) {
      _verifiedLegacyPhysicalTables.add(tableName);
    }
    return exists;
  }

  bool _isTenantTable(String tableName) {
    _assertAllowedTable(tableName);
    if (_db._catalog.containsKey(tableName)) {
      return _db._catalog[tableName]!.definition.tenant;
    }
    if (_verifiedLegacyPhysicalTables.contains(tableName)) {
      return true;
    }
    return false;
  }

  static bool _hasTableAlias(
    List<({String text, int start, int end, bool isKeyword, bool isParam})>
    tokens,
    int tableTokIdx,
  ) {
    if (tableTokIdx + 1 >= tokens.length) return false;
    final next = tokens[tableTokIdx + 1];
    if (next.text == ',' ||
        next.text == ')' ||
        next.text == '(' ||
        next.isParam) {
      return false;
    }
    if (!next.isKeyword) return true;
    final upper = next.text.toUpperCase();
    if (upper == 'AS') return true;
    return !_sqlClauseKeywords.contains(upper);
  }

  ({String sql, List<Object?> params}) _scopeSqliteSelect(
    String sql,
    List<Object?> params,
  ) {
    final tokens = _tokenizeOutsideQuotes(sql);
    for (final t in tokens) {
      if (t.isKeyword &&
          const {'WITH', 'PRAGMA', 'ATTACH', 'DETACH'}.contains(
            t.text.toUpperCase(),
          )) {
        throw StateError('Forbidden keyword ${t.text} in AgentoolsSqlSession');
      }
    }
    final out = StringBuffer();
    final outParams = <Object?>[];
    var cursor = 0;
    var paramIdx = 0;
    final orgStr = orgId.value.toString();
    final inFromStack = <bool>[false];
    var expectTable = false;

    for (var ti = 0; ti < tokens.length; ti++) {
      final tok = tokens[ti];
      if (tok.isParam) {
        if (expectTable) {
          throw StateError('Expected table name in FROM/JOIN clause');
        }
        if (paramIdx >= params.length) {
          throw StateError('Missing SQL parameter at index $paramIdx');
        }
        out.write(sql.substring(cursor, tok.end));
        outParams.add(params[paramIdx++]);
        cursor = tok.end;
        continue;
      }
      if (tok.text == '(') {
        if (expectTable) {
          final nextTok = ti + 1 < tokens.length ? tokens[ti + 1] : null;
          if (nextTok == null ||
              !nextTok.isKeyword ||
              nextTok.text.toUpperCase() != 'SELECT') {
            throw StateError(
              'Parenthesized table joins are not allowed in AgentoolsSqlSession',
            );
          }
          expectTable = false;
        }
        inFromStack.add(false);
        continue;
      }
      if (tok.text == ')') {
        if (expectTable) {
          throw StateError('Expected table name in FROM/JOIN clause');
        }
        if (inFromStack.length > 1) {
          inFromStack.removeLast();
        }
        continue;
      }
      if (tok.text == ',') {
        if (expectTable) {
          throw StateError('Expected table name after comma in FROM clause');
        }
        if (inFromStack.last) {
          expectTable = true;
        }
        continue;
      }
      if (expectTable) {
        expectTable = false;
        final tableName = _unquoteIdent(tok.text);
        if (_isTenantTable(tableName)) {
          final hasAlias = _hasTableAlias(tokens, ti);
          out.write(sql.substring(cursor, tok.start));
          out.write(
            hasAlias
                ? '(SELECT * FROM "$tableName" WHERE org_id = ?)'
                : '(SELECT * FROM "$tableName" WHERE org_id = ?) '
                      'AS "$tableName"',
          );
          outParams.add(orgStr);
          cursor = tok.end;
        }
        continue;
      }
      if (tok.isKeyword) {
        final upper = tok.text.toUpperCase();
        if (upper == 'FROM' || upper == 'JOIN') {
          inFromStack[inFromStack.length - 1] = true;
          expectTable = true;
        } else if (_fromTerminatorKeywords.contains(upper)) {
          inFromStack[inFromStack.length - 1] = false;
        }
      }
    }
    if (expectTable) {
      throw StateError('Trailing FROM/JOIN without table name');
    }
    out.write(sql.substring(cursor));
    if (paramIdx != params.length) {
      throw StateError('Unused SQL parameters in AgentoolsSqlSession query');
    }
    return (sql: out.toString(), params: outParams);
  }

  static int _advancePastQuoted(String sql, int i) {
    final quote = sql[i];
    i++;
    while (i < sql.length) {
      if (sql[i] == quote) {
        if (i + 1 < sql.length && sql[i + 1] == quote) {
          i += 2;
          continue;
        }
        return i + 1;
      }
      i++;
    }
    return i;
  }

  static int _findClosingParen(String sql, int openIdx) {
    var depth = 0;
    var i = openIdx;
    while (i < sql.length) {
      final ch = sql[i];
      if (ch == "'" || ch == '"') {
        i = _advancePastQuoted(sql, i);
        continue;
      }
      if (ch == '(') depth++;
      if (ch == ')') {
        depth--;
        if (depth == 0) {
          return i;
        }
      }
      i++;
    }
    return -1;
  }

  static int _skipWhitespace(String sql, int pos) {
    while (pos < sql.length) {
      final code = sql.codeUnitAt(pos);
      if (code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D) {
        pos++;
      } else {
        break;
      }
    }
    return pos;
  }

  void _verifyInsertOrgId(String sql, List<Object?> params) {
    final match = RegExp(
      r'^INSERT(?:\s+OR\s+IGNORE)?\s+INTO\s+("?[a-zA-Z_][a-zA-Z0-9_]*"?)\s*\(([^)]+)\)\s*VALUES\s*',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(sql);
    if (match == null) {
      throw StateError('Unsupported INSERT syntax in AgentoolsSqlSession');
    }
    final tableName = _unquoteIdent(match.group(1)!);
    if (!_isTenantTable(tableName)) return;

    final cols = match
        .group(2)!
        .split(',')
        .map((c) => _unquoteIdent(c.trim()).toLowerCase())
        .toList();
    final orgColIdx = cols.indexOf('org_id');
    if (orgColIdx < 0) {
      throw StateError('INSERT into tenant table "$tableName" requires org_id');
    }

    final orgStr = orgId.value.toString();
    var pos = match.end;
    var tupleCount = 0;
    while (pos < sql.length) {
      pos = _skipWhitespace(sql, pos);
      if (pos >= sql.length || sql[pos] != '(') {
        throw StateError('Malformed VALUES clause in INSERT');
      }
      final valuesStart = pos;
      final valuesEnd = _findClosingParen(sql, valuesStart);
      if (valuesEnd < 0) {
        throw StateError('Malformed VALUES clause in INSERT');
      }
      tupleCount++;
      final valuesBody = sql.substring(valuesStart + 1, valuesEnd);
      final valueExprs = _splitTopLevelComma(valuesBody);
      if (valueExprs.length != cols.length || orgColIdx >= valueExprs.length) {
        throw StateError('VALUES count mismatch in INSERT into "$tableName"');
      }
      final orgExpr = valueExprs[orgColIdx].trim();
      if (orgExpr == '?') {
        final priorParams =
            _tokenizeOutsideQuotes(
              sql.substring(0, valuesStart + 1),
            ).where((t) => t.isParam).length +
            valueExprs
                .take(orgColIdx)
                .fold<int>(
                  0,
                  (sum, expr) =>
                      sum +
                      _tokenizeOutsideQuotes(
                        expr,
                      ).where((t) => t.isParam).length,
                );
        if (priorParams >= params.length || params[priorParams] != orgStr) {
          throw StateError('Cross-tenant INSERT rejected for "$tableName"');
        }
      } else if (RegExp(r'^\$[0-9]+$').hasMatch(orgExpr)) {
        final idx = int.parse(orgExpr.substring(1)) - 1;
        if (idx < 0 || idx >= params.length || params[idx] != orgStr) {
          throw StateError('Cross-tenant INSERT rejected for "$tableName"');
        }
      } else if (orgExpr.startsWith("'") && orgExpr.endsWith("'")) {
        final lit = orgExpr
            .substring(1, orgExpr.length - 1)
            .replaceAll("''", "'");
        if (lit != orgStr) {
          throw StateError('Cross-tenant INSERT rejected for "$tableName"');
        }
      } else {
        throw StateError('org_id in INSERT into "$tableName" must be bound');
      }

      pos = _skipWhitespace(sql, valuesEnd + 1);
      if (pos < sql.length && sql[pos] == ',') {
        pos++;
        continue;
      }
      break;
    }
    if (tupleCount == 0) {
      throw StateError('Malformed VALUES clause in INSERT');
    }
    pos = _skipWhitespace(sql, pos);
    if (pos < sql.length) {
      _verifyInsertTail(sql.substring(pos), tableName);
    }
  }

  static void _verifyInsertTail(String tail, String tableName) {
    final tailTokens = _tokenizeOutsideQuotes(tail);
    if (_hasForbiddenDmlKeywords(tailTokens) ||
        tailTokens.any(
          (t) =>
              t.isKeyword &&
              _forbiddenInsertTailKeywords.contains(t.text.toUpperCase()),
        )) {
      throw StateError('Unsupported trailing INSERT syntax for "$tableName"');
    }

    var tPos = 0;
    final onConflictMatch = RegExp(
      r'^ON\s+CONFLICT\b',
      caseSensitive: false,
    ).matchAsPrefix(tail);
    if (onConflictMatch != null) {
      tPos = _skipWhitespace(tail, onConflictMatch.end);
      if (tPos < tail.length && tail[tPos] == '(') {
        final targetEnd = _findClosingParen(tail, tPos);
        if (targetEnd < 0) {
          throw StateError('Malformed ON CONFLICT target for "$tableName"');
        }
        tPos = _skipWhitespace(tail, targetEnd + 1);
      }
      final doIdx = _findTopLevelKeywordIndex(tail, tPos, 'DO');
      if (doIdx < 0) {
        throw StateError('Unsupported trailing INSERT syntax for "$tableName"');
      }
      if (tPos != doIdx) {
        final between = tail.substring(tPos, doIdx).trim();
        final whereMatch = RegExp(
          r'^WHERE\b(.+)$',
          caseSensitive: false,
          dotAll: true,
        ).firstMatch(between);
        if (whereMatch == null || whereMatch.group(1)!.trim().isEmpty) {
          throw StateError(
            'Unsupported trailing INSERT syntax for "$tableName"',
          );
        }
      }
      tPos = _skipWhitespace(tail, doIdx + 2);
      final afterDo = tail.substring(tPos);
      final doNothingMatch = RegExp(
        r'^NOTHING\b',
        caseSensitive: false,
      ).matchAsPrefix(afterDo);
      if (doNothingMatch != null) {
        tPos = _skipWhitespace(tail, tPos + doNothingMatch.end);
      } else {
        final doUpdateMatch = RegExp(
          r'^UPDATE\s+SET\b',
          caseSensitive: false,
        ).matchAsPrefix(afterDo);
        if (doUpdateMatch == null) {
          throw StateError(
            'Unsupported trailing INSERT syntax for "$tableName"',
          );
        }
        tPos = _skipWhitespace(tail, tPos + doUpdateMatch.end);
        final retIdx = _findTopLevelKeywordIndex(tail, tPos, 'RETURNING');
        final setBody = (retIdx >= 0 ? tail.substring(tPos, retIdx) : tail.substring(tPos)).trim();
        if (setBody.isEmpty || !setBody.contains('=')) {
          throw StateError(
            'Malformed ON CONFLICT DO UPDATE clause for "$tableName"',
          );
        }
        if (_findTopLevelKeywordIndex(tail, tPos, 'CONFLICT') >= 0 ||
            _findTopLevelKeywordIndex(tail, tPos, 'DO') >= 0) {
          throw StateError(
            'Unsupported trailing INSERT syntax for "$tableName"',
          );
        }
        tPos = retIdx >= 0 ? retIdx : tail.length;
      }
    }

    if (tPos < tail.length) {
      final retMatch = RegExp(
        r'^RETURNING\b',
        caseSensitive: false,
      ).matchAsPrefix(tail.substring(tPos));
      if (retMatch == null) {
        throw StateError('Unsupported trailing INSERT syntax for "$tableName"');
      }
      final retStart = _skipWhitespace(tail, tPos + retMatch.end);
      final retBody = tail.substring(retStart).trim();
      if (retBody.isEmpty ||
          _findTopLevelKeywordIndex(tail, retStart, 'RETURNING') >= 0 ||
          _findTopLevelKeywordIndex(tail, retStart, 'CONFLICT') >= 0 ||
          _findTopLevelKeywordIndex(tail, retStart, 'DO') >= 0) {
        throw StateError('Unsupported trailing INSERT syntax for "$tableName"');
      }
    }
  }

  static int _findTopLevelKeywordIndex(String sql, int start, String keyword) {
    final target = keyword.toUpperCase();
    for (final tok in _tokenizeOutsideQuotes(sql)) {
      if (tok.start < start) continue;
      if (tok.isKeyword && tok.text.toUpperCase() == target) {
        // Verify paren depth from `start` to `tok.start` is 0.
        var depth = 0;
        var i = start;
        while (i < tok.start) {
          final ch = sql[i];
          if (ch == "'" || ch == '"') {
            i = _advancePastQuoted(sql, i);
            continue;
          }
          if (ch == '(') depth++;
          if (ch == ')') depth--;
          i++;
        }
        if (depth == 0) return tok.start;
      }
    }
    return -1;
  }

  static const Set<String> _forbiddenInsertTailKeywords = {
    'VALUES',
    'INSERT',
    'DELETE',
    'REPLACE',
    'CREATE',
    'DROP',
    'ALTER',
    'VACUUM',
    'REINDEX',
    'ANALYZE',
  };

  static List<String> _splitTopLevelComma(String input) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch == "'" || ch == '"') {
        i = _advancePastQuoted(input, i);
        continue;
      }
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      if (ch == ',' && depth == 0) {
        parts.add(input.substring(start, i));
        start = i + 1;
      }
      i++;
    }
    parts.add(input.substring(start));
    return parts;
  }

  /// Advances [i] past a SQLite quoted string/identifier (`'`, `"`, `` ` ``, `[...]`).
  /// Returns `-1` when the delimiter is unclosed.
  static int _advancePastSqliteDelimiter(String input, int i) {
    final ch = input[i];
    if (ch == '[') {
      final close = input.indexOf(']', i + 1);
      return close < 0 ? -1 : close + 1;
    }
    i++;
    while (i < input.length) {
      if (input[i] == ch) {
        if (i + 1 < input.length && input[i + 1] == ch) {
          i += 2;
          continue;
        }
        return i + 1;
      }
      i++;
    }
    return -1;
  }

  /// Splits a SQLite `SET` assignment list or column list at top-level commas,
  /// respecting all SQLite quote styles and parentheses. Rejects unclosed
  /// quotes, unbalanced parentheses, and empty items.
  static List<String> _splitSqliteSetList(
    String input, {
    required String context,
  }) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch == "'" || ch == '"' || ch == '`' || ch == '[') {
        final next = _advancePastSqliteDelimiter(input, i);
        if (next < 0) {
          throw StateError('Unclosed identifier or literal in $context');
        }
        i = next;
        continue;
      }
      if (ch == ']') {
        throw StateError('Unexpected "]" in $context');
      }
      if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
        if (depth < 0) {
          throw StateError('Unbalanced parentheses in $context');
        }
      } else if (ch == ',' && depth == 0) {
        final part = input.substring(start, i).trim();
        if (part.isEmpty) {
          throw StateError('Empty item in $context');
        }
        parts.add(part);
        start = i + 1;
      }
      i++;
    }
    if (depth != 0) {
      throw StateError('Unbalanced parentheses in $context');
    }
    final last = input.substring(start).trim();
    if (last.isEmpty) {
      throw StateError('Empty trailing item in $context');
    }
    parts.add(last);
    return parts;
  }

  /// Finds the index of the first top-level `=` in a SQLite `SET` assignment.
  static int _findTopLevelEquals(String assignment, {required String context}) {
    var depth = 0;
    var i = 0;
    while (i < assignment.length) {
      final ch = assignment[i];
      if (ch == "'" || ch == '"' || ch == '`' || ch == '[') {
        final next = _advancePastSqliteDelimiter(assignment, i);
        if (next < 0) {
          throw StateError('Unclosed identifier or literal in $context');
        }
        i = next;
        continue;
      }
      if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
        if (depth < 0) {
          throw StateError('Unbalanced parentheses in $context');
        }
      } else if (ch == '=' && depth == 0) {
        return i;
      }
      i++;
    }
    return -1;
  }

  /// Unescapes and normalizes a single SQLite column identifier (`ident`,
  /// `"ident"`, `` `ident` ``, `[ident]`) to lowercase, rejecting any unparsed
  /// or compound forms (such as qualified `table.col` or trailing tokens).
  static String _normalizeSqliteColumnIdent(
    String raw, {
    required String context,
  }) {
    final s = raw.trim();
    if (s.isEmpty) {
      throw StateError('Empty column identifier in $context');
    }
    if (s.startsWith('"') || s.startsWith('`')) {
      final quote = s[0];
      if (s.length < 3 || !s.endsWith(quote)) {
        throw StateError('Unparsed quoted identifier "$s" in $context');
      }
      final buf = StringBuffer();
      var i = 1;
      final end = s.length - 1;
      while (i < end) {
        if (s[i] == quote) {
          if (i + 1 < end && s[i + 1] == quote) {
            buf.write(quote);
            i += 2;
            continue;
          }
          throw StateError('Unparsed quoted identifier "$s" in $context');
        }
        buf.write(s[i]);
        i++;
      }
      final ident = buf.toString();
      if (ident.isEmpty) {
        throw StateError('Empty quoted identifier in $context');
      }
      return ident.toLowerCase();
    }
    if (s.startsWith('[')) {
      if (s.length < 3 || !s.endsWith(']')) {
        throw StateError('Unparsed bracket identifier "$s" in $context');
      }
      final inner = s.substring(1, s.length - 1);
      if (inner.isEmpty || inner.contains(']')) {
        throw StateError('Unparsed bracket identifier "$s" in $context');
      }
      return inner.toLowerCase();
    }
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(s)) {
      throw StateError('Unparsed SET target "$s" in $context');
    }
    return s.toLowerCase();
  }

  /// Parses and normalizes all target column names from the LHS of a SQLite
  /// `SET` assignment (`col = expr` or `(col1, col2) = expr`).
  static List<String> _extractSetTargetColumns(
    String lhs, {
    required String context,
  }) {
    final trimmed = lhs.trim();
    if (trimmed.startsWith('(') || trimmed.endsWith(')')) {
      if (!trimmed.startsWith('(') || !trimmed.endsWith(')')) {
        throw StateError('Unparsed SET target "$trimmed" in $context');
      }
      // Verify the opening '(' closes only at the final character.
      var depth = 0;
      var i = 0;
      while (i < trimmed.length) {
        final ch = trimmed[i];
        if (ch == "'" || ch == '"' || ch == '`' || ch == '[') {
          final next = _advancePastSqliteDelimiter(trimmed, i);
          if (next < 0) {
            throw StateError('Unclosed identifier in $context');
          }
          i = next;
          continue;
        }
        if (ch == '(') {
          depth++;
        } else if (ch == ')') {
          depth--;
          if (depth == 0 && i != trimmed.length - 1) {
            throw StateError('Unparsed SET target "$trimmed" in $context');
          }
        }
        i++;
      }
      final inner = trimmed.substring(1, trimmed.length - 1).trim();
      if (inner.isEmpty) {
        throw StateError('Empty column list in SET target in $context');
      }
      return [
        for (final col in _splitSqliteSetList(inner, context: context))
          _normalizeSqliteColumnIdent(col, context: context),
      ];
    }
    return [_normalizeSqliteColumnIdent(trimmed, context: context)];
  }

  /// Verifies every assignment in a SQLite `SET` clause parses cleanly and
  /// none targets `org_id` (even when quoted or inside a column-list target).
  static void _verifySetClauseAssignments(
    String setBody, {
    required String context,
  }) {
    final trimmed = setBody.trim();
    if (trimmed.isEmpty) {
      throw StateError('Empty SET clause in $context');
    }
    final assignments = _splitSqliteSetList(trimmed, context: context);
    for (final assignment in assignments) {
      final eqIdx = _findTopLevelEquals(assignment, context: context);
      if (eqIdx <= 0 || eqIdx + 1 >= assignment.length) {
        throw StateError('Malformed SET assignment in $context');
      }
      final prev = assignment[eqIdx - 1];
      if (prev == '!' || prev == '<' || prev == '>' || assignment[eqIdx + 1] == '=') {
        throw StateError('Malformed SET assignment in $context');
      }
      final lhs = assignment.substring(0, eqIdx).trim();
      final rhs = assignment.substring(eqIdx + 1).trim();
      if (lhs.isEmpty || rhs.isEmpty) {
        throw StateError('Malformed SET assignment in $context');
      }
      for (final col in _extractSetTargetColumns(lhs, context: context)) {
        if (col == 'org_id') {
          throw StateError('Cannot mutate org_id in $context');
        }
      }
    }
  }

  static const Set<String> _forbiddenSubqueryKeywords = {
    'SELECT',
    'FROM',
    'JOIN',
    'WITH',
    'UNION',
    'INTERSECT',
    'EXCEPT',
    'PRAGMA',
    'ATTACH',
    'DETACH',
  };

  static bool _hasForbiddenDmlKeywords(
    List<({String text, int start, int end, bool isKeyword, bool isParam})>
    tokens, {
    int skip = 0,
  }) => tokens
      .skip(skip)
      .any(
        (t) =>
            t.isKeyword &&
            _forbiddenSubqueryKeywords.contains(t.text.toUpperCase()),
      );

  ({String sql, List<Object?> params}) _scopeSqliteInsert(
    String sql,
    List<Object?> params,
  ) {
    _verifyInsertOrgId(sql, params);
    final tokens = _tokenizeOutsideQuotes(sql);
    final valuesTokenCount = tokens
        .where((t) => t.isKeyword && t.text.toUpperCase() == 'VALUES')
        .length;
    if (_hasForbiddenDmlKeywords(tokens) || valuesTokenCount > 1) {
      throw StateError('Subqueries not allowed in AgentoolsSqlSession INSERT');
    }
    final match = RegExp(
      r'^INSERT(?:\s+OR\s+IGNORE)?\s+INTO\s+("?[a-zA-Z_][a-zA-Z0-9_]*"?)',
      caseSensitive: false,
    ).firstMatch(sql)!;
    final tableName = _unquoteIdent(match.group(1)!);
    if (!_isTenantTable(tableName)) {
      return (sql: sql, params: params);
    }
    var doIdx = -1;
    var doDepth = 0;
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.text == '(') doDepth++;
      if (t.text == ')') doDepth--;
      if (doDepth == 0 && t.isKeyword && t.text.toUpperCase() == 'DO') {
        doIdx = i;
        break;
      }
    }
    if (doIdx >= 0 &&
        doIdx + 1 < tokens.length &&
        tokens[doIdx + 1].isKeyword &&
        tokens[doIdx + 1].text.toUpperCase() == 'UPDATE') {
      var depth = 0;
      var setIdx = -1;
      var whereIdx = -1;
      var returningIdx = -1;
      for (var i = doIdx + 2; i < tokens.length; i++) {
        final t = tokens[i];
        if (t.text == '(') depth++;
        if (t.text == ')') depth--;
        if (depth == 0 && t.isKeyword) {
          final u = t.text.toUpperCase();
          if (u == 'SET' && setIdx < 0) setIdx = i;
          if (u == 'WHERE' && whereIdx < 0) whereIdx = i;
          if (u == 'RETURNING' && returningIdx < 0) returningIdx = i;
        }
      }
      if (setIdx < 0 ||
          (whereIdx >= 0 && whereIdx < setIdx) ||
          (returningIdx >= 0 &&
              (returningIdx < setIdx ||
                  (whereIdx >= 0 && returningIdx < whereIdx)))) {
        throw StateError(
          'Malformed ON CONFLICT DO UPDATE in AgentoolsSqlSession',
        );
      }
      final setEnd = whereIdx >= 0
          ? tokens[whereIdx].start
          : returningIdx >= 0
          ? tokens[returningIdx].start
          : sql.length;
      _verifySetClauseAssignments(
        sql.substring(tokens[setIdx].end, setEnd),
        context: 'ON CONFLICT DO UPDATE',
      );
      final insertPos = whereIdx >= 0
          ? tokens[whereIdx].end
          : returningIdx >= 0
          ? tokens[returningIdx].start
          : sql.length;
      final priorParams = tokens
          .where((t) => t.isParam && t.start < insertPos)
          .length;
      final outParams = List<Object?>.of(params)
        ..insert(priorParams, orgId.value.toString());
      final whereBody = sql
          .substring(
            insertPos,
            returningIdx >= 0 ? tokens[returningIdx].start : sql.length,
          )
          .trim();
      if (whereIdx >= 0 && whereBody.isEmpty) {
        throw StateError('Malformed WHERE in ON CONFLICT DO UPDATE');
      }
      final retClause = returningIdx >= 0
          ? ' ${sql.substring(tokens[returningIdx].start)}'
          : '';
      final outSql = whereIdx >= 0
          ? '${sql.substring(0, insertPos)} ("$tableName".org_id = ?) '
                'AND ($whereBody)$retClause'
          : '${sql.substring(0, insertPos)} WHERE "$tableName".org_id = ?'
                '$retClause';
      return (sql: outSql, params: outParams);
    }
    return (sql: sql, params: params);
  }

  ({String sql, List<Object?> params}) _scopeSqliteUpdate(
    String sql,
    List<Object?> params,
  ) {
    final tokens = _tokenizeOutsideQuotes(sql);
    if (tokens.length < 3) {
      throw StateError('Malformed UPDATE in AgentoolsSqlSession');
    }
    if (_hasForbiddenDmlKeywords(tokens)) {
      throw StateError('Subqueries not allowed in AgentoolsSqlSession UPDATE');
    }
    final tableName = _unquoteIdent(tokens[1].text);
    if (!_isTenantTable(tableName)) {
      return (sql: sql, params: params);
    }
    var depth = 0;
    var setTokIdx = -1;
    var whereTokIdx = -1;
    var returningTokIdx = -1;
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.text == '(') depth++;
      if (t.text == ')') depth--;
      if (depth == 0 && t.isKeyword) {
        final u = t.text.toUpperCase();
        if (u == 'SET' && setTokIdx < 0) setTokIdx = i;
        if (u == 'WHERE' && whereTokIdx < 0) whereTokIdx = i;
        if (u == 'RETURNING' && returningTokIdx < 0) returningTokIdx = i;
      }
    }
    if (setTokIdx < 0 ||
        (whereTokIdx >= 0 && whereTokIdx < setTokIdx) ||
        (returningTokIdx >= 0 &&
            (returningTokIdx < setTokIdx ||
                (whereTokIdx >= 0 && returningTokIdx < whereTokIdx)))) {
      throw StateError('Malformed UPDATE in AgentoolsSqlSession');
    }
    final setEnd = whereTokIdx >= 0
        ? tokens[whereTokIdx].start
        : returningTokIdx >= 0
        ? tokens[returningTokIdx].start
        : sql.length;
    _verifySetClauseAssignments(
      sql.substring(tokens[setTokIdx].end, setEnd),
      context: 'AgentoolsSqlSession UPDATE',
    );
    final insertPos = whereTokIdx >= 0
        ? tokens[whereTokIdx].end
        : returningTokIdx >= 0
        ? tokens[returningTokIdx].start
        : sql.length;
    final priorParams = tokens
        .where((t) => t.isParam && t.start < insertPos)
        .length;
    final outParams = List<Object?>.of(params)
      ..insert(priorParams, orgId.value.toString());
    final tail = returningTokIdx >= 0
        ? ' ${sql.substring(tokens[returningTokIdx].start)}'
        : '';
    final updateBody = sql
        .substring(
          insertPos,
          returningTokIdx >= 0 ? tokens[returningTokIdx].start : sql.length,
        )
        .trim();
    if (whereTokIdx >= 0 && updateBody.isEmpty) {
      throw StateError('Malformed WHERE in AgentoolsSqlSession UPDATE');
    }
    final outSql = whereTokIdx >= 0
        ? '${sql.substring(0, insertPos)} (org_id = ? AND ($updateBody))$tail'
        : '${sql.substring(0, insertPos).trimRight()} WHERE org_id = ?$tail';
    return (sql: outSql, params: outParams);
  }

  ({String sql, List<Object?> params}) _scopeSqliteDelete(
    String sql,
    List<Object?> params,
  ) {
    final tokens = _tokenizeOutsideQuotes(sql);
    if (tokens.length < 3 ||
        !tokens[1].isKeyword ||
        tokens[1].text.toUpperCase() != 'FROM') {
      throw StateError('Malformed DELETE in AgentoolsSqlSession');
    }
    if (_hasForbiddenDmlKeywords(tokens, skip: 3)) {
      throw StateError('Subqueries not allowed in AgentoolsSqlSession DELETE');
    }
    final tableName = _unquoteIdent(tokens[2].text);
    if (!_isTenantTable(tableName)) {
      return (sql: sql, params: params);
    }
    var depth = 0;
    var whereTokIdx = -1;
    var returningTokIdx = -1;
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.text == '(') depth++;
      if (t.text == ')') depth--;
      if (depth == 0 && t.isKeyword) {
        final u = t.text.toUpperCase();
        if (u == 'WHERE' && whereTokIdx < 0) whereTokIdx = i;
        if (u == 'RETURNING' && returningTokIdx < 0) returningTokIdx = i;
      }
    }
    final insertPos = whereTokIdx >= 0
        ? tokens[whereTokIdx].end
        : returningTokIdx >= 0
        ? tokens[returningTokIdx].start
        : sql.length;
    final priorParams = tokens
        .where((t) => t.isParam && t.start < insertPos)
        .length;
    final outParams = List<Object?>.of(params)
      ..insert(priorParams, orgId.value.toString());
    final tail = returningTokIdx >= 0
        ? ' ${sql.substring(tokens[returningTokIdx].start)}'
        : '';
    final updateBody = sql
        .substring(
          insertPos,
          returningTokIdx >= 0 ? tokens[returningTokIdx].start : sql.length,
        )
        .trim();
    final outSql = whereTokIdx >= 0
        ? '${sql.substring(0, insertPos)} (org_id = ? AND ($updateBody))$tail'
        : '${sql.substring(0, insertPos).trimRight()} WHERE org_id = ?$tail';
    return (sql: outSql, params: outParams);
  }

  /// Canonical step 1 lock in TX2: acquires period lock for
  /// `(orgId, scopeKey)` and verifies `fin_period_lock` (and `fin_period_close`
  /// when applicable) is open.
  Future<void> acquirePeriodLock(
    String scopeKey, {
    String bookCode = 'RSBU',
  }) async {
    final orgStr = orgId.value.toString();
    if (isPostgres) {
      await _db
          .customSelect(
            r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
            variables: [
              Variable<int>(fnv1a32('agt_period')),
              Variable<int>(fnv1a32('$orgStr\x1f$scopeKey')),
            ],
          )
          .get();
    } else if (_db._catalog.containsKey('core_organization')) {
      await _db.customStatement(
        'UPDATE core_organization SET period_locked_until = '
        'period_locked_until WHERE id = ?',
        [orgStr],
      );
    }

    if (_db._catalog.containsKey('fin_period_lock')) {
      final rows = await query(
        isPostgres
            ? 'SELECT lock_status FROM fin_period_lock '
                  r'WHERE org_id = $1 AND book_code = $2 AND period_id = $3 '
                  'FOR SHARE'
            : 'SELECT lock_status FROM fin_period_lock '
                  'WHERE org_id = ? AND book_code = ? AND period_id = ?',
        [orgStr, bookCode, scopeKey],
      );
      if (rows.isNotEmpty) {
        final status = rows.single['lock_status'] as String?;
        if (status != null && status != 'OPEN') {
          // Host contract throws PeriodClosedFailure when closed.
          // ignore: only_throw_errors
          throw PeriodClosedFailure(
            message:
                'ERR_PERIOD_CLOSED: book $bookCode period $scopeKey is $status',
            period: scopeKey,
          );
        }
      }
    }
    if (_db._catalog.containsKey('fin_period_close') &&
        RegExp(r'^\d{4}-\d{2}').hasMatch(scopeKey)) {
      final closes = await query(
        isPostgres
            ? 'SELECT id, kind, period_end, reopened_by_id '
                  'FROM fin_period_close '
                  r'WHERE org_id = $1 FOR SHARE'
            : 'SELECT id, kind, period_end, reopened_by_id '
                  'FROM fin_period_close WHERE org_id = ?',
        [orgStr],
      );
      if (closes.isNotEmpty) {
        final reopenedIds = <String>{
          for (final row in closes)
            if (row['reopened_by_id'] is String)
              row['reopened_by_id']! as String,
        };
        final dayKey = scopeKey.length == 7 ? '$scopeKey-01' : scopeKey;
        for (final row in closes) {
          if (row['reopened_by_id'] != null) continue;
          final closeId = row['id'] as String?;
          if (closeId != null && reopenedIds.contains(closeId)) continue;
          final periodEnd = row['period_end'] as String?;
          if (periodEnd != null && dayKey.compareTo(periodEnd) <= 0) {
            // Host contract throws PeriodClosedFailure when period is closed.
            // ignore: only_throw_errors
            throw PeriodClosedFailure(
              message: 'ERR_PERIOD_CLOSED: period $scopeKey is closed',
              period: scopeKey,
            );
          }
        }
      }
    }
  }

  /// Canonical step 2 lock in TX2: verifies `plg_module_epoch` is not
  /// kill-switched and matches [expectedEpoch] (when table exists).
  Future<int> checkAndLockModuleEpoch(
    String moduleId, {
    int? expectedEpoch,
  }) async {
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      if (expectedEpoch != null && expectedEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: moduleId,
          expectedEpoch: expectedEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'plg_module_epoch table not installed',
        );
      }
      return 0;
    }
    final orgStr = orgId.value.toString();
    final rows = await query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2 FOR UPDATE'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgStr, moduleId],
    );
    if (rows.isEmpty) {
      if (expectedEpoch != null && expectedEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: moduleId,
          expectedEpoch: expectedEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'module epoch row absent',
        );
      }
      return 0;
    }
    final row = rows.single;
    final actual = (row['epoch'] as int?) ?? 0;
    final rawKill = row['kill_switched'];
    final killSwitched = rawKill == true || rawKill == 1;
    final reason = row['reason'] as String?;
    if (killSwitched || (expectedEpoch != null && actual != expectedEpoch)) {
      throw ModuleEpochFenceException(
        moduleId: moduleId,
        expectedEpoch: expectedEpoch ?? actual,
        actualEpoch: actual,
        killSwitched: killSwitched,
        reason: reason,
      );
    }
    return actual;
  }

  /// Locks and verifies a durable auth/policy/engagement epoch fence inside
  /// `agt_epoch_fences` (when composed).
  Future<int> checkAndLockAuthEpoch({
    required String fenceKind,
    required String scopeId,
    required int expectedEpoch,
  }) async {
    if (!_db._catalog.containsKey('agt_epoch_fences')) {
      if (expectedEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: '$fenceKind:$scopeId',
          expectedEpoch: expectedEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'agt_epoch_fences table not installed',
        );
      }
      return 0;
    }
    final orgStr = orgId.value.toString();
    final rows = await query(
      isPostgres
          ? 'SELECT epoch FROM agt_epoch_fences '
                r'WHERE org_id = $1 AND fence_kind = $2 AND scope_id = $3 '
                'FOR SHARE'
          : 'SELECT epoch FROM agt_epoch_fences '
                'WHERE org_id = ? AND fence_kind = ? AND scope_id = ?',
      [orgStr, fenceKind, scopeId],
    );
    final actual = rows.isEmpty ? 0 : ((rows.single['epoch'] as int?) ?? 0);
    if (actual != expectedEpoch) {
      throw ModuleEpochFenceException(
        moduleId: '$fenceKind:$scopeId',
        expectedEpoch: expectedEpoch,
        actualEpoch: actual,
        killSwitched: false,
        reason: 'stale_${fenceKind}_epoch',
      );
    }
    return actual;
  }

  /// Verifies both `('policy', 'org')` and `('engagement', engagementId)`
  /// epoch fences in a single SQL roundtrip when `agt_epoch_fences` exists.
  Future<void> checkAndLockPolicyAndEngagement({
    required int expectedPolicyEpoch,
    required String engagementId,
    required int expectedEngagementEpoch,
  }) async {
    if (!_db._catalog.containsKey('agt_epoch_fences')) {
      if (expectedPolicyEpoch != 0 || expectedEngagementEpoch != 0) {
        throw ModuleEpochFenceException(
          moduleId: 'policy:org',
          expectedEpoch: expectedPolicyEpoch != 0
              ? expectedPolicyEpoch
              : expectedEngagementEpoch,
          actualEpoch: 0,
          killSwitched: false,
          reason: 'agt_epoch_fences table not installed',
        );
      }
      return;
    }
    final orgStr = orgId.value.toString();
    final rows = await query(
      isPostgres
          ? 'SELECT fence_kind, scope_id, epoch FROM agt_epoch_fences '
                r'WHERE org_id = $1 AND '
                r"((fence_kind = 'policy' AND scope_id = 'org') OR "
                r"(fence_kind = 'engagement' AND scope_id = $2)) FOR SHARE"
          : 'SELECT fence_kind, scope_id, epoch FROM agt_epoch_fences '
                'WHERE org_id = ? AND '
                "((fence_kind = 'policy' AND scope_id = 'org') OR "
                "(fence_kind = 'engagement' AND scope_id = ?))",
      [orgStr, engagementId],
    );
    var actualPolicy = 0;
    var actualEngagement = 0;
    for (final r in rows) {
      final kind = r['fence_kind'] as String?;
      final epoch = (r['epoch'] as int?) ?? 0;
      if (kind == 'policy') actualPolicy = epoch;
      if (kind == 'engagement') actualEngagement = epoch;
    }
    if (actualPolicy != expectedPolicyEpoch) {
      throw ModuleEpochFenceException(
        moduleId: 'policy:org',
        expectedEpoch: expectedPolicyEpoch,
        actualEpoch: actualPolicy,
        killSwitched: false,
        reason: 'stale_policy_epoch',
      );
    }
    if (actualEngagement != expectedEngagementEpoch) {
      throw ModuleEpochFenceException(
        moduleId: 'engagement:$engagementId',
        expectedEpoch: expectedEngagementEpoch,
        actualEpoch: actualEngagement,
        killSwitched: false,
        reason: 'stale_engagement_epoch',
      );
    }
  }

  /// Looks up an existing `cmd_receipt` row for `(orgId, commandKey,
  /// idempotencyKey)` when `cmd_receipt` is composed.
  Future<Map<String, Object?>?> findCommandReceipt({
    required String commandKey,
    required String idempotencyKey,
  }) async {
    if (!_db._catalog.containsKey('cmd_receipt')) return null;
    final orgStr = orgId.value.toString();
    final rows = await query(
      isPostgres
          ? 'SELECT id, fingerprint, state, result FROM cmd_receipt '
                r'WHERE org_id = $1 AND command_key = $2 '
                r'AND idempotency_key = $3'
          : 'SELECT id, fingerprint, state, result FROM cmd_receipt '
                'WHERE org_id = ? AND command_key = ? AND idempotency_key = ?',
      [orgStr, commandKey, idempotencyKey],
    );
    return rows.isEmpty ? null : rows.single;
  }

  /// Records a durable command completion receipt when `cmd_receipt` is
  /// composed. Fails on conflicting receipt instead of silently ignoring.
  Future<void> recordCommandReceipt({
    required String commandId,
    required String commandKey,
    required String idempotencyKey,
    required String fingerprint,
    required String resultJson,
    required int createdAt,
  }) async {
    if (!_db._catalog.containsKey('cmd_receipt')) return;
    final orgStr = orgId.value.toString();
    if (isPostgres) {
      await execute(
        'INSERT INTO cmd_receipt '
        '(id, org_id, created_at, command_key, idempotency_key, fingerprint, '
        'receipt_version, state, result) '
        r'VALUES ($1, $2, $3, $4, $5, $6, 1, $7, $8)',
        [
          commandId,
          orgStr,
          createdAt,
          commandKey,
          idempotencyKey,
          fingerprint,
          'completed',
          resultJson,
        ],
      );
    } else {
      await execute(
        'INSERT INTO cmd_receipt '
        '(id, org_id, created_at, command_key, idempotency_key, fingerprint, '
        'receipt_version, state, result) '
        'VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)',
        [
          commandId,
          orgStr,
          createdAt,
          commandKey,
          idempotencyKey,
          fingerprint,
          'completed',
          resultJson,
        ],
      );
    }
  }
}

/// Scoped tenant persistence capability consumed by `axioma_agentools` and
/// `KillSwitchSnapshot` without exposing Drift outside `axioma_data`.
final class AgentoolsStorage implements PluginEpochPort {
  AgentoolsStorage._(this._access);

  final OrgDataAccess _access;

  StorageDatabase get _db => _access.database._db;

  /// Bound organization id.
  OrgId get orgId => _access.orgId;

  /// True when backed by PostgreSQL.
  bool get isPostgres => _db.executor.dialect == SqlDialect.postgres;

  /// Executes [body] inside an immediate transaction with PostgreSQL RLS
  /// session context (`bindOrg`) or SQLite write reservation.
  Future<T> runImmediateTransaction<T>(
    Future<T> Function(AgentoolsSqlSession session) body,
  ) => _access.transaction(() async {
    if (isPostgres) {
      await _db
          .customSelect(
            r'SELECT pg_advisory_xact_lock($1::int4, $2::int4)',
            variables: [
              Variable<int>(fnv1a32('agt')),
              Variable<int>(fnv1a32(orgId.value.toString())),
            ],
          )
          .get();
    } else {
      if (_db._catalog.containsKey('core_organization')) {
        await _db.customStatement(
          'UPDATE core_organization '
          'SET period_locked_until = period_locked_until WHERE id = ?',
          [orgId.value.toString()],
        );
      } else if (_db._catalog.containsKey('agt_events')) {
        await _db.customStatement(
          'UPDATE agt_events SET id = id WHERE 0 = 1',
        );
      }
    }
    return body(AgentoolsSqlSession._(_db, orgId));
  });

  /// Reads current epoch for `(fenceKind, scopeId)` in `agt_epoch_fences`.
  Future<int> readAuthEpoch({
    required String fenceKind,
    required String scopeId,
  }) => runImmediateTransaction((tx) async {
    if (!_db._catalog.containsKey('agt_epoch_fences')) return 0;
    final orgStr = orgId.value.toString();
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch FROM agt_epoch_fences '
                r'WHERE org_id = $1 AND fence_kind = $2 AND scope_id = $3'
          : 'SELECT epoch FROM agt_epoch_fences '
                'WHERE org_id = ? AND fence_kind = ? AND scope_id = ?',
      [orgStr, fenceKind, scopeId],
    );
    return rows.isEmpty ? 0 : ((rows.single['epoch'] as int?) ?? 0);
  });

  /// Atomically increments `(fenceKind, scopeId)` in `agt_epoch_fences`.
  Future<int> bumpAuthEpoch({
    required String fenceKind,
    required String scopeId,
  }) => runImmediateTransaction((tx) async {
    if (!_db._catalog.containsKey('agt_epoch_fences')) return 1;
    final orgStr = orgId.value.toString();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = UuidV7UlidGenerator(const SystemClock()).next().toString();
    if (isPostgres) {
      await tx.execute(
        'INSERT INTO agt_epoch_fences '
        '(id, org_id, fence_kind, scope_id, epoch, updated_at) '
        r'VALUES ($1, $2, $3, $4, 1, $5) '
        'ON CONFLICT (org_id, fence_kind, scope_id) DO UPDATE SET '
        'epoch = agt_epoch_fences.epoch + 1, '
        'updated_at = EXCLUDED.updated_at',
        [id, orgStr, fenceKind, scopeId, now],
      );
    } else {
      await tx.execute(
        'INSERT INTO agt_epoch_fences '
        '(id, org_id, fence_kind, scope_id, epoch, updated_at) '
        'VALUES (?, ?, ?, ?, 1, ?) '
        'ON CONFLICT (org_id, fence_kind, scope_id) DO UPDATE SET '
        'epoch = agt_epoch_fences.epoch + 1, '
        'updated_at = excluded.updated_at',
        [id, orgStr, fenceKind, scopeId, now],
      );
    }
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch FROM agt_epoch_fences '
                r'WHERE org_id = $1 AND fence_kind = $2 AND scope_id = $3'
          : 'SELECT epoch FROM agt_epoch_fences '
                'WHERE org_id = ? AND fence_kind = ? AND scope_id = ?',
      [orgStr, fenceKind, scopeId],
    );
    return (rows.single['epoch'] as int?) ?? 1;
  });

  @override
  Future<PluginEpochRecord> readEpoch({
    required String orgId,
    required String moduleId,
  }) => _runForOrg(orgId, (tx) async {
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 0,
        killSwitched: false,
      );
    }
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgId, moduleId],
    );
    if (rows.isEmpty) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 0,
        killSwitched: false,
      );
    }
    final row = rows.single;
    final rawKill = row['kill_switched'];
    return PluginEpochRecord(
      orgId: orgId,
      moduleId: moduleId,
      epoch: (row['epoch'] as int?) ?? 0,
      killSwitched: rawKill == true || rawKill == 1,
      reason: row['reason'] as String?,
    );
  });

  @override
  Future<PluginEpochRecord> bumpEpoch({
    required String orgId,
    required String moduleId,
    bool killSwitched = false,
    String? reason,
  }) => _runForOrg(orgId, (tx) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = UuidV7UlidGenerator(const SystemClock()).next().toString();
    if (!_db._catalog.containsKey('plg_module_epoch')) {
      return PluginEpochRecord(
        orgId: orgId,
        moduleId: moduleId,
        epoch: 1,
        killSwitched: killSwitched,
        reason: reason,
      );
    }
    if (isPostgres) {
      await tx.execute(
        'INSERT INTO plg_module_epoch '
        '(id, org_id, module_id, epoch, kill_switched, reason, updated_at, '
        'created_at) '
        r'VALUES ($1, $2, $3, 1, $4, $5, $6, $7) '
        'ON CONFLICT (org_id, module_id) DO UPDATE SET '
        'epoch = plg_module_epoch.epoch + 1, '
        'kill_switched = EXCLUDED.kill_switched OR '
        'plg_module_epoch.kill_switched, '
        'reason = COALESCE(EXCLUDED.reason, plg_module_epoch.reason), '
        'updated_at = EXCLUDED.updated_at',
        [id, orgId, moduleId, killSwitched, reason, now, now],
      );
    } else {
      await tx.execute(
        'INSERT INTO plg_module_epoch '
        '(id, org_id, module_id, epoch, kill_switched, reason, updated_at, '
        'created_at) '
        'VALUES (?, ?, ?, 1, ?, ?, ?, ?) '
        'ON CONFLICT (org_id, module_id) DO UPDATE SET '
        'epoch = plg_module_epoch.epoch + 1, '
        'kill_switched = CASE WHEN excluded.kill_switched != 0 '
        'THEN 1 ELSE plg_module_epoch.kill_switched END, '
        'reason = COALESCE(excluded.reason, plg_module_epoch.reason), '
        'updated_at = excluded.updated_at',
        [id, orgId, moduleId, if (killSwitched) 1 else 0, reason, now, now],
      );
    }
    final rows = await tx.query(
      isPostgres
          ? 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                r'WHERE org_id = $1 AND module_id = $2'
          : 'SELECT epoch, kill_switched, reason FROM plg_module_epoch '
                'WHERE org_id = ? AND module_id = ?',
      [orgId, moduleId],
    );
    final row = rows.single;
    final rawKill = row['kill_switched'];
    return PluginEpochRecord(
      orgId: orgId,
      moduleId: moduleId,
      epoch: (row['epoch'] as int?) ?? 1,
      killSwitched: rawKill == true || rawKill == 1,
      reason: row['reason'] as String?,
    );
  });

  static bool _isExternalRequestInDoubt(String? rawJson, Object? sentFlag) {
    if (sentFlag == true || sentFlag == 1) return true;
    if (rawJson == null || rawJson.isEmpty) return false;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, Object?>) {
        return decoded['externalRequestSent'] == true ||
            decoded['external_request_sent'] == true ||
            decoded['inDoubt'] == true;
      }
    } on FormatException {
      // Ignore malformed state JSON and keep conservative parkState.
    }
    return false;
  }

  @override
  Future<int> parkJobs({
    required String orgId,
    required String moduleId,
    required String parkState,
  }) => _runForOrg(orgId, (tx) async {
    var parked = 0;
    if (_db._catalog.containsKey('agt_scenario_runs')) {
      final columns =
          _db._catalog['agt_scenario_runs']!.definition.columns;
      final hasSentCol = columns.any(
        (SchemaColumn c) => c.name == 'external_request_sent',
      );
      final selectCols = hasSentCol
          ? 'id, state_json, external_request_sent'
          : 'id, state_json';
      final rows = await tx.query(
        isPostgres
            ? 'SELECT $selectCols FROM agt_scenario_runs '
                  r'WHERE org_id = $1 AND module_id = $2 '
                  "AND status IN ('queued', 'running', 'leased')"
            : 'SELECT $selectCols FROM agt_scenario_runs '
                  'WHERE org_id = ? AND module_id = ? '
                  "AND status IN ('queued', 'running', 'leased')",
        [orgId, moduleId],
      );
      for (final row in rows) {
        final inDoubt = _isExternalRequestInDoubt(
          row['state_json'] as String?,
          hasSentCol ? row['external_request_sent'] : null,
        );
        final targetState = inDoubt ? 'PARKED_IN_DOUBT' : parkState;
        parked += await tx.execute(
          isPostgres
              ? r'UPDATE agt_scenario_runs SET status = $1 '
                    r'WHERE org_id = $2 AND id = $3'
              : 'UPDATE agt_scenario_runs SET status = ? '
                    'WHERE org_id = ? AND id = ?',
          [targetState, orgId, row['id']],
        );
      }
    }
    if (_db._catalog.containsKey('job_queue')) {
      final rows = await tx.query(
        isPostgres
            ? 'SELECT id, payload FROM job_queue '
                  r'WHERE org_id = $1 '
                  "AND status IN ('pending', 'queued', 'leased') "
                  r'AND payload LIKE $2'
            : 'SELECT id, payload FROM job_queue '
                  'WHERE org_id = ? '
                  "AND status IN ('pending', 'queued', 'leased') "
                  'AND payload LIKE ?',
        [orgId, '%$moduleId%'],
      );
      for (final row in rows) {
        final inDoubt = _isExternalRequestInDoubt(
          row['payload'] as String?,
          null,
        );
        final targetState = inDoubt ? 'PARKED_IN_DOUBT' : parkState;
        parked += await tx.execute(
          isPostgres
              ? r'UPDATE job_queue SET status = $1 '
                    r'WHERE org_id = $2 AND id = $3'
              : 'UPDATE job_queue SET status = ? '
                    'WHERE org_id = ? AND id = ?',
          [targetState, orgId, row['id']],
        );
      }
    }
    return parked;
  });

  Future<T> _runForOrg<T>(
    String requestedOrgId,
    Future<T> Function(AgentoolsSqlSession tx) action,
  ) {
    if (requestedOrgId != orgId.value.toString()) {
      throw ArgumentError('AgentoolsStorage org mismatch: $requestedOrgId');
    }
    return runImmediateTransaction(action);
  }
}
