// Regression tests for Codex's review of step 1 (docs/research/codex-review-step1.md), one group
// per finding.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

/// A product page with the given JSON-LD nodes.
String page(List<Map<String, Object?>> nodes) =>
    '<html><head><script type="application/ld+json">${jsonEncode({'@context': 'https://schema.org', '@graph': nodes})}</script></head><body></body></html>';

Map<String, Object?> product(String name, {String gtin = '', String mpn = '', required Object offers}) =>
    {'@type': 'Product', 'name': name, if (gtin.isNotEmpty) 'gtin13': gtin, if (mpn.isNotEmpty) 'mpn': mpn, 'offers': offers};

Map<String, Object?> offer(Object price, String currency, {String availability = 'InStock', List<Map<String, Object?>>? shipping}) => {
  '@type': 'Offer',
  'price': price,
  'priceCurrency': currency,
  'availability': 'https://schema.org/$availability',
  'shippingDetails': ?shipping,
};

Map<String, Object?> ship(Object? rate, String currency, List<String> countries, {bool doesNotShip = false}) => {
  '@type': 'OfferShippingDetails',
  if (rate != null) 'shippingRate': {'@type': 'MonetaryAmount', 'value': rate, 'currency': currency},
  'shippingDestination': {'@type': 'DefinedRegion', 'addressCountry': countries},
  if (doesNotShip) 'doesNotShip': true,
};

