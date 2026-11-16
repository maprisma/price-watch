// Find shops (no network: fake shops and a fake helper): search page templates from home pages,
// result links, the strict identity, robots.txt, link-only shops, adding up to the seller limit,
// once a day, the timer, the AI's pages and the CLI.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:maprisma_price_watch_core/src/starter_shops.g.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

String product(String name, {String gtin = '', String mpn = '', String price = '999.00', bool aggregate = false}) {
  final offer = {
    '@type': aggregate ? 'AggregateOffer' : 'Offer',
    if (aggregate) 'lowPrice': price else 'price': price,
    'priceCurrency': 'EUR',
    'availability': 'https://schema.org/InStock',
    'shippingDetails': {
      '@type': 'OfferShippingDetails',
      'shippingRate': {'@type': 'MonetaryAmount', 'value': '0.00', 'currency': 'EUR'},
      'shippingDestination': {'@type': 'DefinedRegion', 'addressCountry': 'DE'},
    },
  };
  final p = {'@context': 'https://schema.org', '@type': 'Product', 'name': name, if (gtin.isNotEmpty) 'gtin13': gtin, if (mpn.isNotEmpty) 'mpn': mpn, 'offers': offer};
  return '<html><head><script type="application/ld+json">${jsonEncode(p)}</script></head><body><h1>$name</h1></body></html>';
}

const gtin = '4006381333931';

/// The fake shops: a. with a known template and a JSON-LD ItemList; b. a search form on its home
/// page and links that name the model (the page lacks the variant: not confirmed); c. OpenSearch,
/// but robots.txt disallows its search; d. link-only; e. no search at all; f. results of another
/// model; g. a GTIN search that lands on the product itself.
Map<String, Object> shops() => {
  ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
  // a.example: template given; ItemList on the result page
  'https://www.a.example/search?q=4006381333931': Canned(200, body: '''<html><head><script type="application/ld+json">
    {"@context":"https://schema.org","@type":"ItemList","itemListElement":[
      {"@type":"ListItem","position":1,"url":"https://www.a.example/p/cordoba-c9-crossover-natural"},
      {"@type":"ListItem","position":2,"item":{"@type":"Product","name":"Cordoba C9 Crossover gig bag","url":"https://www.a.example/p/c9-bag"}}]}
    </script></head><body><a href="/cart">Cart</a></body></html>'''),
  'https://www.a.example/p/cordoba-c9-crossover-natural': Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '899.00')),
  'https://www.a.example/p/c9-bag': Canned(200, body: product('Cordoba gig bag for C9 Crossover', mpn: 'BAG-1', price: '49.00')),
  // b.example: a search form on the home page
  'https://b.example/': Canned(200, body: '''<html><body><form action="/suche" method="get" role="search"><input type="hidden" name="lang" value="de">
    <input type="search" name="text" placeholder="Suchen"></form></body></html>'''),
  'https://b.example/suche?lang=de&text=4006381333931': Canned(200, body: '<html><body><p>Nichts gefunden</p></body></html>'),
  'https://b.example/suche?lang=de&text=Cordoba+C9+Crossover+Natural': Canned(200, body: '''<html><body>
    <a href="/konto">Mein Konto</a><a href="https://elsewhere.example/c9-crossover">Partner</a>
    <a href="/gitarren/cordoba-c9-crossover-123.html"><img alt="Cordoba C9 Crossover"></a>
    <a href="/gitarren/cordoba-c5-55.html">Cordoba C5</a></body></html>'''),
  'https://b.example/suche?lang=de&text=Cordoba+C9+Crossover': Canned(200, body: '<html><body><a href="/gitarren/cordoba-c9-crossover-123.html">Cordoba C9 Crossover</a></body></html>'),
  'https://b.example/gitarren/cordoba-c9-crossover-123.html': Canned(200, body: product('Cordoba C9 Crossover', mpn: 'C9 Crossover', price: '879.00')),
  // c.example: OpenSearch; robots.txt disallows /search
  'https://c.example/': Canned(200, body: '<html><head><link rel="search" type="application/opensearchdescription+xml" href="/opensearch.xml"></head></html>'),
  'https://c.example/opensearch.xml': Canned(200, body: '<?xml version="1.0"?><OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/"><Url type="text/html" method="get" template="https://c.example/search?q={searchTerms}&amp;page={startPage?}"/></OpenSearchDescription>'),
  'https://c.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /search\n'),
  // e.example: a home page without any search
  'https://e.example/': Canned(200, body: '<html><body><h1>Welcome</h1></body></html>'),
  // f.example: results of another model only
  'https://f.example/s?query=4006381333931': Canned(200, body: '<html><body><a href="/item/cordoba-c10-crossover">Cordoba C10 Crossover</a></body></html>'),
  'https://f.example/s?query=Cordoba+C9+Crossover+Natural': Canned(200, body: '<html><body><a href="/item/cordoba-c9-crossover-cutaway">Cordoba C9 Crossover cutaway</a></body></html>'),
  'https://f.example/s?query=Cordoba+C9+Crossover': Canned(200, body: '<html><body><a href="/item/cordoba-c9-crossover-cutaway">Cordoba C9 Crossover cutaway</a></body></html>'),
  'https://f.example/item/cordoba-c9-crossover-cutaway': Canned(200, body: product('Cordoba C10 Crossover', mpn: 'C10', price: '999.00')),
  // g.example: a GTIN search answered with the product's own page
  'https://g.example/find?ean=4006381333931': Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '939.00')),
};

