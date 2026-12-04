import 'dart:io';

import 'package:maprisma_core_kit/files.dart' show chmodPath, makePrivateFolder;
import 'package:path/path.dart' as p;

/// Where Maprisma Price Watch keeps its things:
///
/// - `~/.config/maprisma-price-watch/settings.json` (the app's settings, JSON)
/// - `~/.local/state/maprisma-price-watch/watch.db` (watches, offers, samples, runs, … SQLite)
/// - `~/.local/state/maprisma-price-watch/runner.lock` (one checking run at a time)
final class PricePaths {
  PricePaths({required this.home, required this.config, required this.state});

  /// From the environment (XDG_*_HOME when absolute, else the defaults under HOME).
  factory PricePaths.fromEnvironment([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'] ?? '/';
    String root(String key, String fallback) {
      final v = env[key];
      return v != null && v.isNotEmpty && p.isAbsolute(v) ? v : p.join(home, fallback);
    }

    return PricePaths(
      home: home,
      config: p.join(root('XDG_CONFIG_HOME', '.config'), 'maprisma-price-watch'),
      state: p.join(root('XDG_STATE_HOME', '.local/state'), 'maprisma-price-watch'),
    );
  }

  final String home, config, state;

  String get settingsFile => p.join(config, 'settings.json');
  String get database => p.join(state, 'watch.db');
  String get runnerLock => p.join(state, 'runner.lock');

  /// Creates both folders privately (0700), and makes existing ones private again.
  void ensure() {
    for (final dir in [config, state]) {
      makePrivateFolder(dir);
      chmodPath(dir, 0x1c0);
    }
  }
}