void main() {
  late PriceStore store;
  late Map<String, Object> pages;
  late FakeTransport t;
  late PriceWatchCore core;
  setUp(() {
    store = PriceStore.memory();
    pages = {ecbDailyUrl: Canned(200, body: fixture('ecb.xml'))};
    t = FakeTransport(pages);
    core = PriceWatchCore(store: store, fetcher: Fetcher(transport: t, resolver: fakeResolver(), gap: Duration.zero), clock: () => DateTime(2026, 11, 15, 10));
  });
  tearDown(() => store.close());

  Future<Offer> checkOne(String body, {String gtin = '', String model = '', String variant = '', int area = 1, String unknown = 'flag'}) async {
    pages['https://shop.example/p'] = Canned(200, body: body);
    final w = store.addWatch(Watch(title: 'x', areaId: area, gtin: gtin, model: model, variant: variant, unknownHandling: unknown, seedUrls: ['https://shop.example/p']));
    final r = await core.check(w.id);
    return r.offers.single;
  }

  group('1 identity', () {
    final discontinued = page([
      product('Recommended: capo', gtin: '4000000000001', offers: offer('19.00', 'EUR')),
      product('Yamaha CG182C', mpn: 'CG182C', offers: offer('949.00', 'EUR')),
    ]);

    test('a GTIN not on the page is a mismatch, not the first priced product', () async {
      final o = await checkOne(page([product('Recommended: capo', gtin: '4000000000001', offers: offer('19.00', 'EUR'))]), gtin: '4957812345678');
      expect(o.status, 'mismatch');
      expect(o.priceMinor, isNull);
    });

    test('the model finds the right product; a wrong model or variant is a mismatch', () async {
      expect((await checkOne(discontinued, model: 'CG-182C')).priceMinor, 94900);
      expect((await checkOne(discontinued, model: 'C40')).status, 'mismatch');
      expect((await checkOne(discontinued, model: 'CG182C', variant: 'black')).status, 'mismatch');
      expect((await checkOne(discontinued, gtin: '4957812345678', model: 'CG182C')).priceMinor, 94900, reason: 'no GTIN on the page: the model decides');
    });

    test('without any identity: the page\'s first (main) product', () {
      expect(extractProducts(discontinued).product()!.name, 'Recommended: capo');
      expect(extractProducts(discontinued).product(gtin: '4000000000001')!.name, 'Recommended: capo');
      expect(extractProducts(discontinued).product(gtin: '123')?.name, isNull);
    });
  });

  group('2 delivered price and eligibility before choosing', () {
    test('an out-of-stock cheaper offer does not hide an eligible one', () async {
      final o = await checkOne(page([product('G', offers: [offer('80.00', 'EUR', availability: 'OutOfStock'), offer('90.00', 'EUR')])]));
      expect(o.priceMinor, 9000);
    });

    test('item + shipping decides, not the item price', () async {
      final o = await checkOne(page([
        product('G', offers: [
          offer('80.00', 'EUR', shipping: [ship('30.00', 'EUR', ['DE'])]),
          offer('90.00', 'EUR', shipping: [ship('0', 'EUR', ['DE'])]),
        ]),
      ]));
      expect((o.priceMinor, o.shippingMinor, o.comparedMinor), (9000, 0, 9000));
    });

    test('offers in different currencies are compared in the area\'s', () async {
      // ¥9000 ≈ €55.38 at 162.50; €60.00 — raw minor units would pick the euro offer
      final o = await checkOne(page([product('G', offers: [offer('9000', 'JPY'), offer('60.00', 'EUR')])]), area: 2);
      expect(o.currency, 'JPY');
      expect(o.comparedMinor, 5538);
    });
  });

  group('3 cannot deliver here', () {
    test('doesNotShip to the area is excluded, not "shipping unknown"', () async {
      final o = await checkOne(page([product('G', offers: offer('50.00', 'EUR', shipping: [ship(null, 'EUR', ['DE'], doesNotShip: true)]))]));
      expect(o.ships, isFalse);
      expect(eligibility(o, Watch(title: 'x', areaId: 1)).counted, isFalse);
      expect(store.samples(o.watchId).single.eligible, isFalse);
      expect(store.bestPrice(o.watchId), isNull);
    });

    test('shipping only to other countries is excluded too; no shipping data stays unknown', () async {
      final other = await checkOne(page([product('G', offers: offer('50.00', 'EUR', shipping: [ship('5.00', 'EUR', ['AT', 'CH'])]))]));
      expect(other.ships, isFalse);
      expect(eligibility(other, Watch(title: 'x', areaId: 1)).violations, ['no_delivery']);
      final unknown = await checkOne(page([product('G', offers: offer('50.00', 'EUR'))]));
      expect(unknown.ships, isNull);
      expect(eligibility(unknown, Watch(title: 'x', areaId: 1)).counted, isTrue);
    });
  });

  group('4 robots.txt matching stays linear', () {
    test('a pathological pattern against a long path finishes at once', () {
      final rules = RobotsRules.parse('User-agent: *\nDisallow: /${'*a' * 40}b\n');
      final sw = Stopwatch()..start();
      expect(rules.allows('/${'a' * 4000}'), isTrue);
      expect(sw.elapsedMilliseconds, lessThan(1000));
      expect(robotsMatch('/*a*b\$', '/xaxb'), isTrue);
      expect(robotsMatch('/*a*b\$', '/xaxbc'), isFalse);
      expect(robotsMatch('/p*q', '/p-q-and-more'), isTrue);
    });

    test('rule count and length are bounded', () {
      final many = StringBuffer('User-agent: *\n');
      for (var i = 0; i < maxRobotsRules + 50; i++) {
        many.writeln('Disallow: /r$i/');
      }
      many.writeln('Disallow: /${'x' * (maxRobotsPattern + 1)}');
      final r = RobotsRules.parse(many.toString());
      expect(r.allows('/r10/'), isFalse);
      expect(r.allows('/r${maxRobotsRules + 10}/'), isTrue, reason: 'rules beyond the cap are dropped');
      expect(r.allows('/${'x' * (maxRobotsPattern + 1)}'), isTrue);
    });
  });

  group('5 percent-encoding', () {
    test('rule and path are normalised alike; reserved escapes stay distinct', () {
      expect(RobotsRules.parse('User-agent: *\nDisallow: /%70rivate').allows('/private/x'), isFalse);
      expect(RobotsRules.parse('User-agent: *\nDisallow: /private').allows('/%70rivate'), isFalse);
      expect(RobotsRules.parse('User-agent: *\nDisallow: /%e2%82%ac').allows('/%E2%82%AC/x'), isFalse);
      expect(RobotsRules.parse('User-agent: *\nDisallow: /€').allows('/%E2%82%AC'), isFalse);
      expect(RobotsRules.parse('User-agent: *\nDisallow: /a%2Fb').allows('/a/b'), isTrue);
      expect(normalizeRobotsPath('/%7euser/%2f'), '/~user/%2F');
    });
  });

  group('6 complete amounts only', () {
    test('ranges, exponents and trailing words are no price; German forms still work', () {
      expect(parseAmount('1e3', 2), isNull);
      expect(parseAmount('99-129', 2), isNull);
      expect(parseAmount('99 - 129', 2), isNull);
      expect(parseAmount('19.99abc', 2), isNull);
      expect(parseAmount('ab 19,99', 2), isNull);
      expect(parseAmount('1.299,00 €', 2), 129900);
      expect(parseAmount('EUR 1.299,00', 2), 129900);
      expect(parseAmount('1.299,-', 2), 129900);
      expect(parseAmount('12,99€', 2), 1299);
      expect(parseAmount(1e3, 2), 100000, reason: 'a JSON number is fine');
    });
  });

  group('7 shipping options in one currency', () {
    test('¥500 is cheaper than €4.00 and wins', () async {
      final o = await checkOne(page([
        product('G', offers: offer('50.00', 'EUR', shipping: [ship('500', 'JPY', ['DE']), ship('4.00', 'EUR', ['DE'])])),
      ]));
      expect(o.shippingMinor, 308, reason: '¥500 / 162.50 = €3.08');
      expect(o.comparedMinor, 5308);
    });
  });

  group('8 redirects and the vendor policy', () {
    test('"only" and link-only are checked on every redirect target; the offer is the final shop\'s', () async {
      final l = store.addVendorList('Only these', mode: 'only');
      store.addVendor(l.id, Vendor(name: 'Shop', domains: ['shop.example']));
      store.addVendor(l.id, Vendor(name: 'Partner', domains: ['partner.example']));
      pages['https://shop.example/out'] = Canned(302, headers: {'location': 'https://elsewhere.example/p'});
      pages['https://shop.example/amz'] = Canned(302, headers: {'location': 'https://www.amazon.de/dp/B0'});
      pages['https://shop.example/moved'] = Canned(301, headers: {'location': 'https://partner.example/p'});
      pages['https://partner.example/p'] = Canned(200, body: page([product('G', offers: offer('42.00', 'EUR'))]));
      pages['https://elsewhere.example/p'] = Canned(200, body: page([product('G', offers: offer('1.00', 'EUR'))]));
      final w = store.addWatch(Watch(title: 'x', areaId: 1, vendorListId: l.id, seedUrls: ['https://shop.example/out', 'https://shop.example/amz', 'https://shop.example/moved']));
      final r = await core.check(w.id);
      final by = {for (final o in r.offers) o.url: o};
      expect(by['https://shop.example/out']!.status, 'blocked');
      expect(by['https://shop.example/out']!.error, 'redirect_refused');
      expect(by['https://shop.example/amz']!.status, 'blocked');
      final moved = by['https://shop.example/moved']!;
      expect((moved.domain, moved.shopName, moved.finalUrl, moved.priceMinor), ('partner.example', 'Partner', 'https://partner.example/p', 4200));
      expect(t.urls.where((u) => u.contains('elsewhere') || u.contains('amazon')), isEmpty);
    });
  });

  group('9 migration under the write lock', () {
    test('several connections opening a new database at once all succeed', () async {
      final dir = Directory.systemTemp.createTempSync('pw-race');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (var round = 0; round < 4; round++) {
        final path = '${dir.path}/r$round/watch.db';
        final results = await Future.wait([
          for (var i = 0; i < 6; i++)
            Isolate.run(() {
              try {
                final s = PriceStore.open(path);
                final v = s.db.userVersion;
                s.close();
                return 'ok $v';
              } on Object catch (e) {
                return 'failed: $e';
              }
            }),
        ]);
        expect(results.toSet(), {'ok $schemaVersion'});
      }
    });
  });

  group('10 a watch deleted during its check', () {
    test('nothing is written, the run is finished, no exception', () async {
      final w = store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: ['https://shop.example/gone']));
      pages['https://shop.example/gone'] = (Map<String, String> _) {
        store.removeWatch(w.id);
        return Canned(200, body: page([product('G', offers: offer('10.00', 'EUR'))]));
      };
      final r = await core.check(w.id);
      expect(r.status, 'deleted');
      expect(store.db.select('SELECT COUNT(*) AS n FROM offers').first['n'], 0);
      expect(store.db.select("SELECT COUNT(*) AS n FROM runs WHERE status = 'running'").first['n'], 0);
    });

    test('an unexpected error still closes the run row', () async {
      final w = store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: ['https://shop.example/boom']));
      pages['https://shop.example/boom'] = (Map<String, String> _) => throw StateError('boom');
      // step 2: one watch's failure is its own (the batch goes on), and the run row is closed
      final r = await core.check(w.id);
      expect([r.status, r.error], ['failed', contains('boom')]);
      expect(store.runs(watchId: w.id).single['status'], 'failed');
    });
  });

  group('12 private state on every open', () {
    test('an existing 0755 folder and 0644 database become 0700 and 0600', () {
      final dir = Directory.systemTemp.createTempSync('pw-perm');
      addTearDown(() => dir.deleteSync(recursive: true));
      final state = '${dir.path}/state';
      PriceStore.open('$state/watch.db').close();
      Process.runSync('chmod', ['755', state]);
      Process.runSync('chmod', ['644', '$state/watch.db']);
      PriceStore.open('$state/watch.db').close();
      expect(FileStat.statSync(state).modeString(), 'rwx------');
      expect(FileStat.statSync('$state/watch.db').modeString(), 'rw-------');
    });

    test('a database that is a link is refused', () {
      final dir = Directory.systemTemp.createTempSync('pw-link');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/elsewhere.db').writeAsStringSync('');
      Directory('${dir.path}/state').createSync();
      Link('${dir.path}/state/watch.db').createSync('${dir.path}/elsewhere.db');
      expect(() => PriceStore.open('${dir.path}/state/watch.db'), throwsA(isA<StoreError>().having((e) => e.code, 'code', 'not_private')));
    });
  });

  // --- round 2 (docs/research/codex-review-step1-round2.md) ----------------------------------

  group('R2 1 identity: GTIN with model/variant, whole words', () {
    test('a matching GTIN with a contradicting model or variant is a mismatch', () async {
      final body = page([product('Yamaha CG182C natural', gtin: '4957812345678', mpn: 'CG182C', offers: offer('949.00', 'EUR'))]);
      expect((await checkOne(body, gtin: '4957812345678', model: 'CG182C')).priceMinor, 94900);
      expect((await checkOne(body, gtin: '4957812345678', model: 'C40')).status, 'mismatch');
      expect((await checkOne(body, gtin: '4957812345678', variant: 'black')).status, 'mismatch');
      expect((await checkOne(body, gtin: '4957812345678', variant: 'Natural')).priceMinor, 94900);
    });

    test('"C40" does not name "C40II"; "CG 182 C" names "CG182C"', () async {
      final c40ii = page([product('Yamaha C40II', mpn: 'C40II', offers: offer('129.00', 'EUR'))]);
      expect((await checkOne(c40ii, model: 'C40')).status, 'mismatch');
      expect((await checkOne(c40ii, model: 'C40 II')).priceMinor, 12900);
      final x = extractProducts(page([product('Yamaha CG182C', offers: offer('1', 'EUR'))]));
      expect(x.product(model: 'CG 182 C'), isNotNull);
      expect(x.product(model: 'G182'), isNull);
    });
  });

  group('R2 3 an explicit exclusion wins', () {
    test('doesNotShip for DE beats a worldwide rate', () async {
      final o = await checkOne(page([
        product('G', offers: offer('50.00', 'EUR', shipping: [
          {'@type': 'OfferShippingDetails', 'shippingRate': {'@type': 'MonetaryAmount', 'value': '9.00', 'currency': 'EUR'}},
          ship(null, 'EUR', ['DE'], doesNotShip: true),
        ])),
      ]));
      expect(o.ships, isFalse);
      expect(eligibility(o, Watch(title: 'x', areaId: 1)).counted, isFalse);
    });
  });

  group('R2 7 shipping that can\'t be converted is unknown, never free', () {
    test('a ¥ rate without exchange rates: no delivered price, not counted', () async {
      pages.remove(ecbDailyUrl); // the ECB answers 404: no rates at all
      final o = await checkOne(page([product('G', offers: offer('50.00', 'EUR', shipping: [ship('500', 'JPY', ['DE'])]))]));
      expect(o.comparedMinor, isNull);
      expect(o.status, 'error');
      expect(o.error, 'no_rate');
      expect(eligibility(o, Watch(title: 'x', areaId: 1)).counted, isFalse);
    });
  });

  group('R2 8 a cached redirect is checked again', () {
    test('a 304 for A whose cached page came from B: B must still be allowed', () async {
      final cache = MemoryFetchCache();
      final seen = <String>[];
      final web = FakeTransport({
        'https://a.example/p': (Map<String, String> h) => h['if-none-match'] == '"v1"' ? Canned(304) : Canned(302, headers: {'location': 'https://b.example/p'}),
        'https://b.example/p': Canned(200, headers: {'etag': '"v1"'}, body: 'B page'),
      });
      final f = Fetcher(transport: web, resolver: fakeResolver(), cache: cache, gap: Duration.zero);
      bool allowB = true;
      final first = await f.fetch('https://a.example/p', automated: false, allow: (u) {
        seen.add(u.host);
        return u.host != 'b.example' || allowB;
      });
      expect((first.url.host, first.text), ('b.example', 'B page'));
      allowB = false; // B left the vendor list
      await expectLater(
        f.fetch('https://a.example/p', automated: false, allow: (u) => u.host != 'b.example' || allowB),
        throwsA(isA<FetchError>().having((e) => e.code, 'code', 'redirect_refused')),
      );
    });
  });

  group('R2 A concrete offers before an AggregateOffer', () {
    test('a standalone €50 AggregateOffer does not displace a concrete €90 offer', () async {
      final o = await checkOne(page([
        product('G', offers: [
          {'@type': 'AggregateOffer', 'lowPrice': '50.00', 'highPrice': '120.00', 'priceCurrency': 'EUR'},
          offer('90.00', 'EUR'),
        ]),
      ]));
      expect((o.priceMinor, o.aggregate), (9000, false));
      final only = await checkOne(page([product('G', offers: {'@type': 'AggregateOffer', 'lowPrice': '50.00', 'priceCurrency': 'EUR'})]));
      expect((only.priceMinor, only.aggregate), (5000, true));
    });
  });

  group('R2 B robots.txt and long paths', () {
    test('a path over the cap is disallowed, so a \$-anchored end can\'t escape', () {
      final r = RobotsRules.parse('User-agent: *\nDisallow: /*private\$\n');
      expect(r.allows('/x/private'), isFalse);
      expect(r.allows('/${'x' * (maxRobotsPath + 10)}private'), isFalse);
      expect(r.allows('/x/public'), isTrue);
      expect(RobotsRules.allowEverything().allows('/${'x' * (maxRobotsPath + 10)}'), isTrue);
    });
  });
}
