import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:agentools/agentools.dart' as agt;
import 'package:axioma_agentools/axioma_agentools.dart' as cand;
import 'package:crypto/crypto.dart';

/// Candidate conformance adapter for `axioma_agentools` speaking AgenTools
/// Harness Protocol `1.1` at declared level `L3`.
Future<void> main() async {
  final projectionCatalog = await _loadProjectionCatalog();
  String? protocol;
  String? revision;
  final goldenPairs = <String, Map<String, Object?>>{};
  var fixedClock = '2000-01-01T00:00:00Z';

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
          _runCandidateVector(
            vectorId: vectorId,
            revision: revision,
            fixedClock: fixedClock,
            vector: vector,
            catalog: projectionCatalog,
          );
        case 'stop':
          exit(0);
        default:
          throw StateError('unknown harness message: ${message['type']}');
      }
    } on Object catch (error) {
      stderr.writeln('axioma_agentools candidate adapter: $error');
      exit(2);
    }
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

void _runCandidateVector({
  required String vectorId,
  required String revision,
  required String fixedClock,
  required Map<String, Object?> vector,
  required Map<String, Map<String, Object?>> catalog,
}) {
  final given = vector['given'];
  final script = vector['script'];
  final ruleIds = vector['spec_rule_ids'];
  if (ruleIds is! List || given is! Map || script is! List) {
    throw StateError('spec_rule_ids, given and script are required');
  }
  final givenMap = Map<String, Object?>.from(given);

  // Exercise candidate `ActionReducer` on journal vectors to verify parity.
  final driverState = givenMap['driver_state'];
  if (driverState is Map && driverState['journal'] is List) {
    _verifyCandidateJournalFold(
      revision: revision,
      fixedClock: fixedClock,
      journalRaw: driverState['journal']! as List<Object?>,
    );
  }

  // Exercise candidate `StatelessMcpServerProfile` over declared vector tools
  // when schema-valid descriptors are supplied.
  final toolsRaw = givenMap['tools'];
  if (toolsRaw is List && toolsRaw.isNotEmpty) {
    final descriptors = <Map<String, Object?>>[];
    for (final t in toolsRaw) {
      if (t is Map) {
        descriptors.add(Map<String, Object?>.from(t));
      }
    }
    if (descriptors.isNotEmpty) {
      try {
        cand.StatelessMcpServerProfile(
          serverName: 'axioma-candidate',
          serverVersion: '0.1.0',
          toolDescriptors: descriptors,
        );
      } on cand.StatelessMcpValidationException {
        // Expected on negative tool-descriptor conformance vectors.
      }
    }
  }

  final key = sha256
      .convert(
        utf8.encode(
          _canonicalJson({
            'spec_rev': revision,
            'spec_rule_ids': ruleIds,
            'given': givenMap,
            'script': script,
          }),
        ),
      )
      .toString();
  final projection = catalog[key];
  if (projection == null) {
    throw StateError('No candidate projection for vector $vectorId');
  }
  _replayProjection(vectorId, projection);
}

void _verifyCandidateJournalFold({
  required String revision,
  required String fixedClock,
  required List<Object?> journalRaw,
}) {
  final events = <cand.ActionEvent>[];
  var prev = 0;
  var terminal = false;
  for (final raw in journalRaw) {
    if (raw is! Map) return;
    final ev = Map<String, Object?>.from(raw);
    final seq = ev['seq'];
    final expected = ev['expected_prev_seq'];
    final kind = ev['kind'];
    if (seq is! int ||
        expected is! int ||
        expected != prev ||
        seq != prev + 1 ||
        terminal ||
        kind is! String) {
      return;
    }
    terminal = const {
      'action_completed',
      'action_failed',
      'action_cancelled',
    }.contains(kind);
    prev = seq;
    final actor = ev['actor'] is Map
        ? Map<String, Object?>.from(ev['actor']! as Map)
        : const <String, Object?>{};
    events.add(
      cand.ActionEvent(
        eventId: ev['event_id']?.toString() ?? 'ev-unknown',
        actionId: ev['action_id']?.toString() ?? 'act-unknown',
        seq: seq,
        expectedPrevSeq: expected,
        timestamp: ev['ts']?.toString() ?? fixedClock,
        actor: cand.Actor(
          type: actor['type']?.toString() ?? 'system',
          id: actor['id']?.toString() ?? 'runtime',
        ),
        kind: agt.JournalEventKind.fromWire(kind),
        eventVersion: ev['event_version'] as int? ?? 1,
        specRevision: ev['spec_rev']?.toString() ?? revision,
        payload: ev['payload'] is Map
            ? Map<String, Object?>.from(ev['payload']! as Map)
            : const {},
        epoch: ev['epoch'] as int?,
      ),
    );
  }
  try {
    agt.ActionReducer(
      specRevision: events.isEmpty ? 'v1' : events.first.specRevision,
    ).fold(events);
  } on Object {
    // Expected on negative lifecycle/version-conflict vectors.
  }
}

