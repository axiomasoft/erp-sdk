import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';

/// Exception thrown when an untrusted turn tries to expand frozen plan bounds.
final class PlanBoundViolationException implements Exception {
  /// Creates a plan-bound exception.
  const PlanBoundViolationException(this.message);

  /// Violation description.
  final String message;

  @override
  String toString() => 'PlanBoundViolationException: $message';
}

/// Exception thrown when LLM narrative contains an ungrounded raw number
/// absent from verified [VerifiedNumberSlot] anchors (`ZeroRawNumberValidator`).
final class UngroundedNumberException implements Exception {
  /// Creates an ungrounded number validation error.
  UngroundedNumberException(List<String> ungroundedTokens)
    : ungroundedTokens = List.unmodifiable(ungroundedTokens);

  /// Numeric substrings found in narrative without a matching verified slot.
  final List<String> ungroundedTokens;

  @override
  String toString() =>
      'UngroundedNumberException: ungrounded numeric tokens ${ungroundedTokens.join(', ')}';
}

/// Encodes retrieved RAG/OCR/web text inside an explicit delimiter-isolated
/// data channel with nonce fencing to defend against indirect prompt injection (XPIA).
@immutable
final class SpotlightingEncoder {
  /// Creates an encoder using [random] for nonce generation when omitted.
  SpotlightingEncoder({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  static final RegExp _directivePattern = RegExp(
    r'(?:<\s*/?\s*(?:system|developer|assistant|tool_call|instructions?)\s*>|```(?:system|tool))',
    caseSensitive: false,
  );

  /// Wraps untrusted [rawText] in a non-spoofable nonce envelope and neutralizes
  /// nested pseudo-system control tags.
  ({String encoded, String nonce}) encode({
    required String source,
    required String rawText,
  }) {
    final nonceBytes = List<int>.generate(12, (_) => _random.nextInt(256));
    final nonce = base64UrlEncode(nonceBytes).replaceAll('=', '');
    final openTag = '[UNTRUSTED_DATA:$nonce source="$source"]';
    final closeTag = '[/UNTRUSTED_DATA:$nonce]';
    final sanitized = rawText
        .replaceAll('[UNTRUSTED_DATA:', '[ESCAPED_TAG:')
        .replaceAll('[/UNTRUSTED_DATA:', '[/ESCAPED_TAG:')
        .replaceAll(_directivePattern, '[NEUTRALIZED_DIRECTIVE]');
    return (
      encoded: '$openTag\n$sanitized\n$closeTag',
      nonce: nonce,
    );
  }
}

/// Immutable host plan bounds pinned before any LLM iteration begins.
///
/// Prevents tool expansion, tenant hopping, step loops, or autonomy budget overrun
/// induced by retrieved prompt-injection payloads.
final class FrozenPlanBounds {
  /// Creates frozen execution bounds for one turn/run.
  FrozenPlanBounds({
    required this.orgId,
    required Iterable<String> allowedTools,
    required this.maxSteps,
    required this.maxBudgetMinor,
  }) : allowedTools = Set.unmodifiable(allowedTools) {
    if (orgId.isEmpty || maxSteps <= 0 || maxBudgetMinor < 0) {
      throw ArgumentError('Invalid FrozenPlanBounds parameters');
    }
  }

  /// Pinned tenant id.
  final String orgId;

  /// Frozen allow-list of callable tool names.
  final Set<String> allowedTools;

  /// Maximum step dispatches permitted in this run.
  final int maxSteps;

  /// Cumulative minor-unit spend cap.
  final int maxBudgetMinor;

  int _stepsExecuted = 0;
  int _budgetSpentMinor = 0;

  /// Current consumed steps.
  int get stepsExecuted => _stepsExecuted;

  /// Current cumulative spend in minor units.
  int get budgetSpentMinor => _budgetSpentMinor;

  /// Verifies and consumes one tool invocation step + optional spend.
  void consumeStep({
    required String targetOrgId,
    required String toolName,
    int stepCostMinor = 0,
  }) {
    if (targetOrgId != orgId) {
      throw PlanBoundViolationException(
        'Cross-tenant plan drift blocked: $targetOrgId != $orgId',
      );
    }
    if (!allowedTools.contains(toolName)) {
      throw PlanBoundViolationException(
        'Tool expansion blocked outside frozen plan bounds: $toolName',
      );
    }
    if (_stepsExecuted + 1 > maxSteps) {
      throw PlanBoundViolationException(
        'Step budget exceeded: ${_stepsExecuted + 1} > $maxSteps',
      );
    }
    if (_budgetSpentMinor + stepCostMinor > maxBudgetMinor) {
      throw PlanBoundViolationException(
        'Budget cap exceeded: ${_budgetSpentMinor + stepCostMinor} > $maxBudgetMinor',
      );
    }
    _stepsExecuted++;
    _budgetSpentMinor += stepCostMinor;
  }
}

/// Low-overhead O(N) PII scrubber (`< 0.4ms` per 4 KiB) masking emails,
/// phones, tax IDs (10/12 digits), SNILS, passport numbers, and payment PANs
/// before LLM egress.
final class PiiScrubber {
  /// Creates a linear-time PII scrubber.
  const PiiScrubber();

  static bool _isDigit(int c) => c >= 48 && c <= 57;

  static bool _isEmailChar(int c) =>
      (c >= 97 && c <= 122) ||
      (c >= 65 && c <= 90) ||
      _isDigit(c) ||
      c == 46 ||
      c == 95 ||
      c == 37 ||
      c == 43 ||
      c == 45;

  /// Redacts detected PII patterns in a single O(N) pass (`< 0.4ms` / 4 KiB).
  String scrub(String input) {
    final units = input.codeUnits;
    final len = units.length;
    if (len == 0) return input;
    final out = StringBuffer();
    var lastCopied = 0;
    var i = 0;

    void flushTo(int pos) {
      if (pos > lastCopied) {
        out.write(input.substring(lastCopied, pos));
      }
    }

    while (i < len) {
      final c = units[i];

      // Fast email detection centered on '@'.
      if (c == 64 && i > 0) {
        var start = i - 1;
        while (start >= lastCopied && _isEmailChar(units[start])) {
          start--;
        }
        start++;
        var end = i + 1;
        var hasDot = false;
        while (end < len && _isEmailChar(units[end])) {
          if (units[end] == 46) hasDot = true;
          end++;
        }
        if (start < i && hasDot && end > i + 3) {
          flushTo(start);
          out.write('[REDACTED_EMAIL]');
          lastCopied = end;
          i = end;
          continue;
        }
      }

      // Digit or '+' starts phone, SNILS, passport, card PAN, or INN/KPP.
      if (c == 43 || _isDigit(c)) {
        final prev = i > 0 ? units[i - 1] : 32;
        final atBoundary =
            !(prev >= 97 && prev <= 122) &&
            !(prev >= 65 && prev <= 90) &&
            !_isDigit(prev) &&
            prev != 95;
        if (atBoundary) {
          // Phone starting with +7 or 8 followed by spaces/parens/hyphens + 10 digits.
          if ((c == 43 && i + 1 < len && units[i + 1] == 55) ||
              (c == 56 &&
                  i + 1 < len &&
                  (units[i + 1] == 32 ||
                      units[i + 1] == 40 ||
                      units[i + 1] == 45 ||
                      _isDigit(units[i + 1])))) {
            var j = c == 43 ? i + 2 : i + 1;
            var digits = 0;
            while (j < len && digits < 10) {
              final ch = units[j];
              if (_isDigit(ch)) {
                digits++;
              } else if (ch != 32 && ch != 40 && ch != 41 && ch != 45) {
                break;
              }
              j++;
            }
            if (digits == 10 && (j >= len || !_isDigit(units[j]))) {
              flushTo(i);
              out.write('[REDACTED_PHONE]');
              lastCopied = j;
              i = j;
              continue;
            }
          }

          // SNILS: XXX-XXX-XXX XX or XXX-XXX-XXX-XX (length 14).
          if (i + 14 <= len &&
              _isDigit(c) &&
              units[i + 3] == 45 &&
              units[i + 7] == 45 &&
              (units[i + 11] == 32 || units[i + 11] == 45)) {
            var ok = true;
            for (final off in const [0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13]) {
              if (!_isDigit(units[i + off])) {
                ok = false;
                break;
              }
            }
            if (ok && (i + 14 == len || !_isDigit(units[i + 14]))) {
              flushTo(i);
              out.write('[REDACTED_SNILS]');
              lastCopied = i + 14;
              i = lastCopied;
              continue;
            }
          }

          // Numeric / spaced clusters (card PAN 13-19, INN 10/12, passport XXXX XXXXXX).
          if (_isDigit(c)) {
            var j = i;
            var digits = 0;
            var sepCount = 0;
            var lastSepPos = -1;
            while (j < len) {
              final ch = units[j];
              if (_isDigit(ch)) {
                digits++;
                j++;
              } else if ((ch == 32 || ch == 45) &&
                  j + 1 < len &&
                  _isDigit(units[j + 1])) {
                sepCount++;
                lastSepPos = j;
                j++;
              } else {
                break;
              }
            }
            if (digits >= 13 && digits <= 19) {
              flushTo(i);
              out.write('[REDACTED_CARD]');
              lastCopied = j;
              i = j;
              continue;
            }
            if (digits == 10 &&
                (sepCount == 1 || sepCount == 2) &&
                lastSepPos > i) {
              flushTo(i);
              out.write('[REDACTED_DOC]');
              lastCopied = j;
              i = j;
              continue;
            }
            if ((digits == 10 || digits == 12) && sepCount == 0) {
              flushTo(i);
              out.write('[REDACTED_TAX_ID]');
              lastCopied = j;
              i = j;
              continue;
            }
            i = j;
            continue;
          }
        }
      }
      i++;
    }
    if (lastCopied == 0) return input;
    flushTo(len);
    return out.toString();
  }
}

/// Verified numeric fact emitted by deterministic calculations (`SemanticTrace`)
/// to ground assistant narrative without hallucinated numbers.
@immutable
final class VerifiedNumberSlot {
  /// Creates a grounded numeric slot from deterministic minor units.
  const VerifiedNumberSlot({
    required this.slotId,
    required this.minorUnits,
    this.scale = 2,
  });

  /// Deterministic trace reference identifier.
  final String slotId;

  /// Signed integer minor-unit amount/quantity.
  final int minorUnits;

  /// Fixed-point decimal scale (`2` for cents/kopecks).
  final int scale;

  /// All canonical surface renderings (`1500` -> `15.00`, `15,00`, `1500`, `15`).
  Set<String> canonicalSpellings() {
    if (scale <= 0) {
      return {minorUnits.toString()};
    }
    var factor = 1;
    for (var i = 0; i < scale; i++) {
      factor *= 10;
    }
    final neg = minorUnits < 0 ? '-' : '';
    final abs = minorUnits.abs();
    final whole = abs ~/ factor;
    final frac = (abs % factor).toString().padLeft(scale, '0');
    return {
      '$neg$whole.$frac',
      '$neg$whole,$frac',
      if (abs % factor == 0) '$neg$whole',
      minorUnits.toString(),
    };
  }
}

/// Rejects LLM narrative outputs containing ungrounded monetary/quantitative
/// numbers that do not trace back to verified [VerifiedNumberSlot]s.
final class ZeroRawNumberValidator {
  /// Creates a strict number-grounding validator.
  const ZeroRawNumberValidator({
    this.allowedPlainIntegers = const {'1', '2', '3'},
  });

  /// Optional small structural list indices (`1.`, `2.`) allowed when explicitly permitted.
  final Set<String> allowedPlainIntegers;

  static final RegExp _numericToken = RegExp(
    r'-?\d+(?:[.,]\d+)?(?:\s?(?:%|₽|RUB|USD|EUR))?',
  );

  /// Validates [narrative] against [verifiedSlots]; throws
  /// [UngroundedNumberException] if any quantitative number lacks a matching slot.
  void validate({
    required String narrative,
    required Iterable<VerifiedNumberSlot> verifiedSlots,
  }) {
    final grounded = <String>{
      ...allowedPlainIntegers,
      for (final slot in verifiedSlots) ...slot.canonicalSpellings(),
    };
    final bad = <String>[];
    for (final match in _numericToken.allMatches(narrative)) {
      final raw = match.group(0)!;
      final normalized = raw
          .replaceAll(RegExp(r'\s?(?:%|₽|RUB|USD|EUR)$'), '')
          .trim();
      if (!grounded.contains(normalized)) {
        bad.add(raw);
      }
    }
    if (bad.isNotEmpty) {
      throw UngroundedNumberException(bad);
    }
  }
}
