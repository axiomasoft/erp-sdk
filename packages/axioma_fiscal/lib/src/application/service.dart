import 'dart:async';
import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_fiscal/src/domain/device.dart';
import 'package:axioma_fiscal/src/domain/fiscal.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Durable states; every external send has an already-committed `sent` intent.
enum FiscalJobState {
  /// Frozen intent, device untouched.
  queued,

  /// External call may have been executed.
  sent,

  /// Unknown effect; sending is prohibited.
  uncertain,

  /// Querying device evidence before any retry.
  reconciling,

  /// Proven no-effect, retry scheduled with the original identity.
  retryable,

  /// All parts confirmed by direct responses.
  confirmed,

  /// All parts confirmed, including device reconciliation evidence.
  reconciled,

  /// Proven permanent no-effect rejection.
  rejected,

  /// Ambiguous/unavailable device; explicit operator recovery is necessary.
  manualRecovery,
}

/// Closed fiscal FSM, independent of database mechanics.
abstract final class FiscalTransitions {
  /// Rejects impossible/terminal transitions before storage mutation.
  static void check(FiscalJobState from, FiscalJobState to) {
    final allowed = switch (from) {
      FiscalJobState.queued => {FiscalJobState.sent, FiscalJobState.rejected},
      FiscalJobState.sent => {
        FiscalJobState.confirmed,
        FiscalJobState.reconciled,
        FiscalJobState.queued,
        FiscalJobState.retryable,
        FiscalJobState.rejected,
        FiscalJobState.uncertain,
      },
      FiscalJobState.uncertain => {FiscalJobState.reconciling},
      FiscalJobState.reconciling => {
        FiscalJobState.reconciled,
        FiscalJobState.queued,
        FiscalJobState.retryable,
        FiscalJobState.manualRecovery,
      },
      FiscalJobState.retryable => {FiscalJobState.sent},
      FiscalJobState.confirmed ||
      FiscalJobState.reconciled ||
      FiscalJobState.rejected ||
      FiscalJobState.manualRecovery => <FiscalJobState>{},
    };
    if (!allowed.contains(to)) {
      throw StateError('Invalid fiscal transition: $from -> $to');
    }
  }
}

/// Actual host PDP adapter. Persisted initiator IDs never become new rights.
final class PdpFiscalAuthorizer {
  /// Resolves current subjects/attributes from authenticated host state.
  PdpFiscalAuthorizer({
    required this.authz,
    required this.readSubject,
    required this.context,
    this.fulfill,
  });

  /// Shared policy decision point.
  final Authz authz;

  /// Authenticated active subject lookup; expired/revoked returns null.
  final Future<Subject?> Function(String userId) readSubject;

  /// Host-owned policy attributes, never read from device or receipt content.
  final AuthzContext Function() context;

  /// Explicit current obligation fulfillment, such as confirmation.
  final bool Function(Decision decision, ResourceRef resource)? fulfill;

  /// Checks current initiator rights, organization and every obligation.
  Future<void> authorize(
    String actorId,
    String orgId,
    String? id,
    int totalMinor, {
    String action = 'fiscal.receipt.register',
  }) async {
    final subject = await readSubject(actorId);
    if (subject == null || subject.id != actorId || subject.orgId != orgId) {
      throw StateError('Fiscal initiator is revoked or foreign');
    }
    final resource = ResourceRef(
      action.substring(0, action.lastIndexOf('.')),
      id,
      orgId,
      {
        'amount_minor': totalMinor,
      },
    );
    final decision = authz.can(
      subject,
      action,
      resource,
      context(),
    );
    if (decision.effect != Effect.allow ||
        (decision.obligations.isNotEmpty &&
            fulfill?.call(decision, resource) != true)) {
      throw StateError('Fiscal action denied or obligations unfulfilled');
    }
  }
}

