// Simple first (Shop Watch 0.6's concept): the web search's links at once, a price per card with
// the search's area and parameters, the watch from the pages the user picked, nothing in the
// background. Mirrors Shop Watch's tests/test_offer_search.py and tests/test_web_search.py.
import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

String product(String name, {String price = '799.00', String gtin = ''}) =>
    '<html><head><script type="application/ld+json">${jsonEncode({
      '@context': 'https://schema.org', '@type': 'Product', 'name': name, if (gtin.isNotEmpty) 'gtin13': gtin,
      'offers': {
        '@type': 'Offer', 'price': price, 'priceCurrency': 'EUR', 'availability': 'https://schema.org/InStock',
        'shippingDetails': {'@type': 'OfferShippingDetails', 'shippingRate': {'@type': 'MonetaryAmount', 'value': '0.00', 'currency': 'EUR'},
          'shippingDestination': [{'@type': 'DefinedRegion', 'addressCountry': 'DE'}]},
      },
    })}</script></head><body></body></html>';

const ddgPage = '''
<div class="result results_links result--ad"><a class="result__a" href="https://ads.example.org/x">Ad</a><span>shop.de/<wbr>x</span></div>
<div class="result results_links"><h2><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.thomann.example%2Fde%2Fcordoba_c9.htm&amp;rut=1">Cordoba <b>C9</b> Cedar - Thomann</a></h2>
  <a class="result__snippet" href="x">Solid <b>cedar</b> top &amp; more</a></div>
<div class="result"><a class="result__a" href="https://de.wikipedia.org/wiki/Cordoba">Cordoba - Wikipedia</a></div>
<div class="result"><a class="result__a" href="https://www.shop.example/de/cordoba-c9-gigbag.htm">Cordoba C9 Gigbag</a></div>
<div class="result"><a class="result__a" href="https://www.korn.example/search?q=cordoba">Search results</a></div>
<div class="result"><a class="result__a" href="http://plain.example/x">not https</a></div>
<div class="result"><a class="result__a" href="https://p.example/p?id=1&amp;region=de&amp;currency=EUR">Cordoba C9 at P</a></div>
''';

const ddg = 'https://html.duckduckgo.com/html/?q=Cordoba+C9&kl=de-de';

final class World {
  World({bool ddgAnswers = true, Map<String, Object> more = const {}}) {
    store = PriceStore.memory();
    transport = FakeTransport({
      ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
      if (ddgAnswers) ddg: Canned(200, body: ddgPage) else ddg: Canned(202, body: 'anomaly'),
      'https://www.thomann.example/de/cordoba_c9.htm': Canned(200, body: product('Cordoba C9 Cedar')),
      'https://www.shop.example/de/cordoba-c9-gigbag.htm': Canned(200, body: product('Cordoba C9 Gigbag', price: '49.00')),
      'https://www.other.example/p/1': Canned(200, body: product('C9 Cedar by Cordoba', price: '749.00')),
      ...more,
    });
    final fetcher = Fetcher(transport: transport, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero, clock: () => now);
    core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now);
    quick = QuickWatch(store: store, core: core, clock: () => now);
    offers = OfferSearch(quick: quick, core: core, store: store);
  }
  final now = DateTime.utc(2026, 11, 16, 12);
  late final PriceStore store;
  late final FakeTransport transport;
  late final PriceWatchCore core;
  late final QuickWatch quick;
  late final OfferSearch offers;
  List<String> get fetched => transport.urls;
}

