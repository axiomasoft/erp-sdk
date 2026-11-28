import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_receipt/src/receipt.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// A printer acknowledgment is distinct from proven physical printing.
sealed class PrintOutcome {
  const PrintOutcome();
}

/// Endpoint accepted the bytes, without claiming physical paper delivery.
final class PrintAccepted extends PrintOutcome {
  /// Acceptance alone does not prove paper delivery.
  const PrintAccepted();
}

/// Device-specific evidence confirms paper delivery.
final class PrintConfirmed extends PrintOutcome {
  /// Driver supplied physical delivery evidence.
  const PrintConfirmed();
}

/// Driver proves no bytes/effect occurred; retry can preserve the same job.
final class PrintNoEffect extends PrintOutcome {
  /// Safe machine error classification, never raw printer text.
  const PrintNoEffect(this.code, {required this.retriable});

  /// Diagnostic code.
  final String code;

  /// Safe scheduled retry.
  final bool retriable;
}

/// Outcome is unknown; automatic resend is disabled.
final class PrintUncertain extends PrintOutcome {
  /// Automatic resend requires proof of no previous effect.
  const PrintUncertain();
}

/// Evolvable printer boundary; it has no access to fiscal/payment ports.
abstract class ReceiptPrinterDriver {
  /// Enrolled endpoint identity.
  String get deviceId;

  /// Pinned device/configuration revision.
  String get revision;

  /// Submits the immutable rendered bytes.
  Future<PrintOutcome> send(String jobId, Uint8List bytes);
}

/// Portable printer job schema, owned by receipt and lowered by data.
final class ReceiptSchemaModule extends SchemaModule {
  @override
  String get key => 'receipt';
  @override
  List<String> get dependencies => ['core'];
  @override
  Set<String> get prefixes => {'receipt_'};
  @override
  List<SchemaTable> get tables => durableQueueTables(DurableQueueKind.receipt);
}

/// Queue worker isolated from POS, acquiring, and fiscal commits.
final class PrintDispatcher {
  /// Explicit authenticated host policy callback handles current print rights.
  PrintDispatcher({
    required this.storage,
    required this.authority,
    required this.driver,
    required this.renderer,
    required this.authorize,
    required this.clock,
    required this.ids,
    this.timeout = const Duration(seconds: 10),
    this.maxAttempts = 5,
  }) {
    if (storage.kind != DurableQueueKind.receipt ||
        storage.orgId != authority.orgId ||
        renderer.profile.deviceId != driver.deviceId ||
        renderer.profile.revision != driver.revision ||
        maxAttempts < 1 ||
        maxAttempts > 20 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid print dispatcher binding');
    }
  }

  /// Trusted tenant queue.
  final DurableJobStorage storage;

  /// Private-constructor host fencing capability.
  final RuntimeAuthority authority;

  /// Actual enrolled device or explicit test driver.
  final ReceiptPrinterDriver driver;

  /// Pure layout/codec renderer.
  final EscPosRenderer renderer;

  /// Current initiator rights and obligations, supplied by the authenticated
  /// host.
  final Future<void> Function(String actorId, String orgId) authorize;

  /// Injected UTC time.
  final Clock clock;

  /// Existing identifier generator.
  final UlidGenerator ids;

  /// A stalled printer does not block the POS enqueue.
  final Duration timeout;

  /// Retry count applies only to proven no-effect failures.
  final int maxAttempts;

  /// Returns the durable job identity before printer I/O begins.
  Future<String> enqueue(
    PrintableReceipt document, {
    required String key,
    required String actorId,
    required String correlationId,
  }) async {
    await authority.verify();
    await authorize(actorId, storage.orgId);
    final bytes = renderer.render(document);
    final job = await storage.create(
      id: ids.next().toString(),
      deviceId: driver.deviceId,
      key: key,
      actorId: actorId,
      correlationId: correlationId,
      intent: {'bytes': bytes.toList(), 'profileRevision': driver.revision},
      state: 'queued',
      now: clock.nowUtc(),
    );
    return job.id;
  }

  /// Serializes only this endpoint. SQL transactions never contain printer I/O.
  Future<void> drainOnce() => authority.runExclusive(
    'print:${driver.deviceId}',
    () async {
      for (final old in await storage.pending(
        {
          'queued',
          'retryable',
          'sent',
        },
        clock.nowUtc(),
        deviceId: driver.deviceId,
      )) {
        final job = (await storage.get(old.id))!;
        if (job.state == 'sent') {
          await storage.transition(
            job,
            'manualRecovery',
            result: {'reason': 'process_crash_or_lost_response'},
            now: clock.nowUtc(),
          );
          continue;
        }
        final intent = Map<String, Object?>.from(jsonDecode(job.intent) as Map);
        if (intent['profileRevision'] != driver.revision ||
            job.deviceId != driver.deviceId) {
          await storage.transition(
            job,
            'manualRecovery',
            result: {'reason': 'profile_changed'},
            now: clock.nowUtc(),
          );
          continue;
        }
        await authority.verify();
        try {
          await authorize(job.actorId, job.orgId);
        } on Object {
          // No printer I/O occurred. This job requires an operator decision;
          // another initiator's authorized work can still make progress.
          await storage.transition(
            job,
            'manualRecovery',
            result: {'reason': 'authorization_failed'},
            now: clock.nowUtc(),
          );
          continue;
        }
        final attempts =
            (jsonDecode(job.result) as Map)['attempts'] as int? ?? 0;
        final sent = await storage.transition(
          job,
          'sent',
          result: {'attempts': attempts},
          now: clock.nowUtc(),
        );
        PrintOutcome result;
        try {
          result = await driver
              .send(
                sent.id,
                Uint8List.fromList((intent['bytes']! as List).cast<int>()),
              )
              .timeout(timeout);
        } on Object {
          result = const PrintUncertain();
        }
        final state = switch (result) {
          PrintConfirmed() => 'confirmed',
          PrintAccepted() => 'accepted',
          PrintNoEffect(:final retriable) =>
            retriable && attempts + 1 < maxAttempts ? 'retryable' : 'failed',
          PrintUncertain() => 'manualRecovery',
        };
        await storage.transition(
          sent,
          state,
          result: {
            'attempts': attempts + 1,
            if (result is PrintNoEffect) 'reason': result.code,
          },
          now: clock.nowUtc(),
          nextAttempt: state == 'retryable'
              ? clock.nowUtc().add(Duration(seconds: 5 * (1 << attempts)))
              : null,
        );
      }
    },
  );
}
