/// Maprisma Price Watch's own settings (`~/.config/maprisma-price-watch/settings.json`): written
/// atomically, unknown keys kept, broken values fall back to their defaults. The watch defaults are
/// named parameter sets in the database (Default parameters), not settings.
library;

import 'dart:convert';

import 'package:maprisma_core_kit/files.dart' show atomicPrivateWrite, makePrivateFolder, readRegularBytes, withFileLock;
import 'package:path/path.dart' as p;

/// The intervals a watch can have, in minutes (1 h, 3 h, 6 h, 12 h, daily, weekly).
const intervalChoices = <int>[60, 180, 360, 720, 1440, 10080];

/// The width the watch column may have (dragging the divider).
const minWatchColumn = 260, maxWatchColumn = 900, defaultWatchColumn = 380;

const settingDefaults = <String, Object?>{
  'language': 'auto',
  'corners': 'desktop',
  'skin': 'native',
  'screenshot_key': true,
  'appearance': 'desktop',
  'sidebar_collapsed': false,
  'vendors_collapsed': false,
  'watch_column_width': defaultWatchColumn,
  'politeness_seconds': 5,
  'background_checks': false,
  'checks_paused': false,
  // step 3: shop trust lookups during checks (domain age, Impressum, Safe Browsing when a key is
  // set) and how many days a found signal holds
  'trust_checks': true,
  'trust_refresh_days': 7,
  // step 4: Ask AI's prompts also kept for 24 hours in ~/.local/state/maprisma-price-watch/ai-log.jsonl
  'ai_debug_log': false,
};

final class SettingsStore {
  SettingsStore(this.file);
  final String file;

  /// All settings, defaults filled in for missing or broken values.
  Map<String, dynamic> read() {
    final raw = _raw();
    final out = <String, dynamic>{...raw};
    settingDefaults.forEach((key, fallback) {
      final v = raw[key];
      out[key] = valid(key, v) ? v : fallback;
    });
    if (out['corners'] == 'windows') out['corners'] = 'desktop';
    return out;
  }

  static bool valid(String key, Object? v) => switch (key) {
    'language' => v is String && const {'auto', 'en', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'pl'}.contains(v),
    'corners' => v is String && const {'desktop', 'windows', 'slight', 'rounded', 'square'}.contains(v),
    'skin' => v is String && const {'native', 'synthwave', 'cozy', 'terminal', 'disco', 'zen'}.contains(v),
    'appearance' => v is String && const {'desktop', 'light', 'dark'}.contains(v),
    'screenshot_key' || 'sidebar_collapsed' || 'vendors_collapsed' || 'background_checks' || 'checks_paused' || 'trust_checks' || 'ai_debug_log' => v is bool,
    'trust_refresh_days' => v is int && v >= 1 && v <= 90,
    'watch_column_width' => v is int && v >= minWatchColumn && v <= maxWatchColumn,
    'politeness_seconds' => v is int && v >= 2 && v <= 60,
    'window_size' => v is List && v.length == 2 && v.every((x) => x is int && x > 0 && x <= 20000),
    // Hyprland: the window's place [x, y] (layout pixels, may be negative), saved when it moved.
    'window_position' => v is List && v.length == 2 && v.every((x) => x is int && x.abs() <= 100000),
    _ => true,
  };

  /// The file as it is (bounded, never through a link, a FIFO can't block it); {} when missing or
  /// unreadable.
  Map<String, dynamic> _raw() {
    try {
      final bytes = readRegularBytes(file, maxBytes: 256 * 1024, follow: false);
      if (bytes == null) return {};
      final v = jsonDecode(utf8.decode(bytes));
      return v is Map ? Map<String, dynamic>.from(v) : {};
    } on Object {
      return {};
    }
  }

  /// Sets [key] (refusing a value that is not valid for it) and writes the file.
  /// Saving `'native'` for `'skin'` removes the key from disk so the default stays clean.
  void set(String key, Object? value) {
    if (!(key == 'skin' && (value == null || value == 'native')) && !valid(key, value)) throw ArgumentError.value(value, key);
    final dir = p.dirname(file);
    makePrivateFolder(dir);
    // locked: the window and the tray's "pause all" never write over each other's change; the
    // file is written 0600 through an exclusive, never-followed temporary file and renamed
    withFileLock(p.join(dir, '.settings.lock'), () {
      final Map<String, dynamic> next;
      if (key == 'skin' && (value == null || value == 'native')) {
        next = {..._raw()}..remove('skin');
      } else {
        next = {..._raw(), key: value};
      }
      atomicPrivateWrite(file, '${const JsonEncoder.withIndent('  ').convert(next)}\n');
    });
  }
}
