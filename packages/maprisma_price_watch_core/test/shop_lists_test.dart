import 'dart:convert';
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';
import 'package:maprisma_price_watch_core/src/shop_lists.dart';
import 'package:test/test.dart';

void main() {
  test(
    'catalogue is per area, candidates wait for a successful test, use and schedule persist',
    () {
      final store = PriceStore.memory();
      addTearDown(store.close);
      final core = PriceWatchCore(
        store: store,
        fetcher: Fetcher(
          transport: FakeTransport({}),
          resolver: fakeResolver(),
        ),
      );
      final finder = ShopFinder(store: store, core: core);
      final watch = Watch(
        title: 'Sony WH-1000XM5',
        model: 'WH-1000XM5',
        areaId: 1,
      );
      expect(
        finder
            .plannedShops(watch, store.area(1)!)
            .any((x) => x.$1.domains.first == 'proshop.de'),
        isFalse,
      );
      final list = core.shopList(1);
      expect(list['schedule'], 'monthly');
      final shops = (list['shops'] as List).cast<Map<String, Object?>>();
      expect(
        shops.any(
          (s) =>
              s['domain'] == 'proshop.de' &&
              s['source'] == 'candidate' &&
              s['searched'] == false,
        ),
        isTrue,
      );
      expect(
        shops.any((s) => s['domain'] == 'thomann.de' && s['searched'] == true),
        isTrue,
      );
      expect(shops.any((s) => s['domain'] == 'yodobashi.com'), isFalse);
      store.db.execute(
        'INSERT INTO shop_status(domain,status,checked_at) VALUES(?,?,?)',
        ['proshop.de', 'works', '2026-11-16T10:00:00Z'],
      );
      expect(
        ((core.shopList(1)['shops'] as List)
            .cast<Map<String, Object?>>()
            .firstWhere((s) => s['domain'] == 'proshop.de'))['searched'],
        isTrue,
      );
      expect(
        finder
            .plannedShops(watch, store.area(1)!)
            .any((x) => x.$1.domains.first == 'proshop.de'),
        isTrue,
      );
      core.setShopUse(1, 'proshop.de', 'off');
      expect(
        finder
            .plannedShops(watch, store.area(1)!)
            .any((x) => x.$1.domains.first == 'proshop.de'),
        isFalse,
      );
      expect(
        ((core.shopList(1)['shops'] as List)
            .cast<Map<String, Object?>>()
            .firstWhere((s) => s['domain'] == 'proshop.de'))['searched'],
        isFalse,
      );
      expect(
        ((core.shopList(2)['shops'] as List)
            .cast<Map<String, Object?>>()
            .firstWhere((s) => s['domain'] == 'proshop.de'))['searched'],
        isTrue,
      );
      core.setShopSchedule(1, 'off');
      expect(core.shopList(1)['schedule'], 'off');
      expect(
        () => core.setShopUse(1, 'missing.example', 'off'),
        throwsA(isA<StoreError>()),
      );
    },
  );

  test(
    'the appended migration keeps area controls and area removal cascades uses',
    () {
      final store = PriceStore.memoryAt(schemaVersion - 1)..migrate();
      addTearDown(store.close);
      final core = PriceWatchCore(
        store: store,
        fetcher: Fetcher(
          transport: FakeTransport({}),
          resolver: fakeResolver(),
        ),
      );
      core.setShopUse(1, 'thomann.de', 'off');
      expect(
        store.db
            .select('SELECT use FROM area_shops WHERE area_id=1')
            .single['use'],
        'off',
      );
      store.removeArea(1);
      expect(
        store.db.select('SELECT * FROM area_shops WHERE area_id=1'),
        isEmpty,
      );
    },
  );

  test(
    'fake fetcher tests a priced product, cancel keeps partial rows and own lock reports busy',
    () async {
      final dir = Directory.systemTemp.createTempSync('shop-list-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = PriceStore.open('${dir.path}/watch.db');
      addTearDown(store.close);
      final product =
          '<script type="application/ld+json">${jsonEncode({
            '@type': 'Product',
            'name': 'Sony WH-1000XM5',
            'mpn': 'WH-1000XM5',
            'offers': {'@type': 'Offer', 'price': '99', 'priceCurrency': 'EUR'},
          })}</script>';
      final transport = FakeTransport({
        'https://www.thomann.de/robots.txt': Canned(
          200,
          body: 'User-agent: *\nDisallow: /de/search.html\n',
        ),
        'https://www.mediamarkt.de/de/search.html?query=WH-1000XM5': Canned(
          403,
        ),
        'https://www.proshop.de/?s=WH-1000XM5': Canned(
          200,
          body: '<a href="/p/sony-wh-1000xm5">Sony WH-1000XM5</a>',
        ),
        'https://www.proshop.de/p/sony-wh-1000xm5': Canned(200, body: product),
      });
      final clock = () => DateTime.utc(2026, 11, 16, 10);
      final core = PriceWatchCore(
        store: store,
        fetcher: Fetcher(
          transport: transport,
          resolver: fakeResolver(),
          gap: Duration.zero,
          clock: clock,
        ),
        lockPath: '${dir.path}/runner.lock',
        clock: clock,
      );
      final held = RunnerLock.tryAcquire('${dir.path}/refresh.lock')!;
      expect((await core.refreshShops(1))['status'], 'busy');
      held.release();
      final cancel = ShopRefreshCancel();
      final first = await core.refreshShops(
        1,
        cancel: cancel,
        progress: (done, total, name) {
          if (done >= 1) cancel.cancel();
        },
      );
      expect(first['status'], 'cancelled');
      expect(core.shopList(1)['refreshed_at'], isNull);
      final second = await core.refreshShops(1);
      expect(second['status'], 'ok');
      expect(core.shopList(1)['refreshed_at'], isNotNull);
      final candidate = (core.shopList(1)['shops'] as List)
          .cast<Map<String, Object?>>()
          .firstWhere((s) => s['domain'] == 'proshop.de');
      expect(candidate['status'], 'works');
      expect(candidate['searched'], isTrue);
      final listed = (core.shopList(1)['shops'] as List)
          .cast<Map<String, Object?>>();
      expect(
        listed.firstWhere((s) => s['domain'] == 'thomann.de')['status'],
        'robots',
      );
      expect(
        listed.firstWhere((s) => s['domain'] == 'mediamarkt.de')['status'],
        'blocked',
      );
      expect(transport.urls.where((u) => u.contains('amazon.de')), isEmpty);
      core.setShopSchedule(1, 'off');
      for (final a in store.areas().skip(1)) core.setShopSchedule(a.id, 'off');
      expect(await core.refreshDue(), isEmpty);
      expect(
        transport.urls,
        contains('https://www.proshop.de/p/sony-wh-1000xm5'),
      );
    },
  );
}
