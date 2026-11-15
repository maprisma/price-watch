import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

/// A shop world without network: product pages from the fixtures, the ECB file, robots.txt.
FakeTransport shops() => FakeTransport({
  'https://shop.example/p/cg182c': Canned(200, headers: {'content-type': 'text/html; charset=utf-8'}, body: fixture('jsonld_graph.html')),
  'https://laden.example/4p': Canned(200, body: fixture('microdata.html')),
  'https://us.example/guitar': Canned(200, body: fixture('jsonld_aggregate.html')),
  'https://blocked.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /\n'),
  'https://blocked.example/p': Canned(200, body: fixture('opengraph.html')),
  'https://none.example/p': Canned(200, body: fixture('none.html')),
  ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
});

void main() {
  late PriceStore store;
  late FakeTransport t;
  late PriceWatchCore core;
  setUp(() {
    store = PriceStore.memory();
    t = shops();
    core = PriceWatchCore(store: store, fetcher: Fetcher(transport: t, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero), clock: () => DateTime(2026, 11, 15, 10));
  });
  tearDown(() => store.close());

  test('preview: what a page says, without robots.txt; link-only and errors named', () async {
    final p = await core.preview('https://shop.example/p/cg182c');
    expect(p.error, isNull);
    expect(p.extraction!.product()!.offers.single.priceMinor, 94900);
    expect(t.urls, ['https://shop.example/p/cg182c']);
    expect((await core.preview('https://www.amazon.de/dp/B000')).linkOnly, isTrue);
    expect((await core.preview('https://none.example/p')).error, 'no_product');
    expect((await core.preview('http://shop.example/p')).error, 'not_https');
    expect(t.urls.where((u) => u.contains('amazon')), isEmpty);
  });

  test('check: one sample per price, shipping to the area, ECB conversion with its date', () async {
    final w = store.addWatch(Watch(
      title: 'Guitar',
      areaId: 2, // EU, EUR
      seedUrls: [
        'https://shop.example/p/cg182c',
        'https://laden.example/4p',
        'https://us.example/guitar',
        'https://www.amazon.de/dp/B000',
        'https://blocked.example/p',
      ],
      maxDeliveryDays: 5,
    ));
    final r = await core.check(w.id);
    expect(r.status, 'partial');
    expect(r.samples, 3);
    final by = {for (final o in r.offers) o.domain: o};
    final shop = by['shop.example']!;
    expect(shop.shopName, 'Musikhaus Beispiel');
    expect((shop.priceMinor, shop.shippingMinor, shop.comparedMinor, shop.comparedCurrency), (94900, 0, 94900, 'EUR'));
    expect((shop.deliveryMinDays, shop.deliveryMaxDays), (1, 3), reason: 'the cheapest option reaching the EU (DE)');
    expect(shop.paymentMethods, ['paypal', 'card']);
    final us = by['us.example']!;
    expect(us.aggregate, isTrue);
    expect((us.priceMinor, us.currency, us.shippingMinor), (19900, 'USD', null));
    expect(us.comparedMinor, 18426, reason: r'$199 at 1.08');
    expect(us.fxDate, '2026-11-13');
    expect(by['www.amazon.de']!.status, 'link_only');
    expect(by['blocked.example']!.status, 'blocked');
    expect(by['blocked.example']!.error, 'robots_disallowed');
    expect(t.urls.where((u) => u.contains('amazon')), isEmpty);
    expect(t.urls, isNot(contains('https://blocked.example/p')));
    final samples = store.samples(w.id);
    final usSample = samples.firstWhere((s) => s.currency == 'USD');
    expect(usSample.fxDate, '2026-11-13');
    expect(usSample.fxRate, closeTo(1 / 1.08, 1e-9));
    expect(usSample.eligible, isTrue, reason: 'unknown delivery is flagged, not excluded');
    expect(r.best!.minor, 18426);
    expect(store.watch(w.id)!.lastCheckStatus, 'partial');
    expect(store.runs(watchId: w.id).single['status'], 'partial');
    // the ECB is asked once per day
    await core.check(w.id);
    expect(t.urls.where((u) => u == ecbDailyUrl), hasLength(1));
    expect(store.bestPrice(w.id)!.change, 0);
  });

  test('vendor list only/prefer and the seller limit decide the pages', () async {
    final l = store.addVendorList('Mine', mode: 'only');
    store.addVendor(l.id, Vendor(name: 'Laden', domains: ['laden.example']));
    store.addVendor(l.id, Vendor(name: 'Shop', domains: ['shop.example']));
    final urls = ['https://us.example/guitar', 'https://shop.example/p/cg182c', 'https://laden.example/4p'];
    var w = store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: urls, vendorListId: l.id));
    expect(core.plannedUrls(w), ['https://laden.example/4p', 'https://shop.example/p/cg182c']);
    store.updateVendorList(l.id, mode: 'prefer');
    expect(core.plannedUrls(w), ['https://laden.example/4p', 'https://shop.example/p/cg182c', 'https://us.example/guitar']);
    w = store.updateWatch(w.copyWith(sellerLimit: 1));
    expect(core.plannedUrls(w), ['https://laden.example/4p']);
  });

  test('constraints: delivery, payment and unknown handling', () {
    final w = Watch(title: 'x', areaId: 1, maxDeliveryDays: 2, paymentMethods: ['paypal'], unknownHandling: 'exclude');
    Offer o({int? days, List<String>? pay, int? ship = 0}) => Offer(watchId: 1, url: 'u', domain: 'd', status: 'ok', comparedMinor: 100, deliveryMaxDays: days, paymentMethods: pay, shippingMinor: ship);
    expect(eligibility(o(days: 2, pay: ['paypal']), w).counted, isTrue);
    expect(eligibility(o(days: 3, pay: ['paypal']), w).violations, ['delivery']);
    expect(eligibility(o(days: 1, pay: ['card']), w).violations, ['payment']);
    expect(eligibility(o(pay: ['paypal']), w).counted, isFalse, reason: 'unknown delivery excluded');
    final flag = w.copyWith(unknownHandling: 'flag');
    final e = eligibility(o(ship: null), flag);
    expect(e.counted, isTrue);
    expect(e.unknowns, ['shipping', 'delivery', 'payment']);
  });

  test('a check waits for no one: busy while another run holds the lock', () async {
    final dir = Directory.systemTemp.createTempSync('pw-lock');
    addTearDown(() => dir.deleteSync(recursive: true));
    final locked = PriceWatchCore(store: store, fetcher: core.fetcher, lockPath: '${dir.path}/runner.lock');
    final w = store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: ['https://shop.example/p/cg182c']));
    final held = RunnerLock.tryAcquire('${dir.path}/runner.lock')!;
    expect((await locked.check(w.id)).status, 'busy');
    held.release();
    expect((await locked.check(w.id)).status, 'ok');
    expect((await locked.check(999)).status, 'not_found');
  });

  group('CLI', () {
    late Directory home;
    late PricePaths paths;
    setUp(() {
      home = Directory.systemTemp.createTempSync('pw-cli');
      paths = PricePaths.fromEnvironment({'HOME': home.path});
    });
    tearDown(() => home.deleteSync(recursive: true));

    Future<(int, Map<String, dynamic>)> run(List<String> args) async {
      final file = File('${home.path}/out.json');
      final sink = file.openWrite();
      final code = await runCli(args, paths: paths, fetcher: Fetcher(transport: shops(), resolver: fakeResolver(), gap: Duration.zero), out: sink);
      await sink.close();
      return (code, jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    }

    test('watches add/list/edit/remove, check, preview', () async {
      var (code, j) = await run(['watches', 'add', '--title', 'Guitar', '--url', 'https://shop.example/p/cg182c', '--url', 'https://laden.example/4p', '--interval', '6h', '--drop', 'below:900', '--payment', 'paypal', '--max-delivery', '3']);
      expect(code, 0, reason: '$j');
      final id = j['watch']['id'] as int;
      expect(j['watch']['interval_minutes'], 360);
      expect(j['watch']['drop_rule'], {'kind': 'below', 'value': 90000});
      expect(j['watch']['seed_urls'], hasLength(2));
      (code, j) = await run(['watches', 'edit', '$id', '--paused', 'on', '--sellers', '3']);
      expect((j['watch']['paused'], j['watch']['seller_limit']), (true, 3));
      (code, j) = await run(['check', '$id']);
      expect(code, 0, reason: '$j');
      expect(j['check']['samples'], 2);
      expect(j['check']['best']['minor'], 94900);
      (code, j) = await run(['watches', 'list']);
      expect(j['watches'].single['best']['minor'], 94900);
      (code, j) = await run(['preview', 'https://laden.example/4p']);
      expect(j['preview']['source'], 'microdata');
      (code, j) = await run(['watches', 'remove', '$id']);
      expect(code, 0);
      (code, j) = await run(['check', '$id']);
      expect((code, j['error']), (1, 'not_found'));
      (code, j) = await run(['watches', 'add', '--title', 'x', '--url', 'http://insecure.example/']);
      expect((code, j['error']), (1, 'invalid'));
      (code, j) = await run(['frobnicate']);
      expect((code, j['error']), (2, 'usage'));
    });

    test('areas, vendors and parameter sets', () async {
      var (code, j) = await run(['areas', 'add', '--name', 'UK', '--countries', 'gb', '--currency', 'gbp']);
      expect(j['area']['countries'], ['GB']);
      final area = j['area']['id'];
      (code, j) = await run(['areas', 'list']);
      expect(j['areas'], hasLength(5));
      (code, j) = await run(['vendors', 'add-list', '--name', 'Guitars', '--mode', 'only']);
      final list = j['vendor_list']['id'];
      (code, j) = await run(['vendors', 'add', '$list', '--name', 'Amazon', '--domain', 'amazon.de', '--link-only']);
      expect(j['vendor']['link_only'], isTrue);
      (code, j) = await run(['vendors', 'add', '$list', '--name', 'Thomann', '--domain', 'thomann.de']);
      final thomann = j['vendor']['id'];
      (code, j) = await run(['vendors', 'move', '$thomann', '0']);
      (code, j) = await run(['vendors', 'list']);
      expect([for (final v in j['vendor_lists'].single['vendors']) v['name']], ['Thomann', 'Amazon']);
      (code, j) = await run(['params', 'add', '--name', 'UK quick', '--area', '$area', '--interval', '1h', '--days', '7', '--default']);
      expect(code, 0, reason: '$j');
      expect(j['param_set']['is_default'], isTrue);
      (code, j) = await run(['watches', 'add', '--title', 'Strings']);
      expect((j['watch']['area_id'], j['watch']['interval_minutes'], j['watch']['period_days']), (area, 60, 7));
      (code, j) = await run(['params', 'list']);
      expect(j['param_sets'], hasLength(2));
    });
  });
}
