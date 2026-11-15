/// robots.txt (RFC 9309): the group for our product token (else `*`), longest matching rule
/// wins, Allow wins a tie, `*` and `$` in paths.
library;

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
        rules.add((key == 'allow', value));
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
    if (path == '/robots.txt') return true;
    var best = -1;
    var allowed = true;
    for (final (allow, pattern) in _rules) {
      if (!_matches(pattern, path)) continue;
      final length = pattern.length;
      if (length > best || (length == best && allow)) {
        best = length;
        allowed = allow;
      }
    }
    return allowed;
  }

  static bool _matches(String pattern, String path) {
    final anchored = pattern.endsWith(r'$');
    final body = anchored ? pattern.substring(0, pattern.length - 1) : pattern;
    final re = RegExp('^${body.split('*').map(RegExp.escape).join('.*')}${anchored ? r'$' : ''}');
    if (re.hasMatch(path)) return true;
    try {
      return re.hasMatch(Uri.decodeFull(path));
    } on ArgumentError {
      return false;
    }
  }
}
