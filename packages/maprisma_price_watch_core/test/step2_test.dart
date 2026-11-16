import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

const shopUrl = 'https://shop.example/p/cg182c';
const plainUrl = 'https://plain.example/p';

/// The guitar page at [price] (free shipping to DE, 1–3 days, PayPal claimed).
String guitar(String price) => fixture('jsonld_graph.html').replaceAll('"949.00"', '"$price"');

/// A page with only a price: shipping, delivery and payment unknown.
String bare(String price) =>
    '<script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Thing",'
    '"offers":{"@type":"Offer","price":"$price","priceCurrency":"EUR","availability":"https://schema.org/InStock"}}</script>';

/// A fake `gdbus`/`systemctl`: records each call, answers from [answer].
final class FakeRunner {
  FakeRunner([this.answer]);
  final ProcessResult Function(String exe, List<String> args)? answer;
  final calls = <List<String>>[];
  Future<ProcessResult> call(String exe, List<String> args) async {
    calls.add([exe, ...args]);
    return answer?.call(exe, args) ?? ProcessResult(0, 0, '(uint32 7,)', '');
  }
}

void main() {
  late PriceStore store;
  late FakeTransport t;
  late PriceWatchCore core;
  late DateTime now;
  late Directory dir;

  setUp(() {
    configureLanguage('en');
    dir = Directory.systemTemp.createTempSync('pw-step2-');
    store = PriceStore.memory();
    now = DateTime(2026, 11, 15, 10);
    t = FakeTransport({shopUrl: Canned(200, body: guitar('949.00')), plainUrl: Canned(200, body: bare('100.00')), ecbDailyUrl: Canned(200, body: fixture('ecb.xml'))});
    core = PriceWatchCore(
      store: store,
      fetcher: Fetcher(transport: t, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero),
      lockPath: '${dir.path}/runner.lock',
      clock: () => now,
    );
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  Watch add({String url = shopUrl, DropRule rule = const DropRule.any(), int interval = 60, int? maxDelivery, String unknown = 'flag', bool paused = false, DateTime? from, int days = 30}) => store.addWatch(
    Watch(title: 'Guitar', areaId: 1, seedUrls: [url], intervalMinutes: interval, dropRule: rule, maxDeliveryDays: maxDelivery, unknownHandling: unknown, paused: paused, periodFrom: from, periodDays: days, createdAt: DateTime(2026, 11, 1)),
    now: DateTime(2026, 11, 1),
  );

  group('due', () {
    test('never checked, interval, grace, paused, period, no pages', () {
      final w = Watch(title: 'x', areaId: 1, seedUrls: [shopUrl], intervalMinutes: 60, createdAt: DateTime(2026, 11, 1));
      expect(isDue(w, now), isTrue, reason: 'never checked');
      expect(isDue(w.copyWith(lastCheckAt: now.subtract(const Duration(minutes: 30))), now), isFalse);
      // a tick up to 45 s before the moment counts (the timer fires on the minute)
      expect(isDue(w.copyWith(lastCheckAt: now.subtract(const Duration(minutes: 59, seconds: 30))), now), isTrue);
      expect(isDue(w.copyWith(lastCheckAt: now.subtract(const Duration(minutes: 59))), now), isFalse);
      expect(isDue(w.copyWith(paused: true), now), isFalse);
      expect(isDue(w.copyWith(seedUrls: const []), now), isFalse);
      expect(isDue(w.copyWith(periodFrom: () => DateTime(2026, 11, 16)), now), isFalse, reason: 'not started');
      expect(isDue(w.copyWith(periodFrom: () => DateTime(2026, 10, 1), periodTo: () => DateTime(2026, 11, 14)), now), isFalse, reason: 'over');
      // the last day of a from–to period still counts until its end (local midnight)
      expect(isDue(w.copyWith(periodFrom: () => DateTime(2026, 10, 1), periodTo: () => DateTime(2026, 11, 15)), DateTime(2026, 11, 15, 23, 59)), isTrue);
      expect(isDue(w.copyWith(periodFrom: () => DateTime(2026, 10, 1), periodTo: () => DateTime(2026, 11, 15)), DateTime(2026, 11, 16)), isFalse);
    });

    test('the most overdue first; next due skips paused and ended watches', () {
      final a = Watch(id: 1, title: 'a', areaId: 1, seedUrls: [shopUrl], createdAt: DateTime(2026, 11, 1), lastCheckAt: DateTime(2026, 11, 13));
      final b = Watch(id: 2, title: 'b', areaId: 1, seedUrls: [shopUrl], createdAt: DateTime(2026, 11, 1));
      final c = Watch(id: 3, title: 'c', areaId: 1, seedUrls: [shopUrl], createdAt: DateTime(2026, 11, 1), lastCheckAt: DateTime(2026, 11, 12));
      expect(dueWatches([a, b, c], now).map((w) => w.id), [2, 3, 1]);
      final later = Watch(id: 4, title: 'd', areaId: 1, seedUrls: [shopUrl], intervalMinutes: 60, createdAt: DateTime(2026, 11, 1), lastCheckAt: now.subtract(const Duration(minutes: 20)));
      expect(nextDue([later, later.copyWith(paused: true)], now), now.add(const Duration(minutes: 40)));
      expect(nextDue([later.copyWith(paused: true)], now), isNull);
    });

    test('after sleep an overdue watch is checked once; missed intervals are never replayed', () async {
      final w = add(interval: 60);
      expect((await core.runDue()).reports.length, 1);
      // three days asleep: one check, then the next one an interval later
      now = now.add(const Duration(days: 3));
      final r = await core.runDue();
      expect(r.reports.length, 1);
      expect((await core.runDue()).status, 'empty');
      expect(store.runs(watchId: w.id).length, 2);
      now = now.add(const Duration(minutes: 59, seconds: 30));
      expect((await core.runDue()).reports.length, 1);
      expect(store.batches().length, 3, reason: 'a tick with nothing due writes no batch');
    });

    test('stored moments are UTC and read back as the same instant', () async {
      final w = add();
      await core.runDue();
      final raw = store.db.select('SELECT last_check_at FROM watches WHERE id = ?', [w.id]).first['last_check_at'] as String;
      expect(raw, endsWith('Z'));
      expect(store.watch(w.id)!.lastCheckAt!.isAtSameMomentAs(now), isTrue);
      expect(store.watch(w.id)!.lastCheckAt!.isUtc, isFalse, reason: 'local for the window');
      // step 1 wrote local times without an offset: still read
      store.db.execute('UPDATE watches SET last_check_at = ? WHERE id = ?', ['2026-11-15T09:00:00.000', w.id]);
      expect(store.watch(w.id)!.lastCheckAt, DateTime(2026, 11, 15, 9));
    });

    test('the same stored check is due at the same instant in any time zone', () async {
      final env = {'HOME': dir.path, 'XDG_CONFIG_HOME': '${dir.path}/config', 'XDG_STATE_HOME': '${dir.path}/state'};
      final paths = PricePaths.fromEnvironment(env);
      paths.ensure();
      final s = PriceStore.open(paths.database);
      // The period must still run in 2099: an ended watch has no next check.
      final w = s.addWatch(Watch(title: 'tz', areaId: 1, seedUrls: [shopUrl], intervalMinutes: 360, createdAt: DateTime.utc(2026, 11, 1), periodTo: DateTime(2099, 12, 31)));
      s.setLastCheck(w.id, DateTime.utc(2099, 1, 1, 12), 'ok');
      s.close();
      final next = <String>[];
      for (final tz in ['Asia/Tokyo', 'America/New_York', 'UTC']) {
        final r = await Process.run(Platform.resolvedExecutable, ['run', 'bin/maprisma_price_watch_core.dart', 'watches', 'list'],
            environment: {...env, 'TZ': tz});
        expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
        final j = jsonDecode('${r.stdout}') as Map;
        next.add(DateTime.parse((j['watches'] as List).single['next_check'] as String).toUtc().toIso8601String());
      }
      expect(next.toSet(), {'2099-01-01T18:00:00.000Z'});
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('drops', () {
    test('rules: any, below a target, at least N %', () {
      expect(decideDrop(const DropRule.any(), oldMinor: null, newMinor: 100), DropOutcome.baseline);
      expect(decideDrop(const DropRule.any(), oldMinor: 100, newMinor: 99), DropOutcome.drop);
      expect(decideDrop(const DropRule.any(), oldMinor: 100, newMinor: 100), DropOutcome.none);
      expect(decideDrop(const DropRule.any(), oldMinor: 100, newMinor: 120), DropOutcome.none);
      expect(decideDrop(const DropRule.below(9000), oldMinor: 9500, newMinor: 9001), DropOutcome.none);
      expect(decideDrop(const DropRule.below(9000), oldMinor: 9500, newMinor: 9000), DropOutcome.drop);
      expect(decideDrop(const DropRule.below(9000), oldMinor: 8900, newMinor: 8800), DropOutcome.drop, reason: 'lower again, still below');
      expect(decideDrop(const DropRule.percent(10), oldMinor: 10000, newMinor: 9001), DropOutcome.none);
      expect(decideDrop(const DropRule.percent(10), oldMinor: 10000, newMinor: 9000), DropOutcome.drop);
    });

    test('the first check is the baseline; a fall after a rebound counts', () async {
      final w = add();
      await core.check(w.id);
      expect(store.alerts(), isEmpty);
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      final r = await core.check(w.id);
      expect(r.drop, isNotNull);
      final e = store.alerts().single;
      expect([e.oldMinor, e.newMinor, e.currency, e.shop, e.percent, e.seen, e.muted], [94900, 89900, 'EUR', 'Musikhaus Beispiel', 5, false, false]);
      expect(e.url, shopUrl);
      expect(e.offerId, store.offers(w.id).single.id);
      // up again, then down (but above the old low): compared with the previous check, not the all-time low
      t.answers[shopUrl] = Canned(200, body: guitar('999.00'));
      await core.check(w.id);
      t.answers[shopUrl] = Canned(200, body: guitar('949.00'));
      await core.check(w.id);
      expect(store.alerts().map((e) => (e.oldMinor, e.newMinor)), [(99900, 94900), (94900, 89900)]);
      expect(store.unreadCounts(), {w.id: 2});
      expect(store.markRead(watchId: w.id), 2);
      expect(store.unreadCounts(), isEmpty);
      expect(store.batches().first.drops, 1);
    });

    test('a failed check is skipped as baseline; the one before counts', () async {
      final w = add();
      await core.check(w.id);
      t.answers[shopUrl] = Canned(500);
      expect((await core.check(w.id)).status, 'failed');
      t.answers[shopUrl] = Canned(200, body: guitar('900.00'));
      await core.check(w.id);
      expect(store.alerts().single.oldMinor, 94900);
    });

    test('percent and below rules', () async {
      final p = add(rule: const DropRule.percent(10));
      await core.check(p.id);
      t.answers[shopUrl] = Canned(200, body: guitar('900.00'));
      await core.check(p.id);
      expect(store.alerts(watchId: p.id), isEmpty, reason: '5 % is not 10 %');
      t.answers[shopUrl] = Canned(200, body: guitar('800.00'));
      await core.check(p.id);
      expect(store.alerts(watchId: p.id).single.newMinor, 80000);
      final b = add(rule: const DropRule.below(70000));
      await core.check(b.id);
      t.answers[shopUrl] = Canned(200, body: guitar('750.00'));
      await core.check(b.id);
      expect(store.alerts(watchId: b.id), isEmpty);
      t.answers[shopUrl] = Canned(200, body: guitar('699.00'));
      await core.check(b.id);
      expect(store.alerts(watchId: b.id).single.rule, 'below');
    });

    test('unknown required values never raise a constrained alert (unless counted as fine)', () async {
      final flagged = add(url: plainUrl, maxDelivery: 3);
      final accepted = add(url: plainUrl, maxDelivery: 3, unknown: 'accept');
      final free = add(url: plainUrl); // no constraint, but shipping unknown
      for (final w in [flagged, accepted, free]) {
        await core.check(w.id);
      }
      t.answers[plainUrl] = Canned(200, body: bare('80.00'));
      for (final w in [flagged, accepted, free]) {
        await core.check(w.id);
      }
      expect(store.alerts(watchId: flagged.id), isEmpty);
      expect(store.samples(flagged.id).first.eligible, isTrue, reason: 'still shown and counted for the best price');
      expect(store.alerts(watchId: accepted.id).length, 1);
      // Uwe: unknown shipping alone blocks alerts too (unless the watch accepts unknowns)
      expect(store.alerts(watchId: free.id), isEmpty);
    });

    test('another currency (the area changed) starts a new baseline', () async {
      final w = add();
      await core.check(w.id);
      store.updateWatch(store.watch(w.id)!.copyWith(areaId: 3)); // America, USD
      t.answers[shopUrl] = Canned(200, body: guitar('899.00').replaceAll('"addressCountry":"DE"', '"addressCountry":"US"'));
      await core.check(w.id);
      expect(store.alerts(), isEmpty);
    });
  });

  group('snooze and pause', () {
    test('snoozed: checks go on, the drop is kept but muted (no notification); paused: no checks', () async {
      final w = add();
      await core.check(w.id);
      store.setSnoozed([w.id], now.add(const Duration(days: 1)));
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      now = now.add(const Duration(hours: 2));
      final r = await core.runDue();
      expect(r.reports.single.drop!.muted, isTrue);
      final fake = FakeRunner();
      expect(await deliverPending(store, Notifier(run: fake.call), now), 'none');
      expect(fake.calls, isEmpty);
      // the snooze is over: the next drop notifies
      now = now.add(const Duration(days: 1));
      t.answers[shopUrl] = Canned(200, body: guitar('850.00'));
      final r2 = await core.runDue();
      expect(r2.drops.single.muted, isFalse);
      expect(await deliverPending(store, Notifier(run: fake.call), now), 'tray');
      expect(store.alert(r2.drops.single.id)!.notified, isTrue);
      // paused
      store.setPaused(w.id, true);
      now = now.add(const Duration(days: 2));
      expect((await core.runDue()).status, 'empty');
      expect((await core.checkAll()).status, 'empty');
    });

    test('a watch with its alerts off keeps its drops muted', () async {
      final w = store.updateWatch(add().copyWith(notify: false));
      await core.check(w.id);
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      expect((await core.check(w.id)).drop!.muted, isTrue);
    });
  });

  group('lock', () {
    test('a run while another holds the lock is skipped and writes nothing; the holder is known', () async {
      final w = add();
      final held = RunnerLock.tryAcquire('${dir.path}/runner.lock')!;
      expect(RunnerLock.holder('${dir.path}/runner.lock'), pid);
      expect((await core.runDue()).status, 'busy');
      expect((await core.check(w.id)).status, 'busy');
      expect((await core.checkAll()).status, 'busy');
      expect(store.batches(), isEmpty);
      expect(store.runs(), isEmpty);
      held.release();
      expect(RunnerLock.holder('${dir.path}/runner.lock'), isNull);
      expect((await core.runDue()).status, 'ok');
    });

    test('/proc/locks: only an exclusive flock of that pid counts', () {
      const locks = '1: POSIX  ADVISORY  WRITE 4242 00:2a:100 0 EOF\n'
          '2: FLOCK  ADVISORY  WRITE 4243 00:2a:101 0 EOF\n'
          '2: -> FLOCK  ADVISORY  WRITE 4244 00:2a:101 0 EOF\n';
      expect(flockHeldBy(locks, 4243), isTrue);
      expect(flockHeldBy(locks, 4242), isFalse);
      expect(flockHeldBy(locks, 4244), isFalse, reason: 'a waiter');
      File('${dir.path}/stale.lock').writeAsStringSync('4242\n');
      expect(RunnerLock.holder('${dir.path}/stale.lock', procLocks: locks), isNull, reason: 'a stale pid');
    });

    test('Check all now and Check now are batches too, with errors and blocked pages counted', () async {
      final w = store.addWatch(Watch(title: 'Two', areaId: 1, seedUrls: [shopUrl, 'https://blocked.example/p', 'https://gone.example/p']), now: now);
      t.answers['https://blocked.example/robots.txt'] = Canned(200, body: 'User-agent: *\nDisallow: /\n');
      t.answers['https://gone.example/p'] = Canned(500);
      final seen = <int>[];
      final r = await core.checkAll(onWatch: seen.add);
      expect(seen, [w.id]);
      final b = store.batches().single;
      expect([b.trigger, b.status, b.watches, b.errors, b.blocked], ['manual', 'partial', 1, 1, 1]);
      expect(r.reports.single.blocked, 1);
      expect(store.runs(batchId: b.id).single['blocked'], 1);
      expect(attentionCount(store, now), 1);
    });
  });

  group('notifications', () {
    NamedDrop drop(int watch, String title, int old, int now, {String shop = 'Thomann'}) =>
        NamedDrop(AlertEvent(watchId: watch, at: DateTime(2026), oldMinor: old, newMinor: now, currency: 'EUR', shop: shop), title);

    test('one drop: the product, the price, the percent, the shop', () {
      final n = notificationFor([drop(4, 'Yamaha CG182C', 28900, 24900)])!;
      expect(n.summary, 'Yamaha CG182C now €249.00 (−14 %) at Thomann');
      expect(n.body, 'Before: €289.00');
      expect([n.watchIds, n.openWatch], [[4], 4]);
      configureLanguage('de');
      expect(notificationFor([drop(4, 'Yamaha CG182C', 28900, 24900)])!.summary, 'Yamaha CG182C jetzt 249,00 € (−14 %) bei Thomann');
    });

    test('grouped: the biggest drops first, the rest counted', () {
      final n = notificationFor([
        drop(1, 'A', 10000, 9900),
        drop(2, 'B', 10000, 5000),
        drop(3, 'C', 10000, 8000),
        drop(4, 'D', 10000, 9000),
        drop(5, 'E', 10000, 9500, shop: ''),
      ])!;
      expect(n.summary, '5 products dropped in price');
      expect(n.body.split('\n'), ['B now €50.00 (−50 %) at Thomann', 'C now €80.00 (−20 %) at Thomann', 'D now €90.00 (−10 %) at Thomann', 'and 2 more']);
      expect(n.watchIds, [2, 3, 4, 5, 1]);
      expect(n.openWatch, 2);
      expect(notificationFor([]), isNull);
    });

    test('through the tray when it runs, else plain without buttons', () async {
      final n = notificationFor([drop(1, "Bob's \\ guitar", 10000, 9000)])!;
      final both = FakeRunner((exe, args) => ProcessResult(0, args.contains('com.maprisma.PriceWatch.Tray') ? 1 : 0, '', 'ServiceUnknown'));
      expect(await Notifier(run: both.call).send(n), 'plain');
      expect(both.calls.length, 2);
      final tray = both.calls.first;
      expect(tray.sublist(0, 4), ['gdbus', 'call', '--session', '--timeout']);
      expect(tray, containsAllInOrder(['--dest', 'com.maprisma.PriceWatch.Tray', '--object-path', '/com/maprisma/PriceWatch/Tray', '--method', 'com.maprisma.PriceWatch.Tray.Notify']));
      final payload = tray.last;
      expect(payload, startsWith("'"));
      final json = jsonDecode(payload.substring(1, payload.length - 1).replaceAll(r"\'", "'").replaceAll(r'\\', '\\')) as Map;
      expect(json['summary'], "Bob's \\ guitar now €90.00 (−10 %) at Thomann");
      expect(json['watches'], [1]);
      expect((json['actions'] as List).map((a) => (a as List).first), ['default', 'open', 'snooze']);
      expect(json['desktop_entry'], 'com.maprisma.PriceWatch');
      final plain = both.calls.last;
      expect(plain, containsAllInOrder(['--dest', 'org.freedesktop.Notifications', '--method', 'org.freedesktop.Notifications.Notify', "'Maprisma Price Watch'", '0', "'com.maprisma.PriceWatch'"]));
      expect(plain, contains('@as []'));
      expect(plain.firstWhere((a) => a.startsWith('{')), contains("'desktop-entry': <'com.maprisma.PriceWatch'>"));
      final none = FakeRunner((exe, args) => ProcessResult(0, 1, '', 'no bus'));
      expect(await Notifier(run: none.call).send(n), 'failed');
    });

    test('GVariant strings', () {
      expect(gvariantString("it's"), r"'it\'s'");
      expect(gvariantString(r'a\b'), r"'a\\b'");
      expect(gvariantString('a\nb'), r"'a\u000ab'");
      expect(gvariantString('€ ü'), "'€ ü'");
    });
  });

  group('cli', () {
    late PricePaths paths;
    setUp(() {
      paths = PricePaths(home: dir.path, config: '${dir.path}/config', state: '${dir.path}/state');
    });

    Future<Map<String, dynamic>> cli(List<String> args, {Notifier? notifier, BackgroundControl? background, int code = 0}) async {
      final file = File('${dir.path}/out.json');
      final sink = file.openWrite();
      final exit = await runCli(args, paths: paths, fetcher: Fetcher(transport: t, resolver: fakeResolver(), gap: Duration.zero), out: sink, notifier: notifier, background: background, clock: () => now);
      await sink.close();
      final text = file.readAsStringSync();
      expect(exit, code, reason: text);
      return jsonDecode(text) as Map<String, dynamic>;
    }

    test('run --due checks, finds the drop, notifies once; status; alerts; snooze; pause-all', () async {
      await cli(['watches', 'add', '--title', 'Guitar', '--url', shopUrl, '--interval', '1h']);
      final fake = FakeRunner();
      final first = await cli(['run', '--due'], notifier: Notifier(run: fake.call));
      expect(first['run']['checked'], 1);
      expect(first['run']['notification'], 'none');
      expect((await cli(['run', '--due']))['run']['status'], 'empty');
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      now = now.add(const Duration(hours: 1));
      final second = await cli(['run', '--due'], notifier: Notifier(run: fake.call));
      expect(second['run']['notification'], 'tray');
      expect((second['run']['drops'] as List).single['new_minor'], 89900);
      expect(fake.calls.length, 1);
      final status = (await cli(['status']))['status'] as Map;
      expect([status['running'], status['unread'], status['attention'], status['paused'], status['watches']], [false, 1, 0, false, 1]);
      expect(status['last_batch']['trigger'], 'timer');
      expect(DateTime.parse(status['next_due'] as String).isAtSameMomentAs(now.add(const Duration(hours: 1))), isTrue);
      expect(((await cli(['alerts', 'list', '--unread']))['alerts'] as List).length, 1);
      expect((await cli(['alerts', 'read']))['marked'], 1);
      expect(((await cli(['alerts', 'list', '--unread']))['alerts'] as List), isEmpty);
      final snoozed = await cli(['snooze', '1', '--for', '1d']);
      expect(DateTime.parse(snoozed['until'] as String).isAtSameMomentAs(now.add(const Duration(days: 1))), isTrue);
      expect((await cli(['snooze', '99'], code: 1))['error'], 'not_found');
      expect((await cli(['pause-all', 'on']))['paused'], isTrue);
      now = now.add(const Duration(hours: 2));
      expect((await cli(['run', '--due']))['run']['status'], 'paused');
      expect((await cli(['run', '--all', '--trigger', 'tray', '--no-notify']))['run']['checked'], 1, reason: 'asked for: runs while paused');
      expect((await cli(['status']))['status']['next_due'], isNull);
      await cli(['pause-all', 'off']);
      expect((await cli(['run', '1']))['run']['checked'], 1);
    });

    test('background on/off through systemctl --user; not installed is refused', () async {
      var enabled = false, installed = true;
      final fake = FakeRunner((exe, args) {
        if (args.contains('show')) {
          return ProcessResult(0, 0, installed
              ? 'LoadState=loaded\nUnitFileState=${enabled ? 'enabled' : 'disabled'}\nActiveState=${enabled ? 'active' : 'inactive'}\nNextElapseUSecRealtime=${enabled ? '@1763200860' : ''}\nLastTriggerUSec=@0\n'
              : 'LoadState=not-found\nUnitFileState=\nActiveState=inactive\n', '');
        }
        if (args.contains('enable')) enabled = true;
        if (args.contains('disable')) enabled = false;
        return ProcessResult(0, 0, '', '');
      });
      final control = BackgroundControl(run: fake.call, systemctl: 'fake-systemctl');
      final on = await cli(['background', 'on'], background: control);
      expect(on['timer']['state'], 'on');
      expect(DateTime.parse(on['timer']['next_run'] as String).millisecondsSinceEpoch, 1763200860000);
      expect(fake.calls.where((c) => c.contains('enable')).single, ['fake-systemctl', '--user', 'enable', '--now', 'maprisma-price-watch.timer']);
      expect(SettingsStore(paths.settingsFile).read()['background_checks'], isTrue);
      final off = await cli(['background', 'off'], background: control);
      expect(off['timer']['state'], 'off');
      expect(fake.calls.where((c) => c.contains('disable')).single, ['fake-systemctl', '--user', 'disable', '--now', 'maprisma-price-watch.timer']);
      expect(SettingsStore(paths.settingsFile).read()['background_checks'], isFalse);
      installed = false;
      expect((await cli(['background', 'on'], background: control, code: 1))['error'], 'not_installed');
      expect((await cli(['background', 'status'], background: control))['timer']['state'], 'not_installed');
      expect(fake.calls.where((c) => c.contains('--system')), isEmpty);
    });

    test('a systemctl that is missing or fails is named, never a crash', () async {
      final missing = BackgroundControl(systemctl: '/nonexistent/systemctl');
      expect((await missing.status()).state, 'unavailable');
      final failing = BackgroundControl(run: FakeRunner((exe, args) => ProcessResult(0, 1, '', 'Failed to connect to bus')).call);
      final s = await failing.status();
      expect([s.state, s.error], ['unavailable', 'Failed to connect to bus']);
    });
  });
}