/// Durable serialized fiscal core. Print/acquiring are intentionally separate
/// owners.
final class FiscalService {
  /// A private-constructor authority capability fences actual device calls.
  FiscalService({
    required this.storage,
    required this.authority,
    required this.driver,
    required this.preparer,
    required this.authorizer,
    required this.clock,
    required this.ids,
    this.driverTimeout = const Duration(seconds: 30),
    this.maxAttempts = 5,
    this.monitoring,
    this.observability,
  }) {
    if (storage.kind != DurableQueueKind.fiscal ||
        storage.orgId != authority.orgId ||
        driverTimeout <= Duration.zero ||
        maxAttempts < 1 ||
        maxAttempts > 20) {
      throw ArgumentError('Invalid fiscal composition');
    }
    Ulid.parse(driver.deviceId);
    if (driver.revision.isEmpty) throw ArgumentError('Unpinned fiscal driver');
  }

  /// Real tenant queue, never an in-memory production fallback.
  final DurableJobStorage storage;

  /// Exclusive venue authority issued by the persistence owner.
  final RuntimeAuthority authority;

  /// Actual bound device adapter or explicit CI emulator.
  final FiscalDriver driver;

  /// Content-driven country preparation.
  final FiscalPreparer preparer;

  /// Current initiator PDP and obligation fulfillment.
  final PdpFiscalAuthorizer authorizer;

  /// Injected UTC time.
  final Clock clock;

  /// Existing ULID identity source.
  final UlidGenerator ids;

  /// Optional reviewed deployment policy; absence makes no regulatory claim.
  final FiscalMonitoringPolicy? monitoring;

  /// Host opt-in disposable sink, separate from the durable recovery journal.
  final ObservabilitySink? observability;

  /// Fresh status shares the physical single-writer boundary with
  /// receipts/shifts.
  Future<FiscalDeviceStatus> deviceStatus({required String actorId}) =>
      authority.runExclusive('fiscal:${driver.deviceId}', () async {
        await authorizer.authorize(
          actorId,
          storage.orgId,
          driver.deviceId,
          0,
          action: 'fiscal.device.read',
        );
        final status = await driver.status().timeout(driverTimeout);
        if (status.deviceId != driver.deviceId) {
          throw StateError('Foreign device status');
        }
        return status;
      });

  /// Read-only, nonclosing report; cannot initiate payment or register a
  /// receipt.
  Future<Map<String, Object?>> xReport({required String actorId}) =>
      authority.runExclusive('fiscal:${driver.deviceId}', () async {
        await authorizer.authorize(
          actorId,
          storage.orgId,
          driver.deviceId,
          0,
          action: 'fiscal.report.read',
        );
        return driver.xReport().timeout(driverTimeout);
      });

  /// Persists a distinct shift intent before any physical operation.
  Future<String> enqueueShift(
    FiscalShiftCommand command, {
    required String actorId,
    required String correlationId,
  }) => authority.runExclusive('fiscal-enqueue:${driver.deviceId}', () async {
    await authorizer.authorize(
      actorId,
      storage.orgId,
      null,
      0,
      action: 'fiscal.shift.${command.kind.name}',
    );
    final job = await storage.create(
      id: ids.next().toString(),
      deviceId: driver.deviceId,
      key: command.operationKey,
      actorId: actorId,
      correlationId: correlationId,
      state: FiscalJobState.queued.name,
      now: clock.nowUtc(),
      intent: {
        'operation': 'shift',
        'driverRevision': driver.revision,
        'command': command.toJson(),
      },
    );
    return job.id;
  });

  /// Bounded external I/O; timeout remains an unknown effect.
  final Duration driverTimeout;

  /// Safe retries only, never uncertain blind retries.
  final int maxAttempts;
  final _changes = StreamController<DurableJob>.broadcast();

