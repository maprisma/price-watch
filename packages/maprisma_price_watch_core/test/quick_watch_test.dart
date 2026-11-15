// Quick watch (no network: fake shops and a fake helper): the input read locally (an address,
// an EAN with its check digit, a name, a wish), the parameters in the prompt's words in several
// languages, their precedence over the default set, "under N" as a target or a budget, a name
// becoming a Ready product (or choices), an address and an EAN watched at once with Undo, the
// pages' offers copied in as the first check without fetching them again, the chips, the CLI.
import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

const g1 = '4006381333931', g2 = '4006381333948';

String product(String name, {String gtin = '', String mpn = '', String price = '999.00', List<String>? payment, int? days, String availability = 'InStock'}) {
  final offer = {
    '@type': 'Offer',
    'price': price,
    'priceCurrency': 'EUR',
    'availability': 'https://schema.org/$availability',
    'acceptedPaymentMethod': ?payment,
    'shippingDetails': {
      '@type': 'OfferShippingDetails',
      'shippingRate': {'@type': 'MonetaryAmount', 'value': '0.00', 'currency': 'EUR'},
      'shippingDestination': [
        {'@type': 'DefinedRegion', 'addressCountry': 'DE'},
        {'@type': 'DefinedRegion', 'addressCountry': 'AT'},
      ],
      if (days != null)
        'deliveryTime': {
          '@type': 'ShippingDeliveryTime',
          'handlingTime': {'@type': 'QuantitativeValue', 'minValue': 0, 'maxValue': 1, 'unitCode': 'DAY'},
          'transitTime': {'@type': 'QuantitativeValue', 'minValue': 1, 'maxValue': days - 1, 'unitCode': 'DAY'},
        },
    },
  };
  final p = {'@context': 'https://schema.org', '@type': 'Product', 'name': name, if (gtin.isNotEmpty) 'gtin13': gtin, if (mpn.isNotEmpty) 'mpn': mpn, 'image': 'https://a.example/img.jpg', 'offers': offer};
  return '<html><head><script type="application/ld+json">${jsonEncode(p)}</script></head><body><h1>$name</h1></body></html>';
}

String itemList(List<String> urls) =>
    '<html><head><script type="application/ld+json">${jsonEncode({'@context': 'https://schema.org', '@type': 'ItemList', 'itemListElement': [for (final (i, u) in urls.indexed) {'@type': 'ListItem', 'position': i + 1, 'url': u}]})}</script></head><body></body></html>';

const paypal = ['http://purl.org/goodrelations/v1#PayPal'];

/// Three fake shops with their own search pages: a and b carry the Cordoba C9 Crossover (a with
/// its GTIN and PayPal), c (only with [variants]) another variant with another GTIN.
Map<String, Object> shops({bool variants = false}) => {
  ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
  'https://a.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://a.example/p/cordoba-c9-crossover-natural'])),
  'https://a.example/s?q=$g1': Canned(200, body: itemList(['https://a.example/p/cordoba-c9-crossover-natural'])),
  'https://a.example/p/cordoba-c9-crossover-natural': Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: g1, mpn: 'C9 Crossover', price: '899.00', payment: paypal, days: 2)),
  'https://b.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://b.example/p/cordoba-c9-crossover'])),
  'https://b.example/p/cordoba-c9-crossover': Canned(200, body: product('Cordoba C9 Crossover', mpn: 'C9 Crossover', price: '879.00', days: 5)),
  if (variants) 'https://c.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://c.example/p/cordoba-c9-crossover-cutaway'])),
  if (variants) 'https://c.example/p/cordoba-c9-crossover-cutaway': Canned(200, body: product('Cordoba C9 Crossover Cutaway', gtin: g2, mpn: 'C9 Crossover', price: '949.00')),
  // a product page pasted into the field (and its shop's search for more shops)
  'https://u.example/item/77': Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: g1, price: '920.00', payment: paypal)),
  'https://u.example/s?q=$g1': Canned(200, body: itemList(['https://u.example/item/77'])),
  // what the fake helper proposes for a wish
  'https://w.example/p/c40': Canned(200, body: product('Yamaha C40 II', gtin: '4006381333955', mpn: 'C40II', price: '149.00', days: 3)),
  'https://w.example/p/c10': Canned(200, body: product('Cordoba C10 Crossover', mpn: 'C10', price: '1049.00', days: 4)),
};

