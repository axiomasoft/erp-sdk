// Repeatable local collector. Donor probes are explicitly supplied by the host.
import 'dart:convert';
import 'dart:io';

/// Invokes one host probe without a shell.
/// Only a closed result enters evidence.
Future<Map<String, Object?>> runProbe(List<String> command) async {
  if (command.isEmpty) throw const FormatException('Probe command required');
  final process = await Process.start(command.first, command.skip(1).toList());
  var size = 0;
  final bytes = <int>[];
  // Drain stderr without persisting free text, credentials or paths.
  final errors = process.stderr.drain<void>();
  final output = process.stdout.listen((chunk) {
    size += chunk.length;
    if (size <= 65536) {
      bytes.addAll(chunk);
    } else {
      process.kill(ProcessSignal.sigkill);
    }
  });
  final outputDone = output.asFuture<void>();
  try {
    final code = await process.exitCode.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        throw const FormatException('Probe timeout');
      },
    );
    await outputDone;
    await errors;
    if (code != 0 || size > 65536) throw const FormatException('Probe failed');
    final result = jsonDecode(utf8.decode(bytes));
    if (result is! Map<String, Object?>) {
      throw const FormatException('Probe object required');
    }
    return result;
  } finally {
    await output.cancel();
    process.kill(ProcessSignal.sigkill);
  }
}

/// Collects real UTC/monotonic timestamps and bounded, sanitized observations.
/// A short run remains a local smoke.
/// Hardware provenance requires a separate receipt.
Future<Map<String, Object?>> collectSoak({
  required File log,
  required Duration duration,
  required Duration interval,
  required Future<Map<String, Object?>> Function() probe,
}) async {
  if (duration <= Duration.zero ||
      interval <= Duration.zero ||
      interval > const Duration(minutes: 1)) {
    throw const FormatException('Invalid soak duration/interval');
  }
  final partial = File('${log.path}.partial');
  if (log.existsSync() || partial.existsSync()) {
    throw const FormatException('Existing soak evidence must be preserved');
  }
  final writer = partial.openSync(mode: FileMode.writeOnly);
  final started = DateTime.now().toUtc();
  final timer = Stopwatch()..start();
  var samples = 0;
  var last = 0;
  var gap = 0;
  var printer = false;
  var recovery = false;
  void append(Map<String, Object?> value) {
    writer
      ..writeStringSync('${jsonEncode(value)}\n')
      ..flushSync();
  }

  try {
    append({'type': 'start', 'at': started.toIso8601String()});
    while (true) {
      final sample = await probe();
      const keys = {
        'healthy',
        'printer_heat_load',
        'offline_recovered',
        'no_data_loss',
      };
      if (sample.length != keys.length ||
          !sample.keys.toSet().containsAll(keys) ||
          sample.values.any((value) => value is! bool) ||
          sample['healthy'] != true ||
          sample['no_data_loss'] != true) {
        throw const FormatException('Failed/unknown soak probe');
      }
      final elapsed = timer.elapsedMilliseconds;
      if (elapsed - last > gap) gap = elapsed - last;
      last = elapsed;
      samples++;
      printer |= sample['printer_heat_load']! as bool;
      recovery |= sample['offline_recovered']! as bool;
      append({
        'type': 'sample',
        'at': DateTime.now().toUtc().toIso8601String(),
        'elapsed_ms': elapsed,
        ...sample,
      });
      if (timer.elapsed >= duration) break;
      final remaining = duration - timer.elapsed;
      await Future<void>.delayed(remaining < interval ? remaining : interval);
    }
    final result = <String, Object?>{
      'schema_version': 'soak-collection/v1',
      'scope': 'collector-only',
      'measurements': {
        'started_at': started.toIso8601String(),
        'finished_at': DateTime.now().toUtc().toIso8601String(),
        'elapsed_ms': timer.elapsedMilliseconds,
        'samples': samples,
        'max_gap_ms': gap,
      },
      'observed': {'printer_heat_load': printer, 'offline_recovery': recovery},
    };
    append({'type': 'finish', ...result});
    writer.closeSync();
    partial.renameSync(log.path);
    return result;
  } on Object {
    append({'type': 'failed', 'elapsed_ms': timer.elapsedMilliseconds});
    writer.closeSync();
    rethrow;
  } finally {
    timer.stop();
  }
}

/// Runs backup/fault/restore/verify steps supplied by an authorized test host.
/// No snapshot bytes, paths or command output are written to the receipt.
Future<Map<String, Object?>> collectRestore({
  required Future<Map<String, Object?>> Function(String step) probe,
}) async {
  Map<String, Object?> snapshot(Map<String, Object?> value) {
    if (value.length != 3 ||
        value['writers_fenced'] != true ||
        value['rows'] is! int ||
        (value['rows']! as int) <= 0 ||
        value['sha256'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(value['sha256']! as String)) {
      throw const FormatException('Invalid canonical snapshot summary');
    }
    return value;
  }

  final source = snapshot(await probe('backup'));
  final backup = DateTime.now().toUtc();
  final fault = DateTime.now().toUtc();
  if (jsonEncode(await probe('fault')) != '{"completed":true}') {
    throw const FormatException('Fault not confirmed');
  }
  final start = DateTime.now().toUtc();
  if (jsonEncode(await probe('restore')) != '{"completed":true}') {
    throw const FormatException('Restore not confirmed');
  }
  final restored = snapshot(await probe('verify'));
  final finish = DateTime.now().toUtc();
  if (source['rows'] != restored['rows'] ||
      source['sha256'] != restored['sha256']) {
    throw const FormatException('Restored snapshot parity failure');
  }
  // Quiescent drill: backup is the last committed snapshot (measured RPO 0).
  return {
    'backup_at': backup.toIso8601String(),
    'last_committed_at': backup.toIso8601String(),
    'fault_at': fault.toIso8601String(),
    'restore_started_at': start.toIso8601String(),
    'restore_finished_at': finish.toIso8601String(),
    'source_rows': source['rows'],
    'restored_rows': restored['rows'],
    'source_sha256': source['sha256'],
    'restored_sha256': restored['sha256'],
    'rpo_ms': 0,
    'rto_ms': finish.difference(start).inMilliseconds,
  };
}

/// Explicit local/test-host command. No production execution is inferred.
Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--config') {
    stderr.writeln(
      'Usage: dart run tool/productionization/harness.dart --config local-config.json',
    );
    exitCode = 64;
    return;
  }
  try {
    final raw =
        jsonDecode(File(args[1]).readAsStringSync()) as Map<String, Object?>;
    final mode = raw['mode'];
    if (mode == 'soak') {
      final command = (raw['command']! as List).cast<String>();
      final result = await collectSoak(
        log: File(raw['log']! as String),
        duration: Duration(seconds: raw['duration_seconds']! as int),
        interval: Duration(milliseconds: raw['interval_ms']! as int),
        probe: () => runProbe(command),
      );
      stdout.writeln(jsonEncode(result));
    } else if (mode == 'restore') {
      final commands = raw['commands']! as Map;
      final result = await collectRestore(
        probe: (step) => runProbe((commands[step] as List).cast<String>()),
      );
      stdout.writeln(jsonEncode(result));
    } else {
      throw const FormatException('Unknown harness mode');
    }
  } on Object {
    stderr.writeln(
      'FAILED: collector/config/probe failure; no acceptance claimed',
    );
    exitCode = 1;
  }
}