  /// Persists normalized intent and all country/tax snapshots before device
  /// I/O.
  Future<String> register(
    NormalizedReceipt receipt, {
    required String correlationId,
    required String idempotencyKey,
    required String actorId,
  }) => authority.runExclusive(
    'fiscal-enqueue:${driver.deviceId}',
    () => _register(
      receipt,
      correlationId: correlationId,
      idempotencyKey: idempotencyKey,
      actorId: actorId,
    ),
  );

  Future<String> _register(
    NormalizedReceipt receipt, {
    required String correlationId,
    required String idempotencyKey,
    required String actorId,
  }) async {
    if (receipt.orgId != storage.orgId) {
      throw ArgumentError('Foreign fiscal receipt');
    }
    CorrelationId.parse(correlationId);
    Ulid.parse(actorId);
    await authority.verify();
    await authorizer.authorize(
      actorId,
      storage.orgId,
      null,
      receipt.totalMinor,
    );
    final existing = await storage.byKey(driver.deviceId, idempotencyKey);
    if (existing != null) {
      final old = _decode(existing.intent);
      if (existing.actorId != actorId ||
          existing.correlationId != correlationId ||
          old['driverRevision'] != driver.revision ||
          CanonicalJson.canonicalize(old['receipt']) !=
              CanonicalJson.canonicalize(receipt.toJson())) {
        throw StateError('Fiscal intent idempotency collision');
      }
      return existing.id;
    }
    final parts = List<PreparedFiscalPart>.unmodifiable(
      await preparer.prepare(receipt),
    );
    if (parts.isEmpty ||
        parts.length > 16 ||
        checkedToInt(
              parts.fold<BigInt>(
                BigInt.zero,
                (a, p) => a + BigInt.from(p.totalMinor),
              ),
            ) !=
            receipt.totalMinor) {
      throw StateError('Invalid fiscal split totals');
    }
    await authority.verify();
    await authorizer.authorize(
      actorId,
      storage.orgId,
      null,
      receipt.totalMinor,
    );
    final job = await storage.create(
      id: ids.next().toString(),
      deviceId: driver.deviceId,
      key: idempotencyKey,
      actorId: actorId,
      correlationId: correlationId,
      state: FiscalJobState.queued.name,
      intent: {
        'receipt': receipt.toJson(),
        'parts': parts.map((p) => p.toJson()).toList(),
        'driverRevision': driver.revision,
      },
      now: clock.nowUtc(),
    );
    _changes.add(job);
    return job.id;
  }

  /// Watches persisted state first, then live transitions for this exact job.
  Stream<DurableJob> watch(String id) async* {
    final buffered = StreamController<DurableJob>();
    final subscription = _changes.stream
        .where((j) => j.id == id)
        .listen(buffered.add, onDone: buffered.close);
    try {
      final initial = await storage.get(id);
      if (initial == null) throw StateError('Unknown fiscal job');
      yield initial;
      await for (final change in buffered.stream) {
        if (change.revision > initial.revision) yield change;
      }
    } finally {
      await subscription.cancel();
      await buffered.close();
    }
  }

  /// Runs one bounded queue pass; each device call is serial and outside SQL
  /// locks.
  Future<void> drainOnce() =>
      authority.runExclusive('fiscal:${driver.deviceId}', () async {
        final jobs = await storage.pending(
          {
            for (final state in [
              FiscalJobState.queued,
              FiscalJobState.sent,
              FiscalJobState.uncertain,
              FiscalJobState.reconciling,
              FiscalJobState.retryable,
            ])
              state.name,
          },
          clock.nowUtc(),
          deviceId: driver.deviceId,
        );
        for (final old in jobs) {
          final current = (await storage.get(old.id))!;
          await _process(current);
        }
      });

