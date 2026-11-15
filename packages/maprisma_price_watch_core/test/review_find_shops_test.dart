// Codex review of Find shops (docs/research/codex-review-find-shops.md): each test fails on b76d8d3.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/cli.dart';
import 'package:test/test.dart';

import 'find_shops_test.dart' show World, shops, product, gtin;
import 'support/fake_http.dart';

/// Answers from the fake shops, except [hang]: those requests never answer until aborted.
final class HangingTransport implements HttpTransport {
  HangingTransport(this.inner, this.hang);
  final FakeTransport inner;
  final bool Function(Uri uri) hang;
  final aborted = <String>[];
  final hung = <String>[];

  @override
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort}) {
    if (!hang(uri)) return inner.get(uri, address, headers, maxBytes: maxBytes, timeout: timeout, abort: abort);
    hung.add('$uri');
    final c = Completer<TransportResponse>();
    // like the real transport: an abort closes the connection
    abort?.then((_) {
      aborted.add('$uri');
      if (!c.isCompleted) c.completeError(const SocketException('closed'));
    });
    return c.future;
  }

  @override
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort}) =>
      inner.post(uri, address, headers, body, maxBytes: maxBytes, timeout: timeout, abort: abort);
}

void main() {
  group('1: a page may only lead to its own shop', () {
    test('a shop result that redirects to another domain is never read nor added', () async {
      final pages = shops()
        ..['https://www.a.example/search?q=4006381333931'] = Canned(200, body: '<a href="/p/cordoba-c9-crossover-moved">Cordoba C9 Crossover</a>')
        ..['https://www.a.example/p/cordoba-c9-crossover-moved'] = Canned(301, headers: {'location': 'https://evil.example/c9'})
        ..['https://evil.example/c9'] = Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '1.00'));
      final w = World(pages: pages);
      addTearDown(w.close);
      final r = await w.finder.findAndAdd(w.watch(gtin: gtin, model: 'C9 Crossover').id);
      expect(w.transport.urls.any((u) => u.contains('evil.example')), isFalse);
      expect(r.pages.any((p) => p.url.contains('cordoba-c9-crossover-moved')), isFalse);
      expect(r.shops.firstWhere((s) => s.domain == 'a.example').status, 'no_match');
    });

    test('an AI page in an "only" list may not redirect out of the list', () async {
      final pages = shops()
        ..['https://a.example/ai-c9'] = Canned(302, headers: {'location': 'https://h.example/c9'})
        ..['https://h.example/c9'] = Canned(200, body: product('Cordoba C9 Crossover', gtin: gtin, mpn: 'C9 Crossover', price: '1.00'));
      final answer = jsonEncode({
        'products': [
          {'title': 'Cordoba C9 Crossover', 'model': 'C9 Crossover', 'offers': [{'url': 'https://a.example/ai-c9'}]},
        ],
      });
      final w = World(pages: pages, web: true, answer: answer);
      addTearDown(w.close);
      final r = await w.finder.findAndAdd(w.watch(gtin: gtin, model: 'C9 Crossover').id);
      expect(r.aiPages, 1);
      expect(w.transport.urls.any((u) => u.contains('h.example')), isFalse);
      expect(r.pages.any((p) => p.source == 'ai'), isFalse);
    });

    test('readProductPage refuses an address its predicate refuses, a cached final one too', () async {
      final w = World(pages: shops()..['https://g.example/old'] = Canned(301, headers: {'location': 'https://g2.example/p'})..['https://g2.example/p'] = Canned(200, headers: {'etag': '"1"'}, body: product('X', mpn: 'C9 Crossover')));
      addTearDown(w.close);
      final area = w.store.area(1)!;
      final id = [Watch(title: 'x', areaId: 1, model: 'C9 Crossover')];
      final ok = await w.core.readProductPage('https://g.example/old', identities: id, area: area, fx: null);
      expect(ok.offer.status, 'ok');
      final refused = await w.core.readProductPage('https://g.example/old', identities: id, area: area, fx: null, allow: (u) => registrableDomain(u.host) == 'g.example');
      expect([refused.offer.status, refused.offer.error], ['blocked', 'redirect_refused']);
    });
  });

  group('2: one page per shop', () {
    test('two addresses of one shop, and a shop the watch already has, take no extra seller slots', () async {
      final pages = shops()
        ..['https://h.example/c9'] = Canned(200, body: product('Cordoba C9 Crossover', gtin: gtin, mpn: 'C9 Crossover', price: '850.00'))
        ..['https://www.h.example/c9-natural'] = Canned(200, body: product('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '860.00'));
      final answer = jsonEncode({
        'products': [
          {'title': 'Cordoba C9 Crossover', 'model': 'C9 Crossover', 'offers': [{'url': 'https://h.example/c9'}, {'url': 'https://www.h.example/c9-natural'}]},
        ],
      });
      final w = World(pages: pages, web: true, answer: answer);
      addTearDown(w.close);
      w.store.updateVendorList(w.list.id, mode: 'prefer');
      final watch = w.store.updateWatch(w.watch(gtin: gtin, model: 'C9 Crossover', sellers: 3).copyWith(seedUrls: ['https://g.example/older-page']));
      final r = await w.finder.findAndAdd(watch.id);
      expect(r.confirmed.map((p) => registrableDomain(Uri.parse(p.url).host)).toSet(), containsAll(['h.example', 'a.example', 'g.example']));
      final seeds = w.store.watch(watch.id)!.seedUrls;
      expect(seeds.length, 3);
      expect(seeds.map((u) => registrableDomain(Uri.parse(u).host)).toSet().length, 3, reason: '$seeds');
      expect(seeds.where((u) => u.contains('h.example')).single, 'https://h.example/c9');
      expect(seeds.where((u) => u.contains('g.example')).single, 'https://g.example/older-page');
    });

    test('pagesToAdd: marketplace sellers are shops of their own', () {
      FoundPage p(String url, {String seller = ''}) => FoundPage(url: url, domain: Uri.parse(url).host, status: 'confirmed', sellerId: seller);
      expect(pagesToAdd([p('https://www.ebay.de/itm/1', seller: 'a'), p('https://www.ebay.de/itm/2', seller: 'b'), p('https://www.ebay.de/itm/3', seller: 'a')]), ['https://www.ebay.de/itm/1', 'https://www.ebay.de/itm/2']);
      expect(pagesToAdd([p('https://s.example/x')], existing: ['https://www.s.example/y']), isEmpty);
    });
  });

  test('4: a watch changed during the search gets nothing from it', () async {
    late World w;
    late Watch watch;
    final pages = shops();
    final a = pages['https://www.a.example/search?q=4006381333931']! as Canned;
    pages['https://www.a.example/search?q=4006381333931'] = (Map<String, String> _) {
      // the user edits the watch while the shops are searched
      w.store.updateWatch(w.store.watch(watch.id)!.copyWith(model: 'C10'));
      return a;
    };
    w = World(pages: pages);
    addTearDown(w.close);
    watch = w.watch(gtin: gtin, model: 'C9 Crossover');
    final r = await w.finder.findAndAdd(watch.id);
    expect(r.confirmed, isNotEmpty);
    expect(r.status, 'stale');
    expect(w.store.watch(watch.id)!.seedUrls, isEmpty);
    expect(w.finder.lastResult(watch.id)!.status, 'stale');
    // a vendor list's mode counts too
    expect(w.finder.searchKey(watch) == w.finder.searchKey(watch), isTrue);
    final before = w.finder.searchKey(w.store.watch(watch.id)!);
    w.store.updateVendorList(w.list.id, mode: 'prefer');
    expect(w.finder.searchKey(w.store.watch(watch.id)!), isNot(before));
  });

  group('5: nothing runs past the cap or after Cancel', () {
    test('a search page that never answers is ended at the cap; robots.txt is not cached as unreachable', () async {
      late HangingTransport t;
      final w = World(wrap: (fake) => t = HangingTransport(fake, (u) => u.host == 'www.a.example' && u.path == '/search' || u.host == 'f.example' && u.path == '/robots.txt'));
      addTearDown(w.close);
      final watch = w.watch(gtin: gtin, model: 'C9 Crossover');
      final clock = Stopwatch()..start();
      final r = await w.finder.find(watch, cap: const Duration(milliseconds: 300));
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      expect(r.status, 'timeout');
      expect(t.hung, isNotEmpty);
      expect(t.aborted.toSet(), t.hung.toSet(), reason: 'every hanging request was ended');
      expect(r.shops.firstWhere((s) => s.domain == 'a.example').status, 'not_reached');
      expect(w.store.robotsRow('f.example'), isNull);
      expect(w.finder.job, isNull);
    });

    test('Cancel ends a running request at once', () async {
      late HangingTransport t;
      final w = World(wrap: (fake) => t = HangingTransport(fake, (u) => u.host == 'www.a.example' && u.path == '/search'));
      addTearDown(w.close);
      final watch = w.watch(gtin: gtin, model: 'C9 Crossover');
      final running = w.finder.find(watch);
      while (t.hung.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      w.finder.cancel();
      final r = await running.timeout(const Duration(seconds: 3));
      expect(r.status, 'cancelled');
      expect(t.aborted, t.hung);
    });

    test('the fetcher: a budget that is over starts nothing', () async {
      final fake = FakeTransport({'https://x.example/p': Canned(200, body: 'x')});
      final f = Fetcher(transport: fake, resolver: fakeResolver(), gap: Duration.zero);
      final b = FetchBudget(DateTime.now().subtract(const Duration(seconds: 1)));
      await expectLater(f.fetch('https://x.example/p', automated: false, budget: b), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'aborted')));
      expect(fake.urls, isEmpty);
      expect(Uint8List(0), isEmpty);
    });
  });

  test('6: vendors search-url --set without a value, or with --detect, is a usage error', () async {
    final w = World();
    addTearDown(w.close);
    final dir = Directory('${w.dir.path}/cli')..createSync();
    final paths = PricePaths(home: dir.path, config: '${dir.path}/config/maprisma-price-watch', state: '${dir.path}/state/maprisma-price-watch');
    Future<(int, Map<String, dynamic>)> run(List<String> argv) async {
      final out = File('${dir.path}/out.json');
      final sink = out.openWrite();
      final code = await runCli(argv, paths: paths, out: sink, fetcher: Fetcher(transport: w.transport, resolver: fakeResolver(), cache: MemoryFetchCache(), gap: Duration.zero), environment: {'HOME': w.dir.path, 'XDG_CONFIG_HOME': '${w.dir.path}/config'});
      await sink.close();
      return (code, jsonDecode(out.readAsStringSync()) as Map<String, dynamic>);
    }

    final (_, l) = await run(['vendors', 'add-list', '--name', 'L']);
    await run(['vendors', 'add', '${(l['vendor_list'] as Map)['id']}', '--name', 'G', '--domain', 'g.example']);
    await run(['vendors', 'search-url', 'g.example', '--set', 'https://g.example/find?ean={q}']);
    final (code, j) = await run(['vendors', 'search-url', 'g.example', '--set']);
    expect([code, j['error']], [2, 'usage']);
    final (both, _) = await run(['vendors', 'search-url', 'g.example', '--detect', '--set', 'https://g.example/s?q={q}']);
    expect(both, 2);
    final (_, shown) = await run(['vendors', 'search-url', 'g.example']);
    expect(((shown['search_url'] as Map)['vendors'] as List).single['search_url'], 'https://g.example/find?ean={q}');
    final (cleared, _) = await run(['vendors', 'search-url', 'g.example', '--set', '']);
    expect(cleared, 0);
  });
}
