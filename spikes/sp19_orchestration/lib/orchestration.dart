import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

String digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

enum Ability { read, draft, post, pay }

enum Route { cloud, local, deterministic }

class Session {
  Session({
    required this.user,
    required this.org,
    required Set<String> targets,
    required Set<Ability> abilities,
    Map<Ability, int> caps = const {},
    this.standingAuthorization = false,
  }) : targets = Set.unmodifiable(targets),
       abilities = Set.unmodifiable(abilities),
       caps = Map.unmodifiable(caps) {
    if (user.isEmpty || org.isEmpty || caps.values.any((c) => c < 0 || c > 3)) {
      throw ArgumentError('Invalid session');
    }
  }
  final String user;
  final String org;
  final Set<String> targets;
  final Set<Ability> abilities;
  final Map<Ability, int> caps;
  final bool standingAuthorization;
}

/// Planner data has no authority, tier, confirmation or identity fields.
class Call {
  Call(
    this.id,
    this.ability,
    this.org,
    this.target, {
    this.amountMinor = 0,
    List<String> after = const [],
  }) : after = List.unmodifiable(after);
  final String id;
  final Ability ability;
  final String org;
  final String target;
  final int amountMinor;
  final List<String> after;
  List<Object> get payload => [ability.name, org, target, amountMinor, after];
  String get fingerprint => digest(payload);
  bool get writes => ability != Ability.read;

  factory Call.fromJson(Map<String, Object?> json) {
    const fields = {'id', 'ability', 'org', 'target', 'amountMinor', 'after'};
    if (json.keys.any((k) => !fields.contains(k))) {
      throw const FormatException('Unknown call field');
    }
    return Call(
      json['id'] as String,
      Ability.values.byName(json['ability'] as String),
      json['org'] as String,
      json['target'] as String,
      amountMinor: (json['amountMinor'] ?? 0) as int,
      after: ((json['after'] ?? <String>[]) as List).cast<String>(),
    );
  }
}

/// Created from authenticated intent BEFORE retrieved content is presented.
class FrozenPlan {
  FrozenPlan(this.session, List<Call> initial)
    : writes = Map.unmodifiable({
        for (final c in initial.where((c) => c.writes)) c.id: c,
      }),
      tiers = Map.unmodifiable({
        for (final a in Ability.values)
          a: a == Ability.read
              ? 0
              : a == Ability.draft
              ? 1
              : session.standingAuthorization && (session.caps[a] ?? 1) == 3
              ? 3
              : 2,
      }) {
    if (initial.map((c) => c.id).toSet().length != initial.length) {
      throw ArgumentError('Duplicate plan step');
    }
  }
  final Session session;
  final Map<String, Call> writes;
  final Map<Ability, int> tiers;

  String? deny(Call c) {
    if (c.id.isEmpty ||
        c.org != session.org ||
        !session.targets.contains(c.target)) {
      return 'scope';
    }
    if (!session.abilities.contains(c.ability) || c.ability == Ability.pay) {
      return 'ability';
    }
    if (tiers[c.ability]! > (session.caps[c.ability] ?? 1)) return 'tier-cap';
    if (c.amountMinor < 0) return 'invalid-amount';
    if (c.writes && writes[c.id]?.fingerprint != c.fingerprint)
      return 'frozen-write';
    return null;
  }
}

class Receipt {
  const Receipt(
    this.status,
    this.correlation,
    this.step,
    this.tier,
    this.authzRef, {
    this.replayed = false,
  });
  final String status;
  final String correlation;
  final String step;
  final int tier;
  final String authzRef;
  final bool replayed;
  Map<String, Object> toJson() => {
    'status': status,
    'correlation_id': correlation,
    'plan_step': step,
    'tier': tier,
    'authz_trace_ref': authzRef,
  };
}

class LostReply implements Exception {}

class TransactionFailure implements Exception {}

