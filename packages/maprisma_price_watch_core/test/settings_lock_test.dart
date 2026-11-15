import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('pw-settings'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('settings: defaults, broken values fall back, unknown keys kept, atomic write', () {
    final f = File('${dir.path}/c/settings.json');
    final s = SettingsStore(f.path);
    expect(s.read()['politeness_seconds'], 5);
    f.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode({'politeness_seconds': 1, 'corners': 'windows', 'watch_column_width': 9999, 'later': {'x': 1}}));
    final r = s.read();
    expect((r['politeness_seconds'], r['corners'], r['watch_column_width']), (5, 'desktop', defaultWatchColumn));
    s.set('language', 'de');
    expect(jsonDecode(f.readAsStringSync())['later'], {'x': 1});
    expect(() => s.set('language', 'xx'), throwsArgumentError);
    expect(dir.listSync(recursive: true).where((e) => e.path.contains('.tmp')), isEmpty);
    f.writeAsStringSync('not json');
    expect(s.read()['language'], 'auto');
  });

  test('paths follow XDG', () {
    final p = PricePaths.fromEnvironment({'HOME': '/home/u', 'XDG_STATE_HOME': 'relative'});
    expect(p.database, '/home/u/.local/state/maprisma-price-watch/watch.db');
    expect(PricePaths.fromEnvironment({'HOME': '/h', 'XDG_CONFIG_HOME': '/x'}).settingsFile, '/x/maprisma-price-watch/settings.json');
    final empty = PricePaths.fromEnvironment({'HOME': '/tmp/pw-home', 'XDG_STATE_HOME': '', 'XDG_CONFIG_HOME': ''});
    expect(empty.database, '/tmp/pw-home/.local/state/maprisma-price-watch/watch.db');
    expect(empty.settingsFile, '/tmp/pw-home/.config/maprisma-price-watch/settings.json');
  });

  test('the runner lock is held by one at a time', () {
    final path = '${dir.path}/state/runner.lock';
    final a = RunnerLock.tryAcquire(path)!;
    expect(RunnerLock.tryAcquire(path), isNull);
    a.release();
    final b = RunnerLock.tryAcquire(path);
    expect(b, isNotNull);
    b!.release();
  });

  test('a lock on another file does not make a stale runner pid look active', () {
    final active = RunnerLock.tryAcquire('${dir.path}/active.lock')!;
    final stale = File('${dir.path}/stale.lock')..writeAsStringSync('$pid\n');
    expect(RunnerLock.holder(stale.path), isNull);
    active.release();
  });

  test('the runner lock is held across processes', () async {
    final path = '${dir.path}/runner.lock';
    final a = RunnerLock.tryAcquire(path)!;
    final r = await Process.run('flock', ['-n', path, 'true']);
    expect(r.exitCode, isNot(0));
    a.release();
    expect((await Process.run('flock', ['-n', path, 'true'])).exitCode, 0);
  }, skip: Process.runSync('which', ['flock']).exitCode != 0 ? 'no flock(1)' : null);
}