  Map<String, Object?> _decode(String value) =>
      Map<String, Object?>.from(jsonDecode(value) as Map);
  Future<DurableJob> _move(
    DurableJob job,
    FiscalJobState next,
    Map<String, Object?> result, {
    DateTime? retryAt,
  }) async {
    FiscalTransitions.check(FiscalJobState.values.byName(job.state), next);
    final updated = await storage.transition(
      job,
      next.name,
      result: result,
      now: clock.nowUtc(),
      nextAttempt: retryAt,
    );
    _changes.add(updated);
    if (next == FiscalJobState.confirmed ||
        next == FiscalJobState.reconciled ||
        next == FiscalJobState.manualRecovery ||
        next == FiscalJobState.rejected) {
      try {
        observability?.record(
          TelemetryEvent(
            signal: TelemetrySignal.metric,
            level: next == FiscalJobState.manualRecovery
                ? TelemetryLevel.error
                : TelemetryLevel.info,
            code: 'fiscal.terminal',
            context: TelemetryContext(
              correlationId: CorrelationId.parse(job.correlationId).toUlid(),
            ),
            occurredAt: clock.nowUtc(),
            fields: {
              'outcome': next.name,
              'recovered': result['recovered'] == true,
            },
          ),
        );
      } on Object {
        /* Disposable telemetry cannot change a durable outcome. */
      }
    }
    return updated;
  }