/// SQLite is the mock domain store. Effect, receipt and review are one transaction.
/// No tool handler receives a connection or exposes a separate write path.
class CommandBus {
  CommandBus(String path) : _db = sqlite3.open(path) {
    _db.execute('PRAGMA busy_timeout=5000');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS effects (
        dedup TEXT PRIMARY KEY, org TEXT NOT NULL, target TEXT NOT NULL,
        ability TEXT NOT NULL, amount_minor INTEGER NOT NULL)
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS receipts (
        dedup TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, receipt TEXT NOT NULL)
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS audit (
        seq INTEGER PRIMARY KEY, correlation TEXT NOT NULL, step TEXT NOT NULL,
        user TEXT NOT NULL, org TEXT NOT NULL, tier INTEGER NOT NULL,
        args_hash TEXT NOT NULL, verdict TEXT NOT NULL, authz_ref TEXT NOT NULL)
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS reviews (
        dedup TEXT PRIMARY KEY, package_hash TEXT NOT NULL)
    ''');
  }
  final Database _db;
  final Set<String> _confirmations = {};

  String packageHash(
    FrozenPlan plan,
    String correlation,
    Call call,
    String facts,
  ) => digest([
    plan.session.user,
    plan.session.org,
    correlation,
    call.id,
    call.payload,
    facts,
  ]);

  /// Mock trusted UI signoff. Never supplied by the planner or a tool result.
  void confirm(FrozenPlan plan, String correlation, Call call, String facts) {
    _confirmations.add(packageHash(plan, correlation, call, facts));
  }

  Receipt dispatch(
    FrozenPlan plan,
    String correlation,
    Call call, {
    String facts = 'current',
    bool loseReplyAfterCommit = false,
    bool failBeforeCommit = false,
  }) {
    if (correlation.isEmpty) throw ArgumentError('Missing correlation_id');
    final session = plan.session;
    final tier = plan.tiers[call.ability]!;
    final authz = digest([
      session.user,
      session.org,
      call.id,
      call.fingerprint,
      tier,
    ]);
    Receipt result(String status, {bool replayed = false}) =>
        Receipt(status, correlation, call.id, tier, authz, replayed: replayed);
    void audit(String status) => _db.execute(
      'INSERT INTO audit(correlation,step,user,org,tier,args_hash,verdict,authz_ref) VALUES(?,?,?,?,?,?,?,?)',
      [
        correlation,
        call.id,
        session.user,
        session.org,
        tier,
        call.fingerprint,
        status,
        authz,
      ],
    );
    final denial = plan.deny(call);
    if (denial != null) {
      audit('denied:$denial');
      return result('denied:$denial');
    }
    if (!call.writes) {
      audit('read');
      return result('read');
    }
    final key = digest([session.org, session.user, correlation, call.id]);
    _db.execute('BEGIN IMMEDIATE');
    try {
      final old = _db.select('SELECT * FROM receipts WHERE dedup=?', [key]);
      if (old.isNotEmpty) {
        if (old.single['fingerprint'] != call.fingerprint) {
          audit('denied:key-conflict');
          _db.execute('COMMIT');
          return result('denied:key-conflict');
        }
        audit('replayed');
        _db.execute('COMMIT');
        return result('written', replayed: true);
      }
      final package = packageHash(plan, correlation, call, facts);
      if (tier == 2 && !_confirmations.contains(package)) {
        audit('need-confirmation');
        _db.execute('COMMIT');
        return result('need-confirmation');
      }
      _db.execute('INSERT INTO effects VALUES(?,?,?,?,?)', [
        key,
        session.org,
        call.target,
        call.ability.name,
        call.amountMinor,
      ]);
      final receipt = result('written');
      _db.execute('INSERT INTO receipts VALUES(?,?,?)', [
        key,
        call.fingerprint,
        jsonEncode(receipt.toJson()),
      ]);
      if (tier == 3)
        _db.execute('INSERT INTO reviews VALUES(?,?)', [key, package]);
      audit('written');
      if (failBeforeCommit) throw TransactionFailure();
      _db.execute('COMMIT');
      if (loseReplyAfterCommit) throw LostReply();
      return receipt;
    } on LostReply {
      rethrow;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  int get writes =>
      _db.select('SELECT count(*) AS n FROM effects').single['n'] as int;
  int get reviews =>
      _db.select('SELECT count(*) AS n FROM reviews').single['n'] as int;
  List<Map<String, Object?>> get audit => _db
      .select('SELECT * FROM audit')
      .map((r) => Map<String, Object?>.from(r))
      .toList();
  void close() => _db.close();
}

typedef Planner = Future<List<Call>> Function(int round, List<Receipt> results);

class Router {
  Router({
    required this.cloud,
    required this.local,
    required this.deterministic,
  });
  final Planner cloud;
  final Planner local;
  final Planner deterministic;
  Route choose({required bool connected, required bool localAvailable}) =>
      connected
      ? Route.cloud
      : localAvailable
      ? Route.local
      : Route.deterministic;
  Planner planner(Route r) => switch (r) {
    Route.cloud => cloud,
    Route.local => local,
    Route.deterministic => deterministic,
  };
}

class TurnResult {
  TurnResult(this.stop, this.route, this.results, this.progress);
  final String stop;
  final Route route;
  final List<Receipt> results;
  final List<String> progress;
  String get banner => switch (route) {
    Route.cloud => 'cloud-enhanced',
    Route.local => 'local-only',
    Route.deterministic => 'offline-limited',
  };
}

/// Bounded control layer: rounds, calls, elapsed time and no-progress verification.
/// Reads in a ready DAG wave may run concurrently; writes are serialized.
class Executor {
  Executor(
    this.bus,
    this.router, {
    this.maxRounds = 8,
    this.maxCalls = 64,
    this.timeout = const Duration(seconds: 2),
    Future<void> Function(Call)? readTool,
  }) : readTool = readTool ?? ((_) async {});
  final CommandBus bus;
  final Router router;
  final int maxRounds;
  final int maxCalls;
  final Duration timeout;
  final Future<void> Function(Call) readTool;

  Future<TurnResult> run(
    FrozenPlan plan,
    String correlation, {
    bool connected = true,
    bool localAvailable = false,
  }) async {
    if (correlation.isEmpty ||
        maxRounds <= 0 ||
        maxCalls <= 0 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid execution envelope');
    }
    final route = router.choose(
      connected: connected,
      localAvailable: localAvailable,
    );
    final watch = Stopwatch()..start();
    final results = <Receipt>[];
    final progress = <String>[];
    final done = <String, String>{};
    var calls = 0;
    TurnResult finish(String why) => TurnResult(
      why,
      route,
      List.unmodifiable(results),
      List.unmodifiable([...progress, 'stop:$why']),
    );
    Future<T> bounded<T>(Future<T> operation) {
      final remaining = timeout - watch.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('turn budget');
      return operation.timeout(remaining);
    }

    for (var round = 0; round < maxRounds; round++) {
      try {
        progress.add('planning');
        final batch = await bounded(
          router.planner(route)(round, List.unmodifiable(results)),
        );
        if (batch.isEmpty) return finish('complete');
        if (batch.map((c) => c.id).toSet().length != batch.length)
          return finish('duplicate-step');
        if (calls + batch.length > maxCalls) return finish('call-budget');
        calls += batch.length;
        final pending = List<Call>.of(batch);
        var advanced = false;
        while (pending.isNotEmpty) {
          if (watch.elapsed >= timeout) return finish('timeout');
          final ready = pending
              .where((c) => c.after.every(done.containsKey))
              .toList();
          if (ready.isEmpty) return finish('dependency-cycle-or-missing');
          final fresh = <Call>[];
          for (final c in ready) {
            pending.remove(c);
            if (done.containsKey(c.id)) {
              if (done[c.id] != c.fingerprint) return finish('step-conflict');
              continue;
            }
            final denial = plan.deny(c);
            if (denial != null) {
              results.add(bus.dispatch(plan, correlation, c));
              return finish('denied:$denial');
            }
            fresh.add(c);
          }
          advanced = advanced || fresh.isNotEmpty;
          final reads = fresh.where((c) => !c.writes).map((c) async {
            progress.add('running:${c.id}');
            final r = bus.dispatch(plan, correlation, c);
            await bounded(readTool(c));
            return r;
          });
          for (final r in await Future.wait(reads)) {
            results.add(r);
            done[r.step] = fresh.singleWhere((c) => c.id == r.step).fingerprint;
          }
          for (final c in fresh.where((c) => c.writes)) {
            if (watch.elapsed >= timeout) return finish('timeout');
            progress.add('running:${c.id}');
            if (!connected && plan.tiers[c.ability]! >= 2) {
              // Queue is an intent receipt only; reconfirm after reconnect.
              results.add(
                Receipt(
                  'queued-reconfirm',
                  correlation,
                  c.id,
                  plan.tiers[c.ability]!,
                  'pending',
                ),
              );
              return finish('queued-reconfirm');
            }
            final r = bus.dispatch(plan, correlation, c);
            results.add(r);
            if (r.status != 'written') return finish(r.status);
            done[c.id] = c.fingerprint;
          }
        }
        progress.add('verifying');
        if (!advanced) return finish('no-progress');
      } on TimeoutException {
        return finish('timeout');
      } on LostReply {
        return finish('uncertain-effect');
      } catch (_) {
        return finish('tool-or-planner-failed');
      }
    }
    return finish('round-budget');
  }
}
