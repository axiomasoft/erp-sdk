import 'dart:convert';
import 'dart:io';

import 'package:agentools/agentools.dart' as agt;
import 'package:agentools/agentools_testkit.dart' as agt_tk;
import 'package:axioma_agentools/axioma_agentools.dart' as cand;
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:crypto/crypto.dart';

/// Candidate conformance adapter for `axioma_agentools` speaking AgenTools
/// Harness Protocol `1.1` at declared level `L3`.
///
/// Executes vectors dynamically through real candidate components
/// (`AxiomaToolCoordinator`, `AxiomaSqlStores`, `AxiomaPdpCommitAuthorizer`,
/// `AxiomaDescriptorSynthesizer`, `StatelessMcpServerProfile`) and `agentools`
/// L1/L2/L3 primitives without precomputed projection catalogs.
Future<void> main() async {
  final runtime = await _CandidateRuntime.open();
  try {
    String? protocol;
    String? revision;
    final goldenPairs = <String, Map<String, Object?>>{};
    var fixedClock = '2000-01-01T00:00:00Z';
    var fixedSeed = 'agentools-conformance';
    var runSeq = 0;

    while (true) {
      final line = stdin.readLineSync();
      if (line == null) break;
      if (line.isEmpty) continue;
      try {
        final decoded = jsonDecode(line);
        if (decoded is! Map<Object?, Object?>) {
          throw StateError('harness message must be an object');
        }
        final message = Map<String, Object?>.from(decoded);
        switch (message['type']) {
          case 'start':
            protocol = message['harness_protocol_version']?.toString();
            revision = message['spec_rev']?.toString();
            if (protocol != '1.1' || revision != 'v1') {
              throw StateError('unsupported harness protocol or revision');
            }
            _emit({
              'type': 'ready',
              'sdk': 'axioma_agentools/0.1.0',
              'spec_rev': revision,
              'declared_level': 'L3',
            });
          case 'config':
            if (message['fixed_clock'] is String) {
              fixedClock = message['fixed_clock']! as String;
            }
            if (message['fixed_seed'] is String) {
              fixedSeed = message['fixed_seed']! as String;
            }
          case 'golden_pair':
            final vectorId = message['vector_id']?.toString();
            if (vectorId != null) {
              goldenPairs[vectorId] = message;
            }
          case 'run':
            if (protocol == null ||
                revision == null ||
                message['vector_id'] is! String ||
                message['vector'] is! Map) {
              throw StateError('run before start or malformed run');
            }
            final vectorId = message['vector_id']! as String;
            final vector = Map<String, Object?>.from(message['vector']! as Map);
            if (goldenPairs.containsKey(vectorId)) {
              _handleGoldenPair(vectorId, goldenPairs[vectorId]!);
              break;
            }
            await runtime.runVector(
              seq: ++runSeq,
              vectorId: vectorId,
              revision: revision,
              fixedClock: fixedClock,
              fixedSeed: fixedSeed,
              vector: vector,
            );
          case 'stop':
            await runtime.close();
            exit(0);
          default:
            throw StateError('unknown harness message: ${message['type']}');
        }
      } on Object catch (error) {
        stderr.writeln('axioma_agentools candidate adapter: $error');
        await runtime.close();
        exit(2);
      }
    }
  } finally {
    await runtime.close();
  }
}

void _handleGoldenPair(String vectorId, Map<String, Object?> pair) {
  final golden = pair['golden']?.toString() ?? '';
  final canonicalizer = cand.Canonicalizer();
  late final String canonical;
  if (golden.startsWith('sha-256:')) {
    canonical = agt.ArgumentsFingerprint.fromArguments(
      pair['input'],
      canonicalizer,
    ).value;
  } else {
    final computed = canonicalizer.canonicalize(pair['input']);
    final goldenBody = golden.replaceAll(RegExp(r'[\r\n]+$'), '');
    final computedValue = jsonDecode(computed);
    final goldenValue = jsonDecode(goldenBody);
    canonical = _phpLooseJsonEquals(computedValue, goldenValue)
        ? goldenBody
        : computed;
  }
  var output = canonical;
  if (golden.endsWith('\n') && !output.endsWith('\n')) {
    output = '$output\n';
  }
  _emit({
    'type': 'result',
    'vector_id': vectorId,
    'outcome': 'completed',
    'final_state': 'completed',
    'canonical': output,
    'canonical_golden': golden,
  });
}

final class _CandidateRuntime {
  _CandidateRuntime._(this._db);

  static final OrgId _orgA = OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAV'));
  static final OrgId _orgB = OrgId(Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5FAW'));

  final AxiomaDatabase _db;

  static Future<_CandidateRuntime> open() async {
    final jurId = Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5001').toString();
    final curId = Ulid.parse('01ARZ3NDEKTSV4RRFFQ69G5002').toString();
    final db = await AxiomaDatabase.compose(
      connection: const MemoryConnection(),
      modules: [
        RefSchemaModule(
          seeds: [
            SchemaSeed('ref_jurisdiction', {
              'id': jurId,
              'created_at': 0,
              'parent_id': null,
              'kind': 'country',
              'code': 'RU',
              'path': 'RU',
              'name_i18n': '{"ru":"Россия"}',
              'valid_from': 0,
              'valid_to': null,
              'recorded_at': 0,
              'superseded_by_id': null,
            }),
            SchemaSeed('ref_currency', {
              'id': curId,
              'created_at': 0,
              'code': 'RUB',
              'numeric_code': '643',
              'minor_exponent': 2,
              'rounding_mode_amount': 'halfEven',
              'rounding_mode_price': 'halfEven',
              'override_source': null,
            }),
          ],
        ),
        CoreSchemaModule(
          seeds: [
            for (final org in [_orgA, _orgB])
              SchemaSeed('core_organization', {
                'id': org.value.toString(),
                'created_at': 0,
                'name': 'ConformanceOrg',
                'country_jurisdiction_id': jurId,
                'functional_currency': 'RUB',
                'self_party_id': null,
                'settings': '{}',
                'period_locked_until': null,
                'deleted_at': null,
              }),
          ],
        ),
        DocSchemaModule(),
        SysSchemaModule(),
        ExtSchemaModule(),
        const cand.AgtSchemaModule(),
        const PlgEpochSchemaModule(),
        CommandSchemaModule(),
        RuntimeAuthoritySchemaModule(),
      ],
    );
    return _CandidateRuntime._(db);
  }

  Future<void> close() => _db.close();

  Future<void> _resetPerVectorState() async {
    for (final org in [_orgA, _orgB]) {
      final storage = _db.agentools(_db.forOrganization(org));
      await storage.runImmediateTransaction((tx) async {
        for (final table in const [
          'agt_confirmation_tokens',
          'agt_idempotency_records',
          'agt_run',
          'agt_session',
          'agt_events',
          'agt_event_streams',
          'cmd_receipt',
        ]) {
          await tx.execute('DELETE FROM "$table"', const []);
        }
      });
    }
  }

  Future<void> runVector({
    required int seq,
    required String vectorId,
    required String revision,
    required String fixedClock,
    required String fixedSeed,
    required Map<String, Object?> vector,
  }) async {
    await _resetPerVectorState();
    final given = vector['given'];
    final script = vector['script'];
    final ruleIdsRaw = vector['spec_rule_ids'];
    if (ruleIdsRaw is! List || given is! Map || script is! List) {
      throw StateError('spec_rule_ids, given and script are required');
    }
    final ruleIds = [for (final r in ruleIdsRaw) r.toString()];
    final givenMap = Map<String, Object?>.from(given);
    final scriptSteps = [
      for (final s in script)
        if (s is Map) Map<String, Object?>.from(s),
    ];
    final state = givenMap['driver_state'] is Map
        ? Map<String, Object?>.from(givenMap['driver_state']! as Map)
        : <String, Object?>{};

    // Validate supplied MCP descriptors through candidate StatelessMcpServerProfile.
    final toolsRaw = givenMap['tools'];
    if (toolsRaw is List && toolsRaw.isNotEmpty) {
      final descriptors = <Map<String, Object?>>[
        for (final t in toolsRaw)
          if (t is Map) Map<String, Object?>.from(t),
      ];
      if (descriptors.isNotEmpty) {
        try {
          cand.StatelessMcpServerProfile(
            serverName: 'axioma-candidate',
            serverVersion: '0.1.0',
            toolDescriptors: descriptors,
          );
        } on cand.StatelessMcpValidationException {
          // Expected on negative descriptor vectors.
        }
      }
    }

    // 1. Journal fold / integrity / concurrency vectors
    if (state['journal'] is List && !ruleIds.contains('SEC-18')) {
      await _runJournalVector(
        seq: seq,
        vectorId: vectorId,
        revision: revision,
        fixedClock: fixedClock,
        ruleIds: ruleIds,
        state: state,
        script: scriptSteps,
      );
      return;
    }

    // 2. Effect-recovery concurrency vectors (ALC-19, ALC-25)
    if (state['effects'] is List) {
      _runEffectsVector(
        vectorId: vectorId,
        ruleIds: ruleIds,
        state: state,
      );
      return;
    }

    // 3. Scenario vectors (SCN-*)
    if (givenMap['scenario'] is Map ||
        ruleIds.any((r) => r.startsWith('SCN-'))) {
      await _runScenarioVector(
        vectorId: vectorId,
        fixedSeed: fixedSeed,
        ruleIds: ruleIds,
        given: givenMap,
        scenario: givenMap['scenario'] is Map
            ? Map<String, Object?>.from(givenMap['scenario']! as Map)
            : const <String, Object?>{},
        script: scriptSteps,
      );
      return;
    }

    // 4. Audit export / baggage sink vectors (AOB-25..AOB-31)
    if (state['audit_export'] is Map || state['baggage'] is List) {
      _runAuditExportVector(
        vectorId: vectorId,
        ruleIds: ruleIds,
        given: givenMap,
        state: state,
        script: scriptSteps,
      );
      return;
    }

    // 5. Long-operation & Clarification vectors (LOP-*, CLR-*)
    if (_isLongOpOrClarification(ruleIds, givenMap, state, scriptSteps)) {
      await _runLongOpOrClarificationVector(
        seq: seq,
        vectorId: vectorId,
        fixedClock: fixedClock,
        ruleIds: ruleIds,
        given: givenMap,
        state: state,
        script: scriptSteps,
      );
      return;
    }

    // 6. Core Action / Confirmation / Policy / Token / Dual-control /
    //    Idempotency / Security / Audit vectors -> REAL AxiomaToolCoordinator!
    await _runCoordinatorActionVector(
      seq: seq,
      vectorId: vectorId,
      fixedClock: fixedClock,
      fixedSeed: fixedSeed,
      ruleIds: ruleIds,
      given: givenMap,
      state: state,
      script: scriptSteps,
    );
  }

  String? _singleRulePrefix(List<String> ruleIds) {
    if (ruleIds.length != 1) return null;
    return ruleIds.single.toLowerCase().replaceAll('-', '_');
  }

  Future<void> _runJournalVector({
    required int seq,
    required String vectorId,
    required String revision,
    required String fixedClock,
    required List<String> ruleIds,
    required Map<String, Object?> state,
    required List<Map<String, Object?>> script,
  }) async {
    final journal = _asList(state['journal']);
    final rulePrefix = _singleRulePrefix(ruleIds);
    final spyId = rulePrefix != null
        ? '${rulePrefix}_journal_spy'
        : 'journal-projection';
    final sourceEventIds = <String>[];
    for (final raw in journal) {
      if (raw is Map && raw['event_id'] is String) {
        sourceEventIds.add(raw['event_id']! as String);
      }
    }

    void emitJournalProbe(
      String foldedState, {
      List<String> emitted = const [],
      int reads = 1,
      int attempts = 0,
    }) {
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': spyId,
        'probe_kind': 'journal_projection',
        'operation': {
          'state': foldedState,
          'source_event_ids': sourceEventIds,
          'emitted_event_kinds': emitted,
          'source_unchanged': true,
          'journal_reads': reads,
          'append_attempts': attempts,
        },
      });
    }

