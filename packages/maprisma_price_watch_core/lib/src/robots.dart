/// robots.txt (RFC 9309): the group for our product token (else `*`), longest matching rule
/// wins, Allow wins a tie, `*` and `$` in paths. Rules and paths are compared percent-encoding
/// normalised (RFC 9309 2.2.2: unreserved characters decoded, other escapes in upper case,
/// non-ASCII UTF-8 encoded), with a bounded wildcard matcher (at most pattern × path steps; no
/// regular expressions a server could make backtrack) and bounded rules.
library;

import 'dart:convert';

/// At most this many rules are kept, each at most this long; longer ones are ignored.
const maxRobotsRules = 2000, maxRobotsPattern = 1024;

/// Longer paths are not compared (that could cut off a `$`-anchored end): they count as
/// disallowed wherever robots.txt has rules.
const maxRobotsPath = 4096;

/// The product token our User-Agent starts with.
const robotsAgent = 'maprismapricewatch';

final class RobotsRules {
  RobotsRules._(this._rules, {this.allowAll = false, this.disallowAll = false});

  /// No robots.txt (4xx): everything allowed.
  RobotsRules.allowEverything() : this._(const [], allowAll: true);

  /// robots.txt unreachable (5xx, network): nothing allowed, as RFC 9309 says.
  RobotsRules.disallowEverything() : this._(const [], disallowAll: true);

  final List<(bool allow, String pattern)> _rules;
  final bool allowAll, disallowAll;

  /// The rules of [text] for [agent] (lower case, the product token).
  static RobotsRules parse(String text, {String agent = robotsAgent}) {
    final groups = <(List<String> agents, List<(bool, String)> rules)>[];
    List<String>? agents;
    List<(bool, String)>? rules;
    var lastWasAgent = false;
    var ruleCount = 0;
    for (var line in text.split(RegExp(r'\r\n|\r|\n'))) {
      final hash = line.indexOf('#');
      if (hash >= 0) line = line.substring(0, hash);
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final key = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      if (key == 'user-agent') {
        if (!lastWasAgent || agents == null) {
          agents = [];
          rules = [];
          groups.add((agents, rules));
        }
        agents.add(value.toLowerCase());
        lastWasAgent = true;
      } else if (key == 'allow' || key == 'disallow') {
        lastWasAgent = false;
        if (rules == null) continue;
        if (value.isEmpty) continue; // "Disallow:" = nothing disallowed
        if (value.length > maxRobotsPattern || ruleCount >= maxRobotsRules) continue;
        ruleCount++;
        rules.add((key == 'allow', normalizeRobotsPath(value)));
      } else {
        lastWasAgent = false;
      }
    }
    final mine = <(bool, String)>[];
    var found = false;
    for (final (names, r) in groups) {
      if (names.any((n) => n != '*' && agent.startsWith(n.split('/').first))) {
        mine.addAll(r);
        found = true;
      }
    }
    if (!found) {
      for (final (names, r) in groups) {
        if (names.contains('*')) mine.addAll(r);
      }
    }
    return RobotsRules._(mine);
  }

  /// Whether [path] (with its query) may be fetched.
  bool allows(String path) {
    if (allowAll) return true;
    if (disallowAll) return false;
    final p = normalizeRobotsPath(path);
    if (p == '/robots.txt') return true;
    if (p.length > maxRobotsPath) return _rules.isEmpty;
    var best = -1;
    var allowed = true;
    for (final (allow, pattern) in _rules) {
      final length = pattern.length;
      if (length < best) continue;
      if (!robotsMatch(pattern, p)) continue;
      if (length > best || (length == best && allow)) {
        best = length;
        allowed = allow;
      }
    }
    return allowed;
  }
}

bool _unreserved(int c) =>
    (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c == 0x2d || c == 0x2e || c == 0x5f || c == 0x7e;

int _hex(int c) => switch (c) {
  >= 0x30 && <= 0x39 => c - 0x30,
  >= 0x41 && <= 0x46 => c - 0x37,
  >= 0x61 && <= 0x66 => c - 0x57,
  _ => -1,
};

/// A robots.txt path or rule in one form: `%xx` of an unreserved character decoded, other
/// escapes upper case, characters outside ASCII (and spaces) UTF-8 percent-encoded; `*`, `$`,
/// `/`, `?` and the other reserved characters stay as they are.
String normalizeRobotsPath(String text) {
  final bytes = utf8.encode(text);
  final out = StringBuffer();
  const digits = '0123456789ABCDEF';
  void escape(int b) => out
    ..write('%')
    ..write(digits[b >> 4])
    ..write(digits[b & 15]);
  for (var i = 0; i < bytes.length; i++) {
    final b = bytes[i];
    if (b == 0x25 && i + 2 < bytes.length && _hex(bytes[i + 1]) >= 0 && _hex(bytes[i + 2]) >= 0) {
      final v = _hex(bytes[i + 1]) * 16 + _hex(bytes[i + 2]);
      if (_unreserved(v)) {
        out.writeCharCode(v);
      } else {
        escape(v);
      }
      i += 2;
    } else if (b >= 0x80 || b <= 0x20 || b == 0x7f) {
      escape(b);
    } else {
      out.writeCharCode(b);
    }
  }
  return out.toString();
}

/// Whether [pattern] (robots.txt: `*` any run, a final `$` the end) matches the start of
/// [path]. Greedy two-pointer matching with one backtrack point: O(pattern × path) at worst,
/// never exponential.
bool robotsMatch(String pattern, String path) {
  var p = pattern;
  final anchored = p.endsWith(r'$');
  if (anchored) p = p.substring(0, p.length - 1);
  var pi = 0, si = 0, star = -1, mark = 0;
  while (true) {
    if (pi == p.length) {
      // the whole pattern used: without $ a prefix match is enough
      if (!anchored || si == path.length) return true;
      if (star < 0) return false;
      pi = star + 1;
      si = ++mark;
      if (si > path.length) return false;
      continue;
    }
    if (pi < p.length && p.codeUnitAt(pi) == 0x2a) {
      star = pi++;
      mark = si;
      continue;
    }
    if (si < path.length && p.codeUnitAt(pi) == path.codeUnitAt(si)) {
      pi++;
      si++;
      continue;
    }
    if (star < 0) return false;
    pi = star + 1;
    si = ++mark;
    if (si > path.length) return false;
  }
}
