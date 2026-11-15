/// Background checks: the systemd **user** timer `maprisma-price-watch.timer` (every minute)
/// starts `maprisma-price-watch-core run --due` (a oneshot service, idle priority). The units
/// are installed by tools/install-local into ~/.config/systemd/user; Settings › Background
/// checks turns the timer on and off here (`systemctl --user enable --now` / `disable --now`).
/// Never system-wide.
library;

import 'dart:io';

import 'notify.dart' show ProcessRunner;

const timerUnit = 'maprisma-price-watch.timer';
const serviceUnit = 'maprisma-price-watch.service';

/// The timer as systemd sees it.
final class TimerStatus {
  TimerStatus({this.installed = false, this.enabled = false, this.active = false, this.nextRun, this.lastRun, this.error = ''});

  /// The unit files are there (tools/install-local put them in).
  final bool installed;

  /// Starts with the session (`enable`), and runs now (`active`: waiting for the next tick).
  final bool enabled, active;
  final DateTime? nextRun, lastRun;

  /// systemctl's complaint, when it had one (no user manager, …).
  final String error;

  /// on · off · not_installed · unavailable
  String get state => error.isNotEmpty ? 'unavailable' : (!installed ? 'not_installed' : (enabled && active ? 'on' : 'off'));

  Map<String, Object?> toJson() => {
    'state': state,
    'installed': installed,
    'enabled': enabled,
    'active': active,
    'next_run': nextRun?.toUtc().toIso8601String(),
    'last_run': lastRun?.toUtc().toIso8601String(),
    if (error.isNotEmpty) 'error': error,
  };
}

/// `@1763200000` (systemctl --timestamp=unix) as a moment; null for empty or 0.
DateTime? unixStamp(String? v) {
  final m = RegExp(r'^@(\d+)$').firstMatch((v ?? '').trim());
  if (m == null) return null;
  final s = int.parse(m[1]!);
  return s == 0 ? null : DateTime.fromMillisecondsSinceEpoch(s * 1000);
}

/// `systemctl --user show` output (Key=Value lines) as a [TimerStatus].
TimerStatus parseTimerShow(String text) {
  final v = <String, String>{};
  for (final line in text.split('\n')) {
    final eq = line.indexOf('=');
    if (eq > 0) v[line.substring(0, eq)] = line.substring(eq + 1).trim();
  }
  final load = v['LoadState'] ?? '';
  return TimerStatus(
    installed: load == 'loaded',
    enabled: const {'enabled', 'enabled-runtime', 'linked', 'linked-runtime'}.contains(v['UnitFileState']),
    active: v['ActiveState'] == 'active',
    nextRun: unixStamp(v['NextElapseUSecRealtime']),
    lastRun: unixStamp(v['LastTriggerUSec']),
  );
}

Future<ProcessResult> _run(String executable, List<String> arguments) => Process.run(executable, arguments);

/// Turns the timer on and off and reads its state, through `systemctl --user` ([systemctl]:
/// another program in tests, or `MAPRISMA_PRICE_WATCH_SYSTEMCTL`).
final class BackgroundControl {
  BackgroundControl({ProcessRunner? run, String? systemctl})
    : _runner = run ?? _run,
      systemctl = systemctl ?? Platform.environment['MAPRISMA_PRICE_WATCH_SYSTEMCTL'] ?? 'systemctl';
  final ProcessRunner _runner;
  final String systemctl;

  Future<ProcessResult?> _call(List<String> args) async {
    try {
      return await _runner(systemctl, ['--user', ...args]);
    } on ProcessException {
      return null;
    }
  }

  Future<TimerStatus> status() async {
    final r = await _call(['show', timerUnit, '--timestamp=unix', '--property=LoadState,UnitFileState,ActiveState,NextElapseUSecRealtime,LastTriggerUSec']);
    if (r == null) return TimerStatus(error: 'systemctl not found');
    if (r.exitCode != 0) return TimerStatus(error: '${r.stderr}'.trim().isEmpty ? 'systemctl failed' : '${r.stderr}'.trim());
    return parseTimerShow('${r.stdout}');
  }

  /// `enable --now` (on) or `disable --now` (off); then the new state. Not installed: an error
  /// state, nothing changed.
  Future<TimerStatus> set(bool on) async {
    final before = await status();
    if (before.error.isNotEmpty) return before;
    if (!before.installed) return before;
    final r = await _call([on ? 'enable' : 'disable', '--now', timerUnit]);
    if (r == null || r.exitCode != 0) {
      final why = r == null ? 'systemctl not found' : '${r.stderr}'.trim();
      return TimerStatus(installed: before.installed, enabled: before.enabled, active: before.active, error: why.isEmpty ? 'systemctl failed' : why);
    }
    return status();
  }
}