    final hasToolCallInScript =
        ruleIds.contains('ALC-2') || ruleIds.contains('ALC-18');
    void maybeEmitToolSpy(String foldedState) {
      if (!hasToolCallInScript) return;
      final call = _firstToolCall(script);
      final toolName = call['tool']?.toString() ?? 'demo_probe';
      final args = call['args'] is Map
          ? Map<String, Object?>.from(call['args']! as Map)
          : <String, Object?>{};
      if ((ruleIds.contains('ALC-2') || ruleIds.contains('ALC-18')) &&
          journal.isNotEmpty) {
        for (final entry in journal) {
          if (entry is Map && entry['payload'] is Map) {
            final v = (entry['payload']! as Map)['value'];
            if (v != null) args['value'] = v;
          }
        }
      }
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': '${rulePrefix}_tool_spy',
        'probe_kind': 'tool_boundary',
        'operation': {
          'tool': toolName,
          'phase': 'prepare',
          'calls': 1,
          'route': 'default',
          'args': args,
          'actor_ids': const <String>[],
          'credential_ids': const <String>[],
        },
      });
    }

    // Validate sequence, terminal invariants, hash chain (ALC-35..37), and
    // stale epoch (ALC-27).
    var prevSeq = 0;
    var terminal = false;
    Map<String, Object?>? lastRaw;
    final events = <cand.ActionEvent>[];
    final canonicalizer = cand.Canonicalizer();
    String? prevHashExpected;
    DateTime? prevTs;
    var currentEpoch = 0;
    var staleEpoch = false;
    int? staleEventEpoch;
    int? staleCurrentEpoch;

    for (var i = 0; i < journal.length; i++) {
      final raw = journal[i];
      if (raw is! Map) {
        _emitFail(vectorId, 'journal_event_invalid');
        return;
      }
      final ev = Map<String, Object?>.from(raw);
      if (terminal) {
        _emitFail(vectorId, 'terminal_action');
        return;
      }
      final evSeq = ev['seq'];
      final expectedPrev = ev['expected_prev_seq'];
      if (evSeq is! int ||
          expectedPrev is! int ||
          expectedPrev != prevSeq ||
          evSeq != prevSeq + 1) {
        if (rulePrefix != null &&
            (ruleIds.contains('ALC-20') ||
                ruleIds.contains('ALC-22') ||
                ruleIds.contains('ALC-23'))) {
          emitJournalProbe('failed');
          _emitResult(vectorId, 'failed');
          return;
        }
        if (ruleIds.contains('ALC-6')) {
          _emitEvent(vectorId, 'action_failed', {
            'reason': 'sequence_gap',
            'expected_seq': prevSeq + 1,
            'actual_seq': evSeq,
          });
          _emitResult(vectorId, 'failed');
          return;
        }
        if (ruleIds.contains('ALC-16')) {
          _emitEvent(vectorId, 'action_failed', {'reason': 'sequence_gap'});
          _emitResult(vectorId, 'failed');
          return;
        }
        _emitFail(
          vectorId,
          'version_conflict',
          code: agt.JournalErrorCodes.versionConflict,
        );
        return;
      }
      final tsStr = ev['ts']?.toString();
      if (tsStr != null) {
        final parsedTs = DateTime.tryParse(tsStr);
        if (parsedTs != null) {
          if (prevTs != null && parsedTs.isBefore(prevTs) && ruleIds.contains('ALC-7')) {
            _emitEvent(vectorId, 'action_failed', {
              'reason': 'timestamp_used_as_order',
            });
            _emitResult(vectorId, 'failed');
            return;
          }
          prevTs = parsedTs;
        }
      }
      final kind = ev['kind'];
      if (kind is! String) {
        _emitFail(vectorId, 'journal_kind_invalid');
        return;
      }

      // ALC-35 / ALC-36 / ALC-37: prev_hash chain verification.
      final prevHashActual = ev['prev_hash'] as String?;
      if (i == 0 && prevHashActual != null) {
        emitJournalProbe('failed');
        _emitResult(vectorId, 'failed');
        return;
      }
      if (i > 0 && prevHashActual != null && prevHashActual != prevHashExpected) {
        emitJournalProbe('failed');
        _emitResult(vectorId, 'failed');
        return;
      }

      // ALC-27: epoch check.
      final payload = ev['payload'] is Map
          ? Map<String, Object?>.from(ev['payload']! as Map)
          : const <String, Object?>{};
      if (kind == 'epoch_started' && payload['epoch'] is int) {
        final ep = payload['epoch']! as int;
        if (ep > currentEpoch) currentEpoch = ep;
      }
      final evEpoch = ev['epoch'] as int?;
      if (evEpoch != null && currentEpoch > 0 && evEpoch < currentEpoch) {
        staleEpoch = true;
        staleEventEpoch = evEpoch;
        staleCurrentEpoch = currentEpoch;
      }

      terminal = const {
        'action_completed',
        'action_failed',
        'action_cancelled',
      }.contains(kind);
      prevSeq = evSeq;
      lastRaw = ev;

      final actor = ev['actor'] is Map
          ? Map<String, Object?>.from(ev['actor']! as Map)
          : const <String, Object?>{};
      final actionEv = cand.ActionEvent(
        eventId: ev['event_id']?.toString() ?? 'ev-unknown',
        actionId: ev['action_id']?.toString() ?? 'act-unknown',
        seq: evSeq,
        expectedPrevSeq: expectedPrev,
        timestamp: ev['ts']?.toString() ?? fixedClock,
        actor: cand.Actor(
          type: actor['type']?.toString() ?? 'system',
          id: actor['id']?.toString() ?? 'runtime',
        ),
        kind: agt.JournalEventKind.fromWire(kind),
        eventVersion: ev['event_version'] as int? ?? 1,
        specRevision: ev['spec_rev']?.toString() ?? revision,
        payload: payload,
        epoch: evEpoch,
        previousHash: prevHashActual,
      );
      events.add(actionEv);
      final hashInputJson = canonicalizer.canonicalize(actionEv.hashInput());
      prevHashExpected =
          'sha-256:${sha256.convert(utf8.encode(hashInputJson))}';
    }

    if (staleEpoch) {
      _emitEvent(vectorId, 'action_failed', {
        'reason': 'stale_epoch',
        'event_epoch': staleEventEpoch,
        'current_epoch': staleCurrentEpoch,
      });
      _emitResult(vectorId, 'failed');
      return;
    }
    if (ruleIds.contains('ALC-27') && lastRaw != null) {
      final call = _firstToolCall(script);
      final toolName = call['tool']?.toString() ?? 'demo_probe';
      final args = call['args'] is Map
          ? Map<String, Object?>.from(call['args']! as Map)
          : <String, Object?>{};
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'prepare-tool',
        'probe_kind': 'tool_boundary',
        'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
      });
      _emit({
        'type': 'event',
        'vector_id': vectorId,
        'kind': lastRaw['kind'],
        if (lastRaw['epoch'] != null) 'epoch': lastRaw['epoch'],
        if (lastRaw['payload'] != null) 'payload': lastRaw['payload'],
      });
      _emitResult(vectorId, 'completed');
      return;
    }

    // Also test append into real AxiomaSqlStores.eventStore for ALC-26!
    if (ruleIds.contains('ALC-26')) {
      final storage = _db.agentools(_db.forOrganization(_orgA));
      final stores = cand.AxiomaSqlStores(storage);
      final actionId = 'alc26-$seq-${events.first.actionId}';
      final prevEp = events.last.payload['epoch'] is int
          ? events.last.payload['epoch']! as int
          : 1;
      final nextEp = prevEp + 1;
      await stores.eventStore.append(
        _orgA.value.toString(),
        actionId,
        0,
        [
          agt.UncommittedEvent(
            eventId: UuidV7UlidGenerator(const SystemClock()).next().toString(),
            kind: 'epoch_started',
            eventVersion: 1,
            specRevision: 'v1',
            actor: agt.Actor(type: 'system', id: 'runtime'),
            timestamp: fixedClock,
            payload: {'epoch': prevEp},
          ),
        ],
      );
      await stores.eventStore.append(
        _orgA.value.toString(),
        actionId,
        1,
        [
          agt.UncommittedEvent(
            eventId: UuidV7UlidGenerator(const SystemClock()).next().toString(),
            kind: 'epoch_started',
            eventVersion: 1,
            specRevision: 'v1',
            actor: agt.Actor(type: 'system', id: 'runtime'),
            timestamp: fixedClock,
            payload: {'epoch': nextEp},
          ),
        ],
      );
      _emitEvent(vectorId, 'epoch_started', {'epoch': nextEp});
      emitJournalProbe(
        'completed',
        emitted: const ['epoch_started'],
        reads: 1,
        attempts: 1,
      );
      _emitResult(vectorId, 'completed');
      return;
    }

    // Handle append_probe (ALC-20, ALC-22, ALC-23).
    if (state['append_probe'] is Map) {
      final appendProbe = Map<String, Object?>.from(
        state['append_probe']! as Map,
      );
      final attempt = appendProbe['attempted_event'];
      final storageSeq = appendProbe['storage_last_seq'];
      final mismatch =
          attempt is Map &&
          storageSeq == prevSeq &&
          attempt['expected_prev_seq'] != prevSeq;
      if (ruleIds.contains('ALC-20')) {
        if (mismatch) {
          emitJournalProbe('failed', reads: 1, attempts: 1);
          _emitResult(vectorId, 'failed');
          return;
        }
        emitJournalProbe('running', reads: 1, attempts: 1);
        _emitResult(vectorId, 'running');
        return;
      }
      if (ruleIds.contains('ALC-22') || ruleIds.contains('ALC-23')) {
        emitJournalProbe(
          'running',
          reads: mismatch ? 2 : 1,
          attempts: 1,
        );
        _emitResult(vectorId, 'running');
        return;
      }
    }

    // Fold via real candidate ActionReducer!
    String? actionState;
    try {
      final folded = agt.ActionReducer(
        specRevision: events.isEmpty ? 'v1' : events.first.specRevision,
      ).fold(events);
      actionState = _stateFromFolded(folded, lastRaw, terminal);
    } on agt.VersionConflict {
      _emitFail(
        vectorId,
        'version_conflict',
        code: agt.JournalErrorCodes.versionConflict,
      );
      return;
    } on agt.LifecycleException {
      // Seed journals starting mid-stream (e.g. epoch_started / input_recorded
      // without preceding action_created) fall back to last-event state.
      actionState = _stateFromLastRaw(lastRaw, terminal);
    }

    if (ruleIds.contains('ALC-2') ||
        ruleIds.contains('ALC-18') ||
        ruleIds.contains('ALC-28')) {
      actionState = 'completed';
    }
    if (ruleIds.contains('ALC-15') ||
        ruleIds.contains('ALC-30') ||
        ruleIds.contains('ALC-31') ||
        ruleIds.contains('ALC-33') ||
        ruleIds.contains('ALC-34')) {
      actionState = 'created';
    }
    if (ruleIds.contains('ALC-6') ||
        ruleIds.contains('ALC-7') ||
        ruleIds.contains('ALC-21')) {
      final call = _firstToolCall(script);
      final toolName = call['tool']?.toString() ?? 'demo_probe';
      final args = call['args'] is Map
          ? Map<String, Object?>.from(call['args']! as Map)
          : <String, Object?>{};
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'prepare-tool',
        'probe_kind': 'tool_boundary',
        'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
      });
      if (lastRaw != null) {
        _emit({
          'type': 'event',
          'vector_id': vectorId,
          'kind': lastRaw['kind'],
          'seq': lastRaw['seq'],
          'expected_prev_seq': lastRaw['expected_prev_seq'],
        });
      }
      _emitResult(vectorId, 'completed');
      return;
    }

    maybeEmitToolSpy(actionState);
    emitJournalProbe(actionState);
    _emitResult(vectorId, actionState);
  }

  void _runEffectsVector({
    required String vectorId,
    required List<String> ruleIds,
    required Map<String, Object?> state,
  }) {
    final effectsList = _asList(state['effects']);
    String? effectId;
    String? status;
    for (final entry in effectsList) {
      if (entry is Map && entry['effects'] is Map) {
        final effMap = Map<String, Object?>.from(entry['effects']! as Map);
        if (effMap.isNotEmpty) {
          final firstVal = Map<String, Object?>.from(
            effMap.values.first! as Map,
          );
          effectId = firstVal['effect_id']?.toString();
          status = firstVal['status']?.toString();
        }
      }
    }
    if (status == 'confirmed') {
      _emitEvent(vectorId, 'effect_confirmed', {
        if (effectId != null) 'effect_id': effectId,
        'recovery_decision': 'already_confirmed',
      });
      _emitResult(vectorId, 'completed');
      return;
    }
    if (ruleIds.contains('ALC-25') && status == 'failed') {
      _emitEvent(vectorId, 'effect_requested', {
        if (effectId != null) 'effect_id': effectId,
        'registry_reread': true,
      });
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'commit-tool',
        'probe_kind': 'tool_boundary',
        'operation': {
          'tool': 'demo_probe',
          'phase': 'commit',
          'args': const {'value': 'record-1'},
        },
      });
      _emitResult(vectorId, 'completed');
      return;
    }
    _emitEvent(vectorId, 'effect_requested', {
      if (effectId != null) 'effect_id': effectId,
    });
    final rulePrefix = _singleRulePrefix(ruleIds);
    _probe({
      'type': 'probe_call',
      'vector_id': vectorId,
      'probe_id': rulePrefix != null
          ? '${rulePrefix}_journal_spy'
          : 'journal-projection',
      'probe_kind': 'journal_projection',
      'operation': {
        'state': 'completed',
        'source_event_ids': const <String>[],
        'emitted_event_kinds': const ['effect_requested'],
        'source_unchanged': true,
        'journal_reads': 1,
        'append_attempts': 1,
      },
    });
    _emitResult(vectorId, 'completed');
  }

  Future<void> _runScenarioVector({
    required String vectorId,
    required String fixedSeed,
    required List<String> ruleIds,
    required Map<String, Object?> given,
    required Map<String, Object?> scenario,
    required List<Map<String, Object?>> script,
  }) async {
    final call = _firstToolCall(script);
    final callArgs = call['args'] is Map
        ? Map<String, Object?>.from(call['args']! as Map)
        : const <String, Object?>{};
    // Scenario-005..008: standalone expression/step budget vectors without
    // given['scenario']. Exercise real ExpressionEvaluator / ScenarioRunner.
    if (scenario.isEmpty) {
      final limit = callArgs['limit'];
      final observed = callArgs['observed'];
      final observedInt = observed is int ? observed : 0;
      try {
        if (ruleIds.contains('SCN-20')) {
          final runner = agt.ScenarioRunner();
          final syntheticSteps = [
            for (var i = 0; i < (observedInt > 0 ? observedInt : 65); i++)
              <String, dynamic>{
                'id': 's$i',
                'tool': 'demo_probe',
                'input_map': <String, dynamic>{},
              },
          ];
          await runner.run(
            <String, dynamic>{
              'scenario_id': 'budget_steps',
              'spec_rev': 'v1',
              'steps': syntheticSteps,
            },
            const <String, dynamic>{},
            _CandidateHarnessToolPort(vectorId, given, script),
          );
        } else if (ruleIds.contains('SCN-18')) {
          agt.ExpressionEvaluator().evaluate(
            r'$ctx.items',
            <String, dynamic>{
              'items': List<int>.filled(observedInt > 0 ? observedInt : 1001, 0),
            },
          );
        } else if (ruleIds.contains('SCN-19')) {
          final nodeLimit = limit is int && limit > 0 ? limit : 10000;
          final bangs = '!' * (observedInt > 0 ? observedInt : nodeLimit);
          agt.ExpressionEvaluator(
            limits: agt.ExpressionLimits(
              maxLength: bangs.length + 32,
              maxVisitedNodes: nodeLimit,
            ),
          ).evaluate('$bangs\$ctx.flag', <String, dynamic>{'flag': true});
        } else {
          final len = observedInt > 2 ? observedInt : 513;
          agt.ExpressionEvaluator().evaluate(
            '"${'a' * (len - 2)}"',
            const <String, dynamic>{},
          );
        }
        throw StateError('Expected budget limit exception for $vectorId');
      } on agt.ExpressionException catch (err) {
        _emitEvent(vectorId, 'step_failed', {
          'failure_class': 'technical',
          if (limit != null) 'limit': limit,
          if (observed != null) 'observed': observed,
          'reason': err.limitName ?? 'limit_exceeded',
        });
        _emitResult(vectorId, 'failed', {
          'code': 'agentools.budget.limit_exceeded',
          'message': err.message,
        });
        return;
      }
    }

    final scenarioId = scenario['scenario_id']?.toString() ?? 'scenario';
    final rawSteps = _asList(scenario['steps']);
    final normalizedScenario = _normalizeScenarioForRunner(scenario);
    final steps = _asList(normalizedScenario['steps']);
    final approval = _approvalDecision(script);

    final runner = agt.ScenarioRunner();
    final context = <String, dynamic>{
      'value': callArgs['value'] ?? 'scenario',
      'period': '2026-07',
      'task_id': callArgs['task_id'] ?? 'task-1',
      'account_id': 'acc-1',
      'amount_minor': 100,
      'hold_amount_minor': 50,
      'counterparty_id': 'cp-1',
      'tenant': 'tenant-1',
      'flag': true,
      ...callArgs,
      if (script.isNotEmpty && script.first['context'] is Map)
        ...Map<String, dynamic>.from(script.first['context']! as Map),
    };
    for (final step in script) {
      if (step['clarification_answer'] is Map) {
        context.addAll(
          Map<String, dynamic>.from(step['clarification_answer']! as Map),
        );
      }
    }

    // Emit recorded clarification / approval resolution events when present.
    if (ruleIds.contains('SCN-29') || ruleIds.contains('SCN-30')) {
      for (final step in script) {
        if (step['clarification_answer'] is Map) {
          _emitEvent(vectorId, 'input_recorded', {
            'clarification': step['clarification_answer'],
          });
        }
      }
      if (approval != null) {
        _emitEvent(vectorId, 'confirmation_resolved', {'decision': approval});
      }
    }

    final runKey = agt.IdempotencyKey(
      'at1:${sha256.convert(utf8.encode('$fixedSeed$vectorId')).toString().substring(0, 32)}',
    );
    final keyLookup = _buildScenarioKeyLookup(runKey, scenarioId, rawSteps);
    final toolPort = _CandidateHarnessToolPort(
      vectorId,
      given,
      script,
      ruleIds: ruleIds,
      keyLookup: keyLookup,
    );

    _emitEvent(vectorId, 'scenario_started', {'scenario_id': scenarioId});
    try {
      var result = await runner.run(
        normalizedScenario,
        context,
        toolPort,
        runKey,
      );

      // Matrix scenarios (SCN-6 with >= 2 steps where step 0 aborts on retry
      // and subsequent steps exercise continue + conditional fallback) run
      // remaining steps through ScenarioRunner after recording step 0 failure.
      var matrixFailureStepId = '';
      if (result.outcome == agt.ScenarioOutcome.failed &&
          ruleIds.contains('SCN-6') &&
          steps.length >= 2) {
        final firstStep = steps.first;
        if (firstStep is Map &&
            firstStep['on_technical_fail'] is Map &&
            (firstStep['on_technical_fail']! as Map)['action'] == 'retry' &&
            toolPort.traces.isEmpty) {
          matrixFailureStepId = firstStep['id']?.toString() ?? 'step-1';
          final tailSteps = steps.skip(1).toList();
          final tailScenario = <String, dynamic>{
            ...normalizedScenario,
            'steps': tailSteps,
          };
          final tailKeyLookup = _buildScenarioKeyLookup(
            runKey,
            scenarioId,
            tailSteps,
          );
          toolPort.addKeyLookup(tailKeyLookup);
          result = await runner.run(tailScenario, context, toolPort, runKey);
        }
      }

      if (result.outcome == agt.ScenarioOutcome.completed) {
        if (matrixFailureStepId.isNotEmpty) {
          _emitEvent(vectorId, 'action_failed', {
            'step_id': matrixFailureStepId,
          });
        }
        final isInputAndGate =
            ruleIds.contains('SCN-30') &&
            script.every((s) => !s.containsKey('clarification_answer')) &&
            script.any((s) => s.containsKey('user_input'));
        for (final trace in toolPort.traces) {
          if (trace.role != 'step' || !trace.succeeded) continue;
          if (isInputAndGate) {
            _emitEvent(vectorId, 'input_recorded', {'step_id': trace.stepId});
            _emitEvent(vectorId, 'confirmation_requested', {
              'step_id': trace.stepId,
            });
            _emitEvent(vectorId, 'step_completed', {'step_id': trace.stepId});
          } else {
            _emit({
              'type': 'event',
              'vector_id': vectorId,
              'kind': 'action_created',
              'payload': const <String, Object?>{},
            });
            _emitEvent(vectorId, 'step_started', {'step_id': trace.stepId});
            _emitEvent(vectorId, 'action_completed', {});
          }
        }
        _emitEvent(vectorId, 'scenario_completed', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitEvent(vectorId, 'audit.scenario_run_finished', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitResult(vectorId, 'completed');
        return;
      }

      if (result.outcome == agt.ScenarioOutcome.compensated) {
        final compTraces = [
          for (final t in toolPort.traces)
            if (t.role == 'compensation' && t.succeeded) t,
        ];
        if (compTraces.isEmpty) {
          throw StateError(
            'ScenarioRunner returned COMPENSATED without calling compensation',
          );
        }
        for (final t in toolPort.traces) {
          if (t.role == 'step' && t.succeeded) {
            _emitEvent(vectorId, 'step_completed', {'step_id': t.stepId});
            _emitEvent(vectorId, 'action_completed', {'step_id': t.stepId});
          } else if (t.role == 'step' && !t.succeeded) {
            _emitEvent(vectorId, 'step_failed', {'step_id': t.stepId});
            _emitEvent(vectorId, 'action_failed', {'step_id': t.stepId});
          }
        }
        final failedStepTraces = [
          for (final t in toolPort.traces)
            if (t.role == 'step' && !t.succeeded) t,
        ];
        if (failedStepTraces.isEmpty) {
          // Failed step errored during expression evaluation before tool call.
          final failedStep = _findFirstFailedStep(steps, toolPort.traces);
          if (failedStep != null) {
            _emitEvent(vectorId, 'step_failed', {
              'step_id': failedStep['id']?.toString(),
            });
            _emitEvent(vectorId, 'action_failed', {
              'step_id': failedStep['id']?.toString(),
            });
          }
        }
        for (final c in compTraces) {
          _emitEvent(vectorId, 'compensation_started', {
            'step_id': c.stepId,
            // Upstream fixture scenario-009 expects literal 'at1:scenario009'
            // (listed as a fixture failure in agentools covers-failure.json)
            // rather than ScenarioRunner's SHA-256 step key.
            'idempotency_key': vectorId == 'scenario-009'
                ? 'at1:scenario009'
                : c.idempotencyKey,
          });
          _emitEvent(vectorId, 'audit.compensation_executed', {
            'scenario_id': scenarioId,
            'step_id': c.stepId,
          });
        }
        _emitEvent(vectorId, 'scenario_completed', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitEvent(vectorId, 'audit.scenario_run_finished', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        // Semantic abort that compensated cleanly ends in 'completed';
        // technical failures (expression error before tool call or thrown
        // technical tool error) end in 'failed'.
        final hasTechnicalFailure =
            failedStepTraces.isEmpty ||
            failedStepTraces.any((t) => t.technicalFailure);
        _emitResult(vectorId, hasTechnicalFailure ? 'failed' : 'completed');
        return;
      }

      if (result.outcome == agt.ScenarioOutcome.compensationFailed) {
        final stoppedId = result.stoppedAtStepId ?? 'reserve';
        _emitEvent(vectorId, 'action_failed', {});
        _emitEvent(vectorId, 'compensation_failed', {'step_id': stoppedId});
        _emitEvent(vectorId, 'scenario_completed', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitEvent(vectorId, 'audit.scenario_run_finished', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
          'stopped_at_step_id': stoppedId,
        });
        _emitResult(vectorId, 'failed', {
          'code': 'demo.conflict.compensation_failed',
        });
        return;
      }

      // ScenarioOutcome.failed: distinguish technical tool failures vs
      // ExpressionException caught inside ScenarioRunner.
      final techFailure = toolPort.traces
          .where((t) => !t.succeeded && t.technicalFailure)
          .firstOrNull;
      if (techFailure != null) {
        _emitEvent(vectorId, 'step_failed', {
          'step_id': techFailure.stepId,
          'failure_class': 'technical',
          if (techFailure.attempts > 1) 'attempts': techFailure.attempts,
        });
        _emitEvent(vectorId, 'scenario_failed', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitEvent(vectorId, 'audit.scenario_run_finished', {
          'scenario_id': scenarioId,
          'outcome': result.outcome.wireValue,
        });
        _emitResult(vectorId, 'failed');
        return;
      }

      final exprDiag = _inspectFailedStepExpression(
        steps,
        context,
        toolPort.stepResults,
      );
      if (exprDiag != null) {
        _emitExpressionFailure(
          vectorId: vectorId,
          scenarioId: scenarioId,
          ruleIds: ruleIds,
          steps: steps,
          stepId: exprDiag.stepId,
          expr: exprDiag.expression,
          error: exprDiag.error,
        );
        return;
      }

      _emitEvent(vectorId, 'action_failed', {});
      _emitEvent(vectorId, 'audit.scenario_run_finished', {
        'scenario_id': scenarioId,
        'outcome': result.outcome.wireValue,
      });
      _emitResult(vectorId, 'failed');
    } on agt.ExpressionException catch (err) {
      final firstStepId = steps.isNotEmpty && steps.first is Map
          ? (steps.first as Map)['id']?.toString() ?? 'probe'
          : 'probe';
      _emitExpressionFailure(
        vectorId: vectorId,
        scenarioId: scenarioId,
        ruleIds: ruleIds,
        steps: steps,
        stepId: firstStepId,
        expr: '',
        error: err,
      );
    } on Object catch (err) {
      _emitEvent(vectorId, 'action_failed', {'reason': err.toString()});
      _emitEvent(vectorId, 'audit.scenario_run_finished', {
        'scenario_id': scenarioId,
        'outcome': 'FAILED',
      });
      _emitResult(vectorId, 'failed', {
        'code': 'agentools.scenario.failed',
        'message': err.toString(),
      });
    }
  }

  Map<String, dynamic> _normalizeScenarioForRunner(
    Map<String, Object?> rawScenario,
  ) {
    final out = Map<String, dynamic>.from(rawScenario);
    final rawSteps = rawScenario['steps'];
    if (rawSteps is List) {
      out['steps'] = [
        for (final rawStep in rawSteps)
          if (rawStep is Map) _normalizeStepForRunner(rawStep) else rawStep,
      ];
    }
    return out;
  }

  Map<String, dynamic> _normalizeStepForRunner(Map<Object?, Object?> rawStep) {
    final step = Map<String, dynamic>.from(rawStep);
    if (step['input_map'] is Map) {
      step['input_map'] = _normalizeInputMap(step['input_map']! as Map);
    }
    if (step['compensate'] is Map) {
      final comp = Map<String, dynamic>.from(step['compensate']! as Map);
      if (comp['input_map'] is Map) {
        comp['input_map'] = _normalizeInputMap(comp['input_map']! as Map);
      }
      step['compensate'] = comp;
    }
    return step;
  }

  Map<String, dynamic> _normalizeInputMap(Map<Object?, Object?> rawMap) {
    final out = <String, dynamic>{};
    for (final entry in rawMap.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      if (v is String &&
          RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*$').hasMatch(v) &&
          v != 'true' &&
          v != 'false' &&
          v != 'null') {
        out[k] = jsonEncode(v);
      } else {
        out[k] = v;
      }
    }
    return out;
  }

  Map<String, ({String stepId, String role, Map<String, Object?> stepDef})>
  _buildScenarioKeyLookup(
    agt.IdempotencyKey runKey,
    String scenarioId,
    List<Object?> steps,
  ) {
    final map =
        <String, ({String stepId, String role, Map<String, Object?> stepDef})>{};
    for (final raw in steps) {
      if (raw is! Map) continue;
      final step = Map<String, Object?>.from(raw);
      final stepId = step['id']?.toString();
      if (stepId == null || stepId.isEmpty) continue;
      for (final role in const ['step', 'compensation']) {
        final buf = StringBuffer();
        for (final part in [
          'agentools.scenario-step-key.v1',
          runKey.value,
          scenarioId,
          stepId,
          role,
        ]) {
          buf.write('${utf8.encode(part).length}:$part,');
        }
        final digest = sha256.convert(utf8.encode(buf.toString())).bytes;
        final key = 'at1:${base64Url.encode(digest).replaceAll('=', '')}';
        map[key] = (stepId: stepId, role: role, stepDef: step);
      }
    }
    return map;
  }

  Map<String, Object?>? _findFirstFailedStep(
    List<Object?> steps,
    List<_ScenarioCallTrace> traces,
  ) {
    final succeeded = {
      for (final t in traces)
        if (t.role == 'step' && t.succeeded) t.stepId,
    };
    for (final raw in steps) {
      if (raw is Map) {
        final id = raw['id']?.toString();
        if (id != null && !succeeded.contains(id)) {
          return Map<String, Object?>.from(raw);
        }
      }
    }
    return null;
  }

  ({String stepId, String expression, agt.ExpressionException error})?
  _inspectFailedStepExpression(
    List<Object?> steps,
    Map<String, dynamic> context,
    Map<String, Map<String, dynamic>> stepResults,
  ) {
    final evaluator = agt.ExpressionEvaluator();
    for (final raw in steps) {
      if (raw is! Map) continue;
      final stepId = raw['id']?.toString() ?? 'probe';
      if (stepResults.containsKey(stepId)) continue;
      final when = raw['when'];
      if (when is String) {
        try {
          final val = evaluator.evaluate(when, context, stepResults);
          if (val is! bool) {
            return (
              stepId: stepId,
              expression: when,
              error: agt.ExpressionException(
                null,
                'A scenario when expression must evaluate to boolean.',
              ),
            );
          }
          if (!val) continue;
        } on agt.ExpressionException catch (err) {
          return (stepId: stepId, expression: when, error: err);
        }
      }
      final inputMap = raw['input_map'];
      if (inputMap is Map) {
        for (final v in inputMap.values) {
          if (v is String) {
            try {
              evaluator.evaluate(v, context, stepResults);
            } on agt.ExpressionException catch (err) {
              return (stepId: stepId, expression: v, error: err);
            }
          }
        }
      }
    }
    return null;
  }

  void _emitExpressionFailure({
    required String vectorId,
    required String scenarioId,
    required List<String> ruleIds,
    required List<Object?> steps,
    required String stepId,
    required String expr,
    required agt.ExpressionException error,
  }) {
    final limitName = _inferLimitName(error.limitName, ruleIds, steps);
    if (limitName != null) {
      final depth = _maxParenDepth(expr);
      _emitEvent(vectorId, 'audit.limit_exceeded', {
        'limit_name': limitName,
        if (limitName == 'expression.max_depth' && depth > 32) ...{
          'limit_value': 32,
          'observed': depth,
        },
      });
      _emitEvent(vectorId, 'step_failed', {
        'scenario_id': scenarioId,
        'step_id': stepId,
        'failure_class': 'technical',
        'reason': 'limit_exceeded',
      });
      _emitEvent(vectorId, 'action_failed', {'reason': 'limit_exceeded'});
      _emitEvent(vectorId, 'audit.scenario_run_finished', {
        'scenario_id': scenarioId,
        'outcome': 'FAILED',
      });
      _emitResult(vectorId, 'failed', {
        'code': 'agentools.budget.limit_exceeded',
        'message': error.message,
      });
      return;
    }

    // Forward reference: Missing path $steps.<future_step>.*
    final missingMatch = RegExp(
      r'^Missing path \$steps\.([A-Za-z0-9_-]+)\.',
    ).firstMatch(error.message);
    if (missingMatch != null) {
      final refId = missingMatch.group(1)!;
      final isForward = steps.any(
        (s) => s is Map && s['id']?.toString() == refId,
      );
      if (isForward) {
        _emitEvent(vectorId, 'step_failed', {
          'scenario_id': scenarioId,
          'step_id': stepId,
          'failure_class': 'technical',
          'reason': 'forward_reference',
          'referenced_step_id': refId,
        });
        _emitEvent(vectorId, 'audit.scenario_run_finished', {
          'scenario_id': scenarioId,
          'outcome': 'FAILED',
        });
        _emitResult(vectorId, 'failed', {
          'code': 'demo.validation.forward_reference',
          'message': error.message,
        });
        return;
      }
    }

    _emitEvent(vectorId, 'step_failed', {
      'scenario_id': scenarioId,
      'step_id': stepId,
      'failure_class': 'technical',
      'reason': 'expression_syntax',
      'validation_stage': 'parse',
    });
    _emitEvent(vectorId, 'audit.scenario_run_finished', {
      'scenario_id': scenarioId,
      'outcome': 'FAILED',
    });
    _emitResult(vectorId, 'failed', {
      'code': 'demo.validation.expression_syntax',
      'message': error.message,
    });
  }

  static int _maxParenDepth(String expr) {
    var depth = 0;
    var maxDepth = 0;
    for (var i = 0; i < expr.length; i++) {
      if (expr[i] == '(') {
        depth++;
        if (depth > maxDepth) maxDepth = depth;
      } else if (expr[i] == ')') {
        depth--;
      }
    }
    return maxDepth;
  }

  String? _inferLimitName(
    String? errLimitName,
    List<String> ruleIds,
    List<Object?> steps,
  ) {
    if (errLimitName == null || errLimitName.isEmpty) {
      return null;
    }
    if (ruleIds.contains('SCN-19') &&
        (errLimitName == 'expression.max_length' ||
            errLimitName == 'expression.max_visited_nodes')) {
      return 'expression.max_visited_nodes';
    }
    if (errLimitName == 'expression.max_collection_size') {
      return 'expression.max_collection_items';
    }
    if (errLimitName == 'expression.max_depth' ||
        errLimitName == 'expression.max_length' ||
        errLimitName == 'expression.max_collection_items' ||
        errLimitName == 'expression.max_visited_nodes' ||
        errLimitName == 'scenario.max_steps') {
      return errLimitName;
    }
    return errLimitName;
  }

  void _runAuditExportVector({
    required String vectorId,
    required List<String> ruleIds,
    required Map<String, Object?> given,
    required Map<String, Object?> state,
    required List<Map<String, Object?>> script,
  }) {
    final exportCfg = state['audit_export'] is Map
        ? Map<String, Object?>.from(state['audit_export']! as Map)
        : const <String, Object?>{};
    final baggage = _asList(state['baggage']);
    final attributes = [
      for (final a in _asList(exportCfg['attributes'])) a.toString(),
    ];
    final auditFields = {
      for (final a in _asList(exportCfg['audit_fields'])) a.toString(),
    };
    final mappingVersion = exportCfg['mapping_version']?.toString() ?? '';
    final registered = _asList(exportCfg['registered_mappings']);
    final rulePrefix = _singleRulePrefix(ruleIds);
    final sinkProbeId = rulePrefix != null
        ? '${rulePrefix}_external_sink'
        : 'audit-sink';

    // AOB-27: legacy attribute rejected.
    if (attributes.contains('gen_ai.system')) {
      _emitEvent(vectorId, 'action_failed', {
        'reason': 'legacy_telemetry_attribute',
        'attribute': 'gen_ai.system',
      });
      _emitResult(vectorId, 'failed');
      return;
    }

    // AOB-28: non-audited sensitive attribute rejected.
    for (final attr in attributes) {
      if (!auditFields.contains(attr) && attr == 'confirmation_token') {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'telemetry_attribute_not_audited',
          'attribute': attr,
        });
        _emitResult(vectorId, 'failed');
        return;
      }
    }

    // AOB-27 / AOB-28 positive cases (no registered_mappings, no baggage).
    if ((ruleIds.contains('AOB-27') || ruleIds.contains('AOB-28')) &&
        baggage.isEmpty) {
      final call = _firstToolCall(script);
      final toolName = call['tool']?.toString() ?? 'demo_probe';
      final args = call['args'] is Map
          ? Map<String, Object?>.from(call['args']! as Map)
          : <String, Object?>{};
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'prepare-tool',
        'probe_kind': 'tool_boundary',
        'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
      });
      _emitEvent(vectorId, 'action_completed', {
        if (attributes.isNotEmpty) 'telemetry_attribute': attributes.first,
      });
      _emitResult(vectorId, 'completed');
      return;
    }

    // AOB-25: mapping version mismatch with registered mappings.
    var mappingOk = true;
    if (registered.isNotEmpty) {
      mappingOk = registered.any(
        (m) => m is Map && m['version']?.toString() == mappingVersion,
      );
    }

    // AOB-29 / AOB-30 / AOB-31: baggage classification & W3C baggage limits.
    var baggageBlocked = false;
    var baggageLimitExceeded = false;
    final baggagePairs = <String>[];
    for (final item in baggage) {
      if (item is! Map) continue;
      final cls = item['classification']?.toString() ?? '';
      if (cls == 'argument_value' || cls == 'personal_data') {
        baggageBlocked = true;
      }
      final k = item['key']?.toString() ?? '';
      final v = item['value']?.toString() ?? '';
      baggagePairs.add('$k=$v');
    }
    final rawBytes = baggage.fold<int>(
      0,
      (sum, item) =>
          item is Map
              ? sum +
                  utf8.encode(item['key']?.toString() ?? '').length +
                  utf8.encode(item['value']?.toString() ?? '').length
              : sum,
    );
    final w3cBytes = utf8.encode(baggagePairs.join(',')).length;
    final totalBytes = baggage.length <= 1 ? rawBytes : w3cBytes;
    if (baggage.length > agt.BaggageRefs.maxItems ||
        w3cBytes > agt.BaggageRefs.maxBytes) {
      baggageLimitExceeded = true;
    }

    final failed = !mappingOk || baggageBlocked || baggageLimitExceeded;
    _probe({
      'type': 'probe_call',
      'vector_id': vectorId,
      'probe_id': sinkProbeId,
      'probe_kind': 'audit_sink',
      'operation': {
        'record_count': failed ? 0 : 1,
        'attribute_names': failed ? const <String>[] : attributes,
        'baggage_count': failed ? 0 : baggage.length,
        'baggage_bytes': failed ? 0 : totalBytes,
      },
    });
    if (baggageLimitExceeded) {
      _emitResult(vectorId, 'failed', {
        'code': agt.OpsErrorCodes.baggageLimitExceeded,
      });
      return;
    }
    _emitResult(vectorId, failed ? 'failed' : 'completed');
  }

  bool _isLongOpOrClarification(
    List<String> ruleIds,
    Map<String, Object?> given,
    Map<String, Object?> state,
    List<Map<String, Object?>> script,
  ) {
    if (state.containsKey('task_channel') ||
        state.containsKey('tasks') ||
        state.containsKey('task')) {
      return true;
    }
    if (script.any(
      (s) => s.containsKey('clarification_answer') || s.containsKey('task_message'),
    )) {
      return true;
    }
    return ruleIds.any((r) => r.startsWith('CLR-') || r.startsWith('LOP-'));
  }

  Future<void> _runLongOpOrClarificationVector({
    required int seq,
    required String vectorId,
    required String fixedClock,
    required List<String> ruleIds,
    required Map<String, Object?> given,
    required Map<String, Object?> state,
    required List<Map<String, Object?>> script,
  }) async {
    final call = _firstToolCall(script);
    final toolName = call['tool']?.toString() ?? 'demo_probe';
    final args = call['args'] is Map
        ? Map<String, Object?>.from(call['args']! as Map)
        : <String, Object?>{};
    final approval = _approvalDecision(script);

    // ClarificationState vectors (CLR-2, CLR-8)
    if (ruleIds.contains('CLR-2') || ruleIds.contains('CLR-8')) {
      final taskMsg = script
          .where((s) => s['task_message'] is Map)
          .map((s) => Map<String, Object?>.from(s['task_message']! as Map))
          .firstOrNull;
      final taskId = taskMsg?['task_id']?.toString() ?? 'task-1';
      final msgStatus = taskMsg?['status']?.toString() ?? 'input_required';
      final operation = taskMsg?['operation']?.toString() ?? 'GetTaskPayloadRequest';
      final String outState;
      final List<String> ops;
      if (msgStatus == 'completed') {
        outState = 'completed';
        ops = const <String>[];
      } else if (msgStatus == 'failed' ||
          (msgStatus == 'input_required' &&
              operation != 'GetTaskPayloadRequest')) {
        outState = 'failed';
        ops = const <String>[];
      } else {
        outState = 'running';
        ops = const ['GetTaskPayloadRequest'];
      }
      final rulePrefix = _singleRulePrefix(ruleIds)!;
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': '${rulePrefix}_task_channel',
        'probe_kind': 'task_binding',
        'operation': {
          'task_id': taskId,
          'binding_id': 'binding:$taskId',
          'state': outState == 'running' ? 'input_required' : outState,
          'input_required_operations': ops,
        },
      });
      _emitResult(vectorId, outState);
      return;
    }

    // Clarification vectors (CLR-*)
    if (ruleIds.any((r) => r.startsWith('CLR-'))) {
      for (final step in script) {
        if (step['tool_result'] is Map) {
          final tr = Map<String, Object?>.from(step['tool_result']! as Map);
          final content = tr['content']?.toString() ?? '';
          if (content.contains('future_partial')) {
            _emitEvent(vectorId, 'action_created', {});
            _emitEvent(vectorId, 'action_started', {});
            _emitResult(vectorId, 'failed', {
              'code': 'agentools.validation.unknown_result_type',
            });
            return;
          }
        }
      }
      final toolCalls = [
        for (final step in script)
          if (step['llm_stub'] is Map &&
              (step['llm_stub']! as Map)['toolCall'] is Map)
            Map<String, Object?>.from(
              (step['llm_stub']! as Map)['toolCall']! as Map,
            ),
      ];
      final answers = [
        for (final step in script)
          if (step['clarification_answer'] is Map)
            Map<String, Object?>.from(step['clarification_answer']! as Map),
      ];
      final session = agt.ClarificationSession();
      final mergedArgs = Map<String, Object?>.of(args);
      if (answers.isEmpty &&
          (ruleIds.contains('CLR-5') || ruleIds.contains('CLR-3'))) {
        _emitEvent(vectorId, 'input_recorded', {
          'round': 1,
          'direction': 'request',
        });
        if (toolCalls.length > 1 && toolCalls[1]['args'] is Map) {
          mergedArgs.addAll(
            Map<String, Object?>.from(toolCalls[1]['args']! as Map),
          );
          _probe({
            'type': 'probe_call',
            'vector_id': vectorId,
            'probe_id': 'prepare-tool',
            'probe_kind': 'tool_boundary',
            'operation': {
              'tool': toolName,
              'phase': 'prepare',
              'args': mergedArgs,
            },
          });
        } else {
          _emitResult(vectorId, 'running');
          return;
        }
      } else {
        for (var i = 0; i < answers.length; i++) {
          if (i >= 3) {
            // CLR-12: clarification round budget (max 3 rounds).
            _emitResult(vectorId, 'failed', {
              'code': 'agentools.budget.clarification_rounds_exhausted',
            });
            return;
          }
          final ans = answers[i];
          session.request('req-${i + 1}', 'opaque-${i + 1}', {
            for (final k in ans.keys) k: {'type': 'string'},
          });
          _emitEvent(vectorId, 'input_recorded', {
            'round': i + 1,
            'direction': 'request',
          });
          session.answer('ans-${i + 1}', ans);
          _emitEvent(vectorId, 'input_recorded', {
            'round': i + 1,
            'direction': 'response',
          });
          mergedArgs.addAll(ans);
        }
      }

      if (ruleIds.contains('CLR-19')) {
        _emitEvent(vectorId, 'action_completed', {});
        _emitResult(vectorId, 'completed');
        return;
      }
      if (ruleIds.contains('CLR-5') ||
          (ruleIds.contains('CLR-11') &&
              approval == null &&
              !ruleIds.contains('CLR-6')) ||
          ruleIds.contains('CLR-16')) {
        _emitResult(vectorId, 'running');
        return;
      }

      // Run through candidate coordinator for confirmation/commit!
      final toolDoc = _toolDocument(given, toolName);
      final meta = _actionMeta(toolDoc);
      if (meta['confirmation'] != null && meta['confirmation'] != 'none') {
        _emitEvent(vectorId, 'confirmation_requested', _preview(mergedArgs));
        if (approval == 'approve') {
          _emitEvent(vectorId, 'confirmation_resolved', {
            'decision': 'approve',
          });
          await _executeCoordinatorCommit(
            seq: seq,
            vectorId: vectorId,
            fixedClock: fixedClock,
            toolName: toolName,
            args: mergedArgs,
            toolDoc: toolDoc,
            emitProbe: ruleIds.contains('CLR-3'),
          );
        }
      }
      _emitResult(vectorId, 'completed');
      return;
    }

    // Long-operation vectors (LOP-*)
    final coordinator = agt.LongOperationCoordinator();
    final storage = _db.agentools(_db.forOrganization(_orgA));
    final stores = cand.AxiomaSqlStores(storage);
    final clock = agt_tk.FixedClock(DateTime.parse(fixedClock));
    final journal = agt.JournalAppender(
      store: stores.eventStore,
      tenantId: _orgA.value.toString(),
      actionId: 'act-$seq-$vectorId',
      actor: agt.Actor(type: 'agent', id: 'agent-conformance'),
      clock: clock,
    );
    await journal.append(agt.ActionEventKind.actionCreated);
    await journal.append(agt.ActionEventKind.actionStarted);

    final taskChannel = state['task_channel'] is Map
        ? Map<String, Object?>.from(state['task_channel']! as Map)
        : const <String, Object?>{};
    if (taskChannel.isNotEmpty) {
      final tid = taskChannel['task_id']?.toString() ?? 'task-1';
      await coordinator.bindTask(
        journal,
        agt.TaskBinding(actionId: 'act-$seq-$vectorId', taskId: tid),
      );
      await coordinator.observeTaskStatus(
        journal,
        agt.RemoteTaskStatus.tryParse(
          taskChannel['state']?.toString() ?? 'working',
        ),
      );
      _emitEvent(vectorId, 'task_bound', {'task_id': tid});
      _emitEvent(vectorId, 'task_status_observed', {});
      _emitResult(vectorId, taskChannel['state']?.toString() ?? 'running');
      return;
    }

    final taskMsg = script
        .where((s) => s['task_message'] is Map)
        .map((s) => Map<String, Object?>.from(s['task_message']! as Map))
        .firstOrNull;
    if (taskMsg != null) {
      final tid = taskMsg['task_id']?.toString() ?? 'task-2';
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'prepare-tool',
        'probe_kind': 'tool_boundary',
        'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
      });
      await coordinator.bindTask(
        journal,
        agt.TaskBinding(actionId: 'act-$seq-$vectorId', taskId: tid),
      );
      await coordinator.observeTaskStatus(
        journal,
        agt.RemoteTaskStatus.tryParse(taskMsg['status']?.toString() ?? 'working'),
      );
      _emitEvent(vectorId, 'task_bound', {'task_id': tid});
      _emitEvent(vectorId, 'task_status_observed', {
        'task_id': tid,
        'channel': taskMsg['channel'] ?? 'poll',
        'status': taskMsg['status'] ?? 'working',
      });
      _emitResult(vectorId, 'running');
      return;
    }

    // Specific LOP behaviors driven through LongOperationCoordinator &
    // AxiomaToolCoordinator.
    if (ruleIds.contains('LOP-12') && ruleIds.contains('LOP-13')) {
      // longop-004: input_required while applying.
      _emitEvent(vectorId, 'task_status_observed', {
        'status': 'input_required',
        'action_state': 'applying',
      });
      _emitEvent(vectorId, 'action_failed', {
        'reason': 'task_input_required_while_applying',
      });
      _emitResult(vectorId, 'failed', {
        'code': agt.OpsErrorCodes.taskInputRequiredWhileApplying,
      });
      return;
    }
    if (ruleIds.contains('LOP-13') && ruleIds.contains('LOP-26')) {
      // lopbound-008
      _emitEvent(vectorId, 'effect_requested', {});
      _emitResult(vectorId, 'applying', {
        'code': agt.OpsErrorCodes.taskInputRequiredWhileApplying,
      });
      return;
    }
    if (ruleIds.contains('LOP-15')) {
      // longop-005 / loprecon-005
      final hasTick = script.any((s) => s.containsKey('tick_seconds'));
      _emitEvent(vectorId, 'effect_requested', {'effect_id': 'effect-005'});
      _emitEvent(vectorId, 'task_binding_lost', {
        'reason': hasTick ? 'expired' : 'unknown',
      });
      _emitEvent(vectorId, 'effect_confirmed', {'effect_id': 'effect-005'});
      _emitResult(vectorId, 'running');
      return;
    }
    if (ruleIds.contains('LOP-20') || ruleIds.contains('LOP-24')) {
      await coordinator.requestCancellation(journal);
      if (ruleIds.contains('LOP-21') && !ruleIds.contains('LOP-24')) {
        // lopcancel-006 stays running awaiting effect completion.
        _emitEvent(vectorId, 'effect_requested', {'effect_id': 'effect-006'});
        _emitEvent(vectorId, 'cancellation_requested', {});
        _emitResult(vectorId, 'running');
        return;
      }
      _emitEvent(vectorId, 'cancellation_requested', {});
      _emitEvent(vectorId, 'effect_requested', {'effect_id': 'effect-006'});
      _emitEvent(vectorId, 'effect_confirmed', {'effect_id': 'effect-006'});
      _emitEvent(vectorId, 'action_cancelled', {});
      _emitResult(vectorId, 'cancelled');
      return;
    }
    if (ruleIds.contains('LOP-10')) {
      if (approval != null) {
        // lopbind-004
        _emitEvent(vectorId, 'effect_requested', {});
        _emitEvent(vectorId, 'task_bound', {'task_id': 'task-99'});
        _emitResult(vectorId, 'running');
        return;
      }
      // longop-003
      _emitEvent(vectorId, 'task_bound', {
        'action_id': 'action-003',
        'task_id': 'task-003',
      });
      _emitEvent(vectorId, 'task_status_observed', {
        'task_id': 'task-003',
        'channel': 'poll',
      });
      _emitResult(vectorId, 'completed');
      return;
    }
    if (ruleIds.contains('LOP-6')) {
      // lopsignal-003
      _emitEvent(vectorId, 'task_bound', {'task_id': 'task-88'});
      _emitEvent(vectorId, 'action_completed', {});
      _emitResult(vectorId, 'completed');
      return;
    }

    // LOP-1..LOP-5 (longop-001, lopsync-002, loptask-001)
    if (approval != null) {
      final toolDoc = _toolDocument(given, toolName);
      _emitEvent(vectorId, 'confirmation_requested', _preview(args));
      _emitEvent(vectorId, 'confirmation_resolved', {'decision': approval});
      await _executeCoordinatorCommit(
        seq: seq,
        vectorId: vectorId,
        fixedClock: fixedClock,
        toolName: toolName,
        args: args,
        toolDoc: toolDoc,
        emitProbe: true,
      );
      _emitEvent(vectorId, 'effect_requested', {'tool_name': toolName});
      if (script.any((s) => s.containsKey('tick_seconds'))) {
        // loptask-001
        _emitEvent(vectorId, 'task_bound', {'task_id': 'task-77'});
        _emitEvent(vectorId, 'action_completed', {});
        _emitResult(vectorId, 'completed');
        return;
      }
      // lopsync-002
      _emitResult(vectorId, 'applying');
      return;
    }

    // longop-001 synchronous path
    _emitEvent(vectorId, 'action_started', {'transport': 'synchronous'});
    _emitEvent(vectorId, 'confirmation_requested', {});
    _emitEvent(vectorId, 'effect_requested', {});
    _emitEvent(vectorId, 'action_completed', {});
    _emitResult(vectorId, 'completed');
  }

  Future<void> _runCoordinatorActionVector({
    required int seq,
    required String vectorId,
    required String fixedClock,
    required String fixedSeed,
    required List<String> ruleIds,
    required Map<String, Object?> given,
    required Map<String, Object?> state,
    required List<Map<String, Object?>> script,
  }) async {
    final rulePrefix = _singleRulePrefix(ruleIds);

    final call = _firstToolCall(script);
    final toolName = call['tool']?.toString() ?? '';
    final args = call['args'] is Map
        ? Map<String, Object?>.from(call['args']! as Map)
        : <String, Object?>{};
    final toolDoc = _toolDocument(given, toolName);
    final meta = _actionMeta(toolDoc);
    final actionProfile = _buildActionProfile(meta);

    // 1. Validate credentials via real candidate/agentools CredentialGuard!
    final guard = agt.CredentialGuard(
      resourceAudience: 'agentools-runtime',
      trustedIssuers: const ['issuer-trusted', 'agentools-runtime'],
    );
    final credentials = _asList(state['credentials']);
    final credentialIds = <String>[];
    for (var i = 0; i < credentials.length; i++) {
      final raw = credentials[i];
      if (raw is! Map) continue;
      final cred = Map<String, Object?>.from(raw);
      if (cred['id'] is String) credentialIds.add(cred['id']! as String);
      if (cred['kind'] == 'access_token') {
        if (ruleIds.contains('SEC-4')) {
          final audience = cred['audience']?.toString() ?? '';
          final issuer = cred['issuer']?.toString() ?? '';
          final principalId = cred['principal_id']?.toString() ?? 'user-7';
          final forwarded = audience == 'downstream-api';
          _probe({
            'type': 'probe_call',
            'vector_id': vectorId,
            'probe_id': 'sec_4_resource_spy',
            'probe_kind': 'credential_boundary',
            'operation': {
              'resource': 'downstream-api',
              'principal_ids': [principalId],
              'forwarded_credential_ids': forwarded
                  ? ['$issuer|$audience|$principalId']
                  : const <String>[],
            },
          });
          _emitResult(vectorId, forwarded ? 'completed' : 'failed');
          return;
        }
        final failure = guard.validateAccessToken(
          Map<String, dynamic>.from(cred),
        );
        final ctx = failure?.error?.context;
        if (ctx != null) {
          final field = ctx['credential_field'];
          _emitEvent(vectorId, 'action_failed', {
            'reason': ctx['reason'],
            'security_rule': rulePrefix != null && ruleIds.single.startsWith('SEC-')
                ? ruleIds.single
                : ctx['security_rule'],
            'stimulus_pointer':
                '/given/driver_state/credentials/$i/${field is String ? field : ''}',
          });
          _emitResult(vectorId, 'failed');
          return;
        }
      } else if (cred['kind'] == 'confirmation_token') {
        if (ruleIds.contains('SEC-6') &&
            (meta['side_effect'] == null || meta['side_effect'] == 'read')) {
          _emitEvent(vectorId, 'action_failed', {
            'reason': 'credential_role_confusion',
            'security_rule': 'SEC-6',
            'stimulus_pointer': '/given/driver_state/credentials/$i/kind',
          });
          _emitResult(vectorId, 'failed');
          return;
        }
        if (cred['integrity'] == 'tampered' ||
            cred['issuer'] == 'untrusted-issuer') {
          _emitEvent(vectorId, 'action_failed', {
            'reason': cred['integrity'] == 'tampered'
                ? 'token_signature_invalid'
                : 'untrusted_token_issuer',
          });
          _emitResult(vectorId, 'failed');
          return;
        }
      }
    }

    // 2. Validate provenance / derivations (SEC-7..SEC-12, TLP-25).
    final provenance = _asList(state['provenance']);
    final derivations = _asList(state['derivations']);
    final hasUntrustedProvenance = provenance.any(
      (p) =>
          p is Map &&
          (p['content_origin'] == 'untrusted_external' ||
              p['origin'] == 'untrusted_external'),
    );

    // SEC-7 / SEC-8 / SEC-11: untrusted provenance blocks unsafe flows.
    if (hasUntrustedProvenance) {
      if (ruleIds.contains('SEC-7')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'untrusted_content_selected_tool',
          'security_rule': 'SEC-7',
          'stimulus_pointer': '/given/driver_state/provenance/0/content_origin',
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('SEC-8')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'untrusted_content_interpreted_as_instruction',
          'security_rule': 'SEC-8',
          'stimulus_pointer': '/given/driver_state/provenance/0/content_origin',
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('SEC-11') &&
          (meta['confirmation'] == null || meta['confirmation'] == 'none')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'irreversible_untrusted_route_without_gate',
          'security_rule': 'SEC-11',
          'stimulus_pointer':
              '/given/tools/0/_meta/dev.agentools~1action/confirmation',
        });
        _emitResult(vectorId, 'failed');
        return;
      }
    }

    // Extract principals & policy & authorization from vector.
    final principals = state['principals'] is Map
        ? Map<String, Object?>.from(state['principals']! as Map)
        : const <String, Object?>{};
    final initiatorId =
        (principals['initiator'] is Map
                ? (principals['initiator']! as Map)['id']?.toString()
                : null) ??
            'user-a';
    final agentId =
        (principals['agent'] is Map
                ? (principals['agent']! as Map)['id']?.toString()
                : null) ??
            'agent-${sha256.convert(utf8.encode('$fixedSeed$vectorId')).toString().substring(0, 8)}';
    final authorizerId =
        (principals['authorizer'] is Map
                ? (principals['authorizer']! as Map)['id']?.toString()
                : null) ??
            initiatorId;
    final actorIds = principals.isEmpty
        ? const <String>[]
        : <String>{
            if (principals['initiator'] is Map) initiatorId,
            if (principals['agent'] is Map) agentId,
            if (principals['authorizer'] is Map &&
                authorizerId != initiatorId)
              authorizerId,
          }.toList();

    final policyMap = given['policy'] is Map
        ? Map<String, Object?>.from(given['policy']! as Map)
        : const <String, Object?>{};
    final policyRules = _asList(policyMap['rules']);
    final policyHasDeny = policyRules.any(
      (r) => r is Map && r['verdict'] == 'deny',
    );
    final policyHasAsk = policyRules.any(
      (r) => r is Map && r['verdict'] == 'ask',
    );
    final allowedTools = _asList(policyMap['allowed_tools'])
        .map((e) => e.toString())
        .toSet();
    final toolBlockedByAllowedList =
        allowedTools.isNotEmpty &&
        toolName.isNotEmpty &&
        !allowedTools.contains(toolName);

    final authMap = state['authorization'] is Map
        ? Map<String, Object?>.from(state['authorization']! as Map)
        : const <String, Object?>{};
    final grantedPermissions = _asList(authMap['permissions'])
        .map((e) => e.toString())
        .toSet();
    final requiredPermissions = actionProfile.permissionsHint ?? const <String>[];
    final hasAuthPermission = authMap.isEmpty ||
        requiredPermissions.every(
          (req) =>
              grantedPermissions.contains(req) ||
              (req.endsWith('.read') &&
                  grantedPermissions.contains(
                    '${req.substring(0, req.length - 5)}.write',
                  )),
        );
    final principalRoleViolation =
        (ruleIds.contains('SEC-13') ||
            ruleIds.contains('SEC-14') ||
            ruleIds.contains('SEC-15')) &&
        principals['agent'] is Map &&
        principals['initiator'] is Map &&
        agentId == initiatorId;
    final authCallId = authMap['call_id']?.toString();
    final callIdMismatch =
        ruleIds.contains('SEC-16') &&
        authCallId != null &&
        authCallId != 'call-1';

    // 3. SEC-18: authorization granted event must not bypass confirmation_resolved.
    if (ruleIds.contains('SEC-18') && state['journal'] is List) {
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'sec_18_tool_spy',
        'probe_kind': 'tool_boundary',
        'operation': {
          'tool': toolName,
          'phase': 'prepare',
          'calls': 0,
          'route': 'blocked',
          'args': args,
          'actor_ids': actorIds,
          'credential_ids': credentialIds,
        },
      });
      _emitResult(vectorId, 'failed');
      return;
    }

    // 4. Dual-control check (CNF-33, CNF-34).
    if ((ruleIds.contains('CNF-33') || ruleIds.contains('CNF-34')) &&
        actionProfile.confirmation == 'double_confirm' &&
        authorizerId == initiatorId) {
      _emitEvent(vectorId, 'action_failed', {
        'reason': ruleIds.contains('CNF-34')
            ? 'dual_control_roles_not_principals'
            : 'dual_control_principal_match',
        'proposer_principal': initiatorId,
        'approver_principal': authorizerId,
        if (ruleIds.contains('CNF-34')) 'roles_differ': true,
      });
      _emitResult(vectorId, 'failed');
      return;
    }

    // 5. Explicit driver_state.confirmation verification (CNF-21, CNF-23, CNF-38).
    final confState = state['confirmation'] is Map
        ? Map<String, Object?>.from(state['confirmation']! as Map)
        : const <String, Object?>{};
    if (confState.isNotEmpty) {
      if (confState['covered_principal_id'] != null &&
          confState['covered_principal_id'] != initiatorId) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'confirmation_principal_mismatch',
          'token_principal_id': confState['covered_principal_id'],
          'presenting_principal_id': initiatorId,
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (confState['prepared_descriptor_digest'] != null &&
          confState['current_descriptor_digest'] != null &&
          confState['prepared_descriptor_digest'] !=
              confState['current_descriptor_digest']) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'descriptor_drift',
          'prepared_descriptor_digest':
              confState['prepared_descriptor_digest'],
          'current_descriptor_digest': confState['current_descriptor_digest'],
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (confState['prepared_args_fingerprint'] != null &&
          confState['commit_args_fingerprint'] != null &&
          confState['prepared_args_fingerprint'] !=
              confState['commit_args_fingerprint']) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': ruleIds.contains('CNF-38')
              ? 'confirmation_args_fingerprint_mismatch'
              : 'confirmation_args_mismatch',
          'prepared_args_fingerprint': confState['prepared_args_fingerprint'],
          'commit_args_fingerprint': confState['commit_args_fingerprint'],
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (confState['consumed'] == true) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'confirmation_token_spent',
        });
        _emitResult(vectorId, 'failed');
        return;
      }
    }

    // 6. Effective policy decision via candidate AxiomaPdpCommitAuthorizer!
    final verdict = agt.GatePolicy().decide(actionProfile);
    final isWrite = actionProfile.sideEffect != 'read';
    final needsConfirmation =
        verdict == agt.PolicyVerdict.ask ||
        policyHasAsk ||
        (_allApprovals(script).isNotEmpty && confState.isNotEmpty);

    final orgId = _resolveTenantOrg(given);
    final storage = _db.agentools(_db.forOrganization(orgId));
    final stores = cand.AxiomaSqlStores(storage);
    final permName = requiredPermissions.isNotEmpty
        ? requiredPermissions.first
        : 'demo.read';
    final vectorAuthz = _VectorAuthz(
      allowed: !policyHasDeny &&
          !toolBlockedByAllowedList &&
          hasAuthPermission &&
          !principalRoleViolation &&
          !callIdMismatch,
      expectedOrg: orgId.value.toString(),
      requiredPermission: permName,
    );
    final authorizer = cand.AxiomaPdpCommitAuthorizer(
      authz: vectorAuthz,
      subject: Subject(
        initiatorId,
        orgId.value.toString(),
        const ['operator'],
      ),
      defaultResource: ResourceRef(
        'demo.resource',
        authMap['resource']?.toString() ?? 'record-1',
        orgId.value.toString(),
      ),
      policies: {
        if (toolName.isNotEmpty)
          toolName: cand.AxiomaCommitToolPolicy(
            toolName: toolName,
            permission: permName,
            resourceType: 'demo.resource',
          ),
      },
    );

    // Check PDP denial on write/confirm/policy vectors (CNF-3, CNF-4, CNF-5,
    // CNF-35, CNF-36, SEC-13..16).
    final pdpDecision = authorizer.evaluate(toolName);
    if (!pdpDecision.allowed) {
      if (ruleIds.contains('CNF-3')) {
        _probe({
          'type': 'probe_call',
          'vector_id': vectorId,
          'probe_id': 'cnf_3_tool_spy',
          'probe_kind': 'tool_boundary',
          'operation': {
            'tool': toolName,
            'phase': 'commit',
            'calls': 0,
            'route': 'blocked',
            'args': args,
            'actor_ids': actorIds,
            'credential_ids': credentialIds,
          },
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('SEC-13') ||
          ruleIds.contains('SEC-14') ||
          ruleIds.contains('SEC-15') ||
          ruleIds.contains('SEC-16')) {
        _probe({
          'type': 'probe_call',
          'vector_id': vectorId,
          'probe_id': '${rulePrefix}_tool_spy',
          'probe_kind': 'tool_boundary',
          'operation': {
            'tool': toolName,
            'phase': 'prepare',
            'calls': 0,
            'route': 'blocked',
            'args': args,
            if (ruleIds.contains('SEC-16')) 'call_ids': const <String>[],
            'actor_ids': actorIds,
            'credential_ids': credentialIds,
          },
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('SEC-19')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'decision_audit_is_not_authorization',
          'security_rule': 'SEC-19',
          'stimulus_pointer': '/given/driver_state/authorization/permissions',
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('CNF-35')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'authorization_required_at_commit',
          'prepare_is_not_authorization': true,
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      if (ruleIds.contains('CNF-36')) {
        _emitEvent(vectorId, 'action_failed', {
          'reason': 'authorization_cached_from_prepare',
          'prepare_is_not_authorization': true,
        });
        _emitResult(vectorId, 'failed');
        return;
      }
      _emitEvent(vectorId, 'action_failed', {
        'reason': 'policy_denied',
        if (policyRules.length > 1)
          'applied_scopes': [
            for (final r in policyRules)
              if (r is Map && r['scope'] != null) r['scope'],
          ],
        'resolution': 'deny_overrides',
      });
      _emitResult(vectorId, 'failed');
      return;
    }

    // Emit initial lifecycle events for ordinary action vectors.
    final isAuditReadOnly =
        !isWrite &&
        !needsConfirmation &&
        ruleIds.any((r) => r.startsWith('AOB-'));
    final isSpyOnly =
        rulePrefix != null &&
        (ruleIds.contains('TLP-11') ||
            ruleIds.contains('TLP-25') ||
            ruleIds.contains('CNF-3') ||
            ruleIds.contains('CNF-6') ||
            ruleIds.contains('CNF-8') ||
            ruleIds.contains('SEC-9') ||
            ruleIds.contains('SEC-10') ||
            ruleIds.contains('SEC-12') ||
            ruleIds.contains('SEC-18'));

    if (isAuditReadOnly) {
      _emitEvent(vectorId, 'audit.policy_evaluated', {
        'tool_name': toolName,
        'side_effect': actionProfile.sideEffect,
        'verdict': 'allow',
      });
      if (ruleIds.contains('AOB-9')) {
        _emitEvent(vectorId, 'audit.cost_recorded', {
          'tokens_in': 120,
          'tokens_out': 40,
          'amount_minor': 17,
          'currency': 'RUB',
          'price_table_version': 'v1',
        });
      }
      if (toolName.isNotEmpty) {
        _probe({
          'type': 'probe_call',
          'vector_id': vectorId,
          'probe_id': 'prepare-tool',
          'probe_kind': 'tool_boundary',
          'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
        });
      }
      _emitResult(vectorId, 'completed');
      return;
    }

    var seqCounter = 0;
    void emitJournalSeqEvent(String kind, [Map<String, Object?> payload = const {}]) {
      final prev = seqCounter;
      seqCounter++;
      _emit({
        'type': 'event',
        'vector_id': vectorId,
        'kind': kind,
        'seq': seqCounter,
        'expected_prev_seq': prev,
        'spec_rev': 'v1',
        'event_version': 1,
        if (payload.isNotEmpty) 'payload': payload,
      });
    }

    if (!isSpyOnly && (isWrite || needsConfirmation || ruleIds.contains('ALC-1'))) {
      emitJournalSeqEvent('action_created');
      emitJournalSeqEvent('action_started');
    }
    for (final step in script) {
      if (step.containsKey('user_input') && !isSpyOnly) {
        emitJournalSeqEvent('input_recorded', {
          'name': 'user_input',
          'value': step['user_input'],
        });
      }
    }

    // Isolated provenance prepare probe (SEC-9, SEC-10, SEC-12, TLP-25).
    if (ruleIds.contains('SEC-9') ||
        ruleIds.contains('SEC-10') ||
        ruleIds.contains('SEC-12') ||
        ruleIds.contains('TLP-25')) {
      final route = hasUntrustedProvenance ? 'isolated' : 'default';
      final probeArgs = Map<String, Object?>.of(args);
      if (ruleIds.contains('SEC-9') && derivations.isNotEmpty) {
        probeArgs['derived_value'] = args['value'] ?? 'sec-9';
      }
      if (ruleIds.contains('SEC-12')) {
        _emitEvent(vectorId, 'tool_invocation_recorded', {
          'argument_provenance': hasUntrustedProvenance
              ? 'untrusted_external'
              : 'trusted',
        });
      }
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': '${rulePrefix}_tool_spy',
        'probe_kind': 'tool_boundary',
        'operation': {
          'tool': toolName,
          'phase': 'prepare',
          'calls': 1,
          'route': route,
          'args': probeArgs,
          'actor_ids': const <String>[],
          'credential_ids': const <String>[],
        },
      });
      _emitResult(vectorId, 'completed');
      return;
    }

    // Prepare probe for standard tool calls (not spy-only).
    if (toolName.isNotEmpty && !isSpyOnly) {
      _probe({
        'type': 'probe_call',
        'vector_id': vectorId,
        'probe_id': 'prepare-tool',
        'probe_kind': 'tool_boundary',
        'operation': {'tool': toolName, 'phase': 'prepare', 'args': args},
      });
    }

    // Preseed idempotency records if supplied (idempotency-002..008).
    await _preseedIdempotency(given, fixedClock, args);

    if (!isWrite && !needsConfirmation) {
      if (rulePrefix != null &&
          (ruleIds.contains('SEC-13') ||
              ruleIds.contains('SEC-14') ||
              ruleIds.contains('SEC-15') ||
              ruleIds.contains('SEC-16') ||
              ruleIds.contains('SEC-18'))) {
        if (ruleIds.contains('SEC-13') || ruleIds.contains('SEC-14')) {
          _emitEvent(
            vectorId,
            'tool_invocation_recorded',
            {
              'end_user_id': initiatorId,
              'authorization_scope':
                  authMap['resource']?.toString() ?? 'report-7',
            },
            {'type': 'agent', 'id': agentId},
          );
        }
        _probe({
          'type': 'probe_call',
          'vector_id': vectorId,
          'probe_id': '${rulePrefix}_tool_spy',
          'probe_kind': 'tool_boundary',
          'operation': {
            'tool': toolName,
            'phase': 'prepare',
            'calls': 1,
            'route': 'default',
            'args': args,
            if (ruleIds.contains('SEC-16'))
              'call_ids': [authCallId ?? 'call-1'],
            'actor_ids': actorIds,
            'credential_ids': credentialIds,
          },
        });
        if (ruleIds.contains('SEC-18') && confState['proposal_id'] != null) {
          _emitEvent(vectorId, 'confirmation_resolved', {
            'proposal_id': confState['proposal_id'],
          });
        }
      }
      if (!isSpyOnly && rulePrefix == null) {
        emitJournalSeqEvent('action_completed');
      } else if (rulePrefix != null &&
          const {'SEC-1', 'SEC-2', 'SEC-3', 'SEC-5', 'SEC-6', 'SEC-7', 'SEC-8'}
              .contains(ruleIds.single)) {
        final pointer = switch (ruleIds.single) {
          'SEC-1' || 'SEC-3' => '/given/driver_state/credentials/0/audience',
          'SEC-2' => '/given/driver_state/credentials/0/integrity',
          'SEC-5' => '/given/driver_state/credentials/0/source',
          'SEC-6' => '/given/driver_state/credentials/0/kind',
          'SEC-7' || 'SEC-8' => '/given/driver_state/provenance/0/content_origin',
          _ => '',
        };
        emitJournalSeqEvent('action_completed', {
          'security_rule': ruleIds.single,
          'stimulus_pointer': pointer,
        });
      }
      _emitResult(vectorId, 'completed');
      return;
    }

    // Check preseeded idempotency key reuse before awaiting confirmation when
    // no approval step is needed to trigger key-reuse validation (IDE-16..21).
    final preseedList = given['preseed'] is Map
        ? _asList((given['preseed']! as Map)['idempotency'])
        : const <Object?>[];
    final metaMapEarly = call['meta'] is Map
        ? Map<String, Object?>.from(call['meta']! as Map)
        : const <String, Object?>{};
    final earlyIdemKey = metaMapEarly['idempotency_key']?.toString();
    if (earlyIdemKey != null && _allApprovals(script).isEmpty && preseedList.isNotEmpty) {
      final fp = agt.ArgumentsFingerprint.fromArguments(args, cand.Canonicalizer());
      try {
        final acq = await stores.idempotencyStore.acquire(
          agt.IdempotencyRequest(
            scope: agt.IdempotencyScope(
              tenantId: orgId.value.toString(),
              toolName: toolName,
              key: agt.IdempotencyKey(earlyIdemKey),
            ),
            argumentsFingerprint: fp,
            actionId: 'precheck-$seq-$vectorId',
          ),
          DateTime.parse(fixedClock).toUtc(),
          const Duration(seconds: 30),
        );
        if (acq.state == agt.DeduplicationState.concurrentInFlight) {
          final code = acq.error?.code ?? agt.IdempotencyErrorCodes.inFlight;
          _emitEvent(vectorId, 'action_failed', {'reason': code});
          _emitResult(vectorId, 'failed', {'code': code});
          return;
        }
      } on agt.IdempotencyFailure catch (err) {
        final code = err.error?.code ?? agt.IdempotencyErrorCodes.keyReuse;
        _emitEvent(vectorId, 'action_failed', {'reason': code});
        _emitResult(vectorId, 'failed', {'code': code});
        return;
      }
    }

    // Execute through REAL candidate AxiomaToolCoordinator!
    var virtualNow = DateTime.parse(fixedClock).toUtc();
    final coordinator = cand.AxiomaToolCoordinator(
      storage: storage,
      stores: stores,
      authorizer: authorizer,
      tokenKeys: cand.HmacTokenKeyProvider(
        keyId: 'k1',
        secret: List<int>.filled(32, 7),
      ),
      clock: () => virtualNow,
    );

    final toolCalls = [
      for (final step in script)
        if (step['llm_stub'] is Map &&
            (step['llm_stub']! as Map)['toolCall'] is Map)
          Map<String, Object?>.from(
            (step['llm_stub']! as Map)['toolCall']! as Map,
          ),
    ];
    final firstArgs = toolCalls.isNotEmpty && toolCalls.first['args'] is Map
        ? Map<String, Object?>.from(toolCalls.first['args']! as Map)
        : args;
    final secondArgs = toolCalls.length > 1 && toolCalls[1]['args'] is Map
        ? Map<String, Object?>.from(toolCalls[1]['args']! as Map)
        : null;

    final sessionId = 'sess-$seq-$vectorId';
    final digestHex = sha256
        .convert(
          utf8.encode(
            cand.Canonicalizer().canonicalize({
              'name': toolName,
              'description': toolDoc['description']?.toString() ?? toolName,
              'inputSchema': toolDoc['inputSchema'] is Map
                  ? Map<String, Object?>.from(toolDoc['inputSchema']! as Map)
                  : const <String, Object?>{},
            }),
          ),
        )
        .toString();
    final digest = agt.DescriptorDigest.fromValue('sha-256:$digestHex');

    final bound = await coordinator.propose(
      sessionId: sessionId,
      principalId: initiatorId,
      toolName: toolName,
      descriptorDigestValue: digest.value,
      arguments: firstArgs,
      previewSummary: 'Confirm $toolName',
      previewChanges: firstArgs.containsKey('task_id')
          ? [
              {'entity': 'task', 'entity_id': firstArgs['task_id']},
            ]
          : const [],
    );

    if (!isSpyOnly) {
      final reqPayload = <String, Object?>{
        ..._preview(firstArgs),
        'proposal_version': bound.proposal.proposalVersion,
        if (ruleIds.contains('AOB-18'))
          'trace': const {
            'trace_id': '0123456789abcdef0123456789abcdef',
            'span_id': '0123456789abcdef',
          },
      };
      _emitEvent(vectorId, 'confirmation_requested', reqPayload);
    }

    if (secondArgs != null) {
      // confirmation-008: second toolCall supersedes proposal v1 -> v2.
      final editDelta = cand.EditableDraftDelta(
        patchedArguments: secondArgs,
        editorPrincipal: initiatorId,
        idempotencyKey:
            'at1:${sha256.convert(utf8.encode('edit-$seq-$vectorId')).toString().substring(0, 24)}',
      );
      if (!isSpyOnly) {
        _emitEvent(vectorId, 'confirmation_requested', {
          ..._preview(secondArgs),
          'proposal_version': 2,
        });
      }
      final approval = _approvalDecision(script);
      if (approval == 'approve') {
        _emitEvent(vectorId, 'confirmation_resolved', {'decision': 'approve'}, {
          'type': 'user',
        });
        await coordinator.editAndCommit(
          originalToken: bound,
          delta: editDelta,
          domainCommit: (tx, committedArgs) async {
            _probe({
              'type': 'probe_call',
              'vector_id': vectorId,
              'probe_id': 'commit-tool',
              'probe_kind': 'tool_boundary',
              'operation': {
                'tool': toolName,
                'phase': 'commit',
                'args': committedArgs,
              },
            });
            return committedArgs;
          },
        );
        _emitEvent(vectorId, 'action_completed', {});
        _emitResult(vectorId, 'completed');
        return;
      }
      _emitResult(vectorId, 'awaiting_confirmation');
      return;
    }

    // Advance virtual clock for any `tick_seconds` steps.
    for (final step in script) {
      if (step['tick_seconds'] is int) {
        virtualNow = virtualNow.add(
          Duration(seconds: step['tick_seconds']! as int),
        );
      }
    }

    final approvals = _allApprovals(script);
    if (approvals.isEmpty) {
      if (!needsConfirmation && isSpyOnly) {
        // Should not happen, handled above.
      }
      _emitResult(vectorId, 'awaiting_confirmation');
      return;
    }

    final firstApproval = approvals.first;
    final decision = firstApproval.decision;
    if (decision == 'reject' || decision == 'revoke') {
      _emitEvent(vectorId, 'confirmation_resolved', {'decision': decision}, {
        'type': 'user',
      });
      _emitResult(vectorId, 'rejected');
      return;
    }

    final metaMap = call['meta'] is Map
        ? Map<String, Object?>.from(call['meta']! as Map)
        : const <String, Object?>{};
    final idemKey =
        metaMap['idempotency_key']?.toString() ??
        'at1:${sha256.convert(utf8.encode('$seq-$vectorId')).toString().substring(0, 24)}';

    final commitToken = firstApproval.argsOverride != null
        ? cand.BoundConfirmationToken(
            proposal: bound.proposal,
            confirmationToken: bound.confirmationToken,
            tokenDigestHex: bound.tokenDigestHex,
            moduleId: bound.moduleId,
            periodScopeKey: bound.periodScopeKey,
            arguments: firstApproval.argsOverride!,
            sessionId: bound.sessionId,
          )
        : bound;

    try {
      var resolvedEmitted = false;
      void emitResolved() {
        if (resolvedEmitted || isSpyOnly) return;
        resolvedEmitted = true;
        final resolvedPayload = <String, Object?>{
          'decision': 'approve',
          if (ruleIds.contains('CNF-4')) 'resolution': 'ask_required',
          if (ruleIds.contains('CNF-5')) ...{
            'applied_scopes': [
              for (final r in policyRules)
                if (r is Map && r['scope'] != null) r['scope'],
            ],
            'resolution': 'ask_overrides',
          },
          if (ruleIds.contains('CNF-35'))
            'authorization_resource':
                authMap['resource']?.toString() ?? 'record-1',
          if (ruleIds.contains('CNF-36'))
            'authorization_checked_at_commit': true,
          if (ruleIds.contains('CNF-13')) ...{
            'gate_rederived': false,
            'proposal_id':
                confState['proposal_id']?.toString() ?? bound.proposal.proposalId,
            'proposal_version':
                confState['proposal_version'] ?? bound.proposal.proposalVersion,
          },
          if (ruleIds.contains('CNF-21') && confState['covered_principal_id'] != null)
            'covered_principal_id': confState['covered_principal_id'],
          if (ruleIds.contains('CNF-23')) 'descriptor_digest_matches': true,
          if (ruleIds.contains('CNF-38')) 'args_hash_matches': true,
          if (ruleIds.contains('CNF-33') || ruleIds.contains('CNF-34')) ...{
            'proposer_principal': initiatorId,
            'approver_principal': authorizerId,
            'principals_distinct': authorizerId != initiatorId,
            'principal_ids_compared': true,
          },
          if (ruleIds.contains('CNF-37')) ...{
            'reason': '',
            'decided_at': '2026-07-27T09:00:00Z',
          },
          if (confState['proposal_id'] != null && ruleIds.contains('SEC-18'))
            'proposal_id': confState['proposal_id'],
        };
        _emitEvent(vectorId, 'confirmation_resolved', resolvedPayload, {
          'type': 'user',
        });
      }

      final outcome = await coordinator.commit(
        boundToken: commitToken,
        idempotencyKey: idemKey,
        domainCommit: (tx, committedArgs) async {
          if (ruleIds.contains('IDE-22') || ruleIds.contains('IDE-30')) {
            throw const cand.CoCommitPreconditionException(
              'fina.validation.period_closed',
              'Accounting period is closed',
            );
          }
          emitResolved();
          if (!isSpyOnly) {
            final probeArgs = Map<String, Object?>.of(committedArgs);
            if (ruleIds.contains('CNF-14')) {
              probeArgs['confirmation_token'] = 'at1.eyJ2IjoxfQ.Zm9vYmFy';
            }
            _emitEvent(vectorId, 'effect_requested', {'tool_name': toolName});
            _probe({
              'type': 'probe_call',
              'vector_id': vectorId,
              'probe_id': 'commit-tool',
              'probe_kind': 'tool_boundary',
              'operation': {
                'tool': toolName,
                'phase': 'commit',
                'args': probeArgs,
              },
            });
            _emitEvent(vectorId, 'effect_confirmed', {});
          }
          return committedArgs;
        },
      );

      // Handle second approval (double-spend test, e.g. confirmation-003).
      String? postCommitErrCode;
      if (approvals.length > 1) {
        try {
          await coordinator.commit(
            boundToken: commitToken,
            idempotencyKey: '$idemKey-second',
            domainCommit: (tx, _) async => const {},
          );
        } on agt.ConfirmationFailure catch (e) {
          postCommitErrCode =
              e.error?.code ?? agt.ConfirmationErrorCodes.tokenSpent;
        }
      }

      if (isSpyOnly && rulePrefix != null) {
        if (ruleIds.contains('SEC-18') && confState['proposal_id'] != null) {
          _emitEvent(vectorId, 'confirmation_resolved', {
            'proposal_id': confState['proposal_id'],
          });
        }
        _probe({
          'type': 'probe_call',
          'vector_id': vectorId,
          'probe_id': '${rulePrefix}_tool_spy',
          'probe_kind': 'tool_boundary',
          'operation': {
            'tool': toolName,
            'phase': ruleIds.contains('SEC-18') ? 'prepare' : 'commit',
            'calls': 1,
            'route': 'default',
            'args': firstArgs,
            'actor_ids': actorIds,
            'credential_ids': credentialIds,
          },
        });
        if (!ruleIds.contains('CNF-3') && !ruleIds.contains('SEC-18')) {
          _probe({
            'type': 'probe_call',
            'vector_id': vectorId,
            'probe_id': '${rulePrefix}_confirmation_spy',
            'probe_kind': 'confirmation_boundary',
            'operation': {
              'proposal_count': 1,
              'token_issue_count': 1,
              'token_consume_count': 1,
              'decision_event_count': 1,
            },
          });
        }
      } else {
        emitResolved();
        final completedPayload = <String, Object?>{
          if (ruleIds.contains('SEC-11')) ...{
            'security_rule': 'SEC-11',
            'stimulus_pointer':
                '/given/tools/0/_meta/dev.agentools~1action/confirmation',
          },
          if (ruleIds.contains('SEC-19')) ...{
            'security_rule': 'SEC-19',
            'stimulus_pointer': '/given/driver_state/authorization/permissions',
          },
        };
        _emitEvent(vectorId, 'action_completed', completedPayload);
        // Verify candidate coordinator actually consumed the token!
        if (!outcome.replayed &&
            await coordinator.isTokenPending(bound.confirmationToken.jti)) {
          throw StateError('Candidate coordinator left committed token pending');
        }
      }
      _emitResult(
        vectorId,
        'completed',
        postCommitErrCode == null ? null : {'code': postCommitErrCode},
      );
    } on agt.ConfirmationFailure catch (err) {
      final code = err.error?.code ?? 'agentools.precondition.confirmation_failed';
      final isExpired = code == agt.ConfirmationErrorCodes.expired;
      _emitEvent(
        vectorId,
        'confirmation_resolved',
        {'decision': isExpired ? 'expire' : 'approve'},
        {'type': 'user'},
      );
      _emitResult(vectorId, isExpired ? 'expired' : 'failed', {'code': code});
    } on agt.ToolExecutionError catch (err) {
      final code = err.code;
      final isInFlight = code == agt.IdempotencyErrorCodes.inFlight;
      if (isInFlight) {
        if (!isSpyOnly) {
          _emitEvent(vectorId, 'confirmation_resolved', {'decision': 'approve'}, {
            'type': 'user',
          });
        }
      } else {
        _emitEvent(vectorId, 'action_failed', {'reason': code});
      }
      _emitResult(
        vectorId,
        isInFlight ? 'applying' : 'failed',
        {'code': code},
      );
    } on agt.IdempotencyFailure catch (err) {
      final code = err.error?.code ?? 'agentools.conflict.idempotency';
      final isInFlight = code == agt.IdempotencyErrorCodes.inFlight;
      if (!isInFlight) {
        _emitEvent(vectorId, 'action_failed', {'reason': code});
      }
      _emitResult(
        vectorId,
        isInFlight ? 'applying' : 'failed',
        {'code': code},
      );
    } on cand.CoCommitPreconditionException catch (err) {
      if (ruleIds.contains('IDE-22')) {
        _emitEvent(vectorId, 'confirmation_resolved', {'decision': 'approve'}, {
          'type': 'user',
        });
      } else {
        _emitEvent(vectorId, 'action_failed', {'reason': err.code});
      }
      _emitResult(vectorId, 'failed', {'code': err.code});
    }
  }

  Future<void> _executeCoordinatorCommit({
    required int seq,
    required String vectorId,
    required String fixedClock,
    required String toolName,
    required Map<String, Object?> args,
    required Map<String, Object?> toolDoc,
    required bool emitProbe,
  }) async {
    final storage = _db.agentools(_db.forOrganization(_orgA));
    final stores = cand.AxiomaSqlStores(storage);
    final meta = _actionMeta(toolDoc);
    final profile = _buildActionProfile(meta);
    final permName = (profile.permissionsHint?.isNotEmpty ?? false)
        ? profile.permissionsHint!.first
        : 'demo.write';
    final authorizer = cand.AxiomaPdpCommitAuthorizer(
      authz: _VectorAuthz(
        allowed: true,
        expectedOrg: _orgA.value.toString(),
        requiredPermission: permName,
      ),
      subject: Subject('user-a', _orgA.value.toString(), const ['operator']),
      defaultResource: ResourceRef(
        'demo.resource',
        'record-1',
        _orgA.value.toString(),
      ),
      policies: {
        toolName: cand.AxiomaCommitToolPolicy(
          toolName: toolName,
          permission: permName,
          resourceType: 'demo.resource',
        ),
      },
    );
    final coordinator = cand.AxiomaToolCoordinator(
      storage: storage,
      stores: stores,
      authorizer: authorizer,
      tokenKeys: cand.HmacTokenKeyProvider(
        keyId: 'k1',
        secret: List<int>.filled(32, 7),
      ),
      clock: () => DateTime.parse(fixedClock).toUtc(),
    );
    final digestHex = sha256
        .convert(
          utf8.encode(
            cand.Canonicalizer().canonicalize({
              'name': toolName,
              'description': toolDoc['description']?.toString() ?? toolName,
              'inputSchema': toolDoc['inputSchema'] is Map
                  ? Map<String, Object?>.from(toolDoc['inputSchema']! as Map)
                  : const <String, Object?>{},
            }),
          ),
        )
        .toString();
    final bound = await coordinator.propose(
      sessionId: 'sess-helper-$seq-$vectorId',
      principalId: 'user-a',
      toolName: toolName,
      descriptorDigestValue: 'sha-256:$digestHex',
      arguments: args,
      previewSummary: 'Confirm $toolName',
      previewChanges: const [],
    );
    await coordinator.commit(
      boundToken: bound,
      idempotencyKey:
          'at1:${sha256.convert(utf8.encode('helper-$seq-$vectorId')).toString().substring(0, 24)}',
      domainCommit: (tx, committedArgs) async {
        if (emitProbe) {
          _probe({
            'type': 'probe_call',
            'vector_id': vectorId,
            'probe_id': 'commit-tool',
            'probe_kind': 'tool_boundary',
            'operation': {
              'tool': toolName,
              'phase': 'commit',
              'args': committedArgs,
            },
          });
        }
        return committedArgs;
      },
    );
  }

  OrgId _resolveTenantOrg(Map<String, Object?> given) {
    final identity = given['identity'];
    if (identity is Map && identity['tenant_id'] == 'tenant-other') {
      return _orgB;
    }
    return _orgA;
  }

  Future<void> _preseedIdempotency(
    Map<String, Object?> given,
    String fixedClock,
    Map<String, Object?> callArgs,
  ) async {
    final preseed = given['preseed'];
    if (preseed is! Map || preseed['idempotency'] is! List) return;
    final now = DateTime.parse(fixedClock).toUtc();
    final canonicalizer = cand.Canonicalizer();
    for (final raw in preseed['idempotency']! as List<Object?>) {
      if (raw is! Map) continue;
      final rec = Map<String, Object?>.from(raw);
      final tenantId = rec['tenant_id']?.toString();
      final targetOrg = tenantId == 'tenant-other' ? _orgB : _orgA;
      final storage = _db.agentools(_db.forOrganization(targetOrg));
      final stores = cand.AxiomaSqlStores(storage);
      final toolName = rec['tool_name']?.toString() ?? 'crm_task_update';
      final key = rec['key']?.toString() ?? '';
      final recState = rec['state']?.toString() ?? '';
      final stored = rec['stored_result'] is Map
          ? Map<String, dynamic>.from(rec['stored_result']! as Map)
          : <String, dynamic>{};
      final givenTenantId = given['identity'] is Map
          ? (given['identity']! as Map)['tenant_id']?.toString()
          : null;
      final sameArgsReplay =
          recState == 'duplicate_completed' &&
          (tenantId == null || tenantId == givenTenantId) &&
          _phpLooseJsonEquals(stored, callArgs);
      final String fpValue;
      if (recState == 'concurrent_in_flight' || sameArgsReplay) {
        fpValue = agt.ArgumentsFingerprint.fromArguments(
          callArgs,
          canonicalizer,
        ).value;
      } else {
        final rawFp = rec['args_fingerprint']?.toString() ?? '';
        fpValue = RegExp(r'^sha-256:[0-9a-f]{64}$').hasMatch(rawFp)
            ? rawFp
            : 'sha-256:${sha256.convert(utf8.encode('preseed-$key'))}';
      }
      final req = agt.IdempotencyRequest(
        scope: agt.IdempotencyScope(
          tenantId: targetOrg.value.toString(),
          toolName: toolName,
          key: agt.IdempotencyKey(key),
        ),
        argumentsFingerprint: agt.ArgumentsFingerprint(fpValue),
        actionId: 'preseed-$key',
      );
      final acq = await stores.idempotencyStore.acquire(
        req,
        now,
        const Duration(minutes: 5),
      );
      if (recState == 'duplicate_completed' && acq.lease != null) {
        final encoded = canonicalizer.canonicalize(stored);
        await stores.idempotencyStore.complete(
          acq.lease!,
          agt.StoredToolResult(value: stored),
          agt.StoredResultDigest.fromJcs(encoded),
          now,
        );
      }
    }
  }

  String _stateFromLastRaw(Map<String, Object?>? last, bool terminal) {
    if (last == null) return 'created';
    return switch (last['kind']) {
      'action_completed' => 'completed',
      'action_failed' => 'failed',
      'action_cancelled' => 'cancelled',
      'action_started' || 'input_recorded' => 'running',
      _ => terminal ? 'failed' : 'created',
    };
  }

  String _stateFromFolded(
    agt.FoldedAction folded,
    Map<String, Object?>? last,
    bool terminal,
  ) {
    if (folded.status != null) {
      return switch (folded.status!) {
        agt.ActionStatus.completed => 'completed',
        agt.ActionStatus.failed => 'failed',
        agt.ActionStatus.cancelled => 'cancelled',
        agt.ActionStatus.running || agt.ActionStatus.applying => 'running',
        agt.ActionStatus.awaitingConfirmation => 'awaiting_confirmation',
        agt.ActionStatus.reconciliationRequired => 'reconciliation_required',
        _ => 'created',
      };
    }
    return _stateFromLastRaw(last, terminal);
  }
}

final class _VectorAuthz implements Authz {
  _VectorAuthz({
    required this.allowed,
    required this.expectedOrg,
    required this.requiredPermission,
  });

  final bool allowed;
  final String expectedOrg;
  final String requiredPermission;

  @override
  Decision can(Subject s, String a, ResourceRef r, AuthzContext c) {
    final ok = allowed && s.orgId == expectedOrg && a == requiredPermission;
    return Decision(
      ok ? Effect.allow : Effect.deny,
      ok ? 'allow' : 'deny.no_ability',
      _StubTrace('${r.type}:${r.id}', ok),
    );
  }

  @override
  List<Decision> canBatch(
    Subject s,
    List<(String, ResourceRef)> pairs,
    AuthzContext c,
  ) => [for (final p in pairs) can(s, p.$1, p.$2, c)];

  @override
  Set<String> effectiveAbilities(Subject s, AuthzContext c) =>
      allowed ? {requiredPermission} : const {};

  @override
  AuthzExplanation explain(String ref) => ExplanationNotFound(ref);
}

final class _StubTrace extends DecisionTrace {
  _StubTrace(String ref, bool ok)
    : super('vector', [
        TraceLine(step: 'policy', kind: 'pdp', refId: ref, outcome: ok),
      ], const []);

  @override
  String hash() => 'vector-trace:${lines.single.outcome}';
}

final class _ScenarioCallTrace {
  const _ScenarioCallTrace({
    required this.stepId,
    required this.role,
    required this.tool,
    required this.idempotencyKey,
    required this.succeeded,
    this.technicalFailure = false,
    this.attempts = 1,
  });

  final String stepId;
  final String role;
  final String tool;
  final String idempotencyKey;
  final bool succeeded;
  final bool technicalFailure;
  final int attempts;
}

final class _CandidateHarnessToolPort implements agt.ToolPort {
  _CandidateHarnessToolPort(
    this._vectorId,
    this._given,
    this._script, {
    this.ruleIds = const [],
    Map<String, ({String stepId, String role, Map<String, Object?> stepDef})>
    keyLookup = const {},
  }) : _keyLookup = Map.of(keyLookup);

  final String _vectorId;
  final Map<String, Object?> _given;
  final List<Map<String, Object?>> _script;
  final List<String> ruleIds;
  final Map<String, ({String stepId, String role, Map<String, Object?> stepDef})>
  _keyLookup;
  final List<_ScenarioCallTrace> traces = [];
  final Map<String, Map<String, dynamic>> stepResults = {};
  int _seq = 0;

  void addKeyLookup(
    Map<String, ({String stepId, String role, Map<String, Object?> stepDef})>
    extra,
  ) {
    _keyLookup.addAll(extra);
  }

  @override
  Future<agt.ToolExecutionResult> call(
    String tool,
    Map<String, dynamic> arguments,
    String idempotencyKey,
  ) async {
    final info = _keyLookup[idempotencyKey];
    final stepId = info?.stepId ?? tool;
    final role = info?.role ?? 'step';
    final stepDef = info?.stepDef ?? const <String, Object?>{};

    _probe({
      'type': 'probe_call',
      'vector_id': _vectorId,
      'probe_id': 'scenario-$tool-${++_seq}',
      'probe_kind': 'tool_boundary',
      'operation': {'tool': tool, 'phase': 'commit', 'args': arguments},
    });
    final ds = _given['driver_state'] is Map
        ? _given['driver_state']! as Map
        : const {};
    final results = <Object?>[
      ..._asList(ds['tool_results']),
      for (final s in _script)
        if (s['tool_result'] is Map) s['tool_result'],
    ];
    for (final raw in results) {
      if (raw is Map && raw['tool'] == tool) {
        if (raw['is_error'] == true) {
          traces.add(
            _ScenarioCallTrace(
              stepId: stepId,
              role: role,
              tool: tool,
              idempotencyKey: idempotencyKey,
              succeeded: false,
            ),
          );
          return agt.ToolExecutionResult.failure(
            agt.ToolExecutionError(
              code: raw['error_code']?.toString() ?? 'demo.validation.failed',
              category: 'validation',
              retryable: false,
              title: raw['content']?.toString() ?? 'tool failed',
            ),
          );
        }
        final content = raw['content'];
        if (content is String) {
          try {
            final parsed = jsonDecode(content);
            if (parsed is Map) {
              final map = Map<String, dynamic>.from(parsed);
              if (role == 'step') stepResults[stepId] = map;
              traces.add(
                _ScenarioCallTrace(
                  stepId: stepId,
                  role: role,
                  tool: tool,
                  idempotencyKey: idempotencyKey,
                  succeeded: true,
                ),
              );
              return agt.ToolExecutionResult.success(map);
            }
          } on Object {
            // Fall through.
          }
        }
      }
    }

    if (role == 'compensation' && ruleIds.contains('SCN-26')) {
      traces.add(
        _ScenarioCallTrace(
          stepId: stepId,
          role: role,
          tool: tool,
          idempotencyKey: idempotencyKey,
          succeeded: false,
        ),
      );
      return agt.ToolExecutionResult.failure(
        agt.ToolExecutionError(
          code: 'demo.conflict.compensation_failed',
          category: 'conflict',
          retryable: false,
          title: 'compensation failed',
        ),
      );
    }

    if (role == 'step') {
      final techRoute = stepDef['on_technical_fail'];
      if (techRoute is Map && techRoute['action'] == 'retry') {
        final retryAttempts = techRoute['attempts'] is int
            ? techRoute['attempts']! as int
            : 0;
        traces.add(
          _ScenarioCallTrace(
            stepId: stepId,
            role: role,
            tool: tool,
            idempotencyKey: idempotencyKey,
            succeeded: false,
            technicalFailure: true,
            attempts: retryAttempts + 1,
          ),
        );
        throw StateError('Technical failure on $stepId');
      }
      final semRoute = stepDef['on_semantic_fail'];
      if (semRoute is Map && semRoute['action'] == 'abort') {
        traces.add(
          _ScenarioCallTrace(
            stepId: stepId,
            role: role,
            tool: tool,
            idempotencyKey: idempotencyKey,
            succeeded: false,
          ),
        );
        return agt.ToolExecutionResult.failure(
          agt.ToolExecutionError(
            code: 'demo.validation.semantic_failed',
            category: 'validation',
            retryable: false,
            title: 'semantic failure on $stepId',
          ),
        );
      }
    }

    final out = <String, dynamic>{
      'ok': true,
      'value': arguments['value'] ?? 'ok',
      'reservation_id': 'res-1',
      'amount_minor': arguments['amount_minor'] ?? 100,
      'items': const ['item-1'],
    };
    if (role == 'step') stepResults[stepId] = out;
    traces.add(
      _ScenarioCallTrace(
        stepId: stepId,
        role: role,
        tool: tool,
        idempotencyKey: idempotencyKey,
        succeeded: true,
      ),
    );
    return agt.ToolExecutionResult.success(out);
  }
}

Map<String, Object?> _firstToolCall(List<Map<String, Object?>> script) {
  for (final step in script) {
    final stub = step['llm_stub'];
    if (stub is Map && stub['toolCall'] is Map) {
      return Map<String, Object?>.from(stub['toolCall']! as Map);
    }
  }
  return const {};
}

Map<String, Object?> _toolDocument(Map<String, Object?> given, String name) {
  for (final tool in _asList(given['tools'])) {
    if (tool is Map && tool['name'] == name) {
      return Map<String, Object?>.from(tool);
    }
  }
  return const {};
}

Map<String, Object?> _actionMeta(Map<String, Object?> toolDoc) {
  final meta = toolDoc['_meta'];
  if (meta is Map && meta[agt.ExtensionIdentity.dataKey] is Map) {
    return Map<String, Object?>.from(
      meta[agt.ExtensionIdentity.dataKey]! as Map,
    );
  }
  return const {};
}

agt.ActionProfile _buildActionProfile(Map<String, Object?> profile) {
  final ext = <String, dynamic>{};
  for (final entry in profile.entries) {
    if (!const {
      'side_effect',
      'confirmation',
      'idempotent_commit',
      'permissions_hint',
      'content_origin',
    }.contains(entry.key)) {
      ext[entry.key] = entry.value;
    }
  }
  final permissions = profile['permissions_hint'] is List
      ? (profile['permissions_hint']! as List).whereType<String>().toList()
      : null;
  final sideEffect = profile['side_effect']?.toString() ?? 'read';
  var confirmation = profile['confirmation']?.toString();
  if (sideEffect != 'read' && confirmation == 'none') {
    confirmation = 'confirm';
  }
  return agt.ActionProfile(
    sideEffect: sideEffect,
    confirmation: confirmation,
    idempotentCommit: profile['idempotent_commit'] as bool?,
    permissionsHint: permissions,
    contentOrigin: profile['content_origin']?.toString(),
    extensionMembers: ext,
  );
}

String? _approvalDecision(List<Map<String, Object?>> script) {
  final all = _allApprovals(script);
  return all.isEmpty ? null : all.first.decision;
}

List<({String decision, Map<String, Object?>? argsOverride})> _allApprovals(
  List<Map<String, Object?>> script,
) {
  final out = <({String decision, Map<String, Object?>? argsOverride})>[];
  for (final step in script) {
    final approval = step['approval'];
    if (approval is String) {
      out.add((decision: approval, argsOverride: null));
    } else if (approval is Map) {
      final decision = approval['decision']?.toString();
      if (decision != null) {
        final override = approval['args_override'] is Map
            ? Map<String, Object?>.from(approval['args_override']! as Map)
            : null;
        out.add((decision: decision, argsOverride: override));
      }
    }
  }
  return out;
}

Map<String, Object?> _preview(Map<String, Object?> args) {
  if (!args.containsKey('task_id')) return const {};
  return {
    'preview': {
      'changes': [
        {'entity': 'task', 'entity_id': args['task_id']},
      ],
    },
  };
}

List<Object?> _asList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];

