/// Reading the helper's answers (copied from Maprisma Mail's prompts.dart): the first JSON
/// object of an answer, fenced or bare. What it may contain is checked by its caller against a
/// closed schema.
library;

import 'dart:convert';

/// The first JSON object in [answer] (a fenced block or bare), or null.
Map<String, dynamic>? firstJsonObject(String answer) {
  var s = answer.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(s);
  if (fence != null) s = fence[1]!.trim();
  final start = s.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var quoted = false, escaped = false;
  for (var i = start; i < s.length; i++) {
    final ch = s[i];
    if (quoted) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        quoted = false;
      }
      continue;
    }
    if (ch == '"') quoted = true;
    if (ch == '{') depth++;
    if (ch == '}' && --depth == 0) {
      try {
        final v = jsonDecode(s.substring(start, i + 1));
        return v is Map<String, dynamic> ? v : null;
      } on FormatException {
        return null;
      }
    }
  }
  return null;
}
