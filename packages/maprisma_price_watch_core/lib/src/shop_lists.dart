/// Per-area catalogue, shared domain tests, and bounded refreshes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'candidate_shops.g.dart';
import 'domains.dart';
import 'extractor.dart';
import 'fetcher.dart';
import 'models.dart';
import 'runner_lock.dart';
import 'service.dart';
import 'shop_finder.dart';
import 'shop_search.dart';
import 'store.dart';
import 'starter_shops.g.dart';

final class CatalogShop {
  CatalogShop(
    this.name,
    this.domain,
    this.domains,
    this.countries,
    this.searchUrl,
    this.sampleTitle,
    this.sampleModel,
    this.linkOnly,
    this.source,
  );
  final String name, domain, searchUrl, sampleTitle, sampleModel, source;
  final List<String> domains, countries;
  final bool linkOnly;

  bool serves(Area area) => countries.any(
    (c) => c == 'EU'
        ? area.countries.any(euCountries.contains)
        : area.countries.contains(c),
  );
}

List<CatalogShop> catalogShops(Area area) {
  final seen = <String>{};
  final out = <CatalogShop>[];
  for (final (source, raw) in [
    ('starter', starterShopsJson),
    ('candidate', candidateShopsJson),
  ]) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    for (final item in data['shops'] as List) {
      final j = item as Map<String, dynamic>;
      final domains = (j['domains'] as List).cast<String>();
      final domain = registrableDomain(domains.first);
      final sample = j['sample'] as Map<String, dynamic>? ?? const {};
      final shop = CatalogShop(
        j['name'] as String,
        domain,
        domains,
        (j['countries'] as List).cast<String>(),
        j['search_url'] as String? ?? '',
        sample['title'] as String? ?? 'Sony WH-1000XM5',
        sample['model'] as String? ?? 'WH-1000XM5',
        j['link_only'] == true,
        source,
      );
      if (shop.serves(area) && seen.add(domain)) out.add(shop);
    }
  }
  return out;
}

final class ShopRefreshCancel {
  bool _cancelled = false;
  FetchBudget? _budget;
  bool get cancelled => _cancelled;
  void cancel() {
    _cancelled = true;
    _budget?.cancel();
  }
}