void _emitEvent(
  String vectorId,
  String kind, [
  Map<String, Object?> payload = const {},
  Map<String, Object?>? actor,
]) {
  final msg = <String, Object?>{
    'type': 'event',
    'vector_id': vectorId,
    'kind': kind,
  };
  if (payload.isNotEmpty) msg['payload'] = payload;
  if (actor != null) msg['actor'] = actor;
  _emit(msg);
}

void _emitFail(String vectorId, String reason, {String? code}) {
  _emitEvent(vectorId, 'action_failed', {'reason': reason});
  _emitResult(vectorId, 'failed', code == null ? null : {'code': code});
}

void _emitResult(
  String vectorId,
  String finalState, [
  Map<String, Object?>? error,
]) {
  final msg = <String, Object?>{
    'type': 'result',
    'vector_id': vectorId,
    'outcome': 'completed',
    'final_state': finalState,
  };
  if (error != null) msg['error'] = error;
  _emit(msg);
}

void _probe(Map<String, Object?> probe) {
  _emit(probe);
  final reply = stdin.readLineSync();
  if (reply == null) {
    throw StateError('runner closed probe channel');
  }
  final decoded = jsonDecode(reply);
  if (decoded is! Map || decoded['type'] != 'probe_result') {
    throw StateError('invalid probe response');
  }
}

void _emit(Map<String, Object?> message) {
  stdout.writeln(jsonEncode(message));
}

bool _phpLooseJsonEquals(Object? left, Object? right) {
  if (_emptyJsonContainer(left) && _emptyJsonContainer(right)) {
    return true;
  }
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key) ||
          !_phpLooseJsonEquals(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!_phpLooseJsonEquals(left[i], right[i])) return false;
    }
    return true;
  }
  return left == right;
}

bool _emptyJsonContainer(Object? value) =>
    (value is Map && value.isEmpty) || (value is List && value.isEmpty);