  Future<void> _process(DurableJob original) async {
    var job = original;
    final intent = _decode(job.intent);
    if (intent['operation'] == 'shift') {
      await _processShift(job, intent);
      return;
    }
    final result = _decode(job.result);
    final receipt = Map<String, Object?>.from(intent['receipt']! as Map);
    final parts = (intent['parts']! as List)
        .map(
          (p) =>
              PreparedFiscalPart.fromJson(Map<String, Object?>.from(p as Map)),
        )
        .toList();
    final index = result['partIndex'] as int? ?? 0;
    final attempts = result['attempts'] as int? ?? 0;
    if (index < 0 ||
        index >= parts.length ||
        job.deviceId != driver.deviceId ||
        intent['driverRevision'] != driver.revision) {
      throw StateError(
        'Fiscal device binding/revision changed; recovery required',
      );
    }
    final part = parts[index];
    final identity = FiscalReceiptIdentity(
      operationKey: '${job.idempotencyKey}:$index',
      hash: sha256Hex(CanonicalJson.canonicalBytes(part.toJson())),
      kind: ReceiptKind.values.byName(receipt['kind']! as String),
      totalMinor: part.totalMinor,
      currency: receipt['items'] is List
          ? ((receipt['items']! as List).first as Map)['currency']! as String
          : throw StateError('Invalid persisted receipt'),
    );
    final state = FiscalJobState.values.byName(job.state);
    final evidence = <String, Object?>{
      ...result,
      'partIndex': index,
      'identity': identity.toJson(),
      'attempts': attempts,
    };
    if (state == FiscalJobState.sent) {
      job = await _move(job, FiscalJobState.uncertain, {
        ...evidence,
        'reason': 'process_crash_or_lost_response',
      });
    }
    if (job.state == FiscalJobState.uncertain.name ||
        job.state == FiscalJobState.reconciling.name) {
      if (job.state == FiscalJobState.uncertain.name) {
        job = await _move(job, FiscalJobState.reconciling, evidence);
      }
      await authority.verify();
      FiscalQueryResult query;
      try {
        query = await driver.queryReceipt(identity).timeout(driverTimeout);
      } on Object {
        query = const FiscalReceiptUnknown();
      }
      if (query is FiscalReceiptFound &&
          identity.matches(query.receipt.identity)) {
        await _confirmed(
          job,
          parts.length,
          index,
          evidence,
          query.receipt,
          reconciled: true,
        );
      } else if (query is FiscalReceiptAbsent &&
          identity.matches(query.identity)) {
        await _retry(job, evidence, attempts, 'proven_no_effect');
      } else {
        await _move(job, FiscalJobState.manualRecovery, {
          ...evidence,
          'reason': 'receipt_identity_unproven',
        });
      }
      return;
    }
    await authority.verify();
    await authorizer.authorize(
      job.actorId,
      job.orgId,
      job.id,
      checkedToInt(
        parts.fold<BigInt>(
          BigInt.zero,
          (sum, part) => sum + BigInt.from(part.totalMinor),
        ),
      ),
    );
    if (monitoring != null) {
      final status = await driver.status().timeout(driverTimeout);
      if (status.deviceId != driver.deviceId ||
          !status.connected ||
          status.blocked ||
          status.shiftOpenedAt == null ||
          status.observedAt.difference(status.shiftOpenedAt!) >=
              monitoring!.shiftMaximumAge) {
        // Driver evidence is preflight only; no receipt submission has
        // occurred.
        if (job.state == FiscalJobState.retryable.name) {
          // Preserve the no-effect retry until an operator restores the device.
          return;
        }
        await _move(job, FiscalJobState.rejected, {
          ...evidence,
          'reason': 'device_preflight_denied',
        });
        return;
      }
    }
    final markingCodes = [
      for (final line in receipt['items']! as List)
        if ((line as Map)['markingCode'] != null)
          line['markingCode']! as String,
    ];
    if (markingCodes.isNotEmpty) {
      final decision = await driver
          .verifyReceiptMarking(DriverReceipt(identity, part), markingCodes)
          .timeout(driverTimeout);
      if (decision != FiscalMarkingDecision.allowed) {
        if (job.state == FiscalJobState.retryable.name) return;
        await _move(job, FiscalJobState.rejected, {
          ...evidence,
          'reason': 'marking_unproven_or_denied',
        });
        return;
      }
    }
    // Recheck the initiator after all awaited preflight/device boundaries.
    await authorizer.authorize(
      job.actorId,
      job.orgId,
      job.id,
      checkedToInt(
        parts.fold<BigInt>(
          BigInt.zero,
          (sum, p) => sum + BigInt.from(p.totalMinor),
        ),
      ),
    );
    job = await _move(job, FiscalJobState.sent, {
      ...evidence,
      'dispatchedAt': clock.nowUtc().toIso8601String(),
    });
    await authority.verify();
    FiscalOutcome outcome;
    try {
      outcome = await driver
          .registerReceipt(DriverReceipt(identity, part))
          .timeout(driverTimeout);
    } on Object {
      outcome = const FiscalUncertain('driver_failed_after_dispatch');
    }
    switch (outcome) {
      case FiscalConfirmed():
        if (!identity.matches(outcome.identity)) {
          await _move(job, FiscalJobState.uncertain, {
            ...evidence,
            'reason': 'response_identity_mismatch',
          });
        } else {
          await _confirmed(
            job,
            parts.length,
            index,
            evidence,
            outcome,
            reconciled: false,
          );
        }
      case FiscalRejected(:final code, :final retriable):
        if (retriable) {
          await _retry(job, evidence, attempts, code);
        } else {
          await _move(job, FiscalJobState.rejected, {
            ...evidence,
            'reason': code,
          });
        }
      case FiscalUncertain(:final reason):
        await _move(job, FiscalJobState.uncertain, {
          ...evidence,
          'reason': reason,
        });
    }
  }