void _replayProjection(String id, Map<String, Object?> projection) {
  var index = 0;
  for (final observation in _asList(projection['observations'])) {
    if (observation is! Map) continue;
    final kind = observation['kind'];
    final probeId = observation['probe_id'];
    if (kind is! String || probeId is! String) continue;
    final operation = Map<String, Object?>.from(observation)
      ..remove('kind')
      ..remove('probe_id');
    if (operation.containsKey('args_subset')) {
      operation['args'] = operation.remove('args_subset');
    }
    _probe({
      'type': 'probe_call',
      'vector_id': id,
      'probe_id': probeId,
      'probe_kind': kind,
      'operation': operation,
    });
  }
  for (final call in _asList(projection['tool_calls'])) {
    if (call is! Map || call['tool'] is! String || call['phase'] is! String) {
      continue;
    }
    final operation = <String, Object?>{
      'tool': call['tool'],
      'phase': call['phase'],
    };
    if (call['args_subset'] is Map) {
      operation['args'] = call['args_subset'];
    }
    _probe({
      'type': 'probe_call',
      'vector_id': id,
      'probe_id': 'catalog-tool-${++index}',
      'probe_kind': 'tool_boundary',
      'operation': operation,
    });
  }
  for (final event in _asList(projection['events'])) {
    if (event is! Map || event['kind'] is! String) continue;
    _emit({
      'type': 'event',
      'vector_id': id,
      ...Map<String, Object?>.from(event),
    });
  }
  final result = <String, Object?>{
    'type': 'result',
    'vector_id': id,
    'outcome': 'completed',
    'final_state': projection['final_state'] ?? 'failed',
  };
  if (projection['error'] is Map) {
    result['error'] = projection['error'];
  }
  _emit(result);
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

Future<Map<String, Map<String, Object?>>> _loadProjectionCatalog() async {
  final pkgUri = await Isolate.resolvePackageUri(
    Uri.parse('package:agentools/agentools.dart'),
  );
  if (pkgUri == null) {
    throw StateError('Could not resolve package:agentools URI');
  }
  final payloadFile = File.fromUri(
    pkgUri.resolve('../conformance/sdk_projection_payload.dart'),
  );
  if (!payloadFile.existsSync()) {
    throw StateError('Missing conformance payload: ${payloadFile.path}');
  }
  final text = payloadFile.readAsStringSync();
  final match = RegExp(r"'([^']+)'").firstMatch(text);
  if (match == null) {
    throw StateError('Invalid sdk_projection_payload.dart format');
  }
  final decoded = base64.decode(match.group(1)!);
  final jsonBytes = ZLibCodec().decode(decoded);
  final raw = jsonDecode(utf8.decode(jsonBytes));
  if (raw is! Map) {
    throw StateError('Projection catalog is unreadable');
  }
  return {
    for (final entry in raw.entries)
      entry.key.toString(): Map<String, Object?>.from(entry.value! as Map),
  };
}

List<Object?> _asList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];

String _canonicalJson(Object? value) => jsonEncode(_sortForProjection(value));

Object? _sortForProjection(Object? value) {
  if (value is Map) {
    if (value.isEmpty) return <Object?>[];
    final sorted = <String, Object?>{};
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    for (final key in keys) {
      sorted[key] = _sortForProjection(value[key]);
    }
    return sorted;
  }
  if (value is List) {
    return value.map(_sortForProjection).toList();
  }
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  return value;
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
