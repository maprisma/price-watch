import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:maprisma_price_watch_core/src/psl_generated.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

const verisign = 'https://rdap.verisign.com/com/v1/domain';

void main() {
  late PriceStore store;
  late FakeTransport t;
  late Fetcher fetcher;
  late DateTime now;
  late TrustOptions options;
  late ShopTrust trust;

  Map<String, Object> pages() => {
    rdapBootstrapUrl: Canned(200, body: fixture('rdap_bootstrap.json')),
    '$verisign/newshop.com': Canned(200, headers: {'content-type': 'application/rdap+json'}, body: fixture('rdap_young.json')),
    '$verisign/oldshop.com': Canned(200, headers: {'content-type': 'application/rdap+json'}, body: fixture('rdap_old.json')),
    'https://newshop.com/': Canned(200, body: fixture('home_none.html')),
    'https://oldshop.com/': Canned(200, body: fixture('impressum_home_de.html')),
    'https://oldshop.com/impressum': Canned(200, body: fixture('impressum_de.html')),
    'https://guitarhouse.com/': Canned(200, body: fixture('imprint_en.html')),
    'https://spashop.com/': Canned(200, body: fixture('spa.html')),
    'https://closed.com/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /\n'),
    ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
  };

  setUp(() {
    configureLanguage('en');
    store = PriceStore.memory();
    now = DateTime(2026, 11, 15, 10);
    t = FakeTransport(pages());
    fetcher = Fetcher(transport: t, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero, clock: () => now);
    options = const TrustOptions();
    trust = ShopTrust(store: store, fetcher: fetcher, clock: () => now, options: () => options);
  });
  tearDown(() => store.close());

  /// An offer of [url] for watch [watchId] linked to its shop, as a check writes it.
  Offer offer(int watchId, String url, int? price, {List<String>? payment, String status = 'ok', String seller = '', String sellerId = '', bool aggregate = false}) {
    final host = Uri.parse(url).host;
    final id = store.upsertOffer(Offer(
      watchId: watchId,
      url: url,
      domain: host,
      shopName: host,
      priceMinor: price,
      currency: price == null ? null : 'EUR',
      comparedMinor: price,
      comparedCurrency: price == null ? null : 'EUR',
      paymentMethods: payment,
      status: status,
      seller: seller,
      sellerId: sellerId,
      aggregate: aggregate,
    ));
    final (domain, s) = shopIdentity(host, sellerId);
    store.linkOffer(id, store.ensureShop(domain, seller: s).id);
    return store.offers(watchId).firstWhere((o) => o.id == id);
  }

  Watch watch({int area = 1, String title = 'Guitar'}) => store.addWatch(Watch(title: title, areaId: area));

  group('shop identity', () {
    test('registrable domains (eTLD+1), also under multi-label and hosting suffixes', () {
      expect(registrableDomain('www.thomann.de'), 'thomann.de');
      expect(registrableDomain('Shop.Thomann.DE.'), 'thomann.de');
      expect(registrableDomain('thomann.de'), 'thomann.de');
      expect(registrableDomain('www.gear4music.co.uk'), 'gear4music.co.uk');
      expect(registrableDomain('shop.co.uk'), 'shop.co.uk');
      expect(registrableDomain('a.b.guitars.com.au'), 'guitars.com.au');
      expect(registrableDomain('store.musician.co.jp'), 'musician.co.jp');
      expect(registrableDomain('cool-strings.myshopify.com'), 'cool-strings.myshopify.com');
      expect(registrableDomain('www.amazon.de'), 'amazon.de');
      expect(registrableDomain('https://www.ebay.de/itm/123'), 'ebay.de');
      expect(registrableDomain('co.uk'), 'co.uk');
      expect(registrableDomain('93.184.216.34'), '93.184.216.34');
      expect(registrableDomain('localhost'), 'localhost');
    });

    test('a marketplace seller is a shop of its own by the marketplace’s seller identity', () {
      expect(shopIdentity('www.ebay.de', '/usr/gitarren-profi24'), ('ebay.de', '/usr/gitarren-profi24'));
      expect(shopIdentity('www.thomann.de', '/usr/x'), ('thomann.de', ''), reason: 'not a marketplace');
      final a = store.ensureShop('ebay.de');
      final b = store.ensureShop('ebay.de', seller: '/usr/gitarren-profi24', name: 'Gitarren-Profi24');
      expect(a.id, isNot(b.id));
      expect([b.isSeller, b.label, b.key], [true, 'Gitarren-Profi24', 'ebay.de|/usr/gitarren-profi24']);
    });

    test('the complete Public Suffix List: private suffixes, wildcards and exceptions (finding 1)', () {
      expect(registrableDomain('alice.duckdns.org'), 'alice.duckdns.org');
      expect(registrableDomain('bob.duckdns.org'), 'bob.duckdns.org');
      expect(registrableDomain('shop.netlify.app'), 'shop.netlify.app');
      expect(registrableDomain('www.shop.ck'), 'www.shop.ck', reason: '*.ck: every label under ck is a suffix');
      expect(registrableDomain('www.ck'), 'www.ck', reason: '!www.ck: an exception');
      expect(registrableDomain('a.b.city.kawasaki.jp'), 'city.kawasaki.jp');
      expect(registrableDomain('shop.foo.kawasaki.jp'), 'shop.foo.kawasaki.jp');
      expect(registrableDomain('www.musikhaus.gv.at'), 'musikhaus.gv.at');
      expect(publicSuffix('x.unknowntld'), 'unknowntld');
      expect(pslVersion, isNotEmpty);
    });

    test('marketplaces: real domains only; a seller only by the marketplace’s own identity (findings 2, 3)', () {
      expect(isMarketplace('ebay.de'), isTrue);
      expect(isMarketplace('ebay.shop'), isFalse, reason: 'a lookalike is an ordinary shop');
      expect(isMarketplace('amazon-deals.de'), isFalse);
      expect(shopIdentity('www.ebay.shop', '/usr/x'), ('ebay.shop', ''));
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/usr/Gitarren-Profi24?_trksid=1']), '/usr/gitarren-profi24');
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/str/guitarworld']), '/str/guitarworld');
      expect(sellerIdFrom('amazon.de', ['https://www.amazon.de/sp?seller=A1B2C3D4E5F6G7']), 'seller=A1B2C3D4E5F6G7');
      expect(sellerIdFrom('etsy.com', ['https://www.etsy.com/shop/StringsByAnna']), '/shop/stringsbyanna');
      expect(sellerIdFrom('kaufland.de', ['https://www.kaufland.de/shops/musikhaus-x/']), '/shops/musikhaus-x');
      // a display name, the marketplace's own page, another site, or two different sellers: unresolved
      expect(sellerIdFrom('ebay.de', ['eBay Deals Independent']), isNull);
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/#organization']), isNull);
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.shop/usr/x']), isNull);
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/usr/a', 'https://www.ebay.de/usr/b']), isNull);
      expect(sellerIdFrom('ebay.shop', ['https://www.ebay.shop/usr/a']), isNull);
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/itm/123']), isNull, reason: 'not the seller-URL form');
    });

    test('a check: the seller only from structured data; a name, a page link or two sellers stay the marketplace page; a lookalike is checked like any shop', () async {
      String page(String sellerJson) => '<script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Guitar",'
          '"offers":{"@type":"Offer","price":"500.00","priceCurrency":"EUR","seller":$sellerJson}}</script>';
      t.answers['https://www.ebay.de/itm/1'] = Canned(200, body: page('{"@type":"Organization","name":"eBay Deals Independent","url":"https://www.ebay.de/usr/deals-independent"}'));
      t.answers['https://www.ebay.de/itm/2'] = Canned(200, body: page('{"@type":"Organization","name":"Gitarren-Profi24"}'));
      t.answers['https://www.ebay.de/itm/3'] = Canned(200, body: '${page('{"@type":"Organization","name":"Saitenwelt"}')}<a href="/usr/saitenwelt">Saitenwelt</a>');
      t.answers['https://www.ebay.shop/itm/4'] = Canned(200, body: page('{"@type":"Organization","name":"Gitarren-Profi24","url":"https://www.ebay.shop/usr/x"}'));
      final core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now, trust: trust);
      final w = store.addWatch(Watch(title: 'Guitar', areaId: 1, seedUrls: ['https://www.ebay.de/itm/1', 'https://www.ebay.de/itm/2', 'https://www.ebay.de/itm/3', 'https://www.ebay.shop/itm/4']));
      await core.check(w.id);
      final keys = [for (final o in store.offers(w.id)) store.shop(o.shopId!)!.key];
      expect(keys, ['ebay.de|/usr/deals-independent', 'ebay.de', 'ebay.de', 'ebay.shop'], reason: 'a link in the HTML is no seller identity');
      expect(store.shopByKey('ebay.de|/usr/deals-independent')!.name, 'eBay Deals Independent');
      expect(store.shopByKey('ebay.de')!.name, '', reason: 'never named after a seller');
      final lookalike = {for (final s in store.signals(store.shopByKey('ebay.shop')!.id)) s.kind};
      expect(lookalike, containsAll(['rdap', 'impressum']), reason: 'all checks for a lookalike');
    });

    test('vendors from vendor lists link to their shop', () {
      final list = store.addVendorList('Guitars');
      final v = store.addVendor(list.id, Vendor(name: 'Thomann', domains: ['www.thomann.de', 'thomann.at']));
      final shop = store.shopByKey('thomann.de')!;
      expect(shop.name, 'Thomann');
      expect(store.vendorsOfShop(shop.id).single.id, v.id);
      store.updateVendor(v.copyWith(domains: ['gear4music.co.uk']));
      expect(store.vendorsOfShop(store.shopByKey('gear4music.co.uk')!.id).single.id, v.id);
      expect(store.vendorsOfShop(shop.id), isEmpty);
    });
  });

  group('RDAP', () {
    test('bootstrap: TLDs to https servers; the longest entry wins; none for unknown TLDs', () {
      final b = parseRdapBootstrap(fixture('rdap_bootstrap.json'));
      expect(b['com'], ['https://rdap.verisign.com/com/v1/']);
      expect(b['shop'], ['https://rdap.centralnic.com/shop/'], reason: 'http servers are left out');
      expect(rdapQueryUrl(b, 'oldshop.com'), '$verisign/oldshop.com');
      expect(rdapQueryUrl(b, 'gear4music.co.uk'), 'https://rdap.nominet.uk/uk/domain/gear4music.co.uk');
      expect(rdapQueryUrl(b, 'thomann.de'), isNull);
      expect(parseRdapBootstrap('not json'), isEmpty);
      expect(parseRdapBootstrap('{"services": 3}'), isEmpty);
    });

    test('the registration date from an RDAP answer', () {
      expect(parseRdapRegistration(fixture('rdap_old.json')), DateTime.utc(1998, 3, 11, 5));
      expect(parseRdapRegistration(fixture('rdap_young.json')), DateTime.utc(2026, 10, 20, 14, 22, 5));
      expect(parseRdapRegistration('{"events":[{"eventAction":"expiration","eventDate":"2027-01-01T00:00:00Z"}]}'), isNull);
      expect(parseRdapRegistration('{"events":[{"eventAction":"registration","eventDate":"soon"}]}'), isNull);
      expect(parseRdapRegistration('<html>'), isNull);
    });

    test('a young domain is a concern, an old one earns nothing; only the domain is sent; the bootstrap is cached', () async {
      final w = watch(area: 3); // America: no Impressum expected
      offer(w.id, 'https://www.newshop.com/p/1', 50000);
      offer(w.id, 'https://oldshop.com/p/1', 52000);
      await trust.afterCheck(w.id);
      final young = store.signals(store.shopByKey('newshop.com')!.id).firstWhere((s) => s.kind == 'rdap');
      expect([young.state, young.detail['registered'], young.detail['age_days'], young.source, young.confidence], ['concern', '2026-10-20', 25, 'rdap.verisign.com', 'high']);
      expect(young.expiresAt, now.add(const Duration(days: 7)));
      final old = store.signals(store.shopByKey('oldshop.com')!.id).firstWhere((s) => s.kind == 'rdap');
      expect(old.state, 'ok');
      expect(trustWeights['rdap']!['ok'], isNull, reason: 'an old domain gets no credit');
      final rdap = t.requests.where((r) => r.$1.host == 'rdap.verisign.com').toList();
      expect([for (final r in rdap) '${r.$1}'], ['$verisign/newshop.com', '$verisign/oldshop.com']);
      expect(rdap.every((r) => !r.$1.hasQuery && !r.$2.isLoopback), isTrue);
      expect(t.urls.where((u) => u == rdapBootstrapUrl).length, 1);
      // asked again before the week is over: the stored bootstrap
      await trust.refresh(store.shopByKey('newshop.com')!, force: true);
      expect(t.urls.where((u) => u == rdapBootstrapUrl).length, 1);
    });

    test('RDAP failing, no server, no date: unknown (retried after a day), never a concern', () async {
      t.answers['$verisign/oldshop.com'] = Canned(503);
      final w = watch(area: 3);
      offer(w.id, 'https://oldshop.com/p', 100);
      offer(w.id, 'https://thomann.de/p', 100);
      await trust.afterCheck(w.id);
      final s = store.signals(store.shopByKey('oldshop.com')!.id).firstWhere((s) => s.kind == 'rdap');
      expect([s.state, s.detail['reason']], ['unknown', 'http_status']);
      expect(s.expiresAt, now.add(const Duration(days: 1)));
      final de = store.signals(store.shopByKey('thomann.de')!.id).firstWhere((s) => s.kind == 'rdap');
      expect([de.state, de.detail['reason']], ['unknown', 'no_server']);
      final a = assessShop(store, store.shopByKey('oldshop.com')!.id, now: now)!;
      expect(a.unchecked, contains('Domain age: the registry could not be asked.'));
    });
  });

  group('Impressum', () {
    test('found on fixture pages in German and English; not on a shop page without one', () {
      final de = findImpressum(fixture('impressum_de.html'));
      expect([de.address, de.email, de.phone, de.complete], [true, true, true, true]);
      final en = findImpressum(fixture('imprint_en.html'));
      expect(en.complete, isTrue);
      expect(findImpressum(fixture('impressum_home_de.html')).complete, isFalse);
      expect(findImpressum(fixture('home_none.html')).complete, isFalse);
      // an address in a script is not an Impressum
      expect(findImpressum('<script>var a = "Musterweg 1, 12345 Nirgendwo, info@x.de"</script><p>Hallo</p>').complete, isFalse);
    });

    test('legal links: Impressum/imprint first, only on the shop’s own domain', () {
      final de = legalLinks(fixture('impressum_home_de.html'), Uri.parse('https://www.oldshop.com/'), 'oldshop.com');
      expect(de.map((u) => '$u'), ['https://www.oldshop.com/impressum']);
      final en = legalLinks(fixture('imprint_en.html'), Uri.parse('https://guitarhouse.com/'), 'guitarhouse.com');
      expect(en.map((u) => '$u'), ['https://guitarhouse.com/legal-notice', 'https://guitarhouse.com/contact-us']);
    });

    test('expected for DE/AT/CH domains and EU areas; looked for on the home page and its Impressum link', () async {
      expect(impressumExpected('thomann.de', {}), isTrue);
      expect(impressumExpected('shop.com', {'US'}), isFalse);
      expect(impressumExpected('shop.com', {'FR'}), isTrue);
      final w = watch(area: 2); // EU
      offer(w.id, 'https://oldshop.com/p', 100);
      offer(w.id, 'https://newshop.com/p', 100);
      offer(w.id, 'https://guitarhouse.com/p', 100);
      offer(w.id, 'https://spashop.com/p', 100);
      offer(w.id, 'https://closed.com/p', 100);
      await trust.afterCheck(w.id);
      String state(String d) {
        final s = store.signals(store.shopByKey(d)!.id).firstWhere((s) => s.kind == 'impressum');
        return '${s.state}:${s.detail['reason'] ?? s.detail['page']}';
      }

      expect(state('oldshop.com'), 'ok:https://oldshop.com/impressum');
      expect(state('newshop.com'), 'concern:https://newshop.com/');
      expect(state('guitarhouse.com'), 'ok:https://guitarhouse.com/');
      expect(state('spashop.com'), 'unknown:script_only');
      expect(state('closed.com'), 'unknown:robots_disallowed');
      // a home page that can't be read is no evidence of anything
      t.answers['https://oldshop.com/'] = Canned(500);
      await trust.refresh(store.shopByKey('oldshop.com')!, force: true);
      expect(state('oldshop.com'), 'unknown:http_status');
    });

    test('not expected for a US shop: not looked for at all', () async {
      final w = watch(area: 3);
      offer(w.id, 'https://newshop.com/p', 100);
      await trust.afterCheck(w.id);
      expect(t.urls, isNot(contains('https://newshop.com/')));
      expect(store.signals(store.shopByKey('newshop.com')!.id).firstWhere((s) => s.kind == 'impressum').state, 'not_expected');
    });
  });

  group('payment and price', () {
    ShopSignal pay(List<List<String>?> claims) => paymentSignal(1, [for (final c in claims) Offer(watchId: 1, url: 'https://a.de/', domain: 'a.de', paymentMethods: c)], now, const Duration(days: 7));

    test('only prepayment is a concern; other claims are described, no credit; nothing named is unknown', () {
      expect(pay([['bank_transfer']]).state, 'concern');
      expect(pay([['bank_transfer'], null]).state, 'concern');
      expect(pay([['bank_transfer', 'paypal']]).state, 'ok');
      expect(pay([['card']]).detail['methods'], ['card']);
      expect(pay([['cash_on_delivery']]).state, 'ok');
      expect(pay([null, []]).state, 'unknown');
      expect(trustWeights['payment'], {'concern': 20}, reason: 'claims earn no credit');
    });

    test('a price far below at least three matched peers is an outlier, flagged on the offer and the shop', () async {
      final w = watch(title: 'Yamaha CG182C');
      final cheap = offer(w.id, 'https://newshop.com/p', 40000);
      offer(w.id, 'https://a.de/p', 95000);
      offer(w.id, 'https://b.de/p', 99000);
      final mid = offer(w.id, 'https://c.de/p', 100000);
      offer(w.id, 'https://d.de/p', 20000, status: 'mismatch'); // another product: no peer
      offer(w.id, 'https://e.de/p', 10000, aggregate: true); // maybe another variant: no peer
      final all = store.offers(w.id);
      final r = priceOutlier(cheap, all)!;
      expect([r.outlier, r.median, r.peers], [true, 99000, 3]);
      expect(priceOutlier(mid, all)!.outlier, isFalse);
      expect(priceOutlier(cheap, all.where((o) => o.domain != 'a.de').toList()), isNull, reason: 'two peers are too few');
      expect(priceOutlier(offer(w.id, 'https://f.de/p', 60000), store.offers(w.id))!.outlier, isFalse, reason: '62 % of the median');
      await trust.refresh(store.shopByKey('newshop.com')!, network: false);
      final s = store.signals(store.shopByKey('newshop.com')!.id).firstWhere((s) => s.kind == 'price');
      expect([s.state, s.detail['watch'], s.detail['median'], s.detail['peers']], ['concern', 'Yamaha CG182C', 97000, 4]);
      expect(signalText(s), 'Yamaha CG182C: €400.00 is far below the other shops (median €970.00 of 4).');
    });
  });

  group('level', () {
    final shop = Shop(id: 1, key: 'newshop.com', domain: 'newshop.com');
    final day = DateTime(2026, 11, 15, 12);
    ShopSignal sig(String kind, String state, [Map<String, Object?> detail = const {}]) =>
        ShopSignal(shopId: 1, kind: kind, state: state, detail: detail, source: 'test', observedAt: DateTime(2026, 11, 15), expiresAt: DateTime(2026, 11, 22));

    test('too little coverage stays insufficient, whatever the points', () {
      final a = assess(shop, [sig('payment', 'concern', {'methods': ['bank_transfer']}), sig('rdap', 'unknown')], [], now: day);
      expect([a.level, a.points, a.coverage], [TrustLevel.insufficient, 20, 1]);
      expect(a.reasons.first.text, 'The shop’s pages name only prepayment by bank transfer.');
      expect(a.unchecked, containsAll(['Domain age: the registry could not be asked.', 'Impressum: not looked for yet.', 'Google Safe Browsing: off (no API key in Settings).']));
      expect(a.unchecked.last, 'Warning lists are not searched automatically: use the lookup links.');
    });

    test('review advised from 20 points; payment claims take nothing off; fewer is "few observed concerns"', () {
      final young = sig('rdap', 'concern', {'registered': '2026-10-20', 'age_days': 25});
      final noImpressum = sig('impressum', 'concern');
      expect(assess(shop, [young, noImpressum], [], now: day).level, TrustLevel.reviewAdvised);
      final withPaypal = assess(shop, [young, noImpressum, sig('payment', 'ok', {'methods': ['paypal']})], [], now: day);
      expect([withPaypal.level, withPaypal.points], [TrustLevel.reviewAdvised, 20], reason: 'a PayPal claim takes nothing off');
      final calm = assess(shop, [sig('rdap', 'ok', {'registered': '1998-03-11'}), sig('impressum', 'ok'), sig('tls', 'ok')], [], now: day);
      expect([calm.level, calm.points, calm.summary], [TrustLevel.fewConcerns, 0, 'Nothing that counts was found; that proves little.']);
      expect(calm.reasons.map((r) => r.points), everyElement(0));
      expect(calm.reasons.map((r) => r.kind), isNot(contains('tls')), reason: 'a valid certificate is not shown as evidence');
      final outlier = assess(shop, [sig('price', 'concern', {'watch': 'G', 'price': 1, 'median': 9, 'peers': 3, 'currency': 'EUR'}), sig('rdap', 'concern', {'registered': '2026-10-20', 'age_days': 25})], [], now: day);
      expect([outlier.level, outlier.points], [TrustLevel.reviewAdvised, 25]);
      expect(outlier.reasons.first.kind, 'price', reason: 'the biggest concern first');
      expect(outlier.summary, '2 concerns found: look at the evidence before you buy.');
      expect(assess(shop, [sig('tls', 'concern'), sig('rdap', 'concern'), sig('impressum', 'ok')], [], now: day).points, 25);
    });

    test('an attached warning makes it a source warning, in the source’s words; Safe Browsing is separate', () {
      final w = ShopWarning(shopId: 1, source: 'Watchlist Internet', url: 'https://www.watchlist-internet.at/x', date: DateTime(2026, 11, 2));
      final a = assess(shop, [sig('rdap', 'ok')], [w], now: day);
      expect(a.level, TrustLevel.sourceWarning);
      expect(a.summary, 'Watchlist Internet warns about this domain (2026-11-02).');
      expect(a.reasons.first.url, 'https://www.watchlist-internet.at/x');
      final p = assess(shop, [], [ShopWarning(shopId: 1, source: 'Trustpilot', date: DateTime(2026, 9, 30), kind: 'problems')], now: day);
      expect(p.summary, 'Trustpilot lists problem reports about this domain (2026-09-30).');
      final sb = assess(shop, [sig('safe_browsing', 'threat', {'threats': ['SOCIAL_ENGINEERING']}), sig('rdap', 'ok'), sig('impressum', 'ok')], [], safeBrowsingOn: true, now: day);
      expect(sb.level, TrustLevel.fewConcerns, reason: 'a security warning is shown apart, not as a level');
      expect(sb.security!.text, 'Google Safe Browsing lists this site as unsafe (phishing).');
    });

    test('wording: attributed, never "fake" or "criminal" as our own statement; levels in German', () {
      final all = [
        for (final kind in signalKinds)
          for (final state in signalStates) sig(kind, state, {'registered': '2026-10-20', 'age_days': 3, 'methods': ['paypal'], 'watch': 'G', 'price': 1, 'median': 2, 'peers': 3, 'threats': ['MALWARE']}),
      ];
      for (final s in all) {
        final a = assess(shop, [s], [], now: day);
        for (final text in [a.summary, ...a.reasons.map((r) => r.text), ...a.unchecked]) {
          expect(text.toLowerCase(), isNot(anyOf(contains('fake'), contains('criminal'), contains('scam'), contains('fraud'))), reason: text);
        }
      }
      configureLanguage('de');
      expect(TrustLevel.values.map((l) => l.label), ['Zu wenige Belege', 'Wenige beobachtete Bedenken', 'Prüfung empfohlen', 'Warnung einer Quelle']);
      configureLanguage('en');
    });
  });

  group('expiry and Safe Browsing', () {
    test('signals hold until they expire; then the next check finds them again', () async {
      final w = watch(area: 3);
      offer(w.id, 'https://oldshop.com/p', 100);
      await trust.afterCheck(w.id);
      final asked = t.urls.length;
      await trust.afterCheck(w.id);
      expect(t.urls.length, asked, reason: 'nothing expired: no requests');
      now = now.add(const Duration(days: 8));
      await trust.afterCheck(w.id);
      expect(t.urls.sublist(asked), [rdapBootstrapUrl, '$verisign/oldshop.com'], reason: 'the bootstrap is a week old too');
    });

    test('trust checks off: only payment and price (no network); a refresh asked for still looks', () async {
      options = const TrustOptions(enabled: false);
      final w = watch(area: 3);
      offer(w.id, 'https://oldshop.com/p', 100, payment: ['paypal']);
      await trust.afterCheck(w.id);
      expect(t.urls, isEmpty);
      expect(store.signals(store.shopByKey('oldshop.com')!.id).map((s) => s.kind), ['payment', 'price']);
      await trust.refresh(store.shopByKey('oldshop.com')!, force: true);
      expect(t.urls, contains('$verisign/oldshop.com'));
    });

    test('Safe Browsing only with a key: the URLs go to Google; a match is a security warning', () async {
      final w = watch(area: 3);
      offer(w.id, 'https://newshop.com/p/1', 100);
      await trust.afterCheck(w.id);
      expect(t.posts, isEmpty);
      options = const TrustOptions(safeBrowsingKey: 'k3y');
      final api = 'POST $safeBrowsingUrl?key=k3y';
      t.answers[api] = Canned(200, body: '{"matches":[{"threatType":"SOCIAL_ENGINEERING","platformType":"ANY_PLATFORM","threat":{"url":"https://newshop.com/"}}]}');
      await trust.refresh(store.shopByKey('newshop.com')!, force: true);
      final (uri, body) = t.posts.single;
      expect('$uri', '$safeBrowsingUrl?key=k3y');
      final entries = (jsonDecode(body)['threatInfo']['threatEntries'] as List).map((e) => e['url']);
      expect(entries, ['https://newshop.com/', 'https://newshop.com/p/1']);
      store.setMeta(safeBrowsingMeta, 'k3y');
      final a = assessShop(store, store.shopByKey('newshop.com')!.id, now: now)!;
      expect(a.security, isNotNull);
      t.answers[api] = Canned(400, body: '{"error":{"code":400}}');
      await trust.refresh(store.shopByKey('newshop.com')!, force: true);
      expect(store.signals(store.shopByKey('newshop.com')!.id).firstWhere((s) => s.kind == 'safe_browsing').state, 'unknown');
    });
  });

  group('Codex review of step 3, round 2', () {
    String page(String body) => '<html><body>$body</body></html>';
    String ld(String sellerJson) => '<script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Guitar",'
        '"offers":{"@type":"Offer","price":"500.00","priceCurrency":"EUR","seller":$sellerJson}}</script>';

    test('(a) seller links in the HTML (comments, descriptions, scripts) are never an identity; microdata itemid is', () async {
      t.answers['https://www.ebay.de/itm/1'] = Canned(200, body: page('${ld('{"@type":"Organization","name":"Mallory"}')}<!-- href="/usr/victim" --><div class="desc"><a href="/usr/victim">my friend</a></div><script>var u="/usr/victim"</script>'));
      t.answers['https://www.ebay.de/itm/2'] = Canned(200, body: page('<div itemscope itemtype="https://schema.org/Product"><span itemprop="name">Guitar</span>'
          '<div itemprop="offers" itemscope itemtype="https://schema.org/Offer"><meta itemprop="price" content="480.00"><meta itemprop="priceCurrency" content="EUR">'
          '<div itemprop="seller" itemscope itemtype="https://schema.org/Organization" itemid="https://www.ebay.de/str/saitenwelt"><span itemprop="name">Saitenwelt</span></div></div></div>'));
      final core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now);
      final w = store.addWatch(Watch(title: 'Guitar', areaId: 1, seedUrls: ['https://www.ebay.de/itm/1', 'https://www.ebay.de/itm/2']));
      await core.check(w.id);
      final offers = store.offers(w.id);
      expect([for (final o in offers) o.sellerId], ['', '/str/saitenwelt']);
      expect([for (final o in offers) store.shop(o.shopId!)!.key], ['ebay.de', 'ebay.de|/str/saitenwelt']);
      expect(store.shopByKey('ebay.de|/usr/victim'), isNull);
    });

    test('(b) conflicting structured seller ids stay unresolved, with no fallback', () async {
      t.answers['https://www.ebay.de/itm/3'] = Canned(200, body: page('${ld('{"@type":"Organization","@id":"https://www.ebay.de/usr/one","url":"https://www.ebay.de/usr/two"}')}<a href="/usr/three">three</a>'));
      final core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now);
      final w = store.addWatch(Watch(title: 'Guitar', areaId: 1, seedUrls: ['https://www.ebay.de/itm/3']));
      await core.check(w.id);
      expect([store.offers(w.id).single.sellerId, store.shop(store.offers(w.id).single.shopId!)!.key], ['', 'ebay.de']);
      expect(sellerIdFrom('ebay.de', ['https://www.ebay.de/usr/one', 'https://www.ebay.de/usr/two']), isNull);
    });

    test('(d) IDN: Unicode, punycode and mixed forms are one name, before the suffix list and in keys', () {
      expect(punycodeEncode('公司'), '55qx5d');
      expect(punycodeEncode('香港'), 'j6w193g');
      expect(punycodeEncode('bücher'), 'bcher-kva');
      expect(punycodeEncode('münchen'), 'mnchen-3ya');
      for (final host in ['alice.公司.香港', 'alice.公司.xn--j6w193g', 'alice.xn--55qx5d.香港', 'ALICE.XN--55QX5D.XN--J6W193G', 'www.alice.公司。香港']) {
        expect(registrableDomain(host), 'alice.xn--55qx5d.xn--j6w193g', reason: host);
      }
      expect(registrableDomain('bob.公司.xn--j6w193g'), 'bob.xn--55qx5d.xn--j6w193g', reason: 'Bob is not Alice');
      expect(publicSuffix('alice.公司.xn--j6w193g'), 'xn--55qx5d.xn--j6w193g');
      expect(registrableDomain('www.Bücher.de'), 'xn--bcher-kva.de');
      expect(registrableDomain(Uri.parse('https://www.bücher.de/p').host), 'xn--bcher-kva.de', reason: 'Uri percent-encodes the host');
      expect(shopKey(registrableDomain('www.bücher.de')), shopKey(registrableDomain('www.xn--bcher-kva.de')));
      expect([...pslRules, ...pslWildcards, ...pslExceptions].every((r) => r.runes.every((c) => c < 0x80)), isTrue, reason: 'rules only in ASCII form');
    });

  });

  group('Codex review of step 3', () {
    test('finding 4: expired signals don’t count; shown as older, not current', () {
      final shop = Shop(id: 1, key: 'newshop.com', domain: 'newshop.com');
      ShopSignal sig(String kind, String state, DateTime until) =>
          ShopSignal(shopId: 1, kind: kind, state: state, detail: const {'registered': '2026-10-20', 'age_days': 25}, source: 'test', observedAt: DateTime(2026, 10, 1), expiresAt: until);
      final signals = [sig('rdap', 'concern', DateTime(2026, 10, 8)), sig('impressum', 'concern', DateTime(2026, 10, 8)), sig('safe_browsing', 'threat', DateTime(2026, 10, 8))];
      final current = assess(shop, signals, [], now: DateTime(2026, 10, 2));
      expect([current.level, current.points, current.security != null], [TrustLevel.reviewAdvised, 20, true]);
      final later = assess(shop, signals, [], now: DateTime(2026, 11, 15));
      expect([later.level, later.points, later.coverage, later.security], [TrustLevel.insufficient, 0, 0, null]);
      expect(later.stale.map((r) => r.kind), ['rdap', 'impressum', 'safe_browsing']);
      expect(later.unchecked, contains('Domain age: what was found is older and no longer current.'));
      expect(later.reasons, isEmpty);
    });

    test('finding 6: peers are shops, one price each; three pages of one shop are one peer', () {
      final w = watch();
      final cheap = offer(w.id, 'https://newshop.com/p', 40000);
      for (final u in ['https://a.de/1', 'https://www.a.de/2', 'https://a.de/3']) {
        offer(w.id, u, 100000);
      }
      expect(priceOutlier(cheap, store.offers(w.id)), isNull, reason: 'one peer shop');
      offer(w.id, 'https://b.de/p', 95000);
      expect(priceOutlier(cheap, store.offers(w.id)), isNull, reason: 'two peer shops');
      offer(w.id, 'https://c.de/p', 99000);
      final r = priceOutlier(cheap, store.offers(w.id))!;
      expect([r.outlier, r.peers, r.median], [true, 3, 99000]);
    });

    test('finding 7: an Impressum behind a redirect to another site is not the shop’s', () async {
      final impressum = fixture('impressum_de.html');
      t.answers['https://moved.com/'] = Canned(301, headers: {'location': 'https://other-site.com/'});
      t.answers['https://www.moved.com/'] = Canned(301, headers: {'location': 'https://other-site.com/'});
      t.answers['https://other-site.com/'] = Canned(200, body: impressum);
      t.answers['https://linked.com/'] = Canned(200, body: fixture('impressum_home_de.html'));
      t.answers['https://linked.com/impressum'] = Canned(302, headers: {'location': 'https://other-site.com/'});
      final w = watch(area: 2);
      offer(w.id, 'https://moved.com/p', 100);
      offer(w.id, 'https://linked.com/p', 100);
      await trust.afterCheck(w.id);
      for (final d in ['moved.com', 'linked.com']) {
        final s = store.signals(store.shopByKey(d)!.id).firstWhere((s) => s.kind == 'impressum');
        expect([s.state, s.detail['reason']], ['unknown', 'redirect_refused'], reason: d);
      }
      expect(t.urls, isNot(contains('https://other-site.com/')), reason: 'never even requested');
    });

    test('finding 8: a legal page that could not be read makes it unknown, not a concern', () async {
      t.answers['https://half.com/robots.txt'] = Canned(200, body: 'User-agent: *\nDisallow: /impressum\n');
      t.answers['https://half.com/'] = Canned(200, body: '<p>${'Gitarren und Saiten im Angebot. ' * 12}</p><a href="/impressum">Impressum</a> <a href="/kontakt">Kontakt</a>');
      t.answers['https://half.com/kontakt'] = Canned(200, body: '<p>Schreib uns über das Formular.</p>');
      final w = watch(area: 2);
      offer(w.id, 'https://half.com/p', 100);
      await trust.afterCheck(w.id);
      final s = store.signals(store.shopByKey('half.com')!.id).firstWhere((s) => s.kind == 'impressum');
      expect([s.state, s.detail['reason'], s.detail['page']], ['unknown', 'robots_disallowed', 'https://half.com/impressum']);
    });

    test('finding 9: a certificate failing already at robots.txt is a TLS concern', () async {
      t.answers['https://badcert.com/robots.txt'] = (Map<String, String> _) => throw const HandshakeException('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate');
      final w = watch(area: 2);
      offer(w.id, 'https://badcert.com/p', 100);
      await trust.afterCheck(w.id);
      final s = {for (final x in store.signals(store.shopByKey('badcert.com')!.id)) x.kind: x};
      expect([s['tls']!.state, s['impressum']!.state, s['impressum']!.detail['reason']], ['concern', 'unknown', 'tls']);
      expect(assessShop(store, store.shopByKey('badcert.com')!.id, now: now)!.reasons.map((r) => r.kind), contains('tls'));
    });
  });

  group('migration and checks', () {
    test('schema 3 with data → 5: shops from offers and vendors, links set, data kept; a seller name is no identity', () {
      final old = PriceStore.memoryAt(3);
      addTearDown(old.close);
      final db = old.db;
      db.execute("INSERT INTO watches (title, area_id, created_at, updated_at) VALUES ('Guitar', 1, '2026-11-01T00:00:00.000Z', '2026-11-01T00:00:00.000Z')");
      db.execute("INSERT INTO offers (watch_id, url, domain, shop_name, price_minor, currency, status) VALUES (1, 'https://www.thomann.de/p', 'www.thomann.de', 'Thomann', 94900, 'EUR', 'ok')");
      db.execute("INSERT INTO offers (watch_id, url, domain, shop_name, seller, status) VALUES (1, 'https://www.ebay.de/itm/1', 'www.ebay.de', 'Gitarren-Profi24', 'Gitarren-Profi24', 'ok')");
      db.execute("INSERT INTO offers (watch_id, url, domain, shop_name, status) VALUES (1, 'https://shop.example.co.uk/p', 'shop.example.co.uk', 'shop.example.co.uk', 'error')");
      db.execute("INSERT INTO vendor_lists (name) VALUES ('Guitars')");
      db.execute("INSERT INTO vendors (list_id, name, domains) VALUES (1, 'Musik Produktiv', '[\"musik-produktiv.de\"]')");
      db.execute("INSERT INTO vendors (list_id, name, domains) VALUES (1, 'Thomann', '[\"thomann.de\"]')");
      db.execute("INSERT INTO samples (offer_id, watch_id, at, price_minor, currency) VALUES (1, 1, '2026-11-02T00:00:00.000Z', 94900, 'EUR')");
      old.migrate(upTo: 5);
      expect(db.userVersion, 5);
      expect(schemaVersion, greaterThanOrEqualTo(5));
      final keys = {for (final s in old.shops()) s.key: s.name};
      expect(keys, {'ebay.de': '', 'example.co.uk': '', 'musik-produktiv.de': 'Musik Produktiv', 'thomann.de': 'Thomann'});
      final offers = old.offers(1);
      expect([for (final o in offers) old.shop(o.shopId!)!.key], ['thomann.de', 'ebay.de', 'example.co.uk']);
      expect(old.vendorsOfShop(old.shopByKey('thomann.de')!.id).single.name, 'Thomann');
      expect(old.samples(1).single.priceMinor, 94900);
      expect(old.watchesOfShop(old.shopByKey('thomann.de')!.id), [(1, 'Guitar')]);
    });

    test('schema 4 → 5: evidence moves only where the old key, made again, is the new one; else kept unassigned', () {
      final old = PriceStore.memoryAt(4);
      addTearDown(old.close);
      final db = old.db;
      db.execute("INSERT INTO watches (title, area_id, created_at, updated_at) VALUES ('Guitar', 1, '2026-11-01T00:00:00.000Z', '2026-11-01T00:00:00.000Z')");
      const at = '2026-11-01T00:00:00.000Z';
      // what step 3 made: one shop for every tenant of duckdns.org (Alice's and Bob's notes and
      // warnings in one; Bob's offer is gone since), a seller by its name, a Unicode key
      for (final (id, key) in [(1, 'duckdns.org'), (2, 'ddns.net'), (3, 'ebay.de|gitarren-profi24'), (4, 'bücher.de'), (5, 'quiet.org')]) {
        db.execute("INSERT INTO shops (id, key, domain, seller, notes, created_at, updated_at) VALUES (?, ?, ?, ?, ?, '$at', '$at')", [id, key, key.split('|').first, id == 3 ? 'Gitarren-Profi24' : '', id == 5 ? '' : 'note $id']);
        if (id != 5) db.execute("INSERT INTO shop_warnings (shop_id, source, date, kind, added_at) VALUES (?, 'Watchlist Internet', '2026-11-02', 'fraud', '$at')", [id]);
        db.execute("INSERT INTO shop_signals (shop_id, kind, state, observed_at, expires_at) VALUES (?, 'rdap', 'concern', '$at', '2026-12-01T00:00:00.000Z')", [id]);
      }
      db.execute("INSERT INTO offers (watch_id, url, domain, status, shop_id) VALUES (1, 'https://alice.duckdns.org/p', 'alice.duckdns.org', 'ok', 1)");
      db.execute("INSERT INTO offers (watch_id, url, domain, status, shop_id) VALUES (1, 'https://bob.ddns.net/p', 'bob.ddns.net', 'ok', 2)");
      db.execute("INSERT INTO offers (watch_id, url, domain, status, shop_id) VALUES (1, 'https://eve.ddns.net/p', 'eve.ddns.net', 'ok', 2)");
      db.execute("INSERT INTO offers (watch_id, url, domain, seller, status, shop_id) VALUES (1, 'https://www.ebay.de/itm/1', 'www.ebay.de', 'Gitarren-Profi24', 'ok', 3)");
      db.execute("INSERT INTO offers (watch_id, url, domain, status, shop_id) VALUES (1, 'https://www.bücher.de/p', 'www.bücher.de', 'ok', 4)");
      old.migrate(upTo: 5);
      expect(db.userVersion, 5);
      Shop key(String k) => old.shopByKey(k)!;
      expect([for (final o in old.offers(1)) old.shop(o.shopId!)!.key], ['alice.duckdns.org', 'bob.ddns.net', 'eve.ddns.net', 'ebay.de', 'xn--bcher-kva.de']);
      // only one tenant is linked now, but the evidence may have been Bob's: never moved to Alice
      expect([key('alice.duckdns.org').notes, old.warnings(key('alice.duckdns.org').id)], ['', isEmpty]);
      final apart = old.shops().where((s) => s.unassigned).toList()..sort((a, b) => a.id.compareTo(b.id));
      expect([for (final s in apart) (s.key, s.notes, old.warnings(s.id).length)], [
        ('unassigned:1:duckdns.org', 'note 1', 1),
        ('unassigned:2:ddns.net', 'note 2', 1),
        ('unassigned:3:ebay.de|gitarren-profi24', 'note 3', 1),
      ]);
      expect(old.warnings(key('ebay.de').id), isEmpty, reason: 'a seller’s evidence never goes to the marketplace');
      // the old key made again is the new one: moved
      expect([key('xn--bcher-kva.de').notes, old.warnings(key('xn--bcher-kva.de').id).length], ['note 4', 1]);
      expect(old.shopByKey('bücher.de'), isNull);
      expect(old.shopByKey('quiet.org'), isNull, reason: 'nothing to keep');
      expect(old.db.select('SELECT COUNT(*) AS n FROM shop_signals').first['n'], 0, reason: 'found again for the new identities');
      // the user assigns or deletes them
      final alice = old.assignShopEvidence(apart[0].id, key('alice.duckdns.org').id);
      expect([alice.notes, old.warnings(alice.id).length, old.shop(apart[0].id)], ['note 1', 1, isNull]);
      old.deleteUnassignedShop(apart[1].id);
      expect(old.shop(apart[1].id), isNull);
      expect(() => old.deleteUnassignedShop(alice.id), throwsA(isA<StoreError>()), reason: 'only unassigned ones');
    });

    test('a check links its offers to shops and finds their payment and price evidence', () async {
      final core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => now, trust: trust);
      t.answers['https://shop.example/p/cg182c'] = Canned(200, body: fixture('jsonld_graph.html'));
      final w = store.addWatch(Watch(title: 'Guitar', areaId: 1, seedUrls: ['https://shop.example/p/cg182c']));
      final r = await core.check(w.id);
      expect(r.status, 'ok');
      final shop = store.shopByKey('shop.example')!;
      expect(shop.name, 'Musikhaus Beispiel');
      expect(store.offers(w.id).single.shopId, shop.id);
      final signals = {for (final s in store.signals(shop.id)) s.kind: s.state};
      expect(signals, {'impressum': 'unknown', 'payment': 'ok', 'price': 'unknown', 'rdap': 'unknown'});
    });

    test('the notification of a drop at a shop with "Review advised" says so', () {
      final shop = store.ensureShop('newshop.com');
      for (final s in [('rdap', 'concern'), ('impressum', 'concern')]) {
        store.putSignal(ShopSignal(shopId: shop.id, kind: s.$1, state: s.$2, observedAt: now, expiresAt: now.add(const Duration(days: 7))));
      }
      final a = assessShop(store, shop.id, now: now)!;
      final e = AlertEvent(watchId: 1, at: now, oldMinor: 28900, newMinor: 24900, currency: 'EUR', shop: 'New Shop');
      final one = notificationFor([NamedDrop(e, 'Yamaha CG182C', trust: a)])!;
      expect(one.summary, 'Yamaha CG182C now €249.00 (−14\u00a0%) at New Shop · Review advised');
      expect(one.body, 'Before: €289.00\nReview advised for this shop: look at its evidence before you buy.');
      store.addWarning(ShopWarning(shopId: shop.id, source: 'Watchlist Internet', date: DateTime(2026, 11, 2)));
      final warned = notificationFor([NamedDrop(e, 'Yamaha CG182C', trust: assessShop(store, shop.id, now: now))])!;
      expect(warned.body, 'Before: €289.00\nWatchlist Internet warns about this domain (2026-11-02).');
      final calm = notificationFor([NamedDrop(e, 'Yamaha CG182C', trust: assess(Shop(key: 'a.de', domain: 'a.de'), [], [], now: now))])!;
      expect(calm.summary, 'Yamaha CG182C now €249.00 (−14\u00a0%) at New Shop');
    });
  });

  group('cli', () {
    late Directory dir;
    late PricePaths paths;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('pw-trust-');
      paths = PricePaths(home: dir.path, config: '${dir.path}/config', state: '${dir.path}/state');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<Map<String, dynamic>> cli(List<String> args, {int code = 0}) async {
      final file = File('${dir.path}/out.json');
      final sink = file.openWrite();
      final exit = await runCli(args, paths: paths, fetcher: Fetcher(transport: t, resolver: fakeResolver(), gap: Duration.zero, clock: () => now), out: sink, clock: () => now);
      await sink.close();
      final text = file.readAsStringSync();
      expect(exit, code, reason: text);
      return jsonDecode(text) as Map<String, dynamic>;
    }

    test('shops list, show, note, warn, unwarn, refresh', () async {
      t.answers['https://www.newshop.com/p'] = Canned(200, body: fixture('jsonld_graph.html').replaceAll('"949.00"', '"399.00"').replaceAll(
        '["http://purl.org/goodrelations/v1#PayPal","http://purl.org/goodrelations/v1#VISA"]',
        '"http://purl.org/goodrelations/v1#ByBankTransferInAdvance"',
      ));
      await cli(['watches', 'add', '--title', 'Guitar', '--url', 'https://www.newshop.com/p', '--area', '2']);
      await cli(['check', '1']);
      final list = (await cli(['shops', 'list']))['shops'] as List;
      expect(list.single['key'], 'newshop.com');
      expect(list.single['watches'], [{'id': 1, 'title': 'Guitar'}]);
      final shown = (await cli(['shops', 'show', 'https://www.newshop.com/p']))['shop'] as Map;
      expect(shown['level'], 'review_advised', reason: '${shown['assessment']}');
      expect((shown['signals'] as List).map((s) => '${s['kind']}:${s['state']}'), containsAll(['rdap:concern', 'impressum:concern', 'payment:concern']));
      expect((shown['links'] as List).map((l) => l['id']), ['fakeshop_finder', 'watchlist_internet', 'web_search']);
      expect((shown['links'] as List).first['copy'], 'newshop.com');
      expect((shown['links'] as List)[1]['url'], 'https://www.watchlist-internet.at/?s=newshop.com');
      final noted = (await cli(['shops', 'note', 'newshop.com', 'Asked', 'for', 'an', 'invoice']))['shop'] as Map;
      expect(noted['notes'], 'Asked for an invoice');
      // finding 10: without text it is a usage error and the notes stay; an explicit '' clears
      await cli(['shops', 'note', 'newshop.com'], code: 2);
      expect(((await cli(['shops', 'show', 'newshop.com']))['shop'] as Map)['notes'], 'Asked for an invoice');
      expect(((await cli(['shops', 'note', 'newshop.com', '']))['shop'] as Map)['notes'], '');
      await cli(['shops', 'note', 'newshop.com', 'Asked', 'for', 'an', 'invoice']);
      expect(noted['level'], 'review_advised', reason: 'notes have no weight');
      final warned = await cli(['shops', 'warn', 'newshop.com', '--source', 'Watchlist Internet', '--url', 'https://www.watchlist-internet.at/fake-shops/newshop', '--kind', 'fake-shop', '--date', '2026-11-02']);
      expect(warned['shop']['level'], 'source_warning');
      expect(warned['shop']['summary'], 'Watchlist Internet warns about this domain (2026-11-02).');
      await cli(['shops', 'warn', 'newshop.com', '--source', 'X', '--kind', 'rumour'], code: 2);
      await cli(['shops', 'warn', 'newshop.com', '--url', 'https://x.example/'], code: 1);
      await cli(['shops', 'unwarn', '${warned['warning']['id']}']);
      final refreshed = (await cli(['shops', 'refresh', '1']))['shop'] as Map;
      expect(refreshed['level'], 'review_advised');
      await cli(['shops', 'show', 'nowhere.example'], code: 1);
      // round 2 (c): unassigned evidence from before the shop list was corrected
      final db = PriceStore.open(paths.database);
      for (final k in ['duckdns.org', 'ddns.net']) {
        db.db.execute("INSERT INTO shops (key, domain, notes, unassigned, created_at, updated_at) VALUES ('unassigned:0:$k', '$k', 'old $k', 1, '2026-11-01T00:00:00Z', '2026-11-01T00:00:00Z')");
      }
      final ids = [for (final k in ['duckdns.org', 'ddns.net']) db.shops().firstWhere((s) => s.unassigned && s.domain == k).id];
      db.close();
      expect(((await cli(['shops', 'list']))['shops'] as List).where((s) => s['unassigned'] == true).length, 2);
      final assigned = (await cli(['shops', 'assign', '${ids[0]}', 'newshop.com']))['shop'] as Map;
      expect(assigned['notes'], 'Asked for an invoice\nold duckdns.org');
      await cli(['shops', 'delete', '${ids[1]}']);
      await cli(['shops', 'delete', '${assigned['id']}'], code: 1);
      expect(((await cli(['shops', 'list']))['shops'] as List).where((s) => s['unassigned'] == true), isEmpty);
    });
  });
}