void main() {
  group('the web search page is data', () {
    test('ads skipped, wrapped links unwrapped, entities decoded once, only public https', () {
      final r = parseDdg(ddgPage);
      expect([for (final x in r) x.url], [
        'https://www.thomann.example/de/cordoba_c9.htm',
        'https://de.wikipedia.org/wiki/Cordoba',
        'https://www.shop.example/de/cordoba-c9-gigbag.htm',
        'https://www.korn.example/search?q=cordoba',
        'https://p.example/p?id=1&region=de&currency=EUR',
      ]);
      expect(r.first.title, 'Cordoba C9 Cedar - Thomann');
      expect(r.first.snippet, 'Solid cedar top & more');
      expect(r.first.domain, 'thomann.example');
    });
    test('bounded and robust', () {
      final many = [for (var i = 0; i < 40; i++) '<div class="result"><a class="result__a" href="https://s$i.example/p">P$i</a><a class="result__snippet">${'x' * 5000}</a></div>'].join();
      final r = parseDdg(many);
      expect(r.length, maxWebResults);
      expect(r.every((x) => x.snippet.length <= maxSnippetChars), isTrue);
      expect(parseDdg(null), isEmpty);
      expect(parseDdg('<div class="result"><a class="result__a" href="'), isEmpty);
    });
    test('Brave answers', () {
      final reply = jsonEncode({'web': {'results': [
        {'title': 'Cordoba <strong>C9</strong> &amp; case', 'url': 'https://www.thomann.example/de/c9.htm', 'description': 'Solid <strong>cedar</strong> top'},
        {'title': 'bad', 'url': 'http://plain.example/'},
        {'url': 'https://www.thomann.example/de/c9.htm'},
        'junk',
      ]}});
      final r = parseBrave(reply);
      expect(r.length, 1);
      expect((r.first.title, r.first.snippet), ('Cordoba C9 & case', 'Solid cedar top'));
      expect(parseBrave('not json'), isEmpty);
      expect(parseBrave('{"web": 5}'), isEmpty);
    });
    test('regions and addresses', () {
      expect(ddgRegion(Area(name: 'AT', countries: const ['AT'], currency: 'EUR')), 'at-de');
      expect(ddgRegion(Area(name: 'EU', countries: euCountries, currency: 'EUR')), 'wt-wt', reason: 'never one member\'s market');
      expect(ddgRegion(Area(name: 'X', countries: const ['ZZ'], currency: 'EUR')), 'wt-wt');
      expect(braveAddress('Cordoba C9', Area(name: 'UK', countries: const ['UK'], currency: 'GBP')), 'https://api.search.brave.com/res/v1/web/search?q=Cordoba+C9&count=12&country=GB');
    });
  });

  group('hints, match, kinds', () {
    test('whole words', () {
      expect(offerHints('Cordoba C9', ['Cordoba C9 Gigbag']), ['accessory']);
      expect(offerHints('Cordoba C9 gigbag', ['Cordoba C9 Gigbag']), isEmpty);
      expect(offerHints('Cordoba C9', ['Cordoba C9 Parlor B-Stock']), ['b_stock']);
      expect(offerHints('Cordoba C9', ['Cordoba C9 B Stock.']), ['b_stock']);
      expect(offerHints('Cordoba C9', ['Cordoba C9', '/de/cordoba-c9-b-stock.htm']), ['b_stock']);
      expect(offerHints('Cordoba C9', ['Cordoba C9', '/de/cordoba_c9_gigbag.htm']), ['accessory']);
      expect(offerHints('Fender Strat', ['Fender Strat gebraucht']), ['used']);
      expect(offerHints('iPhone 15', ['iPhone 15 Refurbished']), ['refurbished']);
      expect(offerHints('Cordoba C9', ['Cordoba C9 Cedar', '/de/cordoba_c9_cedar.htm']), isEmpty);
      expect(matchScore('Cordoba C9', 'C9 Cordoba Cedar'), 1.0);
      expect(matchScore('Cordoba C9', 'Cordoba C90'), 0.5);
      expect(matchScore('Cordoba C9', 'Yamaha CG182C'), 0.0);
      expect(resultKind('https://www.thomann.example/de/cordoba_c9.htm'), 'product');
      expect(resultKind('https://de.wikipedia.org/wiki/Cordoba'), 'other');
      expect(resultKind('https://www.korn.example/search?q=cordoba'), 'other');
      expect(resultKind('https://www.korn.example/'), 'other');
    });
    test('the user is where the time zone is', () {
      final d = Directory.systemTemp.createTempSync('pw-tz-');
      addTearDown(() => d.deleteSync(recursive: true));
      Directory('${d.path}/zoneinfo/Europe').createSync(recursive: true);
      File('${d.path}/zoneinfo/Europe/Berlin').writeAsStringSync('');
      Link('${d.path}/localtime').createSync('${d.path}/zoneinfo/Europe/Berlin');
      File('${d.path}/zone.tab').writeAsStringSync('# comment\nDE\t+5230+01322\tEurope/Berlin\tmost of Germany\n');
      expect(timezoneCountry(localtime: '${d.path}/localtime', zoneTab: '${d.path}/zone.tab'), 'DE');
      expect(timezoneCountry(localtime: '${d.path}/missing', zoneTab: '${d.path}/zone.tab'), isNull);
      expect(userCountry(environment: {'LANG': 'en_US.UTF-8'}, zone: 'DE'), 'DE');
      expect(userCountry(environment: {'LANG': 'de_AT.UTF-8'}), 'AT');
      expect(userCountry(environment: {'LANG': 'C.UTF-8'}), isNull);
      final areas = [for (final (i, a) in defaultAreas.indexed) Area(id: i + 1, name: a.name, countries: a.countries, currency: a.currency)];
      expect(areaIdForCountry(areas, 'DE'), 1);
      expect(areaIdForCountry(areas, 'AT'), 2);
      expect(areaIdForCountry(areas, 'US'), 3);
      expect(areaIdForCountry(areas, 'BR'), isNull);
    });
  });

  group('the flow', () {
    test('links at once, products first, nothing stored or cached', () async {
      final w = World();
      final s = await w.offers.search('Cordoba C9 mit PayPal');
      expect(s.status, 'ok');
      expect(s.source, 'duckduckgo');
      expect(s.query, 'Cordoba C9');
      expect([for (final c in s.cards.take(3)) '${c.result.domain} ${c.kind} ${c.hints.join(',')}'], [
        'thomann.example product ',
        'p.example product ',
        'shop.example product accessory',
      ]);
      expect({for (final c in s.cards.skip(3)) c.kind}, {'other'});
      expect(s.quick.draft.paymentMethods, isNotEmpty);
      expect(s.browser, startsWith('https://duckduckgo.com/?q=Cordoba+C9'));
      expect(w.fetched.where((u) => u.contains('thomann')), isEmpty);       // links only, no price yet
      expect(StoreFetchCache(w.store).page(ddg), isNull);                                // never cached
    });

    test('DuckDuckGo refuses (202): no results, a browser search; Brave with the key, sent only there', () async {
      final w = World(ddgAnswers: false, more: {
        'https://api.search.brave.com/res/v1/web/search?q=Cordoba+C9&count=12&country=DE':
            (Map<String, String> h) => h['x-subscription-token'] == 'k3y-0123456789abcdef'
                ? Canned(200, body: jsonEncode({'web': {'results': [{'title': 'Cordoba C9', 'url': 'https://www.thomann.example/de/cordoba_c9.htm', 'description': 'x'}]}}))
                : Canned(401),
      });
      final none = await w.offers.search('Cordoba C9');
      expect(none.status, 'empty');
      expect(none.cards, isEmpty);
      expect(none.source, isNull);
      expect(none.browser, isNotEmpty);
      w.store.setMeta(braveKeyMeta, 'k3y-0123456789abcdef');
      final brave = await w.offers.search('Cordoba C9');
      expect((brave.status, brave.source, brave.cards.length), ('ok', 'brave', 1));
      final keyed = [for (final r in w.transport.requests) if (r.$3.containsKey('x-subscription-token')) r.$1.host];
      expect(keyed, ['api.search.brave.com']);
      expect(StoreFetchCache(w.store).page(brave.cards.first.url), isNull);
      expect(() => w.core.fetcher.fetch('https://evil.example/x', extraHeaders: {'X-Subscription-Token': 'k'}), throwsA(isA<FetchError>()));
      expect(() => w.core.fetcher.fetch('https://api.search.brave.com/x', extraHeaders: {'Cookie': 'a=b'}), throwsA(isA<FetchError>()));
    });

    test('a pasted page is one card; a bad EAN is said so', () async {
      final w = World();
      final s = await w.offers.search('https://www.thomann.example/de/cordoba_c9.htm');
      expect((s.status, s.cards.length), ('url', 1));
      expect(w.fetched.where((u) => u.contains('duckduckgo')), isEmpty);
      expect((await w.offers.search('4006381333932')).status, 'invalid');
    });

    test('a preview reads the price (robots.txt honoured, not cached) with hints', () async {
      final w = World();
      final s = await w.offers.search('Cordoba C9');
      final p = await w.offers.preview(s, 'https://www.thomann.example/de/cordoba_c9.htm');
      expect(p.offer.status, 'ok');
      expect(p.offer.comparedMinor, 79900);
      expect(p.hints, isEmpty);
      expect(p.match, 1.0);
      expect(w.fetched, contains('https://www.thomann.example/robots.txt'));
      expect(StoreFetchCache(w.store).page('https://www.thomann.example/de/cordoba_c9.htm'), isNull);
      final gig = await w.offers.preview(s, 'https://www.shop.example/de/cordoba-c9-gigbag.htm');
      expect(gig.hints, ['accessory']);
    });

    test('a cancelled preview is no error card', () async {
      final w = World();
      final s = await w.offers.search('Cordoba C9');
      final budget = FetchBudget(w.now.add(const Duration(minutes: 1)), clock: () => w.now)..cancel();
      expect(() => w.offers.preview(s, 'https://www.thomann.example/de/cordoba_c9.htm', budget: budget), throwsA(isA<FetchError>()));
    });

    test('Watch selected: every picked page, no model/EAN filter, the first check reads them again', () async {
      final w = World();
      final s = await w.offers.search('Cordoba C9 Konzertgitarre');
      final a = 'https://www.thomann.example/de/cordoba_c9.htm', b = 'https://www.other.example/p/1';
      for (final u in [a, b]) {
        await w.offers.preview(s, u);
      }
      final before = w.fetched.length;
      final id = await w.offers.watchSelected(s, [a, b]);
      expect(w.fetched.length, greaterThan(before), reason: 'previews are only shown: the first check reads the pages again');
      final watch = w.store.watch(id)!;
      expect(watch.seedUrls.toSet(), {a, b});
      expect((watch.gtin, watch.model), ('', ''));
      expect(w.store.bestPrice(id)?.minor, 74900);
      // the next check reads both pages and none is "another product"
      final r = await w.core.check(id);
      expect(r.status, 'ok');
      expect([for (final o in w.store.offers(id)) o.status], ['ok', 'ok']);
    });

    test('Find more offers: the watch\'s area and parameters, removed pages marked, added and checked', () async {
      final w = World();
      final s0 = await w.offers.search('Cordoba C9');
      final id = await w.offers.watchSelected(s0, ['https://www.shop.example/de/cordoba-c9-gigbag.htm']);
      w.store.removeSeedUrl(id, 'https://www.shop.example/de/cordoba-c9-gigbag.htm', why: 'user', at: w.now);
      final s = await w.offers.search('Cordoba C9', watchId: id);
      expect(s.watchId, id);
      final gig = s.cards.firstWhere((c) => c.url.contains('gigbag'));
      expect(gig.removedFrom, [id]);
      final url = 'https://www.thomann.example/de/cordoba_c9.htm';
      await w.offers.preview(s, url);
      final r = await w.offers.addSelected(s, [url]);
      expect(w.store.watch(id)!.seedUrls, contains(url));
      expect(r.status, isNot('busy'));
    });

    test('nothing searches by itself: the timer and Check all only check', () async {
      final w = World();
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1)).id;
      w.transport.requests.clear();
      await w.core.runDue();
      await w.core.checkAll();
      await w.core.check(id);
      expect(w.fetched.where((u) => !u.contains('ecb.europa.eu')), isEmpty);
    });
  });

  group('Antigravity round 1', () {
    test('H1: every picked page goes in — two of one shop, one without a price', () async {
      final w = World(more: {
        'https://www.thomann.example/de/cordoba_c9_b.htm': Canned(200, body: product('Cordoba C9 Cedar B-Stock', price: '699.00')),
        'https://www.noprice.example/p/1': Canned(200, body: '<html><script type="application/ld+json">{"@type":"Product","name":"Cordoba C9"}</script></html>'),
      });
      final s = await w.offers.search('Cordoba C9');
      final urls = ['https://www.thomann.example/de/cordoba_c9.htm', 'https://www.thomann.example/de/cordoba_c9_b.htm', 'https://www.noprice.example/p/1'];
      final previews = {for (final u in urls) u: (await w.offers.preview(s, u)).offer};
      expect(previews[urls[2]]!.status, 'no_price');
      final id = await w.offers.watchSelected(s, urls);
      expect(w.store.watch(id)!.seedUrls.toSet(), urls.toSet());
    });

    test('H2/M7: an upgraded database: the starter list goes (or becomes the user\'s), search pages are forgotten, the standard set gets 90 days and 50 pages', () {
      final st = PriceStore.memoryAt(schemaVersion);
      final starter = st.addVendorList('Starter shops', kind: 'starter');
      st.addVendor(starter.id, Vendor(name: 'eBay', domains: ['ebay.de'], linkOnly: true));
      final used = st.addVendorList('Starter shops', kind: 'starter');
      st.addVendor(used.id, Vendor(name: 'Thomann', domains: ['thomann.de']));
      st.addWatch(Watch(title: 'x', areaId: 1, vendorListId: used.id));
      final mine = st.addVendorList('Mine');
      final v = st.addVendor(mine.id, Vendor(name: 'Shop', domains: ['shop.de']));
      st.db.execute("UPDATE vendors SET search_url = 'https://shop.de/s?q={q}', search_source = 'detected'");
      final set = st.defaultParamSet();
      st.db.execute('UPDATE param_sets SET params = ? WHERE id = ?', [jsonEncode({...set.toJson()['params'] as Map, 'period_days': 30, 'seller_limit': 10}), set.id]);
      st.migrate();
      expect(st.vendorList(starter.id), isNull);
      expect(st.vendorList(used.id)!.starter, isFalse);
      expect(st.db.select("SELECT 1 FROM vendors WHERE search_url != ''"), isEmpty);
      expect((st.defaultParamSet().periodDays, st.defaultParamSet().sellerLimit), (90, 50));
      // a shop's domains can be changed again (no hidden template in the way)
      st.db.execute("UPDATE vendors SET search_url = 'https://shop.de/s?q={q}' WHERE id = ?", [v.id]);
      final changed = st.updateVendor(st.vendorList(mine.id)!.vendors.first.copyWith(domains: ['newshop.de']));
      expect(changed.domains, ['newshop.de']);
      // once only: a later set at 30 days stays
      st.db.execute('UPDATE param_sets SET params = ? WHERE id = ?', [jsonEncode({...st.defaultParamSet().toJson()['params'] as Map, 'period_days': 30, 'seller_limit': 10}), set.id]);
      st.migrate();
      expect(st.defaultParamSet().periodDays, 30);
    });

    test('M4: Find more searches the watch\'s identity, never reads its title as a prompt', () async {
      final w = World(more: {
        'https://html.duckduckgo.com/html/?q=Konzertgitarre+C9+Crossover&kl=de-de': Canned(200, body: ddgPage),
        'https://html.duckduckgo.com/html/?q=4006381333931&kl=de-de': Canned(200, body: ddgPage),
        'https://html.duckduckgo.com/html/?q=Lego+10305123+in+Austria&kl=de-de': Canned(200, body: ddgPage),
      });
      final a = w.store.addWatch(Watch(title: 'Konzertgitarre', model: 'C9 Crossover', areaId: 1)).id;
      expect((await w.offers.search('ignored', watchId: a)).query, 'Konzertgitarre C9 Crossover');
      final b = w.store.addWatch(Watch(title: 'EAN 4006381333931', gtin: '4006381333931', areaId: 1)).id;
      expect((await w.offers.search('', watchId: b)).query, '4006381333931');
      final c = w.store.addWatch(Watch(title: 'Lego 10305123 in Austria', areaId: 1)).id;
      final r = await w.offers.search('', watchId: c);
      expect((r.status, r.query), ('ok', 'Lego 10305123 in Austria'));
    });

    test('M6: a cheaper shop added with Find more is no drop ("any drop"); M7: at most 50 pages', () async {
      final w = World();
      const a = 'https://www.thomann.example/de/cordoba_c9.htm', b = 'https://www.other.example/p/1';
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1, seedUrls: [a])).id;
      await w.core.check(id);
      final s = await w.offers.search('', watchId: id);
      final r = await w.offers.addSelected(s, [b]);
      expect(r.drop, isNull);
      expect(w.store.unreadCounts()[id] ?? 0, 0);
      final many = [for (var i = 0; i < 49; i++) 'https://s$i.example/p'];
      expect(() => w.offers.addSelected(s, many), throwsA(isA<StoreError>()));
    });
  });

  group('Antigravity round 2', () {
    test('M2: a pasted page\'s watch is named after the product; a bare EAN\'s watch searches its EAN', () async {
      final w = World(more: {
        'https://html.duckduckgo.com/html/?q=4006381333931&kl=de-de': Canned(200, body: ddgPage),
        'https://html.duckduckgo.com/html/?q=Cordoba+C9+Cedar&kl=de-de': Canned(200, body: ddgPage),
      });
      const url = 'https://www.thomann.example/de/cordoba_c9.htm';
      final s = await w.offers.search(url);
      final id = await w.offers.watchSelected(s, [url]);              // not previewed: named by the first check
      expect(w.store.watch(id)!.title, 'Cordoba C9 Cedar');
      await w.offers.preview(s, url);
      final id2 = await w.offers.watchSelected(s, [url]);
      expect(w.store.watch(id2)!.title, 'Cordoba C9 Cedar');
      expect((await w.offers.search('', watchId: id2)).query, 'Cordoba C9 Cedar');
      final e = await w.offers.search('4006381333931');
      final id3 = await w.offers.watchSelected(e, ['https://www.noprice.example/p/1']);
      expect(w.store.watch(id3)!.title, 'EAN 4006381333931');
      expect((await w.offers.search('', watchId: id3)).query, '4006381333931');
    });

    test('M3: a vendor list in "only" mode: other shops are not read, and say so', () async {
      final w = World();
      final list = w.store.addVendorList('Only Thomann', mode: 'only');
      w.store.addVendor(list.id, Vendor(name: 'Thomann', domains: ['thomann.example']));
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1, vendorListId: list.id)).id;
      final s = await w.offers.search('', watchId: id);
      final before = w.fetched.length;
      final other = await w.offers.preview(s, 'https://www.shop.example/de/cordoba-c9-gigbag.htm');
      expect((other.offer.status, other.offer.error), ('blocked', 'not_in_list'));
      expect(w.fetched.length, before, reason: 'nothing fetched from a shop outside the list');
      final mine = await w.offers.preview(s, 'https://www.thomann.example/de/cordoba_c9.htm');
      expect(mine.offer.status, 'ok');
    });

    test('M5: CLI search --watch <id> needs no prompt', () async {
      final dir = Directory.systemTemp.createTempSync('pw-cli-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final paths = PricePaths(home: dir.path, config: '${dir.path}/config', state: '${dir.path}/state');
      paths.ensure();
      final st = PriceStore.open(paths.database);
      final id = st.addWatch(Watch(title: 'Cordoba C9', areaId: 1)).id;
      st.close();
      final t = FakeTransport({'https://html.duckduckgo.com/html/?q=Cordoba+C9&kl=wt-wt': Canned(200, body: ddgPage), ddg: Canned(200, body: ddgPage)});
      final file = File('${dir.path}/out.txt');
      final sink = file.openWrite();
      final exit = await runCli(['search', '--watch', '$id', '--json'], paths: paths, fetcher: Fetcher(transport: t, resolver: fakeResolver(), gap: Duration.zero), out: sink);
      await sink.close();
      expect(exit, 0, reason: file.readAsStringSync());
      expect(file.readAsStringSync(), contains('"query": "Cordoba C9"'));
    });
  });

  group('Antigravity round 3', () {
    test('M1: Find more never searches a placeholder; the EAN joins the words; words typed with a page name the watch', () async {
      final w = World(more: {
        'https://html.duckduckgo.com/html/?q=4006381333931+Classical+guitar&kl=de-de': Canned(200, body: ddgPage),
      });
      final a = w.store.addWatch(Watch(title: 'https://shop.example/p/123?token=abc', areaId: 1)).id;
      final before = w.fetched.length;
      final r = await w.offers.search('', watchId: a);
      expect(r.status, 'no_words');
      expect(w.fetched.length, before, reason: 'nothing sent anywhere');
      final b = w.store.addWatch(Watch(title: 'Classical guitar', gtin: '4006381333931', areaId: 1)).id;
      expect((await w.offers.search('', watchId: b)).query, '4006381333931 Classical guitar');
      const url = 'https://www.thomann.example/de/cordoba_c9.htm';
      final s = await w.offers.search('Cordoba C9 $url');
      final id = await w.offers.watchSelected(s, [url]);
      expect(w.store.watch(id)!.title, 'Cordoba C9');
    });

    test('M2: with an "only" list, pages outside it are never picked, even when sent', () async {
      final w = World();
      final list = w.store.addVendorList('Only Thomann', mode: 'only');
      w.store.addVendor(list.id, Vendor(name: 'Thomann', domains: ['thomann.example']));
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1, vendorListId: list.id, seedUrls: ['https://www.thomann.example/de/cordoba_c9.htm'])).id;
      final s = await w.offers.search('', watchId: id);
      expect(w.offers.mayPick(s, 'https://www.shop.example/de/cordoba-c9-gigbag.htm'), isFalse);
      expect(w.offers.mayPick(s, 'https://www.thomann.example/x'), isTrue);
      await w.offers.addSelected(s, ['https://www.shop.example/de/cordoba-c9-gigbag.htm']);
      expect(w.store.watch(id)!.seedUrls, ['https://www.thomann.example/de/cordoba_c9.htm']);
    });

    test('M3: a preview never fetches exchange rates; L6: a budget that runs out is a timeout', () async {
      final w = World();
      final s = await w.offers.search('Cordoba C9');
      w.transport.requests.clear();
      await w.offers.preview(s, 'https://www.thomann.example/de/cordoba_c9.htm');
      expect(w.fetched.where((u) => u.contains('ecb.europa.eu')), isEmpty);
      var t = w.now;
      final over = FetchBudget(w.now.add(const Duration(seconds: 1)), clock: () => t);
      t = t.add(const Duration(seconds: 2));
      await expectLater(w.offers.preview(s, 'https://www.other.example/p/1', budget: over),
          throwsA(isA<FetchError>().having((e) => e.code, 'code', 'aborted').having((e) => e.message, 'message', 'time')));
      over.cancel();
    });

    test('M4: a below-target never keeps its number in another currency', () async {
      final w = World();
      w.store.putRates('2026-11-13', {'USD': 1.08, 'JPY': 165.0});
      final set = w.store.defaultParamSet();
      w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, dropRule: const DropRule.below(50000)));
      final japan = w.store.areas().firstWhere((a) => a.currency == 'JPY');
      final r = await w.quick.draftFor('Cordoba C9 in Japan');
      expect(r.draft.areaId, japan.id);
      expect(r.draft.dropRule.value, 82500, reason: '€500.00 → ¥82,500');
      // a created watch's area chip: converted too
      final id = w.store.addWatch(Watch(title: 'x', areaId: 1, dropRule: const DropRule.below(50000))).id;
      w.quick.setField(id, 'area', japan.id);
      expect(w.store.watch(id)!.dropRule.value, 82500);
    });
  });

  group('search engines', () {
    test('every switched-on engine is asked, merged taking turns, no duplicates; each key only to its own host', () async {
      const google = 'https://www.googleapis.com/customsearch/v1?cx=abc123%3Axyz&q=Cordoba+C9&num=10&gl=de';
      const searx = 'https://searx.example/search?format=json&q=Cordoba+C9';
      final w = World(more: {
        google: (Map<String, String> h) => h['x-goog-api-key'] == 'AIzaSyA-0123456789abcdefghij'
            ? Canned(200, body: jsonEncode({'items': [
                {'title': 'Cordoba C9 at G', 'link': 'https://g.example/c9', 'snippet': 'g'},
                {'title': 'Thomann again', 'link': 'https://www.thomann.example/de/cordoba_c9.htm', 'snippet': ''},
              ]}))
            : Canned(403),
        searx: Canned(200, body: jsonEncode({'results': [{'title': 'Cordoba C9 at S', 'url': 'https://s.example/c9', 'content': 's'}]})),
      });
      // defaults: DuckDuckGo on; Brave on but without a key; Google and SearXNG off
      expect(EngineSettings.read(w.store).asked, ['duckduckgo']);
      w.store.setMeta(googleKeyMeta, 'AIzaSyA-0123456789abcdefghij');
      w.store.setMeta(googleCxMeta, 'abc123:xyz');
      w.store.setMeta(searxngMeta, 'https://searx.example');
      setEngineOn(w.store, 'google', true);
      setEngineOn(w.store, 'searxng', true);
      final r = await w.offers.search('Cordoba C9');
      expect(r.source, 'duckduckgo+google+searxng');
      final urls = [for (final c in r.cards) c.result.url];
      expect(urls.toSet().length, urls.length, reason: 'no duplicates');
      expect(urls, containsAll(['https://g.example/c9', 'https://s.example/c9']));
      // the Google key: a header to www.googleapis.com only, never in an address
      expect([for (final q in w.transport.requests) if (q.$3.containsKey('x-goog-api-key')) q.$1.host], ['www.googleapis.com']);
      expect(w.fetched.any((u) => u.contains('AIzaSy')), isFalse);
      expect(() => w.core.fetcher.fetch('https://evil.example/x', extraHeaders: {'X-Goog-Api-Key': 'k'}), throwsA(isA<FetchError>()));
      // switched off: not asked
      setEngineOn(w.store, 'duckduckgo', false);
      setEngineOn(w.store, 'searxng', false);
      expect(EngineSettings.read(w.store).asked, ['google']);
    });

    test('merging and checks', () async {
      expect(validSearxngUrl('https://searx.example'), isTrue);
      expect(validSearxngUrl('https://searx.example/path/'), isTrue);
      for (final bad in ['http://searx.example', 'https://searx.example/?q=x', 'https://u:p@searx.example', 'searx.example', 'https://searx.example:8080']) {
        expect(validSearxngUrl(bad), isFalse, reason: bad);
      }
      expect(validGoogleKey('AIzaSyA-0123456789abcdefghij'), isTrue);
      expect(validGoogleKey('short'), isFalse);
      expect(validGoogleCx('abc123:xyz'), isTrue);
      expect(validGoogleCx('a b'), isFalse);
      expect(searxngAddress('https://searx.example/sx/', 'a b'), 'https://searx.example/sx/search?format=json&q=a+b');
      expect(parseGoogle('{"items": [{"title": "<b>A</b>", "link": "http://plain.example/x"}, {"title": "B", "link": "https://b.example/x"}]}').map((x) => x.url), ['https://b.example/x']);
      expect(parseSearxng('not json'), isEmpty);
    });
  });

  group('Antigravity round 4', () {
    test('M1: the set\'s target goes back in the draft\'s or watch\'s currency; an unconvertible prompt target is no target; a popover value is no prompt chip', () async {
      final w = World();
      w.store.putRates('2026-11-13', {'USD': 1.08, 'JPY': 165.0});
      final set = w.store.defaultParamSet();
      w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, dropRule: const DropRule.below(50000)));
      final japan = w.store.areas().firstWhere((a) => a.currency == 'JPY');
      final r = await w.quick.draftFor('Cordoba C9 in Japan');
      r.setDraft('drop', const DropRule.below(70000).toJson());
      expect(r.made, isNot(contains('drop')), reason: 'a popover value is the user\'s, not the prompt\'s');
      r.revertDraft('drop', setCurrency: 'EUR', fx: w.core.storedRates());
      expect(r.draft.dropRule, const DropRule.below(82500), reason: '€500.00 → ¥82,500, never ¥50,000');
      // a created watch's ×: converted too
      final id = w.store.addWatch(Watch(title: 'x', areaId: japan.id, dropRule: const DropRule.below(70000))).id;
      w.store.setWatchQuick(id, {
        'base': {'area': 1, 'drop': const DropRule.below(50000).toJson()},
        'made': {'drop': const DropRule.below(70000).toJson()},
      });
      w.quick.revert(id, 'drop');
      expect(w.store.watch(id)!.dropRule, const DropRule.below(82500));
      // no rates at all: the prompt's target is lost — no target, never the set's €500
      final bare = World();
      final s2 = bare.store.defaultParamSet();
      bare.store.updateParamSet(ParamSet(id: s2.id, name: s2.name, isDefault: true, areaId: 1, dropRule: const DropRule.below(100000)));
      bare.transport.answers[ecbDailyUrl] = Canned(500, body: '');
      final lost = await bare.quick.draftFor('Cordoba C9 notify me below \$600');
      expect(lost.message, 'no_rate_target');
      expect(lost.draft.dropRule.kind, isNot('below'));
    });

    test('L4: Find more follows the watch\'s vendor list as it is now; L5: the 50 pages error is translated', () async {
      final w = World();
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1)).id;
      final s = await w.offers.search('', watchId: id);
      expect(w.offers.mayPick(s, 'https://www.shop.example/de/cordoba-c9-gigbag.htm'), isTrue);
      final list = w.store.addVendorList('Only Thomann', mode: 'only');
      w.store.addVendor(list.id, Vendor(name: 'Thomann', domains: ['thomann.example']));
      w.store.updateWatch(w.store.watch(id)!.copyWith(vendorListId: () => list.id));
      expect(w.offers.mayPick(s, 'https://www.shop.example/de/cordoba-c9-gigbag.htm'), isFalse);
      final many = await w.offers.search('Cordoba C9');
      await expectLater(w.offers.watchSelected(many, [for (var i = 0; i <= maxSellerLimit; i++) 'https://s$i.example/p']),
          throwsA(isA<StoreError>().having((e) => e.message, 'message', 'A watch checks at most 50 pages.')));
    });
  });

  group('Antigravity round 5', () {
    test('M1: the field searches every product word as typed; "below N" is always a target; a part number is no bad EAN; L2: a lost target is no prompt chip', () async {
      final w = World();
      final air = await w.quick.draftFor('AirPods Pro below 250 €');
      expect(air.draft.dropRule, const DropRule.below(25000));
      expect(air.input.rest, 'AirPods Pro');
      for (final words in ['Apple MacBook Pro M3', 'Nintendo Switch OLED 64GB', 'iPhone 15 Pro 256GB']) {
        expect((await w.quick.draftFor(words)).input.rest, words);
      }
      const url = 'https://www.thomann.example/de/cordoba_c9.htm';
      final s = await w.offers.search('Apple MacBook Pro M3');
      expect(s.query, 'Apple MacBook Pro M3');
      expect(w.store.watch(await w.offers.watchSelected(s, [url]))!.title, 'Apple MacBook Pro M3');
      expect((await w.quick.draftFor('Lego 10305123')).input.badGtin, '');
      expect((await w.offers.search('4006381333932')).status, 'invalid', reason: 'a lone number with a wrong check digit is still said so');
      // L2
      final bare = World();
      bare.transport.answers[ecbDailyUrl] = Canned(500, body: '');
      final lost = await bare.quick.draftFor('Cordoba C9 notify me below \$600');
      expect(lost.message, 'no_rate_target');
      expect(lost.made, isNot(contains('drop')));
    });
  });

  group('Antigravity round 6', () {
    test('M1: an engine is saved only with every field valid (an empty secret keeps a saved key); M2: a SearXNG server must be public', () {
      final w = World();
      expect(saveEngineFields(w.store, 'google', {googleKeyMeta: '', googleCxMeta: 'abc123:xyz'}), 'missing:$googleKeyMeta');
      expect(saveEngineFields(w.store, 'google', {googleKeyMeta: 'AIzaSyA-0123456789abcdefghij', googleCxMeta: ''}), 'missing:$googleCxMeta');
      expect(saveEngineFields(w.store, 'google', {googleKeyMeta: 'AIzaSyA-0123456789abcdefghij', googleCxMeta: 'a b'}), 'invalid:$googleCxMeta');
      expect(w.store.meta(googleKeyMeta) ?? '', '', reason: 'nothing written');
      expect(EngineSettings.read(w.store).isOn('google'), isFalse);
      expect(saveEngineFields(w.store, 'google', {googleKeyMeta: 'AIzaSyA-0123456789abcdefghij', googleCxMeta: 'abc123:xyz'}), isNull);
      expect(EngineSettings.read(w.store).asked, contains('google'));
      expect(saveEngineFields(w.store, 'google', {googleKeyMeta: '', googleCxMeta: 'def456:uvw'}), isNull, reason: 'the saved key stays');
      expect(w.store.meta(googleKeyMeta), 'AIzaSyA-0123456789abcdefghij');
      for (final u in ['https://192.168.1.5', 'https://127.0.0.1', 'https://[::1]', 'https://10.0.0.2/sx', 'https://searx', 'https://searx.lan', 'https://box.fritz.box', 'https://searx.home.arpa']) {
        expect(saveEngineFields(w.store, 'searxng', {searxngMeta: u}), isNot(isNull), reason: u);
      }
      for (final u in ['https://192.168.1.5', 'https://localhost', 'https://searx.local', 'https://searx.home.arpa', 'https://searx.lan/sx']) {
        expect(saveEngineFields(w.store, 'searxng', {searxngMeta: u}), 'not_public', reason: u);
      }
      expect(saveEngineFields(w.store, 'searxng', {searxngMeta: 'http://searx.example'}), 'invalid:$searxngMeta');
      expect(w.store.meta(searxngMeta) ?? '', '');
      expect(saveEngineFields(w.store, 'searxng', {searxngMeta: 'https://searx.example'}), isNull);
    });
  });
}