final class World {
  World({Map<String, Object>? pages, bool web = false, this.answer, HttpTransport Function(FakeTransport fake)? wrap}) {
    dir = Directory.systemTemp.createTempSync('pw-find-');
    store = PriceStore.memory();
    transport = FakeTransport(pages ?? shops());
    final fetcher = Fetcher(transport: wrap == null ? transport : wrap(transport), resolver: fakeResolver(), gap: Duration.zero, clock: () => now);
    core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now);
    shared = '${dir.path}/config/maprisma-ai/settings.json';
    Directory('${dir.path}/config/maprisma-ai').createSync(recursive: true);
    File(shared).writeAsStringSync(jsonEncode({'helper': 'claude', 'web_search': web}));
    search = PriceSearch(
      store: store,
      core: core,
      home: dir.path,
      environment: {'HOME': dir.path},
      sharedSettingsFile: shared,
      stateDir: '${dir.path}/state',
      clock: () => now,
      statesOverride: () async => [{'id': 'claude', 'name': 'Claude Code', 'installed': true, 'signed_in': true, 'local': false}],
      askOverride: (id, prompt, web) async {
        asked.add(prompt);
        return answer ?? '{"products": []}';
      },
    );
    finder = ShopFinder(store: store, core: core, ai: search.pagesFor, clock: () => now);
    core.finder = finder;
    list = store.addVendorList('Guitars', mode: 'only');
    for (final (name, domain, template, linkOnly) in [
      ('A', 'a.example', 'https://www.a.example/search?q={q}', false),
      ('B', 'b.example', '', false),
      ('C', 'c.example', '', false),
      ('D', 'd.example', 'https://d.example/s?k={q}', true),
      ('E', 'e.example', '', false),
      ('F', 'f.example', 'https://f.example/s?query={q}', false),
      ('G', 'g.example', 'https://g.example/find?ean={q}', false),
    ]) {
      store.addVendor(list.id, Vendor(name: name, domains: [domain], searchUrl: template, linkOnly: linkOnly));
    }
  }
  final String? answer;
  final asked = <String>[];
  late final Directory dir;
  late final PriceStore store;
  late final FakeTransport transport;
  late final PriceWatchCore core;
  late final PriceSearch search;
  late final ShopFinder finder;
  late final String shared;
  late final VendorList list;
  var now = DateTime(2026, 11, 15, 10);

  Watch watch({String title = 'Cordoba C9 Crossover Natural', String gtin = '', String model = '', String variant = '', int sellers = 10, int? listId = -1}) =>
      store.addWatch(Watch(title: title, gtin: gtin, model: model, variant: variant, areaId: 1, sellerLimit: sellers, vendorListId: listId == -1 ? list.id : listId, createdAt: now), now: now);

  void close() {
    store.close();
    dir.deleteSync(recursive: true);
  }
}

