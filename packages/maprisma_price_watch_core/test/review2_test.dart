// Codex's review of step 2 (docs/research/codex-review-step2.md): one group per finding.
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'dart:convert';

import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

const shopUrl = 'https://shop.example/p/cg182c';
const otherUrl = 'https://other.example/p';
const usUrl = 'https://us.example/p';

String guitar(String price) => fixture('jsonld_graph.html').replaceAll('"949.00"', '"$price"');
/// A page with a price and free shipping everywhere (shipping known: it may alert).
String bare(String price, {String currency = 'EUR'}) =>
    '<script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Thing",'
    '"offers":{"@type":"Offer","price":"$price","priceCurrency":"$currency","availability":"https://schema.org/InStock",'
    '"shippingDetails":{"@type":"OfferShippingDetails","shippingRate":{"@type":"MonetaryAmount","value":"0","currency":"$currency"}}}}</script>';
String ecb(String day, String usd) => fixture('ecb.xml').replaceAll("time='2026-11-13'", "time='$day'").replaceAll("rate='1.0800'", "rate='$usd'");

final class FakeRunner {
  FakeRunner([this.exitCode = 0]);
  int exitCode;
  final calls = <List<String>>[];
  Future<ProcessResult> call(String exe, List<String> args) async {
    calls.add(args);
    return ProcessResult(0, exitCode, '', exitCode == 0 ? '' : 'no server');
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
    dir = Directory.systemTemp.createTempSync('pw-review2-');
    store = PriceStore.memory();
    now = DateTime(2026, 11, 15, 10);
    t = FakeTransport({
      shopUrl: Canned(200, body: guitar('949.00')),
      otherUrl: Canned(200, body: bare('100.00')),
      usUrl: Canned(200, body: bare('100.00', currency: 'USD')),
      ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
    });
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

  Watch add(String url, {int area = 1}) => store.addWatch(Watch(title: url, areaId: area, seedUrls: [url], intervalMinutes: 60, createdAt: DateTime(2026, 11, 1)), now: DateTime(2026, 11, 1));

  group('2 notifications from a persistent queue', () {
    test('a failed send is kept, retried later, and given up after a while', () async {
      final w = add(shopUrl);
      await core.check(w.id);
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      await core.check(w.id);
      final fake = FakeRunner(1);
      expect(await deliverPending(store, Notifier(run: fake.call), now), 'failed');
      final e = store.alerts().single;
      expect([e.notified, e.attempts, e.gaveUp], [false, 1, false]);
      // too soon for a retry; then it goes out
      fake.exitCode = 0;
      expect(await deliverPending(store, Notifier(run: fake.call), now.add(const Duration(seconds: 30))), 'waiting');
      expect(await deliverPending(store, Notifier(run: fake.call), now.add(const Duration(minutes: 1))), 'tray');
      expect(store.alerts().single.notified, isTrue);
      expect(await deliverPending(store, Notifier(run: fake.call), now.add(const Duration(minutes: 5))), 'none', reason: 'only once');
    });

    test('a drop whose batch never notified (killed) goes out with the next run; old ones are given up', () async {
      final a = add(shopUrl);
      await core.check(a.id);
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      await core.check(a.id); // as if the process was killed before notifying
      final fake = FakeRunner();
      expect(await deliverPending(store, Notifier(run: fake.call), now), 'tray');
      expect(fake.calls.length, 1);
      // a drop nobody could deliver for a day is not shown any more
      t.answers[shopUrl] = Canned(200, body: guitar('850.00'));
      await core.check(a.id);
      expect(await deliverPending(store, Notifier(run: fake.call), now.add(const Duration(hours: 25))), 'none');
      expect(store.alerts().first.gaveUp, isTrue);
    });
  });

  test('2 the CLI: a notification that failed goes out with the next tick, also when nothing is due or paused', () async {
    final paths = PricePaths(home: dir.path, config: '${dir.path}/config', state: '${dir.path}/state');
    Future<Map<String, dynamic>> cli(List<String> args, FakeRunner fake) async {
      final file = File('${dir.path}/out.json');
      final sink = file.openWrite();
      await runCli(args, paths: paths, fetcher: Fetcher(transport: t, resolver: fakeResolver(), gap: Duration.zero), out: sink, notifier: Notifier(run: fake.call), clock: () => now);
      await sink.close();
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }

    final down = FakeRunner(1), up = FakeRunner();
    await cli(['watches', 'add', '--title', 'G', '--url', shopUrl, '--interval', '1h'], up);
    await cli(['run', '--due'], up);
    t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
    now = now.add(const Duration(hours: 1));
    expect((await cli(['run', '--due'], down))['run']['notification'], 'failed');
    expect((await cli(['status'], up))['status']['pending_notifications'], 1);
    now = now.add(const Duration(minutes: 1));
    expect((await cli(['run', '--due'], up))['run'], containsPair('status', 'empty'));
    expect(up.calls.length, 1, reason: 'delivered by the tick with nothing due');
    expect((await cli(['status'], up))['status']['pending_notifications'], 0);
    // paused: still delivers the queue; `deliver` (the bar's retry) too
    t.answers[shopUrl] = Canned(200, body: guitar('850.00'));
    now = now.add(const Duration(hours: 1));
    await cli(['run', '--due', '--no-notify'], up);
    await cli(['pause-all', 'on'], up);
    expect((await cli(['run', '--due'], up))['run'], {'status': 'paused', 'notification': 'tray'});
    expect((await cli(['deliver'], up))['notification'], 'none');
  });

  test('round 2 b: 101 drops go out as two notifications with buttons (the relay takes at most 100 watches)', () async {
    for (var i = 0; i < 101; i++) {
      final w = store.addWatch(Watch(title: 'W$i', areaId: 1, seedUrls: [shopUrl]));
      store.addAlert(AlertEvent(watchId: w.id, at: now, oldMinor: 1000 + i, newMinor: 900, currency: 'EUR'));
      if (i == 0) store.addAlert(AlertEvent(watchId: w.id, at: now, oldMinor: 900, newMinor: 800, currency: 'EUR'));
    }
    final fake = FakeRunner();
    expect(await deliverPending(store, Notifier(run: fake.call), now), 'tray');
    expect(fake.calls.length, 2, reason: 'never one plain notification without buttons');
    final sizes = [
      for (final c in fake.calls) (jsonDecode(c.last.substring(1, c.last.length - 1)) as Map)['watches'] as List,
    ];
    expect(sizes.map((w) => w.length), [100, 1]);
    expect(store.pendingAlerts(), isEmpty);
    // the attempt was counted before sending (at least once)
    expect(store.alerts().every((e) => e.attempts == 1 && e.notified), isTrue);
  });

  group('3 a watch deleted or failing during a batch', () {
    test('a queued watch deleted meanwhile is skipped; the batch goes on', () async {
      final a = add(shopUrl);
      final b = add(otherUrl);
      final c = add('https://third.example/p');
      t.answers['https://third.example/p'] = Canned(200, body: bare('5.00'));
      t.answers[shopUrl] = (Map<String, String> _) {
        store.removeWatch(b.id);
        return Canned(200, body: guitar('949.00'));
      };
      final r = await core.runDue();
      expect(r.reports.map((x) => x.watchId), [a.id, c.id]);
      expect(store.batches().single.watches, 2);
    });

    test('one watch failing doesn\'t stop the others', () async {
      final a = add(shopUrl);
      final b = add(otherUrl);
      t.answers[shopUrl] = (Map<String, String> _) => throw StateError('boom');
      final r = await core.checkAll();
      expect(r.reports.map((x) => (x.watchId, x.status)), [(a.id, 'failed'), (b.id, 'ok')]);
      expect(store.batches().single.status, 'partial');
    });
  });

  group('4 settings changed during a run count', () {
    test('paused while queued: not checked; snoozed during its own check: the drop is muted', () async {
      final a = add(shopUrl);
      final b = add(otherUrl);
      await core.checkAll();
      now = now.add(const Duration(hours: 2));
      t.answers[shopUrl] = (Map<String, String> _) {
        store.setPaused(b.id, true);
        store.setSnoozed([a.id], now.add(const Duration(days: 1)));
        return Canned(200, body: guitar('899.00'));
      };
      final r = await core.runDue();
      expect(r.reports.map((x) => x.watchId), [a.id]);
      expect(r.drops.single.muted, isTrue);
    });

    test('snoozed or alerts turned off after the drop, before delivery: no notification', () async {
      final a = add(shopUrl);
      await core.check(a.id);
      t.answers[shopUrl] = Canned(200, body: guitar('899.00'));
      expect((await core.check(a.id)).drop!.muted, isFalse);
      store.updateWatch(store.watch(a.id)!.copyWith(notify: false));
      final fake = FakeRunner();
      expect(await deliverPending(store, Notifier(run: fake.call), now), 'none');
      expect(fake.calls, isEmpty);
      expect(store.alerts().single.muted, isTrue);
    });
  });

  group('5 exchange rates', () {
    test('a USD price unchanged while the euro gets stronger is no drop; a real USD drop is', () async {
      final w = add(usUrl, area: 2); // EU, EUR
      await core.check(w.id); // $100 at 1.08
      now = now.add(const Duration(days: 1));
      t.answers[ecbDailyUrl] = Canned(200, body: ecb('2026-11-14', '1.2000')); // $100 is fewer euros now
      final r = await core.check(w.id);
      expect(store.bestPrice(w.id)!.change, isNegative, reason: 'the converted price did fall');
      expect(r.drop, isNull);
      expect(store.alerts(), isEmpty);
      t.answers[usUrl] = Canned(200, body: bare('90.00', currency: 'USD'));
      final drop = (await core.check(w.id)).drop!;
      // both sides at today's rate: €83.33 → €75.00
      expect([drop.oldMinor, drop.newMinor, drop.percent], [8333, 7500, 10]);
    });
  });

  group('6 and 7 the upgrade from step 1', () {
    PriceStore v2() {
      final s = PriceStore.memoryAt(2);
      s.db.execute("INSERT INTO watches (title, area_id, seed_urls, created_at, updated_at, last_check_at) VALUES ('Old', 1, '[\"$shopUrl\"]', '2026-11-01T08:00:00.000', '2026-11-01T08:00:00.000', '2026-11-15T09:00:00.000')");
      s.db.execute("INSERT INTO offers (watch_id, url, domain, status) VALUES (1, '$shopUrl', 'shop.example', 'ok')");
      s.db.execute("INSERT INTO runs (watch_id, started_at, finished_at, status) VALUES (1, '2026-11-15T09:00:00.000', '2026-11-15T09:00:05.000', 'ok')");
      s.db.execute("INSERT INTO samples (offer_id, watch_id, run_id, at, price_minor, currency, compared_minor, compared_currency, eligible) VALUES (1, 1, 1, '2026-11-15T09:00:00.000', 8000, 'EUR', 8000, 'EUR', 1)");
      return s;
    }

    test('old samples are no baseline for alerts', () {
      final s = v2();
      addTearDown(s.close);
      s.migrate();
      expect(s.db.userVersion, schemaVersion);
      expect(s.samples(1).single.alertable, isFalse);
      expect(s.samples(1).single.eligible, isTrue);
    });

    test('old local times become UTC once, in the zone of the upgrade, which is recorded', () {
      final s = v2();
      addTearDown(s.close);
      s.migrate();
      String raw(String sql) => s.db.select(sql).first.values.first as String;
      expect(raw('SELECT last_check_at FROM watches'), DateTime(2026, 11, 15, 9).toUtc().toIso8601String());
      expect(raw('SELECT created_at FROM watches'), endsWith('Z'));
      expect(raw('SELECT finished_at FROM runs'), DateTime(2026, 11, 15, 9, 0, 5).toUtc().toIso8601String());
      expect(raw('SELECT at FROM samples'), endsWith('Z'));
      expect(s.meta('legacy_times_zone'), contains(DateTime.now().timeZoneName));
      expect(s.watch(1)!.lastCheckAt, DateTime(2026, 11, 15, 9));
    });
  });
}