final wishAnswer = jsonEncode({
  'products': [
    {'title': 'Cordoba C10 Crossover', 'brand': 'Cordoba', 'model': 'C10', 'offers': [{'shop': 'W', 'url': 'https://w.example/p/c10'}]},
    {'title': 'Yamaha C40 II', 'brand': 'Yamaha', 'model': 'C40II', 'gtin': '4006381333955', 'offers': [{'shop': 'W', 'url': 'https://w.example/p/c40'}]},
  ],
});

final class World {
  World({bool web = false, bool variants = false, String? answer}) {
    dir = Directory.systemTemp.createTempSync('pw-quick-');
    store = PriceStore.memory();
    transport = FakeTransport(shops(variants: variants));
    final fetcher = Fetcher(transport: transport, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero, clock: () => now);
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
        asked.add((prompt, web));
        return answer ?? '{"products": []}';
      },
    );
    finder = ShopFinder(store: store, core: core, ai: search.pagesFor, clock: () => now);
    core.finder = finder;
    list = store.addVendorList('Quick shops', mode: 'only');
    for (final d in ['a.example', 'b.example', 'c.example', 'u.example']) {
      store.addVendor(list.id, Vendor(name: d[0].toUpperCase(), domains: [d], searchUrl: 'https://$d/s?q={q}'));
    }
    // the default set searches these shops; 30 days, daily, any delivery, any payment, any drop
    final set = store.defaultParamSet();
    store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: set.areaId, vendorListId: list.id));
    quick = QuickWatch(store: store, core: core, finder: finder, search: search, clock: () => now);
  }
  final asked = <(String, bool)>[];
  late final Directory dir;
  late final PriceStore store;
  late final FakeTransport transport;
  late final PriceWatchCore core;
  late final PriceSearch search;
  late final ShopFinder finder;
  late final QuickWatch quick;
  late final String shared;
  late final VendorList list;
  var now = DateTime(2026, 11, 15, 10);

  int fetched(String url) => transport.urls.where((u) => u == url).length;

  void close() {
    store.close();
    dir.deleteSync(recursive: true);
  }
}