void main() {
  group('managed pages', () {
    test('a watch with an existing page checks it before its first shop search', () async {
      final world = World(pages: shops());
      addTearDown(world.close);
      final watch = world.watch(gtin: gtin, model: 'C9 Crossover');
      world.store.updateWatch(watch.copyWith(seedUrls: ['https://www.a.example/p/cordoba-c9-crossover-natural']));
      expect(world.finder.autoDue(world.store.watch(watch.id)!, world.now), isFalse);
      await world.core.check(watch.id);
      expect(world.store.lastShopSearch(watch.id), isNull);
      expect(world.store.watch(watch.id)!.seedUrls, ['https://www.a.example/p/cordoba-c9-crossover-natural']);
    });

    test('three failures remove pages with reasons; a due search refills without adding them again', () async {
      final world = World(pages: {...shops(), 'https://gone.example/p/c9': Canned(410), 'https://failing.example/p/c9': Canned(500)});
      addTearDown(world.close);
      final watch = world.watch(gtin: gtin, model: 'C9 Crossover', variant: 'Natural', sellers: 3);
      const mismatch = 'https://f.example/item/cordoba-c9-crossover-cutaway';
      const gone = 'https://gone.example/p/c9';
      const failing = 'https://failing.example/p/c9';
      world.store.addVendor(world.list.id, Vendor(name: 'Gone', domains: ['gone.example']));
      world.store.addVendor(world.list.id, Vendor(name: 'Failing', domains: ['failing.example']));
      world.store.updateWatch(watch.copyWith(seedUrls: [mismatch, gone, failing]));
      world.core.finder = null;
      for (var i = 0; i < 3; i++) {
        await world.core.check(watch.id);
        expect(world.store.watch(watch.id)!.seedUrls.length, i == 2 ? 0 : 3);
      }
      expect({for (final p in world.store.removedPages(watch.id)) p['url']: p['why']}, {mismatch: 'other_product', gone: 'gone', failing: 'failing'});
      expect(world.finder.autoDue(world.store.watch(watch.id)!, world.now), isTrue);
      world.core.finder = world.finder;
      await world.core.checkAll();
      expect(world.store.lastShopSearch(watch.id)!['added'], 2);
      expect(world.store.watch(watch.id)!.seedUrls, isNot(contains(mismatch)));
      expect(world.finder.autoDue(world.store.watch(watch.id)!, world.now), isFalse);
      world.store.removeSeedUrl(watch.id, world.store.watch(watch.id)!.seedUrls.first, at: world.now);
      expect(world.store.removedPages(watch.id).any((p) => p['why'] == 'user'), isTrue);
      expect(world.finder.autoDue(world.store.watch(watch.id)!, world.now.add(const Duration(days: 6))), isFalse);
      expect(world.finder.autoDue(world.store.watch(watch.id)!, world.now.add(const Duration(days: 7))), isTrue);
      world.now = world.now.add(const Duration(days: 7));
      await world.core.runDue();
      expect(world.store.watch(watch.id)!.seedUrls.length, 1);
      expect(world.finder.addPage(watch.id, mismatch), isTrue);
      expect(world.store.wasRemoved(watch.id, mismatch), isFalse);
    });
  });

  group('search page templates', () {
    test('a GET form with a search field: action + field, hidden fields kept, tokens left out', () {
      final page = '''<form action="/en/search" method="get" class="header-search"><input type="hidden" name="cat" value="all">
        <input type="hidden" name="csrf_token" value="x1"><input type="text" name="q" placeholder="Search"><button>Go</button></form>
        <form action="/newsletter" method="post"><input type="text" name="email"></form>''';
      expect(templateFromForm(page, Uri.parse('https://www.shop.example/'), domain: 'shop.example'), 'https://www.shop.example/en/search?cat=all&q={q}');
      // a POST form, a login form, or one on another domain is no search
      expect(templateFromForm('<form method="post"><input type="search" name="q"></form>', Uri.parse('https://shop.example/'), domain: 'shop.example'), isNull);
      expect(templateFromForm('<form><input type="text" name="user"><input type="password" name="pw"></form>', Uri.parse('https://shop.example/'), domain: 'shop.example'), isNull);
      expect(templateFromForm('<form action="https://search.other.example/"><input type="search" name="q"></form>', Uri.parse('https://shop.example/'), domain: 'shop.example'), isNull);
    });

    test('OpenSearch: the text/html Url, {searchTerms} as {q}, optional parameters dropped', () {
      expect(openSearchLink('<link rel="search" type="application/opensearchdescription+xml" href="/os.xml">', Uri.parse('https://shop.example/')).toString(), 'https://shop.example/os.xml');
      const xml = '<OpenSearchDescription><Url type="application/x-suggestions+json" template="https://shop.example/suggest?q={searchTerms}"/>'
          '<Url type="text/html" template="https://www.shop.example/s?q={searchTerms}&amp;p={startPage?}&amp;lang=de"/></OpenSearchDescription>';
      expect(templateFromOpenSearch(xml, domain: 'shop.example'), 'https://www.shop.example/s?q={q}&lang=de');
      // another required parameter, or another domain: refused
      expect(templateFromOpenSearch('<Url type="text/html" template="https://shop.example/s?q={searchTerms}&amp;n={count}"/>', domain: 'shop.example'), isNull);
      expect(templateFromOpenSearch('<Url type="text/html" template="https://evil.example/s?q={searchTerms}"/>', domain: 'shop.example'), isNull);
    });

    test('schema.org SearchAction: target string or EntryPoint, its query-input name', () {
      const page = '''<script type="application/ld+json">{"@context":"https://schema.org","@type":"WebSite","url":"https://www.shop.example/",
        "potentialAction":{"@type":"SearchAction","target":{"@type":"EntryPoint","urlTemplate":"https://www.shop.example/de/search.html?query={term}"},"query-input":"required name=term"}}</script>''';
      expect(templateFromSearchAction(page, domain: 'shop.example'), 'https://www.shop.example/de/search.html?query={q}');
      const page2 = '''<script type="application/ld+json">{"@graph":[{"@type":"WebSite","potentialAction":[{"@type":"SearchAction","target":"https://shop.example/suche/{search_term_string}/","query-input":"required name=search_term_string"}]}]}</script>''';
      expect(templateFromSearchAction(page2, domain: 'shop.example'), 'https://shop.example/suche/{q}/');
      expect(templateFromSearchAction(page2, domain: 'other.example'), isNull);
    });

    test('templates: https on the shop, {q} once; the search encoded where it stands', () {
      expect(cleanSearchTemplate('http://shop.example/s?q={q}', domain: 'shop.example'), isNull);
      expect(cleanSearchTemplate('https://shop.example/s?q={q}&r={q}', domain: 'shop.example'), isNull);
      expect(cleanSearchTemplate('https://shop.example/s?q=', domain: 'shop.example'), isNull);
      expect(cleanSearchTemplate('https://shop.example:8443/s?q={q}', domain: 'shop.example'), isNull);
      expect(cleanSearchTemplate('https://www.shop.example/s?q={q}', domain: 'shop.example'), isNotNull);
      expect(searchPageUrl('https://shop.example/s?q={q}', 'Cordoba C9 & co'), 'https://shop.example/s?q=Cordoba+C9+%26+co');
      expect(searchPageUrl('https://shop.example/suche/{q}/', 'Cordoba C9'), 'https://shop.example/suche/Cordoba%20C9/');
    });

    test('the store refuses a template that is not the shop’s', () {
      final store = PriceStore.memory();
      addTearDown(store.close);
      final l = store.addVendorList('L');
      expect(() => store.addVendor(l.id, Vendor(name: 'X', domains: ['shop.example'], searchUrl: 'https://evil.example/?q={q}')), throwsA(isA<StoreError>()));
      final v = store.addVendor(l.id, Vendor(name: 'X', domains: ['shop.example'], searchUrl: 'https://shop.example/?q={q}', countries: ['de']));
      expect([v.searchSource, v.countries], ['user', ['DE']]);
      // a detected one never replaces the user's
      store.setVendorSearch(v.id, 'https://shop.example/find?x={q}', 'detected', DateTime(2026));
      expect(store.vendorList(l.id)!.vendors.single.searchUrl, 'https://shop.example/?q={q}');
    });
  });

  group('what is searched, result links', () {
    test('GTIN first, then model + variant (with the brand from the title), then the title', () {
      Watch w({String gtin = '', String model = '', String variant = '', String title = 'Cordoba C9 Crossover'}) => Watch(title: title, gtin: gtin, model: model, variant: variant, areaId: 1);
      expect(shopQueries(w(gtin: gtin, model: 'C9 Crossover', variant: 'Natural')), [gtin, 'Cordoba C9 Crossover Natural', 'Cordoba C9 Crossover']);
      expect(shopQueries(w(model: 'CG182C', title: 'Yamaha classical guitar')), ['Yamaha CG182C', 'Yamaha classical guitar']);
      expect(shopQueries(w()), ['Cordoba C9 Crossover']);
    });

    test('links on the shop’s own domain that name the product; never navigation or other domains; at most 5', () {
      final w = Watch(title: 'Cordoba C9 Crossover', model: 'C9 Crossover', areaId: 1);
      final base = Uri.parse('https://www.shop.example/search?q=c9');
      final page = '''<a href="/cart">Cordoba C9 Crossover</a><a href="/search?q=c9&page=2">Cordoba C9 Crossover page 2</a>
        <a href="https://other.example/c9-crossover">Cordoba C9 Crossover</a><a href="/p/c10">Cordoba C10 Crossover</a>
        ${[for (var i = 0; i < 8; i++) '<a href="/p/c9-crossover-$i?utm_source=x">Cordoba C9 Crossover $i</a>'].join()}''';
      final links = resultLinks(page, base, w);
      expect(links.length, maxLinksPerShop);
      expect(links.first, 'https://www.shop.example/p/c9-crossover-0');
      expect(links.any((l) => l.contains('cart') || l.contains('other.example') || l.contains('c10') || l.contains('page=')), isFalse);
      // a title alone: most of its words
      final t = Watch(title: 'Cordoba C9 Crossover Natural', areaId: 1);
      expect(linkNamesProduct('/p/cordoba-c9-crossover', t), isTrue);
      expect(linkNamesProduct('/p/cordoba-c5', t), isFalse);
    });
  });

  group('the finder', () {
    test('search pages, detection, robots, link-only, strict identity, auto-add, browser links', () async {
      final w = World();
      addTearDown(w.close);
      final watch = w.watch(gtin: gtin, model: 'C9 Crossover', variant: 'Natural');
      final r = await w.finder.findAndAdd(watch.id);
      Map<String, ShopRun> by() => {for (final s in r.shops) s.domain: s};
      final s = by();
      expect(r.status, 'done');
      expect(r.queries, [gtin, 'Cordoba C9 Crossover Natural']);
      expect(s['a.example']!.status, 'found');
      // b: detected from its form and kept on the vendor; its page lacks the variant: offered
      expect([s['b.example']!.status, s['b.example']!.how, s['b.example']!.query], ['maybe', 'form', 'Cordoba C9 Crossover Natural']);
      expect(w.store.vendorsForDomain('b.example').single.searchUrl, 'https://b.example/suche?lang=de&text={q}');
      expect(w.store.vendorsForDomain('b.example').single.searchSource, 'detected');
      // c: OpenSearch found, but robots.txt: skipped, never requested, a browser link instead
      expect([s['c.example']!.status, s['c.example']!.how], ['robots', 'opensearch']);
      expect(w.transport.urls.any((u) => u.startsWith('https://c.example/search')), isFalse);
      // d: link-only: never fetched
      expect(s['d.example']!.status, 'link_only');
      expect(w.transport.urls.any((u) => u.contains('d.example')), isFalse);
      // e: no search page; remembered as none
      expect(s['e.example']!.status, 'no_search_page');
      expect(w.store.vendorsForDomain('e.example').single.searchSource, 'none');
      expect(s['f.example']!.status, 'no_match');
      expect(s['g.example']!.status, 'found');
      // confirmed: the GTIN pages of a and g (cheapest first), added with the note
      expect([for (final p in r.confirmed) p.url], ['https://www.a.example/p/cordoba-c9-crossover-natural', 'https://g.example/find?ean=4006381333931']);
      expect(r.offered.single.url, 'https://b.example/gitarren/cordoba-c9-crossover-123.html');
      expect(r.offered.single.reason, 'variant_unconfirmed');
      final saved = w.store.watch(watch.id)!;
      expect(saved.seedUrls, [for (final p in r.confirmed) p.url]);
      expect([saved.shopsFound, saved.shopsFoundAt], [2, w.now]);
      expect(r.added, 2);
      expect([for (final l in r.browserLinks) l.name], containsAll(['C', 'D', 'DuckDuckGo']));
      expect(r.browserLinks.firstWhere((l) => l.name == 'D').url, 'https://d.example/s?k=Cordoba+C9+Crossover+Natural');
      // the result is kept for the window and the CLI
      final last = w.finder.lastResult(watch.id)!;
      expect([last.added, last.confirmed.length, last.offered.single.reason, last.shops.length], [2, 2, 'variant_unconfirmed', 7]);
      // Add on the offered page
      expect(w.finder.addPage(watch.id, r.offered.single.url, searchId: last.searchId), isTrue);
      expect(w.store.watch(watch.id)!.seedUrls.length, 3);
      expect(w.store.watch(watch.id)!.shopsFound, 2);
      expect(w.finder.lastResult(watch.id)!.offered.single.added, isTrue);
    });

    test('only a title: pages are offered, never added', () async {
      final w = World();
      addTearDown(w.close);
      final watch = w.watch();
      final r = await w.finder.findAndAdd(watch.id);
      expect(r.identity, 'title');
      expect(r.confirmed, isEmpty);
      expect(r.offered.map((p) => p.reason).toSet(), {'title_only'});
      expect(w.store.watch(watch.id)!.seedUrls, isEmpty);
    });

    test('the seller limit: cheapest confirmed pages first, no more than the limit', () async {
      final w = World();
      addTearDown(w.close);
      final watch = w.watch(gtin: gtin, model: 'C9 Crossover', sellers: 1);
      final r = await w.finder.findAndAdd(watch.id);
      expect(r.confirmed.length, 3); // a, b (no variant asked now) and g
      expect(w.store.watch(watch.id)!.seedUrls, ['https://b.example/gitarren/cordoba-c9-crossover-123.html']);
      expect(r.added, 1);
    });

    test('once a day by itself; a check without pages searches first, the timer too', () async {
      final w = World();
      addTearDown(w.close);
      final found = w.watch(gtin: gtin, model: 'C9 Crossover');
      final none = w.watch(title: 'Nothing like it', model: 'ZZ-9');
      expect(w.finder.autoDue(found, w.now), isTrue);
      // one tick: the first watch to look for shops does, gets pages and is checked at once
      final tick = await w.core.runDue();
      expect(tick.reports.single.watchId, found.id);
      expect(tick.reports.single.status, isNot('failed'));
      expect(w.store.watch(found.id)!.seedUrls.length, 3);
      expect(w.store.offers(found.id).where((o) => o.status == 'ok').length, 3);
      // the next tick: the other one searches, finds nothing; its check says so
      await w.core.runDue();
      expect(w.store.lastShopSearch(none.id)!['added'], 0);
      expect(w.finder.autoDue(w.store.watch(none.id)!, w.now), isFalse);
      final searches = w.transport.urls.length;
      await w.core.runDue();
      await w.core.check(none.id);
      expect(w.transport.urls.length, searches, reason: 'no new search on the same day');
      w.now = w.now.add(const Duration(hours: 25));
      expect(w.finder.autoDue(w.store.watch(none.id)!, w.now), isTrue);
    });

    test('a vendor list in prefer mode adds the starter shops of the area; without one only the starter shops', () {
      final w = World();
      addTearDown(w.close);
      w.store.updateVendorList(w.list.id, mode: 'prefer');
      final germany = w.store.area(1)!, japan = w.store.area(4)!;
      final prefer = w.finder.plannedShops(w.watch(), germany);
      expect(prefer.first.$1.name, 'A');
      expect(prefer.map((s) => s.$1.domains.first), containsAll(['thomann.de', 'mediamarkt.de', 'amazon.de']));
      expect(prefer.map((s) => s.$1.domains.first), isNot(contains('yodobashi.com')));
      final starter = w.store.starterList()!;
      expect([starter.name, starter.kind, starter.vendors.length], ['Starter shops', 'starter', starterShops().length]);
      final jp = w.finder.plannedShops(w.watch(listId: null), japan);
      expect(jp.map((s) => s.$1.domains.first).toSet(), containsAll({'yodobashi.com', 'soundhouse.co.jp', 'ishibashi.co.jp', 'amazon.co.jp'}));
      expect(jp.where((s) => s.$3 == 'candidate').every((s) => s.$1.domains.isNotEmpty), isTrue);
      // the user deleted it: never made again by itself (Restore makes it)
      w.store.removeVendorList(starter.id);
      expect(w.store.starterList(), isNull);
      expect(w.store.starterList(restore: true), isNotNull);
    });

    test('the built-in starter shops are data/starter_shops.json, every template the shop’s own', () {
      final data = jsonDecode(File('data/starter_shops.json').readAsStringSync()) as Map;
      expect(starterShopsJson, File('data/starter_shops.json').readAsStringSync());
      expect(starterShops().length, (data['shops'] as List).length);
      for (final v in starterShops()) {
        expect(cleanSearchTemplate(v.searchUrl, domain: v.domains.first), isNotNull, reason: v.name);
        expect(v.countries, isNotEmpty);
      }
      expect(starterShops().where((v) => v.linkOnly).map((v) => v.domains.first), containsAll(['amazon.de', 'amazon.com', 'amazon.co.jp']));
    });

    test('the time cap and Cancel end it', () async {
      final w = World();
      addTearDown(w.close);
      final watch = w.watch(gtin: gtin, model: 'C9 Crossover');
      final running = w.finder.find(watch);
      expect(w.finder.job, isNotNull);
      await expectLater(w.finder.find(watch), throwsStateError);
      w.finder.cancel();
      final r = await running;
      expect(r.status, 'cancelled');
      expect(r.shops.where((s) => s.status == 'cancelled'), isNotEmpty);
      expect(w.finder.job, isNull);
      final capped = await w.finder.find(watch, cap: Duration.zero);
      expect(capped.status, 'timeout');
      expect(capped.shops.every((s) => s.status == 'not_reached'), isTrue);
    });
  });

  group('the AI’s pages', () {
    final answer = jsonEncode({
      'products': [
        {'title': 'Cordoba C9 Crossover', 'model': 'C9 Crossover', 'offers': [
          {'shop': 'H', 'url': 'https://h.example/c9'},
          {'shop': 'Amazon', 'url': 'https://www.amazon.de/dp/B01'},
        ]},
      ],
    });

    test('with web search allowed: the helper proposes, the page is read and confirmed like the others', () async {
      final pages = shops()..['https://h.example/c9'] = Canned(200, body: product('Cordoba C9 Crossover', gtin: gtin, mpn: 'C9 Crossover', price: '859.00'));
      final w = World(pages: pages, web: true, answer: answer);
      addTearDown(w.close);
      final r = await w.finder.findAndAdd(w.watch(gtin: gtin, model: 'C9 Crossover', listId: null).id);
      expect(w.asked.single, contains('C9 Crossover'));
      expect([r.aiUsed, r.aiReason, r.aiPages], [true, '', 1]);
      final h = r.confirmed.firstWhere((p) => p.source == 'ai');
      expect([h.url, h.comparedMinor], ['https://h.example/c9', 85900]);
      expect(w.transport.urls.any((u) => u.contains('amazon')), isFalse);
      expect(w.search.log.first.web, isTrue);
    });

    test('a vendor list in "only" mode keeps the AI’s pages to its shops', () async {
      final pages = shops()..['https://h.example/c9'] = Canned(200, body: product('Cordoba C9 Crossover', gtin: gtin, mpn: 'C9 Crossover', price: '859.00'));
      final w = World(pages: pages, web: true, answer: answer);
      addTearDown(w.close);
      final r = await w.finder.findAndAdd(w.watch(gtin: gtin, model: 'C9 Crossover').id);
      expect([r.aiUsed, r.aiPages], [true, 0]);
      expect(w.transport.urls.any((u) => u.contains('h.example')), isFalse);
    });

    test('with web search off the helper is not asked', () async {
      final w = World(answer: answer);
      addTearDown(w.close);
      final r = await w.finder.findAndAdd(w.watch(gtin: gtin, model: 'C9 Crossover').id);
      expect([r.aiUsed, r.aiReason], [false, 'off']);
      expect(w.asked, isEmpty);
    });
  });

  group('store and CLI', () {
    test('schema 6 with data → 7: vendors keep everything, new columns empty', () {
      final old = PriceStore.memoryAt(6);
      addTearDown(old.close);
      old.db.execute("INSERT INTO vendor_lists (name, mode, position) VALUES ('Mine', 'only', 0)");
      old.db.execute("INSERT INTO vendors (list_id, position, name, domains, note, link_only) VALUES (1, 0, 'Thomann', '[\"thomann.de\"]', 'fast', 0)");
      old.db.execute("INSERT INTO watches (title, area_id, created_at, updated_at) VALUES ('Guitar', 1, '2026-11-01T00:00:00.000Z', '2026-11-01T00:00:00.000Z')");
      old.migrate(upTo: 7);
      expect(old.db.userVersion, 7);
      final v = old.vendorLists().single.vendors.single;
      expect([v.name, v.note, v.searchUrl, v.searchSource, v.countries], ['Thomann', 'fast', '', '', <String>[]]);
      expect(old.vendorLists().single.kind, '');
      expect([old.watches().single.shopsFound, old.watches().single.shopsFoundAt], [0, null]);
      // the starter list is not made by the migration: only when Find shops first needs it
      expect(old.vendorLists().length, 1);
    });

    test('find-shops --json and as text; vendors search-url show, --detect, --set', () async {
      final w = World();
      addTearDown(w.close);
      final dir = Directory('${w.dir.path}/cli')..createSync();
      final paths = PricePaths(home: dir.path, config: '${dir.path}/config/maprisma-price-watch', state: '${dir.path}/state/maprisma-price-watch');
      Future<(int, Map<String, dynamic>)> run(List<String> argv) async {
        final out = File('${dir.path}/out.json');
        final sink = out.openWrite();
        final code = await runCli(
          argv,
          paths: paths,
          out: sink,
          fetcher: Fetcher(transport: w.transport, resolver: fakeResolver(), cache: MemoryFetchCache(), gap: Duration.zero),
          environment: {'HOME': w.dir.path, 'XDG_CONFIG_HOME': '${w.dir.path}/config'},
          askOverride: (id, prompt, web) async => '{"products": []}',
          helperStates: () async => [{'id': 'claude', 'name': 'Claude Code', 'installed': true, 'signed_in': true, 'local': false}],
          clock: () => w.now,
        );
        await sink.close();
        final text = out.readAsStringSync();
        return (code, text.trimLeft().startsWith('{') ? jsonDecode(text) as Map<String, dynamic> : {'text': text});
      }

      final (_, l) = await run(['vendors', 'add-list', '--name', 'Guitars', '--mode', 'only']);
      final listId = (l['vendor_list'] as Map)['id'] as int;
      await run(['vendors', 'add', '$listId', '--name', 'B', '--domain', 'b.example']);
      await run(['vendors', 'add', '$listId', '--name', 'G', '--domain', 'g.example']);
      final (_, wj) = await run(['watches', 'add', '--title', 'Cordoba C9 Crossover Natural', '--gtin', gtin, '--model', 'C9 Crossover', '--vendor-list', '$listId']);
      final watchId = (wj['watch'] as Map)['id'] as int;
      // g has no template yet: set it; b's is detected
      final (badCode, bad) = await run(['vendors', 'search-url', 'g.example', '--set', 'https://evil.example/?q={q}']);
      expect([badCode, bad['error']], [1, 'invalid']);
      final (_, set) = await run(['vendors', 'search-url', 'g.example', '--set', 'https://g.example/find?ean={q}']);
      expect(((set['search_url'] as Map)['vendors'] as List).single['search_source'], 'user');
      final (_, det) = await run(['vendors', 'search-url', 'b.example', '--detect']);
      expect([(det['search_url'] as Map)['detected'], (det['search_url'] as Map)['how'], (det['search_url'] as Map)['stored']], ['https://b.example/suche?lang=de&text={q}', 'form', 1]);
      final (_, shown) = await run(['vendors', 'search-url', 'https://www.b.example/x']);
      expect(((shown['search_url'] as Map)['vendors'] as List).single['search_source'], 'detected');
      final (code, j) = await run(['find-shops', '$watchId', '--json']);
      expect(code, 0, reason: '$j');
      final find = j['find'] as Map;
      expect([find['status'], find['added'], (find['shops'] as List).length], ['done', 2, 2]);
      final (_, list) = await run(['watches', 'list']);
      expect(((list['watches'] as List).single as Map)['shops_found'], 2);
      final (textCode, text) = await run(['find-shops', '$watchId', '--no-ai']);
      expect(textCode, 0);
      expect(text['text'], contains('G (g.example): found'));
      expect(text['text'], contains('search in the browser: DuckDuckGo'));
      final (missing, _) = await run(['find-shops', '999']);
      expect(missing, 1);
    });
  });
}