final class ShopListService {
  ShopListService(this.core, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final PriceWatchCore core;
  final DateTime Function() clock;
  PriceStore get store => core.store;

  Area _area(int id) =>
      store.area(id) ?? (throw StoreError('not_found', 'area $id'));
  String _now() => clock().toUtc().toIso8601String();
  String get lockPath {
    final path = core.lockPath;
    if (path != null) return '${File(path).parent.path}/refresh.lock';
    final row = store.db.select('PRAGMA database_list').first;
    final file = row['file'] as String? ?? '';
    return file.isEmpty
        ? '${Directory.systemTemp.path}/maprisma-refresh-${identityHashCode(store.db)}.lock'
        : '${File(file).parent.path}/refresh.lock';
  }

  /// [draft]: an area Quick watch has not made yet (id 0): the shared domain statuses with the
  /// default schedule and no shop switched off.
  Map<String, Object?> shopList(int areaId, {Area? draft}) {
    final saved = store.area(areaId);
    final area = saved ?? draft ?? _area(areaId);
    final meta = saved == null
        ? null
        : store.db.select(
            'SELECT shop_schedule,shops_refreshed_at FROM areas WHERE id=?',
            [areaId],
          ).first;
    final schedule = meta?['shop_schedule'] as String? ?? 'monthly';
    final refreshed = meta?['shops_refreshed_at'] as String?;
    final days = schedule == 'weekly'
        ? 7
        : schedule == 'monthly'
        ? 30
        : null;
    final next = days == null || refreshed == null
        ? null
        : DateTime.parse(
            refreshed,
          ).add(Duration(days: days)).toUtc().toIso8601String();
    final rows = {
      for (final r in store.db.select('SELECT * FROM shop_status'))
        r['domain'] as String: r,
    };
    final uses = {
      for (final r in store.db.select(
        'SELECT domain,use FROM area_shops WHERE area_id=?',
        [areaId],
      ))
        r['domain'] as String: r['use'] as String,
    };
    final shops = <Map<String, Object?>>[];
    for (final s in catalogShops(area)) {
      final row = rows[s.domain];
      final status = s.linkOnly
          ? 'link_only'
          : row?['status'] as String? ?? 'unchecked';
      final use = uses[s.domain] ?? 'auto';
      final searched =
          use == 'auto' &&
          !s.linkOnly &&
          (s.source == 'candidate'
              ? status == 'works'
              : !const {
                  'blocked',
                  'robots',
                  'no_search_page',
                  'link_only',
                }.contains(status));
      shops.add({
        'name': s.name,
        'domain': s.domain,
        'source': s.source,
        'status': status,
        'reason': row?['reason'],
        'template': row?['template'],
        'checked_at': row?['checked_at'],
        'use': use,
        'searched': searched,
        'link_only': s.linkOnly,
      });
    }
    int rank(Map<String, Object?> s) =>
        s['searched'] == true ? (s['status'] == 'works' ? 0 : 2) : 4;
    shops.sort((a, b) {
      final n = rank(a).compareTo(rank(b));
      return n != 0
          ? n
          : (a['source'] == 'starter' ? 0 : 1).compareTo(
              b['source'] == 'starter' ? 0 : 1,
            );
    });
    return {
      'area_id': areaId,
      'schedule': schedule,
      'refreshed_at': refreshed,
      'next_at': next,
      'refreshing':
          RunnerLock.holder(lockPath) != null && _refreshingArea() == areaId,
      'shops': shops,
    };
  }

  int? _refreshingArea() {
    try {
      return (jsonDecode(File('$lockPath.json').readAsStringSync())
              as Map)['area_id']
          as int?;
    } on Object {
      return null;
    }
  }

  void setShopSchedule(int areaId, String schedule) {
    _area(areaId);
    if (!const {'off', 'weekly', 'monthly'}.contains(schedule))
      throw StoreError('invalid', 'shop schedule');
    store.db.execute('UPDATE areas SET shop_schedule=? WHERE id=?', [
      schedule,
      areaId,
    ]);
  }

  void setShopUse(int areaId, String domain, String use) {
    final shops = catalogShops(_area(areaId));
    if (!const {'auto', 'off'}.contains(use))
      throw StoreError('invalid', 'shop use');
    if (!shops.any((s) => s.domain == domain))
      throw StoreError('not_found', 'shop $domain');
    store.db.execute(
      'INSERT INTO area_shops(area_id,domain,use) VALUES(?,?,?) ON CONFLICT(area_id,domain) DO UPDATE SET use=excluded.use',
      [areaId, domain, use],
    );
  }

  Future<({String status, String? reason, String? template})> _test(
    CatalogShop shop,
    FetchBudget budget,
  ) async {
    if (shop.linkOnly)
      return (status: 'link_only', reason: null, template: null);
    final domain = shop.domain;
    final allow = (Uri u) => registrableDomain(u.host) == domain;
    var template = cleanSearchTemplate(shop.searchUrl, domain: domain);
    if (template == null) {
      final detected =
          await (core.finder ?? ShopFinder(store: store, core: core))
              .detectTemplate(domain, budget: budget);
      template = detected.template;
      if (template == null) {
        if (detected.error.isNotEmpty) throw FetchError(detected.error);
        return (status: 'no_search_page', reason: null, template: null);
      }
    }
    final sample = Watch(
      title: shop.sampleTitle,
      model: shop.sampleModel,
      areaId: 1,
    );
    final address = searchPageUrl(
      template,
      shop.sampleModel.isEmpty ? shop.sampleTitle : shop.sampleModel,
    );
    final result = await core.fetcher.fetch(
      address,
      allow: allow,
      budget: budget,
      useCache: false,
    );
    final links = resultIsProduct(result.text, result.url, sample)
        ? <String>['${result.url}']
        : resultLinks(result.text, result.url, sample, cap: 2);
    for (final link in links.take(2)) {
      final page = await core.fetcher.fetch(
        link,
        allow: allow,
        budget: budget,
        useCache: false,
      );
      if (extractProducts(page.text, base: page.url).found)
        return (status: 'works', reason: null, template: template);
    }
    return (status: 'no_results', reason: null, template: template);
  }

  String _classify(FetchError e) {
    if (e.code == 'robots_disallowed') return 'robots';
    if (e.code == 'redirect_refused' ||
        e.code == 'redirect_not_https' ||
        (e.code == 'http_status' &&
            const {400, 401, 403, 405, 429}.contains(e.status)))
      return 'blocked';
    return 'error';
  }

  Future<Map<String, Object?>> refreshShops(
    int areaId, {
    void Function(int done, int total, String name)? progress,
    ShopRefreshCancel? cancel,
  }) async {
    final area = _area(areaId);
    final result = <String, Object?>{
      'area_id': areaId,
      'status': 'ok',
      'at': _now(),
      'checked': 0,
      'works': 0,
      'shops': <Map<String, Object?>>[],
    };
    final lock = RunnerLock.tryAcquire(lockPath);
    if (lock == null) return result..['status'] = 'busy';
    final marker = File('$lockPath.json');
    final budget = FetchBudget(
      clock().add(const Duration(minutes: 20)),
      clock: clock,
    );
    cancel?._budget = budget;
    try {
      marker.writeAsStringSync(jsonEncode({'area_id': areaId, 'pid': pid}));
      final checkedAt = {
        for (final r in store.db.select(
          'SELECT domain,checked_at FROM shop_status',
        ))
          r['domain'] as String: r['checked_at'] as String,
      };
      final shops = catalogShops(area);
      final order = {for (final (i, s) in shops.indexed) s.domain: i};
      shops.sort((a, b) {
        final n = (checkedAt[a.domain] ?? '').compareTo(
          checkedAt[b.domain] ?? '',
        );
        return n != 0 ? n : order[a.domain]!.compareTo(order[b.domain]!);
      });
      final out = result['shops'] as List<Map<String, Object?>>;
      var cursor = 0;
      var done = 0;
      Future<void> worker() async {
        while (cursor < shops.length &&
            cancel?.cancelled != true &&
            !budget.isOver) {
          final shop = shops[cursor++];
          progress?.call(done, shops.length, shop.name);
          String status;
          String? reason, template;
          try {
            final tested = await _test(shop, budget);
            status = tested.status;
            reason = tested.reason;
            template = tested.template;
          } on FetchError catch (e) {
            if (e.code == 'aborted' && budget.isOver) break;
            status = _classify(e);
            reason = e.message.length > 200
                ? e.message.substring(0, 200)
                : e.message;
          } on Object catch (e) {
            status = 'error';
            reason = '$e'.length > 200 ? '$e'.substring(0, 200) : '$e';
          }
          store.db.execute(
            'INSERT INTO shop_status(domain,status,reason,template,checked_at) VALUES(?,?,?,?,?) '
            'ON CONFLICT(domain) DO UPDATE SET status=excluded.status,reason=excluded.reason,template=COALESCE(excluded.template,shop_status.template),checked_at=excluded.checked_at',
            [shop.domain, status, reason, template, _now()],
          );
          done++;
          result['checked'] = done;
          if (status == 'works') result['works'] = (result['works'] as int) + 1;
          out.add({'domain': shop.domain, 'status': status, 'reason': reason});
          progress?.call(done, shops.length, '');
        }
      }

      await Future.wait([for (var i = 0; i < 4; i++) worker()]);
      result['status'] = cancel?.cancelled == true
          ? 'cancelled'
          : budget.isOver
          ? 'partial'
          : 'ok';
      if (result['status'] == 'ok')
        store.db.execute('UPDATE areas SET shops_refreshed_at=? WHERE id=?', [
          _now(),
          areaId,
        ]);
      return result;
    } finally {
      budget.cancel();
      cancel?._budget = null;
      if (marker.existsSync()) marker.deleteSync();
      lock.release();
    }
  }

  Future<List<Map<String, Object?>>> refreshDue({
    void Function(int done, int total, String name)? progress,
    ShopRefreshCancel? cancel,
  }) async {
    final out = <Map<String, Object?>>[];
    for (final area in store.areas()) {
      if (cancel?.cancelled == true) break;
      final list = shopList(area.id);
      final next = list['next_at'] as String?;
      if (list['schedule'] == 'off' ||
          next != null && DateTime.parse(next).isAfter(clock()))
        continue;
      final r = await refreshShops(area.id, progress: progress, cancel: cancel);
      out.add(r);
      if (r['status'] == 'busy') break;
    }
    return out;
  }
}
