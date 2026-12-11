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

  /// Ephemeral Private Use Area frame delimiters placed inside the nonce tag.
  static const String puaFrameStart = '\uE101';
  static const String puaFrameEnd = '\uE102';

  /// Strips PUA code units (`U+E000..U+F8FF`), zero-width / BiDi controls
  /// from untrusted input so external payloads cannot forge spotlighting frames.
  static String stripControlAndPua(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      final isPua = rune >= 0xE000 && rune <= 0xF8FF;
      final isBidiOrZeroWidth =
          (rune >= 0x200B && rune <= 0x200F) ||
          (rune >= 0x202A && rune <= 0x202E) ||
          rune == 0x2060 ||
          (rune >= 0x2066 && rune <= 0x2069) ||
          rune == 0xFEFF;
      if (!isPua && !isBidiOrZeroWidth) {
        buf.writeCharCode(rune);
      }
    }
    return buf.toString();
  }

  /// Wraps untrusted [rawText] in a non-spoofable nonce + PUA delimiter
  /// envelope and neutralizes nested pseudo-system control tags.
  ({String encoded, String nonce}) encode({
    required String source,
    required String rawText,
  }) {
    final nonceBytes = List<int>.generate(12, (_) => _random.nextInt(256));
    final nonce = base64UrlEncode(nonceBytes).replaceAll('=', '');
    final openTag = '[UNTRUSTED_DATA:$nonce source="$source"]';
    final closeTag = '[/UNTRUSTED_DATA:$nonce]';
    final sanitized = stripControlAndPua(rawText)
        .replaceAll('[UNTRUSTED_DATA:', '[ESCAPED_TAG:')
        .replaceAll('[/UNTRUSTED_DATA:', '[/ESCAPED_TAG:')
        .replaceAll(_directivePattern, '[NEUTRALIZED_DIRECTIVE]');
    return (
      encoded: '$openTag\n$puaFrameStart$sanitized$puaFrameEnd\n$closeTag',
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
    Iterable<String> allowedPartyIds = const [],
    bool isTainted = false,
  }) : allowedTools = Set.unmodifiable(allowedTools),
       allowedPartyIds = Set.unmodifiable(allowedPartyIds),
       _isTainted = isTainted {
    if (orgId.isEmpty || maxSteps <= 0 || maxBudgetMinor < 0) {
      throw ArgumentError('Invalid FrozenPlanBounds parameters');
    }
  }

  /// Pinned tenant id.
  final String orgId;

  /// Frozen allow-list of callable tool names.
  final Set<String> allowedTools;

  /// Frozen allow-list of counterparty/party identifiers when constrained.
  final Set<String> allowedPartyIds;

  /// Maximum step dispatches permitted in this run.
  final int maxSteps;

  /// Cumulative minor-unit spend cap.
  final int maxBudgetMinor;

  bool _isTainted;
  int _stepsExecuted = 0;
  int _budgetSpentMinor = 0;

  /// Monotonic taint latch: `true` once untrusted OCR/RAG/external data enters
  /// context; can never revert to `false`.
  bool get isTainted => _isTainted;

  /// Transitions the taint latch monotonically to `true`.
  void markTainted() {
    _isTainted = true;
  }

  /// Sets taint state monotonically; attempting `false` when already tainted
  /// throws [PlanBoundViolationException].
  void setTainted(bool value) {
    if (_isTainted && !value) {
      throw const PlanBoundViolationException(
        'Monotonic taint latch cannot clear isTainted=true back to false',
      );
    }
    if (value) _isTainted = true;
  }

  /// Current consumed steps.
  int get stepsExecuted => _stepsExecuted;

  /// Current cumulative spend in minor units.
  int get budgetSpentMinor => _budgetSpentMinor;

  /// Verifies and consumes one tool invocation step + optional spend & party.
  void consumeStep({
    required String targetOrgId,
    required String toolName,
    int stepCostMinor = 0,
    String? partyId,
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
    if (allowedPartyIds.isNotEmpty &&
        (partyId == null || !allowedPartyIds.contains(partyId))) {
      throw PlanBoundViolationException(
        'Party "$partyId" blocked outside frozen allowedPartyIds',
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
/// phones, tax IDs (10/12 digits with optional checksum verification), SNILS,
/// passport numbers, payment PANs, and Cyrillic FIO before LLM egress.
final class PiiScrubber {
  /// Creates a linear-time PII scrubber.
  ///
  /// When [indexedSurrogates] is `true`, emits numbered entity surrogates such
  /// as `[[PERSON_01]]`, `[[INN_FL_01]]`, `[[INN_UL_01]]`, `[[SNILS_01]]`.
  /// When [strictChecksums] is `true`, validates RU INN (10/12 digit) and
  /// SNILS control digits before redaction.
  const PiiScrubber({
    this.indexedSurrogates = false,
    this.strictChecksums = false,
  });

  /// Emit stable per-entity indexed surrogate placeholders (`[[PERSON_01]]`).
  final bool indexedSurrogates;

  /// Enforce RU INN / SNILS control-digit checksum validation.
  final bool strictChecksums;

  static bool _isDigit(int c) => c >= 48 && c <= 57;

  static bool _isCyrillicUpper(int c) =>
      (c >= 0x0410 && c <= 0x042F) || c == 0x0401;

  static bool _isCyrillicLower(int c) =>
      (c >= 0x0430 && c <= 0x044F) || c == 0x0451;

  static bool _isCyrillicLetter(int c) =>
      _isCyrillicUpper(c) || _isCyrillicLower(c);

  /// Validates a 10-digit (legal entity) or 12-digit (individual) RU INN.
  static bool isValidInnDigits(List<int> d) {
    if (d.length == 10) {
      const w = [2, 4, 10, 3, 5, 9, 4, 6, 8];
      var s = 0;
      for (var k = 0; k < 9; k++) {
        s += d[k] * w[k];
      }
      return (s % 11) % 10 == d[9];
    }
    if (d.length == 12) {
      const w1 = [7, 2, 4, 10, 3, 5, 9, 4, 6, 8];
      const w2 = [3, 7, 2, 4, 10, 3, 5, 9, 4, 6, 8];
      var s1 = 0;
      for (var k = 0; k < 10; k++) {
        s1 += d[k] * w1[k];
      }
      var s2 = 0;
      for (var k = 0; k < 11; k++) {
        s2 += d[k] * w2[k];
      }
      return (s1 % 11) % 10 == d[10] && (s2 % 11) % 10 == d[11];
    }
    return false;
  }

  /// Validates an 11-digit RU SNILS control number.
  static bool isValidSnilsDigits(List<int> d) {
    if (d.length != 11) return false;
    var s = 0;
    for (var k = 0; k < 9; k++) {
      s += d[k] * (9 - k);
    }
    var check = 0;
    if (s < 100) {
      check = s;
    } else if (s == 100 || s == 101) {
      check = 0;
    } else {
      final mod = s % 101;
      check = mod == 100 ? 0 : mod;
    }
    return check == d[9] * 10 + d[10];
  }

  static bool _isEmailChar(int c) =>
      (c >= 97 && c <= 122) ||
      (c >= 65 && c <= 90) ||
      _isDigit(c) ||
      c == 46 ||
      c == 95 ||
      c == 37 ||
      c == 43 ||
      c == 45;

  /// Scans a Cyrillic FIO span (`Фамилия Имя Отчество` or `Фамилия И.О.` /
  /// `Фамилия И. О.`) starting at [start], returning end offset or `-1`.
  static int _matchCyrillicFio(List<int> units, int start, int len) {
    var pos = start;
    if (pos >= len || !_isCyrillicUpper(units[pos])) return -1;
    pos++;
    var lowerCount = 0;
    while (pos < len &&
        (_isCyrillicLower(units[pos]) ||
            (units[pos] == 45 &&
                pos + 1 < len &&
                _isCyrillicLetter(units[pos + 1])))) {
      lowerCount++;
      pos++;
    }
    if (lowerCount < 1 || pos >= len || units[pos] != 32) return -1;
    pos++;
    if (pos >= len || !_isCyrillicUpper(units[pos])) return -1;

    // Pattern A: `Фамилия И.О.` or `Фамилия И. О.`
    if (pos + 1 < len && units[pos + 1] == 46) {
      var p2 = pos + 2;
      if (p2 < len && units[p2] == 32) p2++;
      if (p2 + 1 < len &&
          _isCyrillicUpper(units[p2]) &&
          units[p2 + 1] == 46) {
        final end = p2 + 2;
        if (end == len || !_isCyrillicLetter(units[end])) {
          return end;
        }
      }
      return -1;
    }

    // Pattern B: `Фамилия Имя Отчество`
    pos++;
    var lower2 = 0;
    while (pos < len && _isCyrillicLower(units[pos])) {
      lower2++;
      pos++;
    }
    if (lower2 < 1 || pos >= len || units[pos] != 32) return -1;
    pos++;
    if (pos >= len || !_isCyrillicUpper(units[pos])) return -1;
    pos++;
    var lower3 = 0;
    while (pos < len && _isCyrillicLower(units[pos])) {
      lower3++;
      pos++;
    }
    if (lower3 < 2) return -1;
    if (pos < len && _isCyrillicLetter(units[pos])) return -1;
    return pos;
  }

  /// Redacts detected PII patterns in a single O(N) pass (`< 0.4ms` / 4 KiB).
  String scrub(String input) {
    final units = input.codeUnits;
    final len = units.length;
    if (len == 0) return input;
    final out = StringBuffer();
    var lastCopied = 0;
    var i = 0;
    final Map<String, int>? typeCounters = indexedSurrogates ? {} : null;
    final Map<String, String>? entityTokens = indexedSurrogates ? {} : null;

    String placeholder(String kind, String legacyTag, String rawSpan) {
      if (!indexedSurrogates) return legacyTag;
      final cacheKey = '$kind:$rawSpan';
      final existing = entityTokens![cacheKey];
      if (existing != null) return existing;
      final nextIdx = (typeCounters![kind] ?? 0) + 1;
      typeCounters[kind] = nextIdx;
      final token = '[[${kind}_${nextIdx.toString().padLeft(2, '0')}]]';
      entityTokens[cacheKey] = token;
      return token;
    }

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
          out.write(
            placeholder(
              'EMAIL',
              '[REDACTED_EMAIL]',
              input.substring(start, end),
            ),
          );
          lastCopied = end;
          i = end;
          continue;
        }
      }

      // Cyrillic FIO detection (`Иванов Иван Иванович` or `Иванов И.О.`).
      if (_isCyrillicUpper(c)) {
        final prev = i > 0 ? units[i - 1] : 32;
        if (!_isCyrillicLetter(prev) && prev != 95) {
          final fioEnd = _matchCyrillicFio(units, i, len);
          if (fioEnd > i) {
            flushTo(i);
            out.write(
              placeholder(
                'PERSON',
                '[REDACTED_FIO]',
                input.substring(i, fioEnd),
              ),
            );
            lastCopied = fioEnd;
            i = fioEnd;
            continue;
          }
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
              out.write(
                placeholder(
                  'PHONE',
                  '[REDACTED_PHONE]',
                  input.substring(i, j),
                ),
              );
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
              final snilsValid =
                  !strictChecksums ||
                  isValidSnilsDigits([
                    for (final off in const [
                      0,
                      1,
                      2,
                      4,
                      5,
                      6,
                      8,
                      9,
                      10,
                      12,
                      13,
                    ])
                      units[i + off] - 48,
                  ]);
              if (snilsValid) {
                flushTo(i);
                out.write(
                  placeholder(
                    'SNILS',
                    '[REDACTED_SNILS]',
                    input.substring(i, i + 14),
                  ),
                );
                lastCopied = i + 14;
                i = lastCopied;
                continue;
              }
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
              out.write(
                placeholder(
                  'CARD',
                  '[REDACTED_CARD]',
                  input.substring(i, j),
                ),
              );
              lastCopied = j;
              i = j;
              continue;
            }
            if (digits == 10 &&
                (sepCount == 1 || sepCount == 2) &&
                lastSepPos > i) {
              flushTo(i);
              out.write(
                placeholder(
                  'DOC',
                  '[REDACTED_DOC]',
                  input.substring(i, j),
                ),
              );
              lastCopied = j;
              i = j;
              continue;
            }
            if ((digits == 10 || digits == 12) && sepCount == 0) {
              final innValid =
                  !strictChecksums ||
                  isValidInnDigits([
                    for (var k = i; k < j; k++) units[k] - 48,
                  ]);
              if (innValid) {
                flushTo(i);
                out.write(
                  placeholder(
                    digits == 12 ? 'INN_FL' : 'INN_UL',
                    '[REDACTED_TAX_ID]',
                    input.substring(i, j),
                  ),
                );
                lastCopied = j;
                i = j;
                continue;
              }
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