void main() {
  final now = DateTime(2026, 11, 15, 10);

  group('what the input is', () {
    test('an address: https, fragment and tracking parameters dropped; http refused', () {
      final q = classifyPrompt('https://www.thomann.de/de/cordoba_c9.htm?utm_source=news&gclid=1&ref=x&colour=natur#reviews stündlich');
      expect(q.kind, QuickKind.url);
      expect(q.url, 'https://www.thomann.de/de/cordoba_c9.htm?colour=natur');
      expect(q.urlReject, isNull);
      expect(q.params.intervalMinutes, 60);
      final http = classifyPrompt('http://shop.example/p/1');
      expect([http.kind, http.urlReject], [QuickKind.url, 'not_https']);
      expect(classifyPrompt('https://192.168.1.2/p').urlReject, 'ip_address');
    });

    test('an EAN/GTIN only with a valid check digit (13, 8, with spaces); a wrong one is said so', () {
      expect([classifyPrompt(g1).kind, classifyPrompt(g1).gtin], [QuickKind.gtin, g1]);
      expect(classifyPrompt('4 006381 333931').gtin, g1);
      expect(classifyPrompt('96385074').kind, QuickKind.gtin);
      final bad = classifyPrompt('4006381333932');
      expect([bad.kind, bad.gtin, bad.badGtin], [QuickKind.name, '', '4006381333932']);
      expect(classifyPrompt('$g1 täglich').params.intervalMinutes, 1440);
    });

    test('a name (a model number, or two capitalised words) and its brand and model; a wish', () {
      final n = classifyPrompt('Cordoba C9 Crossover');
      expect([n.kind, n.brand, n.model, n.rest], [QuickKind.name, 'Cordoba', 'C9 Crossover', 'Cordoba C9 Crossover']);
      expect(classifyPrompt('Sony WH-1000XM5').model, 'WH-1000XM5');
      expect(classifyPrompt('Fender Stratocaster').kind, QuickKind.name);
      for (final wish in ['a good nylon guitar around 1000 €', 'nylon guitar', 'eine günstige Konzertgitarre unter 900 €', 'une bonne guitare classique', 'una chitarra economica', 'een goede gitaar', 'dobra gitara klasyczna']) {
        expect(classifyPrompt(wish).kind, QuickKind.wish, reason: wish);
      }
      expect(classifyPrompt('I am looking for the Cordoba C9').kind, QuickKind.name);
    });
  });

  group('parameters in the words', () {
    QuickParams p(String s, {bool specific = true}) => readQuickParams(s, specific: specific, now: now).$1;

    test('German: unter 900 €, innerhalb von 3 Tagen, mit PayPal, für zwei Wochen, in Österreich', () {
      final (q, rest) = readQuickParams('Cordoba C9 Crossover unter 900 € innerhalb von 3 Tagen mit PayPal für zwei Wochen in Österreich', specific: true, now: now);
      expect(rest, 'Cordoba C9 Crossover');
      expect(q.dropRule, const DropRule.below(90000));
      expect([q.maxDeliveryDays, q.paymentMethods, q.periodDays, q.country], [3, ['paypal'], 14, 'AT']);
    });

    test('English, French, Spanish, Italian, Portuguese, Dutch, Polish', () {
      final en = p('Yamaha C40 delivered within 2 days, notify me below 150 euros, for 3 weeks, hourly, in Austria');
      expect([en.maxDeliveryDays, en.dropRule, en.periodDays, en.intervalMinutes, en.country], [2, const DropRule.below(15000), 21, 60, 'AT']);
      final fr = p('Yamaha C40 livraison sous 5 jours avec PayPal pendant un mois');
      expect([fr.maxDeliveryDays, fr.paymentMethods, fr.periodDays], [5, ['paypal'], 30]);
      final es = p('Yamaha C40 entrega en 4 días con PayPal durante dos semanas en España');
      expect([es.maxDeliveryDays, es.paymentMethods, es.periodDays, es.country], [4, ['paypal'], 14, 'ES']);
      final it = p('Yamaha C40 consegna entro 3 giorni per due settimane in Italia ogni giorno');
      expect([it.maxDeliveryDays, it.periodDays, it.country, it.intervalMinutes], [3, 14, 'IT', 1440]);
      final pt = p('Yamaha C40 em até 3 dias com PayPal por duas semanas em Portugal');
      expect([pt.maxDeliveryDays, pt.paymentMethods, pt.periodDays, pt.country], [3, ['paypal'], 14, 'PT']);
      final nl = p('Yamaha C40 binnen 2 dagen met PayPal voor twee weken in Nederland');
      expect([nl.maxDeliveryDays, nl.periodDays, nl.country], [2, 14, 'NL']);
      final pl = p('Yamaha C40 w ciągu 3 dni przez dwa tygodnie w Polsce co 6 godzin');
      expect([pl.maxDeliveryDays, pl.periodDays, pl.country, pl.intervalMinutes], [3, 14, 'PL', 360]);
    });

    test('until a date, every N hours, payment words only as payments, percent alerts', () {
      final d = p('Fender Stratocaster bis 24.12. alle 6 Stunden per Kreditkarte oder Rechnung');
      expect([d.periodTo, d.intervalMinutes, d.paymentMethods], [DateTime(2026, 12, 24), 360, ['card', 'invoice']]);
      expect(p('Yamaha C40 until March 3').periodTo, DateTime(2027, 3, 3));
      expect(p('Yamaha C40 until 2026-12-01').periodTo, DateTime(2026, 12, 1));
      // a graphics card is no payment; "with card" is
      expect(p('Nvidia RTX 4070 graphics card').paymentMethods, isNull);
      expect(p('Nvidia RTX 4070 pay by card').paymentMethods, ['card']);
      expect(p('Yamaha C40 10 % billiger').dropRule, const DropRule.percent(10));
      expect(p('Yamaha C40 at least 15 % off').dropRule, const DropRule.percent(15));
      expect(p('Sony WH-1000XM5 benachrichtige mich, wenn es unter 300 € fällt').dropRule, const DropRule.below(30000));
      // "12 string" is no number of anything
      expect(p('Yamaha 12 string guitar').isEmpty, isTrue);
    });

    test('"under N": a target for a specific product, only a budget for a wish', () {
      expect(p('Cordoba C9 unter 1100 €').dropRule, const DropRule.below(110000));
      final wish = p('eine günstige Konzertgitarre unter 900 €', specific: false);
      expect([wish.dropRule, wish.underMinor], [null, 90000]);
      // an explicit alert on a wish is a target all the same
      expect(p('a nylon guitar under 900 €, alert me below 800 €', specific: false).dropRule, const DropRule.below(80000));
      // "around" is no target
      expect(p('Cordoba C9 um die 1000 €').dropRule, isNull);
    });

    test('precedence: fallback → the default set → the prompt; the set is copied', () {
      final set = ParamSet(id: 1, name: 'Mine', areaId: 1, periodDays: 7, intervalMinutes: 180, maxDeliveryDays: 5, paymentMethods: ['card'], sellerLimit: 4);
      final (w, made) = quickDraft(Watch(title: 'Yamaha C40', areaId: 1), set, p('Yamaha C40 mit PayPal stündlich'));
      expect([w.periodDays, w.intervalMinutes, w.maxDeliveryDays, w.paymentMethods, w.sellerLimit], [7, 60, 5, ['paypal'], 4]);
      expect(made, ['interval', 'payment']);
      // a watch's values are its own: a later change of the set doesn't reach it
      final changed = ParamSet(id: 1, name: 'Mine', areaId: 1, periodDays: 60);
      expect(w.periodDays, 7);
      expect(changed.periodDays, 60);
    });
  });

  group('a name', () {
    test('Find shops (no AI with web search off) → one Ready product; Watch copies the pages in as the first check', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover mit PayPal innerhalb von 3 Tagen');
      expect([r.status, r.view, r.aiReason], ['done', 'ready', 'off']);
      expect(w.asked, isEmpty, reason: 'web search off: the helper is not asked for a name');
      final c = r.ready!;
      expect([c.title, c.model, c.gtin], ['Cordoba C9 Crossover', 'C9 Crossover', g1]);
      expect([for (final p in c.confirmed) p.url], ['https://b.example/p/cordoba-c9-crossover', 'https://a.example/p/cordoba-c9-crossover-natural']);
      expect(r.made, ['delivery', 'payment']);
      expect(w.store.watches(), isEmpty, reason: 'nothing is made before the user says so');
      final before = w.fetched('https://a.example/p/cordoba-c9-crossover-natural') + w.fetched('https://b.example/p/cordoba-c9-crossover');
      final id = await w.quick.createWatch(r, c);
      expect(w.fetched('https://a.example/p/cordoba-c9-crossover-natural') + w.fetched('https://b.example/p/cordoba-c9-crossover'), before, reason: 'no second fetch');
      final watch = w.store.watch(id)!;
      expect([watch.title, watch.model, watch.maxDeliveryDays, watch.paymentMethods, watch.vendorListId], ['Cordoba C9 Crossover', 'C9 Crossover', 3, ['paypal'], w.list.id]);
      expect(watch.seedUrls, ['https://b.example/p/cordoba-c9-crossover', 'https://a.example/p/cordoba-c9-crossover-natural']);
      expect(watch.lastCheckAt, isNotNull);
      expect(w.store.samples(id).length, 2);
      // b doesn't name PayPal (unknown, flagged) and delivers in 5 days (> 3): a at €899 is the best
      expect(w.store.bestPrice(id)!.minor, 89900);
      expect(w.store.runs(watchId: id).single['trigger'], 'quick');
      // the shop search counts as the watch's: Find shops runs by itself again only a day later
      expect(w.finder.autoDue(watch.copyWith(seedUrls: const []), w.now), isFalse);
      // the chips: the prompt's first, removable (they differ from the set's)
      final chips = quickChips(watch, w.store.watchQuick(id));
      expect([for (final x in chips.take(2)) (x.field, x.fromPrompt, x.removable)], [('delivery', true, true), ('payment', true, true)]);
      expect(chips.skip(2).every((x) => !x.fromPrompt), isTrue);
    });

    test('the chips: × goes back to the set’s value and the newest check is judged again at once', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover innerhalb von 3 Tagen');
      final id = await w.quick.createWatch(r, r.ready!);
      expect(w.store.bestPrice(id)!.minor, 89900, reason: 'b delivers in 5 days');
      final requests = w.transport.requests.length;
      final back = w.quick.revert(id, 'delivery')!;
      expect(back.maxDeliveryDays, isNull);
      expect(w.store.bestPrice(id)!.minor, 87900, reason: 'b counts again');
      expect(w.transport.requests.length, requests, reason: 'without fetching');
      expect(quickChips(back, w.store.watchQuick(id)).any((c) => c.fromPrompt), isFalse);
      w.quick.setField(id, 'delivery', 3);
      expect(w.store.bestPrice(id)!.minor, 89900);
    });

    test('several variants (different GTINs) → choices, each its own watch', () async {
      final w = World(variants: true);
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover');
      expect(r.view, 'choices');
      expect([for (final c in r.candidates) c.gtin], unorderedEquals([g1, g2]));
      final cutaway = r.candidates.firstWhere((c) => c.gtin == g2);
      expect(cutaway.title, 'Cordoba C9 Crossover Cutaway');
      final id = await w.quick.createWatch(r, cutaway);
      expect(w.store.watch(id)!.seedUrls, ['https://c.example/p/cordoba-c9-crossover-cutaway']);
      expect(cutaway.watchId, id);
    });

    test('nothing confirmed: the product with possible matches; Watch anyway keeps looking', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C12 Natural');
      expect([r.view, r.ready!.best, r.ready!.confirmed], ['ready', null, isEmpty]);
      expect(r.browserLinks, isNotEmpty);
      final id = await w.quick.createWatch(r, r.ready!);
      expect(w.store.watch(id)!.seedUrls, isEmpty);
    });

    test('a wrong check digit is said so, nothing is searched', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('4006381333932');
      expect([r.status, r.message], ['failed', 'bad_gtin']);
      expect(w.transport.requests, isEmpty);
    });
  });

  group('an address, an EAN', () {
    test('an address: watched at once with the page’s offer, more shops in the background, no false drop, Undo', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('https://u.example/item/77?utm_source=x#top mit PayPal');
      expect([r.view, r.status], ['created', 'done']);
      final id = r.createdWatchId!;
      var watch = w.store.watch(id)!;
      expect([watch.title, watch.gtin, watch.paymentMethods, watch.seedUrls], ['Cordoba C9 Crossover Natural', g1, ['paypal'], ['https://u.example/item/77']]);
      expect(w.fetched('https://u.example/item/77'), 1);
      expect(w.store.bestPrice(id)!.minor, 92000);
      await w.quick.background[id];
      watch = w.store.watch(id)!;
      expect(watch.seedUrls, containsAll(['https://u.example/item/77', 'https://a.example/p/cordoba-c9-crossover-natural']));
      expect(w.fetched('https://u.example/item/77'), 1, reason: 'the first page is not read again');
      expect(w.store.bestPrice(id)!.minor, 89900);
      expect(w.store.alerts(watchId: id), isEmpty, reason: 'a cheaper shop found at once is no drop');
      w.quick.undo(id);
      expect(w.store.watch(id), isNull);
      expect(w.store.offers(id), isEmpty);
      expect(w.store.samples(id), isEmpty);
    });

    test('an EAN: watched at once, Find shops fills in the shops and the name', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run(g1);
      final id = r.createdWatchId!;
      expect(w.store.watch(id)!.title, 'EAN $g1');
      await w.quick.background[id];
      final watch = w.store.watch(id)!;
      expect(watch.title, 'Cordoba C9 Crossover Natural');
      expect(watch.seedUrls, contains('https://a.example/p/cordoba-c9-crossover-natural'));
      expect(w.store.bestPrice(id), isNotNull);
    });

    test('a country makes a single-country area (never a wider one); Undo takes it away again', () async {
      final w = World();
      addTearDown(w.close);
      expect(w.store.areas().any((a) => a.name == 'Austria'), isFalse);
      final r = await w.quick.run('$g1 in Österreich');
      final id = r.createdWatchId!;
      final area = w.store.area(w.store.watch(id)!.areaId)!;
      expect([area.name, area.countries, area.currency], ['Austria', ['AT'], 'EUR']);
      await w.quick.background[id];
      w.quick.undo(id);
      expect(w.store.areas().any((a) => a.name == 'Austria'), isFalse);
    });
  });

  group('a wish', () {
    test('ranked products from the AI (web search on), each with Watch; the list stays; a budget is no target', () async {
      final w = World(web: true, answer: wishAnswer);
      addTearDown(w.close);
      final r = await w.quick.run('eine gute Konzertgitarre unter 1100 €');
      expect([r.view, r.aiReason, r.suggestedTarget], ['wish', '', 110000]);
      expect(w.asked.single.$2, isTrue);
      expect([for (final c in r.candidates) c.title], ['Yamaha C40 II', 'Cordoba C10 Crossover']);
      final id = await w.quick.createWatch(r, r.candidates.first);
      expect(w.store.watch(id)!.dropRule, const DropRule.any(), reason: 'the budget is no target');
      expect(r.candidates.first.watchId, id);
      expect(w.store.searchSession(r.sessionId!)!.products.firstWhere((p) => p.title == 'Yamaha C40 II').watchId, id, reason: 'Ask AI’s list says Watching');
      // Set target ≤ N: the second one with the budget as its target
      final id2 = await w.quick.createWatch(r, r.candidates[1], targetMinor: r.suggestedTarget);
      expect(w.store.watch(id2)!.dropRule, const DropRule.below(110000));
      expect(w.store.watches().length, 2);
    });
  });

  test('CLI: watch "<prompt>" prints the Ready product and makes nothing; --yes makes it; --json', () async {
    final w = World();
    addTearDown(w.close);
    final dir = Directory('${w.dir.path}/cli')..createSync();
    final paths = PricePaths(home: dir.path, config: '${dir.path}/config/maprisma-price-watch', state: '${dir.path}/state/maprisma-price-watch');
    Future<(int, String)> run(List<String> argv) async {
      final out = File('${dir.path}/out.txt');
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
      return (code, out.readAsStringSync());
    }

    final (_, l) = await run(['vendors', 'add-list', '--name', 'Quick shops', '--mode', 'only']);
    final listId = ((jsonDecode(l) as Map)['vendor_list'] as Map)['id'] as int;
    for (final d in ['a.example', 'b.example']) {
      await run(['vendors', 'add', '$listId', '--name', d, '--domain', d]);
      await run(['vendors', 'search-url', d, '--set', 'https://$d/s?q={q}']);
    }
    await run(['params', 'edit', '1', '--vendor-list', '$listId']);
    final (code, text) = await run(['watch', 'Cordoba C9 Crossover unter 1100 € mit PayPal in Deutschland']);
    expect(code, 0, reason: text);
    expect(text, contains('Read as: a product\'s name: Cordoba C9 Crossover (brand Cordoba, model C9 Crossover)'));
    expect(text, contains('[pay with paypal ×]'));
    expect(text, contains('[alert below €1,100.00 ×]'));
    expect(text, contains('Ready: Cordoba C9 Crossover'));
    expect(text, matches(RegExp(r'Nothing was created\. Watch it: maprisma-price-watch-core watch --session \d+ --yes')));
    final (_, list0) = await run(['watches', 'list']);
    expect((jsonDecode(list0) as Map)['watches'], isEmpty);
    final (_, shown) = await run(['watch', 'Cordoba C9 Crossover mit PayPal', '--json']);
    final session = (jsonDecode(shown) as Map)['session'] as int;
    // the session's product is watched as it was shown: nothing is searched again
    int pages() => w.transport.urls.where((u) => u.contains('/s?q=') || u.contains('/p/')).length;
    final requests = pages();
    final (yesCode, yes) = await run(['watch', '--session', '$session', '--yes', '--json']);
    expect(yesCode, 0, reason: yes);
    expect(pages(), requests, reason: 'no new search, no second fetch (only the shops\' evidence is looked up)');
    final j = jsonDecode(yes) as Map;
    expect((j['watch'] as Map)['payment_methods'], ['paypal']);
    expect(((j['quick'] as Map)['candidates'] as List).first['shops'], 2);
    // an address is watched without --yes
    final (_, url) = await run(['watch', 'https://u.example/item/77', '--json']);
    expect(((jsonDecode(url) as Map)['quick'] as Map)['created_watch_id'], isNotNull);
  });

  group('Codex review of Quick watch', () {
    test('1: a watch id is never used again; Undo stops the work still running for it', () async {
      final w = World();
      addTearDown(w.close);
      final a = w.store.addWatch(Watch(title: 'A', areaId: 1));
      w.store.removeWatch(a.id);
      expect(w.store.addWatch(Watch(title: 'B', areaId: 1)).id, greaterThan(a.id));
      final r = await w.quick.run('https://u.example/item/77');
      final id = r.createdWatchId!;
      final job = w.finder.job;
      final running = w.quick.background[id];
      expect(job?.watchId, id, reason: 'Find shops runs in the background');
      w.quick.undo(id);
      expect(job!.cancelled, isTrue);
      await running;
      final next = await w.quick.run('https://u.example/item/77');
      expect(next.createdWatchId, greaterThan(id));
      await w.quick.background[next.createdWatchId];
      expect(w.store.offers(next.createdWatchId!).every((o) => o.watchId == next.createdWatchId), isTrue);
    });

    test('2: another destination chosen on the card: the pages are read again for it', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover in Österreich');
      expect([r.area.id, r.area.countries], [0, ['AT']]);
      r.setDraft('area', 1);
      final before = w.fetched('https://a.example/p/cordoba-c9-crossover-natural');
      final id = await w.quick.createWatch(r, r.ready!);
      expect(w.store.watch(id)!.areaId, 1);
      expect(w.fetched('https://a.example/p/cordoba-c9-crossover-natural'), before + 1, reason: 'read for Germany, not copied from Austria');
      expect(w.store.areas().any((a) => a.name == 'Austria'), isFalse, reason: 'no area made for a destination not taken');
    });

    test('3: a target keeps its currency (converted at the ECB rate); amounts without one are the area’s', () async {
      final w = World();
      addTearDown(w.close);
      final fx = (await w.core.rates())!;
      final usd = await w.quick.run('Sony WH-1000XM5 under \$300');
      expect(usd.draft.dropRule, DropRule.below(fx.convert(30000, 'USD', 'EUR')!));
      expect(usd.draft.dropRule.value, isNot(30000));
      final yen = await w.quick.run('Yamaha C40 unter 20000 in Japan');
      expect([yen.area.currency, yen.draft.dropRule], ['JPY', const DropRule.below(20000)]);
    });

    test('4: GTIN-less pages of a GTIN split stay possible; offers are checked against the final identity; a changed condition reads again', () async {
      final w = World(variants: true);
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover');
      final natural = r.candidates.firstWhere((c) => c.gtin == g1);
      expect([for (final p in natural.confirmed) p.url], ['https://a.example/p/cordoba-c9-crossover-natural']);
      expect(natural.possible.map((p) => (p.url, p.reason)), contains(('https://b.example/p/cordoba-c9-crossover', 'gtin_unknown')));
      final other = Offer(watchId: 0, url: 'x', domain: 'x', gtin: g2, title: 'Cordoba C9 Crossover Cutaway', status: 'ok');
      expect(offerFitsIdentity(other, Watch(title: 't', areaId: 1, gtin: g1, model: 'C9 Crossover')), isFalse);
      expect(offerFitsIdentity(other, Watch(title: 't', areaId: 1, gtin: g2, model: 'C9 Crossover')), isTrue);
      expect(offerFitsIdentity(Offer(watchId: 0, url: 'x', domain: 'x', title: 'Cordoba C5', status: 'ok'), Watch(title: 't', areaId: 1, gtin: g1, model: 'C9 Crossover')), isFalse);
      r.setDraft('condition', 'used');
      final before = w.fetched('https://a.example/p/cordoba-c9-crossover-natural');
      await w.quick.createWatch(r, natural);
      expect(w.fetched('https://a.example/p/cordoba-c9-crossover-natural'), before + 1, reason: 'read for the used condition');
    });

    test('5: capital letters never make a name; a known brand with a model name does', () {
      final k = classifyPrompt('Klassische Gitarre unter 900 €');
      expect([k.kind, k.params.dropRule, k.params.underMinor], [QuickKind.wish, null, 90000]);
      expect(classifyPrompt('Fender Stratocaster').kind, QuickKind.name);
      expect(classifyPrompt('Fender Stratocaster').brand, 'Fender');
      expect(classifyPrompt('Yamaha guitar').kind, QuickKind.wish);
    });

    test('6: request words are dropped before the identity; a model beats preference words', () {
      final s = classifyPrompt('a good Sony WH-1000XM5 under 300 €');
      expect([s.kind, s.brand, s.model, s.rest, s.params.dropRule], [QuickKind.name, 'Sony', 'WH-1000XM5', 'Sony WH-1000XM5', const DropRule.below(30000)]);
      for (final (text, brand, model) in [
        ('I am looking for the Cordoba C9', 'Cordoba', 'C9'),
        ('ich suche eine Cordoba C9 Crossover', 'Cordoba', 'C9 Crossover'),
        ('je cherche une Yamaha C40', 'Yamaha', 'C40'),
        ('estoy buscando una Yamaha C40', 'Yamaha', 'C40'),
        ('vorrei una Yamaha C40', 'Yamaha', 'C40'),
        ('ik ben op zoek naar een Yamaha C40', 'Yamaha', 'C40'),
        ('szukam Yamaha C40', 'Yamaha', 'C40'),
      ]) {
        final q = classifyPrompt(text);
        expect([q.kind, q.brand, q.model], [QuickKind.name, brand, model], reason: text);
      }
    });

    test('7: a destination only with its words, never an origin; two destinations: the user picks', () async {
      final made = classifyPrompt('Fender American Professional II made in Japan');
      expect([made.params.country, made.rest], [null, 'Fender American Professional II']);
      expect(classifyPrompt('guitar from Germany delivered in Austria').params.country, 'AT');
      expect(classifyPrompt('Yamaha C40 nach Österreich').params.country, 'AT');
      expect(classifyPrompt('Yamaha C40 Austria edition').params.country, isNull);
      final two = classifyPrompt('Yamaha C40 in Österreich oder in Deutschland');
      expect([two.params.country, two.params.countryChoices.toSet()], [null, {'AT', 'DE'}]);
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover in Österreich oder in Deutschland');
      expect([r.status, r.message, r.countryChoices.toSet()], ['ask', 'country_conflict', {'AT', 'DE'}]);
      expect(w.transport.requests, isEmpty, reason: 'nothing searched before the user picks');
      final picked = await w.quick.run('Cordoba C9 Crossover in Österreich oder in Deutschland', country: 'DE');
      expect([picked.status, picked.area.id], ['done', 1]);
    });

    test('8: the first shops of an address: "any drop" is the baseline, a target they meet alerts; the batch agrees', () async {
      final w = World();
      addTearDown(w.close);
      final any = await w.quick.run('https://u.example/item/77');
      await w.quick.background[any.createdWatchId];
      expect(w.store.alerts(watchId: any.createdWatchId), isEmpty);
      Map<String, Object?> lastRun(int id) => w.store.runs(watchId: id).first;
      expect(w.store.batch(lastRun(any.createdWatchId!)['batch_id'] as int)!.drops, 0);
      w.quick.undo(any.createdWatchId!);
      final target = await w.quick.run('https://u.example/item/77 unter 900 €');
      final id = target.createdWatchId!;
      expect(w.store.watch(id)!.dropRule, const DropRule.below(90000));
      await w.quick.background[id];
      expect(w.store.bestPrice(id)!.minor, 89900);
      final alerts = w.store.alerts(watchId: id);
      expect([alerts.length, alerts.single.newMinor], [1, 89900], reason: 'the target is met');
      expect(w.store.batch(lastRun(id)['batch_id'] as int)!.drops, 1);
    });

    test('9: a chip judges the check again from what its samples kept, not from later offers', () async {
      final w = World();
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover innerhalb von 3 Tagen');
      final id = await w.quick.createWatch(r, r.ready!);
      expect(w.store.bestPrice(id)!.minor, 89900, reason: 'b delivers in 5 days');
      // a later check that found no price changed b's offer, without samples of its own
      w.store.db.execute("UPDATE offers SET delivery_max_days = 2 WHERE watch_id = ? AND url LIKE 'https://b.example/%'", [id]);
      w.quick.setField(id, 'delivery', 4);
      expect(w.store.bestPrice(id)!.minor, 89900, reason: 'the sample said 5 days');
      w.quick.setField(id, 'delivery', null);
      expect(w.store.bestPrice(id)!.minor, 87900);
    });

    test('10: an area a prompt made goes when the last watch using it goes', () async {
      final w = World();
      addTearDown(w.close);
      final a = await w.quick.run('$g1 in Österreich');
      await w.quick.background[a.createdWatchId];
      final b = await w.quick.run('https://u.example/item/77 in Österreich');
      await w.quick.background[b.createdWatchId];
      final austria = w.store.watch(b.createdWatchId!)!.areaId;
      expect(w.store.watch(a.createdWatchId!)!.areaId, austria);
      w.quick.undo(a.createdWatchId!);
      expect(w.store.area(austria), isNotNull, reason: 'B still uses it');
      w.quick.undo(b.createdWatchId!);
      expect(w.store.area(austria), isNull);
      // one the user edited is theirs and stays
      final c = await w.quick.run('$g1 in Österreich');
      await w.quick.background[c.createdWatchId];
      final at = w.store.area(w.store.watch(c.createdWatchId!)!.areaId)!;
      w.store.updateArea(at.copyWith(name: 'Österreich'));
      w.store.removeWatch(c.createdWatchId!);
      expect(w.store.area(at.id), isNotNull);
    });

    test('notes: other schemes are refused as addresses; a kept session can be picked from without searching again', () async {
      expect([classifyPrompt('ftp://shop.example/p/1').urlReject, classifyPrompt('javascript:alert(1)').kind, classifyPrompt('javascript:alert(1)').urlReject], ['not_https', QuickKind.url, 'bad_url']);
      final w = World(variants: true);
      addTearDown(w.close);
      final r = await w.quick.run('Cordoba C9 Crossover mit PayPal');
      final session = w.quick.saveResult(r);
      final kept = w.quick.loadResult(session)!;
      expect([kept.view, kept.candidates.length, kept.made], [r.view, r.candidates.length, ['payment']]);
      expect(kept.candidates[1].confirmed.map((p) => p.url), r.candidates[1].confirmed.map((p) => p.url));
      final requests = w.transport.requests.length;
      final id = await w.quick.createWatch(kept, kept.candidates[1]);
      expect(w.transport.requests.length, requests);
      expect(w.store.watch(id)!.gtin, kept.candidates[1].gtin);
    });
  });
}