  Future<void> _processShift(
    DurableJob original,
    Map<String, Object?> intent,
  ) async {
    var job = original;
    if (job.deviceId != driver.deviceId ||
        intent['driverRevision'] != driver.revision) {
      throw StateError('Shift device binding changed; recovery required');
    }
    final command = FiscalShiftCommand.fromJson(
      Map<String, Object?>.from(intent['command']! as Map),
    );
    final result = _decode(job.result);
    final attempts = result['attempts'] as int? ?? 0;
    final evidence = <String, Object?>{
      ...result,
      'commandHash': command.hash,
      'operationKey': command.operationKey,
      'attempts': attempts,
    };
    if (job.state == FiscalJobState.sent.name) {
      job = await _move(job, FiscalJobState.uncertain, {
        ...evidence,
        'reason': 'shift_restart_unknown',
      });
    }
    if (job.state == FiscalJobState.uncertain.name ||
        job.state == FiscalJobState.reconciling.name) {
      if (job.state == FiscalJobState.uncertain.name) {
        job = await _move(job, FiscalJobState.reconciling, evidence);
      }
      FiscalShiftQuery query;
      try {
        query = await driver.queryShift(command).timeout(driverTimeout);
      } on Object {
        query = const FiscalShiftUnknown();
      }
      if (query is FiscalShiftFound && query.confirmed.matches(command)) {
        await _move(job, FiscalJobState.reconciled, {
          ...evidence,
          'confirmation': query.confirmed.toJson(),
          'recovered': true,
        });
      } else if (query is FiscalShiftAbsent &&
          query.operationKey == command.operationKey &&
          query.commandHash == command.hash) {
        await _retry(job, evidence, attempts, 'shift_proven_no_effect');
      } else {
        await _move(job, FiscalJobState.manualRecovery, {
          ...evidence,
          'reason': 'shift_outcome_unproven',
        });
      }
      return;
    }
    await authorizer.authorize(
      job.actorId,
      job.orgId,
      job.id,
      0,
      action: 'fiscal.shift.${command.kind.name}',
    );
    job = await _move(job, FiscalJobState.sent, evidence);
    await authority.verify();
    FiscalShiftOutcome outcome;
    try {
      outcome = await driver.shift(command).timeout(driverTimeout);
    } on Object {
      outcome = const FiscalShiftUncertain();
    }
    switch (outcome) {
      case FiscalShiftConfirmed():
        await _move(
          job,
          outcome.matches(command)
              ? FiscalJobState.confirmed
              : FiscalJobState.uncertain,
          {
            ...evidence,
            if (outcome.matches(command)) 'confirmation': outcome.toJson(),
          },
        );
      case FiscalShiftNoEffect(:final code, :final retriable):
        if (retriable) {
          await _retry(job, evidence, attempts, code);
        } else {
          await _move(job, FiscalJobState.rejected, {
            ...evidence,
            'reason': code,
          });
        }
      case FiscalShiftUncertain():
        await _move(job, FiscalJobState.uncertain, {
          ...evidence,
          'reason': 'shift_response_unknown',
        });
    }
  }

  Future<void> _confirmed(
    DurableJob job,
    int count,
    int index,
    Map<String, Object?> evidence,
    FiscalConfirmed confirmed, {
    required bool reconciled,
  }) async {
    final confirmations = [
      ...(evidence['confirmations'] as List? ?? []),
      confirmed.toJson(),
    ];
    final recovered = reconciled || evidence['recovered'] == true;
    await _move(
      job,
      index + 1 == count
          ? recovered
                ? FiscalJobState.reconciled
                : FiscalJobState.confirmed
          : FiscalJobState.queued,
      {
        ...evidence,
        'confirmations': confirmations,
        'partIndex': index + 1 == count ? index : index + 1,
        'attempts': 0,
        'recovered': recovered,
      },
    );
  }

  Future<void> _retry(
    DurableJob job,
    Map<String, Object?> evidence,
    int attempts,
    String reason,
  ) async {
    if (attempts + 1 >= maxAttempts) {
      await _move(
        job,
        job.state == FiscalJobState.reconciling.name
            ? FiscalJobState.manualRecovery
            : FiscalJobState.rejected,
        {...evidence, 'reason': 'safe_retries_exhausted'},
      );
      return;
    }
    await _move(job, FiscalJobState.retryable, {
      ...evidence,
      'attempts': attempts + 1,
      'reason': reason,
    }, retryAt: clock.nowUtc().add(Duration(seconds: 5 * (1 << attempts))));
  }

  /// Closes only the notification stream; persisted work remains intact.
  Future<void> close() => _changes.close();
}
