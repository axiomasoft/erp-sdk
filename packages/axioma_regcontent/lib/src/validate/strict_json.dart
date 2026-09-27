import 'dart:convert';

/// Checks nesting and duplicate decoded keys before the standard JSON decoder.
Object? strictJson(String text, int maxDepth) {
  var index = 0;
  void space() {
    while (index < text.length && ' \r\n\t'.contains(text[index])) {
      index++;
    }
  }

  String string() {
    final start = index++;
    while (index < text.length) {
      final c = text[index++];
      if (c == r'\') {
        index++;
      } else if (c == '"') {
        return jsonDecode(text.substring(start, index)) as String;
      }
    }
    throw const FormatException('Unterminated JSON string');
  }

  void value(int depth) {
    if (depth > maxDepth) throw const FormatException('JSON depth limit');
    space();
    if (index >= text.length) throw const FormatException('Missing JSON value');
    final c = text[index];
    if (c == '{' || c == '[') {
      final object = c == '{';
      final end = object ? '}' : ']';
      final keys = <String>{};
      index++;
      space();
      if (index < text.length && text[index] == end) {
        index++;
        return;
      }
      while (true) {
        space();
        if (object) {
          if (index >= text.length || text[index] != '"') {
            throw const FormatException('Expected object key');
          }
          if (!keys.add(string())) {
            throw const FormatException('Duplicate JSON key');
          }
          space();
          if (index >= text.length || text[index++] != ':') {
            throw const FormatException('Expected colon');
          }
        }
        value(depth + 1);
        space();
        if (index >= text.length) {
          throw const FormatException('Unterminated JSON');
        }
        final next = text[index++];
        if (next == end) break;
        if (next != ',') throw const FormatException('Expected comma');
      }
    } else if (c == '"') {
      string();
    } else {
      final start = index;
      while (index < text.length && !',]} \r\n\t'.contains(text[index])) {
        index++;
      }
      if (start == index) throw const FormatException('Invalid JSON token');
      jsonDecode(text.substring(start, index));
    }
  }

  value(1);
  space();
  if (index != text.length) throw const FormatException('Trailing JSON bytes');
  return jsonDecode(text);
}
